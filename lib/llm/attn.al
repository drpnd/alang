// The LLM library (lib/llm): the steps of a forward pass that every
// family shares, and the attention with keys and values per head
// (ATT_STD: Gemma, Llama, Qwen, Mistral, GLM-4.5), with a gate on its
// output when the layer has one (Qwen 3.5).
//
// Blocks of tokens.  The prompt runs up to g_bmax tokens at a time
// (--batch): every matrix multiplies the vectors of all the tokens of
// the block in one job, so its weights come from memory once for the
// block instead of once per token.  The norms and rotations of the heads
// and the attention are jobs too, with a row for each head of each token
// (all the keys and values of the block go into the cache before any
// attention starts); the rest runs token by token.  Every step of a token
// is the one it would have alone: the same kernels on the same numbers,
// and a token's attention reads the cache only up to its own position.
// So a block gives the bits of its tokens one at a time; a token that is
// generated is a block of one.  (The caches, their rows and their type:
// cache.al.)
//
// The buffers hold one vector per token of a block: token b's at b times
// the stride of the buffer (g_h for g_x, g_xn and g_o; g_qn for g_q and
// g_att; g_kvn for g_k and g_v; g_max_inter for g_gate, g_up and g_mid;
// g_rope_m for the rotations; g_vocab for the logits, of which there are
// g_bmax vectors with --trace and one otherwise).

let g_bn: i64 = 0       // the tokens of this block
let g_bpos: i64 = 0     // the position of its first token
let g_lrows: i64 = 1    // the vectors of logits room has been made for

let g_x: [f32]          // the hidden states
let g_xn: [f32]         // normed copies
let g_q: [f32]
let g_qg: [f32]         // a gated layer's queries and gates: 2 g_qn a token
let g_gt: [f32]         // the gates, g_qn a token
let g_k: [f32]
let g_v: [f32]
let g_att: [f32]        // the attention of every head
let g_o: [f32]          // the output of a part of a layer
let g_gate: [f32]
let g_up: [f32]
let g_mid: [f32]        // act(gate) * up
let g_att_sc: [f32]     // g_max_pos for each head of each token
let g_att_tmp: [f32]
let g_att_units: i64 = 0
let g_head_tmp: [f32]   // ROPE_TMP * g_rope_m for each head of each token
let g_head_units: i64 = 0

// the cos and sin of the rotations of the positions of the block: for
// rotation s and token b, g_rope_m floats from (s * g_bmax + b) * g_rope_m
let g_rcos: [f32]
let g_rsin: [f32]

const ROPE_TMP = 6      // the vectors of scratch a rotation needs

// dst = x / sqrt(mean of x * x + eps) * w, w the address of x.len f32
// weights; no w when it is 0.
fn rmsnorm(dst: [f32], x: [f32], w: i64) (r: i64) {
    let nf: f64 = x.len
    let s: f64 = 1.0 / __fsqrt(v_sumsq(x) / nf + g_eps)
    mut r = v_scale(dst, x, s)
    if w != 0 {
        mut r = v_mul(dst, dst, view([f32], w, x.len))
    }
}

// The same with the eps given (the small norms of latent attention have
// their own).
fn rmsnorm_eps(dst: [f32], x: [f32], w: i64, eps: f64) (r: i64) {
    let nf: f64 = x.len
    let s: f64 = 1.0 / __fsqrt(v_sumsq(x) / nf + eps)
    mut r = v_scale(dst, x, s)
    if w != 0 {
        mut r = v_mul(dst, dst, view([f32], w, x.len))
    }
}

// rmsnorm of the hidden state of every token of the block into g_xn.
fn norm_block(w: i64) (r: i64) {
    let b: i64 = 0
    while b < g_bn {
        mut r = rmsnorm(tv(g_xn, b, g_h, g_h), tv(g_x, b, g_h, g_h), w)
        mut b = b + 1
    }
}

// For every token of the block: o = rmsnorm(o, w) unless w is 0 (no norm
// behind this part), then x = x + o.
fn add_block(w: i64) (r: i64) {
    mut r = add_block_eps(w, 0.0)
}

// The same with the eps of the norm given (0.0: g_eps).
fn add_block_eps(w: i64, eps: f64) (r: i64) {
    if eps == 0.0 {
        mut eps = g_eps
    }
    let b: i64 = 0
    while b < g_bn {
        let o: [f32] = tv(g_o, b, g_h, g_h)
        if w != 0 {
            mut r = rmsnorm_eps(o, o, w, eps)
        }
        mut r = v_add(tv(g_x, b, g_h, g_h), tv(g_x, b, g_h, g_h), o)
        mut b = b + 1
    }
}

// The n floats at bias (0: none) added to every token's vector of the
// block buffer s (stride apart).
fn bias_block(s: [f32], stride: i64, n: i64, bias: i64) (r: i64) {
    mut r = 0
    if bias != 0 {
        let b: i64 = 0
        while b < g_bn {
            let v: [f32] = tv(s, b, stride, n)
            mut r = v_add(v, v, view([f32], bias, n))
            mut b = b + 1
        }
    }
}

// The cos and sin of a rotation at position pos: pair i turns by pos *
// theta^(-i / den), for the first half pairs (or by pos times the
// rotation's own numbers, when it has them).
fn rope_table(cs: [f32], sn: [f32], half: i64, den: f64, ln_theta: f64, freqs: i64, pos: i64) (r: i64) {
    let i: i64 = 0
    let posf: f64 = pos
    while i < half {
        let fi: f64 = i
        let freq: f64 = 0.0
        if freqs != 0 {
            mut freq = view([f64], freqs, half)[i]
        } else {
            mut freq = exp64(0.0 - fi / den * ln_theta)
        }
        mut r = sincos(posf * freq)
        mut cs[i] = g_cos
        mut sn[i] = g_sin
        mut i = i + 1
    }
    mut r = 0
}

// The rotations of the positions of the tokens of the block.
fn rope_tables() (r: i64) {
    let m: i64 = g_rope_m
    let s: i64 = 0
    while s < g_nropes {
        let b: i64 = 0
        while b < g_bn {
            let o: i64 = (s * g_bmax + b) * m
            mut r = rope_table(g_rcos[o..o + m], g_rsin[o..o + m], g_ropes[s].half, g_ropes[s].den, g_ropes[s].ln_theta, g_ropes[s].freqs, g_bpos + b)
            mut b = b + 1
        }
        mut s = s + 1
    }
    mut r = 0
}

// Rotate x by rotation s for token b of the block: every pair (x1, x2)
// becomes (x1 c - x2 s, x1 s + x2 c).  ROPE_SPLIT: x1 the first half
// elements, x2 those fh further.  ROPE_PAIRS: x1 the elements at even
// places and x2 those behind them; the result is all the x1, then all the
// x2 (a query and a key are both written so, and only their product is
// ever taken).  tmp is scratch of ROPE_TMP * g_rope_m.
fn rope_head(x: [f32], s: i64, b: i64, tmp: [f32]) (r: i64) {
    let m: i64 = g_rope_m
    let half: i64 = g_ropes[s].half
    let o: i64 = (s * g_bmax + b) * m
    let c = g_rcos[o..o + half]
    let sn = g_rsin[o..o + half]
    let t1 = tmp[..half]
    let t2 = tmp[m..m + half]
    let t3 = tmp[2 * m..2 * m + half]
    let t4 = tmp[3 * m..3 * m + half]
    if g_ropes[s].kind == ROPE_SPLIT {
        let fh: i64 = g_ropes[s].fh
        let x1 = x[..half]
        let x2 = x[fh..fh + half]
        mut r = v_mul(t1, x1, c)
        mut r = v_mul(t2, x2, sn)
        mut r = v_mul(t3, x1, sn)
        mut r = v_mul(t4, x2, c)
        mut r = v_sub(x1, t1, t2)
        mut r = v_add(x2, t3, t4)
    } else {
        let e = tmp[4 * m..4 * m + half]
        let d = tmp[5 * m..5 * m + half]
        let i: i64 = 0
        while i < half {
            mut e[i] = x[2 * i]
            mut d[i] = x[2 * i + 1]
            mut i = i + 1
        }
        mut r = v_mul(t1, e, c)
        mut r = v_mul(t2, d, sn)
        mut r = v_mul(t3, e, sn)
        mut r = v_mul(t4, d, c)
        mut r = v_sub(x[..half], t1, t2)
        mut r = v_add(x[half..2 * half], t3, t4)
    }
}

// s = softmax(s), with t (of s.len floats) as scratch
fn softmax(s: [f32], t: [f32]) (r: i64) {
    mut r = v_fill(t, v_max(s))
    mut r = v_sub(s, s, t)
    mut r = v_exp(s, s)
    mut r = v_scale(s, s, 1.0 / v_sum(s))
}

// === Attention with keys and values per head ===

// The norms and rotations of the heads of layer li for the tokens of the
// block as a task: row u is head u % hn of token u / hn (heads), hn the
// query heads and, unless the layer takes them from another, the key
// and value heads.  T_A is the layer, T_B hn, T_C the position of the
// first token.
fn job_add_heads(li: i64) (r: i64) {
    let hn: i64 = g_nh
    if g_layers[li].shared == 0 {
        mut hn = g_nh + g_layers[li].nkv
    }
    let rows: i64 = g_bn * hn
    let hd: i64 = g_layers[li].hd
    if g_nh * hd > g_qn || g_layers[li].nkv * hd > g_kvn || rows > g_head_units {
        mut r = fail("the heads do not fit")
    }
    let t: i64 = job_task_new(JOB_HEADS, rows, hd * 32)
    __mem_store(t + T_A, li)
    __mem_store(t + T_B, hn)
    __mem_store(t + T_C, g_bpos)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + rows * hd * 32)
    mut r = 0
}

// Row u of the heads task t: a query head of a token gets its norm and
// its rotation; a key head the same, and the value head of the same
// number its norm, and both go into the caches at the token's position.
// Each row has scratch of its own for the rotation (row u of g_head_tmp).
fn heads(t: i64, u: i64) (r: i64) {
    let li: i64 = __mem_load(t + T_A)
    let hn: i64 = __mem_load(t + T_B)
    let b: i64 = u / hn
    let i: i64 = u % hn
    let hd: i64 = g_layers[li].hd
    let rs: i64 = g_layers[li].rope
    let hnorm: i64 = g_layers[li].head_norm
    let tn: i64 = ROPE_TMP * g_rope_m
    let tmp: [f32] = g_head_tmp[u * tn..(u + 1) * tn]
    if i < g_nh {
        let qh: [f32] = g_q[b * g_qn + i * hd..b * g_qn + (i + 1) * hd]
        if g_layers[li].gated == 1 {
            // the head's query, then its gate
            let src: i64 = b * 2 * g_qn + i * 2 * hd
            mut r = v_scale(qh, g_qg[src..src + hd], 1.0)
            mut r = v_scale(g_gt[b * g_qn + i * hd..b * g_qn + (i + 1) * hd], g_qg[src + hd..src + 2 * hd], 1.0)
        }
        if hnorm == 1 {
            mut r = rmsnorm(qh, qh, g_layers[li].q_norm)
        }
        mut r = rope_head(qh, rs, b, tmp)
    } else {
        let h: i64 = i - g_nh
        let kvn: i64 = g_layers[li].nkv * hd
        let pos: i64 = __mem_load(t + T_C) + b
        let kh: [f32] = g_k[b * g_kvn + h * hd..b * g_kvn + (h + 1) * hd]
        let vh: [f32] = g_v[b * g_kvn + h * hd..b * g_kvn + (h + 1) * hd]
        if g_layers[li].k_eq_v == 1 {
            // the values are the keys as their matrix gave them
            mut r = v_scale(vh, kh, 1.0)
        }
        if hnorm == 1 {
            mut r = rmsnorm(kh, kh, g_layers[li].k_norm)
        }
        mut r = rope_head(kh, rs, b, tmp)
        if g_layers[li].v_norm == 1 {
            mut r = rmsnorm(vh, vh, 0)
        }
        // row pos - base of head h (cache.al)
        let rows: i64 = kv_rows(li)
        let o: i64 = (h * rows + pos - kv_base(li)) * hd
        if g_kv_f32 == 1 {
            let kc: [f32] = view([f32], g_layers[li].kc, rows * kvn)
            let vc: [f32] = view([f32], g_layers[li].vc, rows * kvn)
            mut r = v_scale(kc[o..o + hd], kh, 1.0)
            mut r = v_scale(vc[o..o + hd], vh, 1.0)
        } else {
            let kb: [bf16] = view([bf16], g_layers[li].kc, rows * kvn)
            let vb: [bf16] = view([bf16], g_layers[li].vc, rows * kvn)
            mut r = v_to_bf16(kb[o..o + hd], kh)
            mut r = v_to_bf16(vb[o..o + hd], vh)
        }
    }
    mut r = 0
}

// The attention of layer li for the tokens of the block as a task: row u
// is head u % g_nh of token u / g_nh (attend).  T_A is the layer, T_C the
// position of the first token; a row counts the keys and values the last
// token reads as its bytes.
fn job_add_att(li: i64) (r: i64) {
    let rows: i64 = g_bn * g_nh
    let hd: i64 = g_layers[li].hd
    let es: i64 = 2 * kv_esize()
    let rb: i64 = (g_bpos + g_bn) * hd * es
    if g_layers[li].full == 0 && g_bpos + g_bn > g_window {
        mut rb = g_window * hd * es
    }
    if g_nh * hd > g_qn || rows > g_att_units {
        mut r = fail("the attention does not fit")
    }
    let t: i64 = job_task_new(JOB_ATT, rows, rb)
    __mem_store(t + T_A, li)
    __mem_store(t + T_C, g_bpos)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + rows * rb)
    mut r = 0
}

// Row u of the attention task t: head h = u % g_nh of token b = u / g_nh
// reads the cache up to the token's position, as one token alone does,
// with scratch of its own (row u of g_att_sc and g_att_tmp).  The rows of
// the positions it reads lie one after the other (cache.al): of f32, a
// product and a sum for each; of bf16, the products of all of them at
// once (__vec_matvec_bf16_f32) and their sum by kmix_bf16.
fn attend(t: i64, u: i64) (r: i64) {
    let li: i64 = __mem_load(t + T_A)
    let b: i64 = u / g_nh
    let h: i64 = u % g_nh
    let hd: i64 = g_layers[li].hd
    let nkv: i64 = g_layers[li].nkv
    let rows: i64 = kv_rows(li)
    let base: i64 = kv_base(li)
    let pos: i64 = __mem_load(t + T_C) + b
    let qh: [f32] = g_q[b * g_qn + h * hd..b * g_qn + (h + 1) * hd]
    let oh: [f32] = g_att[b * g_qn + h * hd..b * g_qn + (h + 1) * hd]
    let start: i64 = 0
    if g_layers[li].full == 0 {
        mut start = kv_window_start(pos)
    }
    let sc = g_att_sc[u * g_max_pos..u * g_max_pos + pos - start + 1]
    let kvh: i64 = h / (g_nh / nkv)
    // the row of the position start of head kvh
    let o0: i64 = (kvh * rows + start - base) * hd
    let scale: f64 = g_layers[li].att_scale
    if g_kv_f32 == 1 {
        let kc: [f32] = view([f32], g_layers[li].kc, rows * nkv * hd)
        let vc: [f32] = view([f32], g_layers[li].vc, rows * nkv * hd)
        let p: i64 = 0
        while p < sc.len {
            let ko: i64 = o0 + p * hd
            mut sc[p] = v_dot(qh, kc[ko..ko + hd])
            mut p = p + 1
        }
        if scale != 1.0 {
            mut r = v_scale(sc, sc, scale)
        }
        mut r = softmax(sc, g_att_tmp[u * g_max_pos..u * g_max_pos + sc.len])
        mut r = v_fill(oh, 0.0)
        mut p = 0
        while p < sc.len {
            let vo: i64 = o0 + p * hd
            mut r = v_axpy(oh, sc[p], vc[vo..vo + hd])
            mut p = p + 1
        }
    } else {
        let kb: [bf16] = view([bf16], g_layers[li].kc, rows * nkv * hd)
        let vb: [bf16] = view([bf16], g_layers[li].vc, rows * nkv * hd)
        let n: i64 = sc.len * hd
        mut r = v_matvec_bf16(sc, kb[o0..o0 + n], qh)
        if scale != 1.0 {
            mut r = v_scale(sc, sc, scale)
        }
        mut r = softmax(sc, g_att_tmp[u * g_max_pos..u * g_max_pos + sc.len])
        mut r = v_fill(oh, 0.0)
        mut r = kmix_bf16(oh, sc, vb[o0..o0 + n])
    }
    mut r = 0
}

// The attention of layer li (ATT_STD) for the tokens of the block.
fn attention(li: i64) (r: i64) {
    let hd: i64 = g_layers[li].hd
    let kvn: i64 = g_layers[li].nkv * hd
    let qn: i64 = g_nh * hd
    let gated: i64 = g_layers[li].gated
    mut r = norm_block(g_layers[li].n_att_in)
    mut r = job_clear()
    if gated == 1 {
        mut r = mv(g_qg, 2 * g_qn, 2 * qn, g_layers[li].q, g_xn, g_h, g_h)
    } else {
        mut r = mv(g_q, g_qn, qn, g_layers[li].q, g_xn, g_h, g_h)
    }
    if gated == 2 {
        mut r = mv(g_gt, g_qn, qn, g_layers[li].g_proj, g_xn, g_h, g_h)
    }
    if g_layers[li].shared == 0 {
        mut r = mv(g_k, g_kvn, kvn, g_layers[li].k, g_xn, g_h, g_h)
        if g_layers[li].k_eq_v == 0 {
            mut r = mv(g_v, g_kvn, kvn, g_layers[li].v, g_xn, g_h, g_h)
        }
    }
    mut r = job_run()
    if gated == 1 {
        mut r = bias_block(g_qg, 2 * g_qn, 2 * qn, g_layers[li].q_bias)
    } else {
        mut r = bias_block(g_q, g_qn, qn, g_layers[li].q_bias)
    }
    if g_layers[li].shared == 0 {
        mut r = bias_block(g_k, g_kvn, kvn, g_layers[li].k_bias)
        mut r = bias_block(g_v, g_kvn, kvn, g_layers[li].v_bias)
    }
    // the norms and rotations of the heads; the keys and values into the
    // caches
    mut r = job_clear()
    mut r = job_add_heads(li)
    mut r = job_run()
    // every token reads the cache up to its own position: a head of a
    // token on each worker
    mut r = job_clear()
    mut r = job_add_att(li)
    mut r = job_run()
    if gated != 0 {
        // the attention times sigmoid(gate) = attention / (1 + exp(-gate))
        let b: i64 = 0
        while b < g_bn {
            let gt: [f32] = tv(g_gt, b, g_qn, qn)
            mut r = v_scale(gt, gt, -1.0)
            mut r = v_exp(gt, gt)
            mut r = ksilu(tv(g_att, b, g_qn, qn), gt)
            mut b = b + 1
        }
    }
    mut r = job_clear()
    mut r = mv(g_o, g_h, g_h, g_layers[li].o, g_att, g_qn, qn)
    mut r = job_run()
    mut r = bias_block(g_o, g_h, g_h, g_layers[li].o_bias)
    mut r = add_block_eps(g_layers[li].n_att_out, g_layers[li].post_eps)
}
