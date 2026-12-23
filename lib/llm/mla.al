// The LLM library (lib/llm): latent attention (ATT_MLA: GLM-5 and
// DeepSeek), and the index that picks the positions a token attends to.
//
// A layer keeps one small vector for every position, the latent: the
// g_kv_rank values of kv_a_proj (normed) and the g_rope_dim values behind
// them, rotated.  The keys and values of all heads are matrices times
// that vector (kv_b_proj: for head h the rows of its key, g_nope of them,
// then those of its value, g_vd).  A query head is g_nope values that are
// not rotated and g_rope_dim that are; its score with a position is
//
//   q_nope . (K_h latent) + q_rot . k_rot  =  (K_h^T q_nope) . latent + q_rot . k_rot
//
// so the engine multiplies the query by the key rows turned over once
// (K_h^T q_nope, g_kv_rank values) and then takes one product with the
// cache for every position, instead of keeping a key per head and
// position.  The output of a head is its value rows times the sum of the
// latents by their weights.  The cache of a layer is g_kv_rank +
// g_rope_dim floats a position, whatever the number of heads.
//
// The index (DeepSeek sparse attention) gives every position a small key
// (g_idx_hd values) and every token g_idx_heads queries and a weight for
// each; the score of a position is the sum over the heads of the weight
// times the product, where that is above 0.  The token attends to the
// g_idx_topk positions with the best scores (to all while there are no
// more).  A layer has an index of its own, or takes the positions the
// last index before it chose (GLM-5: indexer_types "shared").  Of equal
// scores at the end of the list the earlier position is taken.

const MLA_EPS = 0.000001    // of the norms of the small vectors

let g_lw: i64 = 0           // the floats of a latent: g_kv_rank + g_rope_dim
let g_qhd: i64 = 0          // the floats of a query head: g_nope + g_rope_dim
let g_mla_rope: i64 = 0     // the rotation of the queries and keys
let g_idx_rope: i64 = 0     // and of the index
let g_qa: [f32]             // per token g_q_rank: the query's small vector
let g_kva: [f32]            // per token g_lw: what becomes the latent
let g_qk: [f32]             // per token and head g_kv_rank: K_h^T q_nope
let g_qc: [f32]             // per token and head g_lw: that, then q_rot
let g_lsum: [f32]           // per token and head g_kv_rank: the latents summed
let g_vo: [f32]             // per token g_nh * g_vd: the values of the heads
let g_gq: i64 = 0           // room for the q8 copies of the vectors of a group job
let g_iq: [f32]             // index: per token g_idx_heads * g_idx_hd
let g_ik: [f32]             // per token g_idx_hd
let g_iw: [f32]             // per token g_idx_heads
let g_iscore: [f32]         // the scores of the positions for one token
let g_isort: [f32]          // scratch to find the smallest score that is taken
let g_isel: [i64]           // per token: the positions it attends to, ascending
let g_iseln: [i64]          // per token: how many (-1: all up to its own)
let g_isel_max: i64 = 0

// The sizes of the layers with latent attention, and their caches.
fn mla_sizes() (r: i64) {
    mut r = 0
    let li: i64 = 0
    let any: i64 = 0
    while li < g_nl {
        if g_layers[li].att == ATT_MLA {
            mut any = 1
        }
        mut li = li + 1
    }
    if any == 0 {
        return
    }
    mut g_lw = g_kv_rank + g_rope_dim
    mut g_qhd = g_nope + g_rope_dim
    if g_nh * g_qhd > g_qn {
        mut g_qn = g_nh * g_qhd
    }
    mut g_isel_max = g_idx_topk
    if g_isel_max > g_max_pos || g_isel_max < 1 {
        mut g_isel_max = g_max_pos
    }
    mut li = 0
    while li < g_nl {
        if g_layers[li].att == ATT_MLA {
            mut g_layers[li].lat = __malloc(g_max_pos * g_lw * 4 + 64)
            if g_layers[li].lat <= 0 {
                mut r = fail("no memory for the cache of latents (--max-pos)")
            }
            if g_layers[li].idx == 1 {
                mut g_layers[li].ikc = __malloc(g_max_pos * g_idx_hd * 4 + 64)
                if g_layers[li].ikc <= 0 {
                    mut r = fail("no memory for the cache of the index (--max-pos)")
                }
            }
        }
        mut li = li + 1
    }
    mut r = 0
}

fn mla_buffers() (r: i64) {
    mut r = 0
    if g_lw == 0 {
        return
    }
    let nb: i64 = g_bmax
    mut g_qa = f32s(nb * g_q_rank)
    mut g_kva = f32s(nb * g_lw)
    mut g_qk = f32s(nb * g_nh * g_kv_rank)
    mut g_qc = f32s(nb * g_nh * g_lw)
    mut g_lsum = f32s(nb * g_nh * g_kv_rank)
    mut g_vo = f32s(nb * g_nh * g_vd)
    mut g_isel = make([i64], nb * g_isel_max)
    mut g_iseln = make([i64], nb)
    if g_idx_heads > 0 {
        mut g_iq = f32s(nb * g_idx_heads * g_idx_hd)
        mut g_ik = f32s(nb * g_idx_hd)
        mut g_iw = f32s(nb * g_idx_heads)
        mut g_iscore = f32s(g_max_pos)
        mut g_isort = f32s(g_max_pos)
    }
}

// The rows of kv_b_proj (matrix kvb of the file: for every head g_nope
// rows of its key, then g_vd rows of its value, of g_kv_rank each) as
// the two matrices the engine multiplies with: the key rows of every head
// turned over (g_kv_rank rows of g_nope), and the value rows of all
// heads.  Floats first; 8-bit copies of them unless the weights stay
// floats.
fn mla_split(li: i64, kvb: i64) (r: i64) {
    let nh: i64 = g_nh
    let kr: i64 = g_kv_rank
    let per: i64 = g_nope + g_vd
    let kt: [f32] = f32s(nh * kr * g_nope)
    let vb: [f32] = f32s(nh * g_vd * kr)
    let row: [f32] = f32s(kr)
    let h: i64 = 0
    while h < nh {
        let i: i64 = 0
        while i < g_nope {
            mut r = mat_row_f32(row.ptr, kvb, h * per + i, 0, kr)
            let base: i64 = h * kr * g_nope + i
            let j: i64 = 0
            while j < kr {
                mut kt[base + j * g_nope] = row[j]
                mut j = j + 1
            }
            mut i = i + 1
        }
        mut i = 0
        while i < g_vd {
            mut r = mat_row_f32(vb.ptr + (h * g_vd + i) * kr * 4, kvb, h * per + g_nope + i, 0, kr)
            mut i = i + 1
        }
        mut h = h + 1
    }
    mut g_layers[li].kbt = mla_made(kt, nh * kr, g_nope)
    mut g_layers[li].vb = mla_made(vb, nh * g_vd, kr)
    mut r = 0
}

// The matrix of rows of cols floats at f as a matrix of the engine:
// 8-bit (and the floats go back), or the floats themselves.
fn mla_made(f: [f32], rows: i64, cols: i64) (r: i64) {
    if g_q8 == 1 {
        let qs: i64 = q8_size(cols)
        let q: i64 = __malloc(rows * qs + 64)
        if q <= 0 {
            mut r = fail("no memory for the 8-bit weights (--bf16 needs none)")
        }
        mut g_q8_bytes = g_q8_bytes + rows * qs
        let i: i64 = 0
        while i < rows {
            mut r = __vec_f32_to_q8(q + i * qs, f.ptr + i * cols * 4, cols)
            mut i = i + 1
        }
        mut r = mat_made(q, MF_Q8, rows, cols)
    } else {
        mut g_f32_bytes = g_f32_bytes + rows * cols * 4
        mut r = mat_made(f.ptr, MF_F32, rows, cols)
    }
}

// After the workers have started: the matrices of latent attention that
// are made from kv_b_proj (the layer's field vb holds the matrix of the
// file until then).
fn mla_ready() (r: i64) {
    mut r = 0
    if g_lw == 0 {
        return
    }
    mut g_gq = __malloc(g_nh * g_xq_size + 64)
    let li: i64 = 0
    while li < g_nl {
        if g_layers[li].att == ATT_MLA {
            mut r = mla_split(li, g_layers[li].vb)
        }
        mut li = li + 1
    }
    mut r = 0
}

// x = (x - its mean) / sqrt(its variance + eps) * w + bias (a layer
// norm), w and bias the addresses of x.len floats; t is scratch of
// x.len.
fn layernorm(x: [f32], w: i64, bias: i64, t: [f32]) (r: i64) {
    let nf: f64 = x.len
    mut r = v_fill(t, v_sum(x) / nf)
    mut r = v_sub(x, x, t)
    mut r = v_scale(x, x, 1.0 / __fsqrt(v_sumsq(x) / nf + MLA_EPS))
    mut r = v_mul(x, x, view([f32], w, x.len))
    mut r = v_add(x, x, view([f32], bias, x.len))
}

// The positions token b (at position pos) of layer li attends to, by the
// layer's index: into g_isel and g_iseln.
fn index_select(li: i64, b: i64, pos: i64) (r: i64) {
    let n: i64 = pos + 1
    mut r = 0
    if n <= g_isel_max {
        mut g_iseln[b] = 0 - 1
        return
    }
    let k: i64 = g_isel_max
    // the scores of all positions up to pos
    mut r = job_clear()
    let t: i64 = job_task_new(JOB_INDEX, n, g_idx_heads * g_idx_hd * 4)
    __mem_store(t + T_A, li)
    __mem_store(t + T_B, b)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + n * g_idx_heads * g_idx_hd * 4)
    mut r = job_run()
    // the k-th largest score: g_isort in halves around a middle value
    // until place n - k is known
    let i: i64 = 0
    while i < n {
        mut g_isort[i] = g_iscore[i]
        mut i = i + 1
    }
    let want: i64 = n - k
    let lo: i64 = 0
    let hi: i64 = n - 1
    while lo < hi {
        let pv: f64 = g_isort[(lo + hi) / 2]
        let a: i64 = lo
        let z: i64 = hi
        while a <= z {
            while g_isort[a] < pv {
                mut a = a + 1
            }
            while g_isort[z] > pv {
                mut z = z - 1
            }
            if a <= z {
                let sw: f64 = g_isort[a]
                mut g_isort[a] = g_isort[z]
                mut g_isort[z] = sw
                mut a = a + 1
                mut z = z - 1
            }
        }
        if want <= z {
            mut hi = z
        } else if want >= a {
            mut lo = a
        } else {
            mut lo = want
            mut hi = want
        }
    }
    let thr: f64 = g_isort[want]
    // every position above it, and the earliest of those equal to it
    let above: i64 = 0
    mut i = 0
    while i < n {
        if g_iscore[i] > thr {
            mut above = above + 1
        }
        mut i = i + 1
    }
    let equal: i64 = k - above
    let c: i64 = 0
    mut i = 0
    while i < n {
        let s: f64 = g_iscore[i]
        if s > thr {
            mut g_isel[b * g_isel_max + c] = i
            mut c = c + 1
        } else if s == thr && equal > 0 {
            mut g_isel[b * g_isel_max + c] = i
            mut c = c + 1
            mut equal = equal - 1
        }
        mut i = i + 1
    }
    mut g_iseln[b] = c
    mut r = 0
}

// Rows r0 .. r0 + n of the index task t: the scores of those positions
// for token T_B of layer T_A.
fn index_rows(t: i64, r0: i64, n: i64) (r: i64) {
    let li: i64 = __mem_load(t + T_A)
    let b: i64 = __mem_load(t + T_B)
    let hd: i64 = g_idx_hd
    let nh: i64 = g_idx_heads
    let hf: f64 = hd
    let scale: f64 = 1.0 / __fsqrt(hf)
    let keys: [f32] = view([f32], g_layers[li].ikc, g_max_pos * hd)
    let p: i64 = r0
    while p < r0 + n {
        let key: [f32] = keys[p * hd..(p + 1) * hd]
        let s: f64 = 0.0
        let h: i64 = 0
        while h < nh {
            let d: f64 = v_dot(g_iq[(b * nh + h) * hd..(b * nh + h + 1) * hd], key) * scale
            if d > 0.0 {
                mut s = s + g_iw[b * nh + h] * d
            }
            mut h = h + 1
        }
        mut g_iscore[p] = s
        mut p = p + 1
    }
    mut r = 0
}

// Row u of the latent attention task t: head h = u % g_nh of token b =
// u / g_nh takes its scores with the latents of the positions it attends
// to and sums them by their weights (scratch: row u of g_att_sc and
// g_att_tmp).  T_A is the layer, T_C the position of the first token.
fn mla_attend(t: i64, u: i64) (r: i64) {
    let li: i64 = __mem_load(t + T_A)
    let b: i64 = u / g_nh
    let pos: i64 = __mem_load(t + T_C) + b
    let lw: i64 = g_lw
    let kr: i64 = g_kv_rank
    let lat: [f32] = view([f32], g_layers[li].lat, g_max_pos * lw)
    let qc: [f32] = g_qc[u * lw..(u + 1) * lw]
    let out: [f32] = g_lsum[u * kr..(u + 1) * kr]
    let n: i64 = g_iseln[b]
    let all: i64 = 0
    if n < 0 {
        mut all = 1
        mut n = pos + 1
    }
    let sc = g_att_sc[u * g_max_pos..u * g_max_pos + n]
    let j: i64 = 0
    while j < n {
        let p: i64 = j
        if all == 0 {
            mut p = g_isel[b * g_isel_max + j]
        }
        mut sc[j] = v_dot(qc, lat[p * lw..(p + 1) * lw])
        mut j = j + 1
    }
    let scale: f64 = g_layers[li].att_scale
    if scale != 1.0 {
        mut r = v_scale(sc, sc, scale)
    }
    mut r = softmax(sc, g_att_tmp[u * g_max_pos..u * g_max_pos + n])
    mut r = v_fill(out, 0.0)
    mut j = 0
    while j < n {
        let p: i64 = j
        if all == 0 {
            mut p = g_isel[b * g_isel_max + j]
        }
        mut r = v_axpy(out, sc[j], lat[p * lw..p * lw + kr])
        mut j = j + 1
    }
    mut r = 0
}

// The latent attention of layer li for the tokens of the block.
fn mla(li: i64) (r: i64) {
    let nh: i64 = g_nh
    let kr: i64 = g_kv_rank
    let rd: i64 = g_rope_dim
    let lw: i64 = g_lw
    let qhd: i64 = g_qhd
    let qr: i64 = g_q_rank
    let idx: i64 = g_layers[li].idx
    let ihd: i64 = g_idx_hd
    let inh: i64 = g_idx_heads
    let tmp: [f32] = g_head_tmp[..ROPE_TMP * g_rope_m]
    let lat: [f32] = view([f32], g_layers[li].lat, g_max_pos * lw)
    mut r = norm_block(g_layers[li].n_att_in)
    // the small vectors of the query and of the keys and values; the key
    // and the weights of the index
    mut r = job_clear()
    if g_layers[li].qa != 0 {
        mut r = mv(g_qa, qr, qr, g_layers[li].qa, g_xn, g_h, g_h)
    }
    mut r = mv(g_kva, lw, lw, g_layers[li].kva, g_xn, g_h, g_h)
    if idx == 1 {
        mut r = mv(g_ik, ihd, ihd, g_layers[li].ik, g_xn, g_h, g_h)
        mut r = mv(g_iw, inh, inh, g_layers[li].iw, g_xn, g_h, g_h)
    }
    mut r = job_run()
    let b: i64 = 0
    while b < g_bn {
        let pos: i64 = g_bpos + b
        if g_layers[li].qa != 0 {
            let qa: [f32] = tv(g_qa, b, qr, qr)
            mut r = rmsnorm_eps(qa, qa, g_layers[li].qa_norm, MLA_EPS)
        }
        // the latent of the position: the normed part, and the part that
        // turns
        let kva: [f32] = tv(g_kva, b, lw, lw)
        let l: [f32] = lat[pos * lw..(pos + 1) * lw]
        mut r = rmsnorm_eps(l[..kr], kva[..kr], g_layers[li].kva_norm, MLA_EPS)
        mut r = rope_head(kva[kr..], g_mla_rope, b, tmp)
        mut r = v_scale(l[kr..], kva[kr..], 1.0)
        if idx == 1 {
            // the key of the index: a layer norm, its first part turned
            let ik: [f32] = tv(g_ik, b, ihd, ihd)
            mut r = layernorm(ik, g_layers[li].ik_norm, g_layers[li].ik_bias, tmp[..ihd])
            mut r = rope_head(ik[..rd], g_idx_rope, b, tmp)
            let keys: [f32] = view([f32], g_layers[li].ikc, g_max_pos * ihd)
            mut r = v_scale(keys[pos * ihd..(pos + 1) * ihd], ik, 1.0)
            let iw: [f32] = tv(g_iw, b, inh, inh)
            let nf: f64 = inh
            mut r = v_scale(iw, iw, 1.0 / __fsqrt(nf))
        }
        mut b = b + 1
    }
    // the query heads, and the queries of the index
    mut r = job_clear()
    if g_layers[li].qa != 0 {
        mut r = mv(g_q, g_qn, nh * qhd, g_layers[li].qb, g_qa, qr, qr)
        if idx == 1 {
            mut r = mv(g_iq, inh * ihd, inh * ihd, g_layers[li].iq, g_qa, qr, qr)
        }
    } else {
        mut r = mv(g_q, g_qn, nh * qhd, g_layers[li].qb, g_xn, g_h, g_h)
    }
    mut r = job_run()
    mut b = 0
    while b < g_bn {
        let q: [f32] = tv(g_q, b, g_qn, nh * qhd)
        let h: i64 = 0
        while h < nh {
            mut r = rope_head(q[h * qhd + g_nope..(h + 1) * qhd], g_mla_rope, b, tmp)
            mut h = h + 1
        }
        if idx == 1 {
            mut h = 0
            while h < inh {
                let o: i64 = (b * inh + h) * ihd
                mut r = rope_head(g_iq[o..o + rd], g_idx_rope, b, tmp)
                mut h = h + 1
            }
        }
        // K_h^T q_nope for every head, then q_rot behind it
        mut r = job_clear()
        mut r = job_add_groups(g_qk.ptr + b * nh * kr * 4, g_layers[li].kbt, q.ptr, qhd * 4, nh, kr, g_nope, g_gq)
        mut r = job_run()
        mut h = 0
        while h < nh {
            let o: i64 = (b * nh + h) * lw
            mut r = v_scale(g_qc[o..o + kr], g_qk[(b * nh + h) * kr..(b * nh + h + 1) * kr], 1.0)
            mut r = v_scale(g_qc[o + kr..o + lw], q[h * qhd + g_nope..(h + 1) * qhd], 1.0)
            mut h = h + 1
        }
        // the positions it attends to
        if idx == 1 {
            mut r = index_select(li, b, g_bpos + b)
        } else if idx == 0 {
            mut g_iseln[b] = 0 - 1
        }
        mut b = b + 1
    }
    // a head of a token on each worker
    if g_bn * nh > g_att_units {
        mut r = fail("the attention does not fit")
    }
    mut r = job_clear()
    let rb: i64 = (g_bpos + g_bn) * lw * 8
    let t: i64 = job_task_new(JOB_MLA, g_bn * nh, rb)
    __mem_store(t + T_A, li)
    __mem_store(t + T_C, g_bpos)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + g_bn * nh * rb)
    mut r = job_run()
    // the values of the heads from their sums of latents
    mut b = 0
    while b < g_bn {
        mut r = job_clear()
        mut r = job_add_groups(g_vo.ptr + b * nh * g_vd * 4, g_layers[li].vb, g_lsum.ptr + b * nh * kr * 4, kr * 4, nh, g_vd, kr, g_gq)
        mut r = job_run()
        mut b = b + 1
    }
    mut r = job_clear()
    mut r = mv(g_o, g_h, g_h, g_layers[li].o, g_vo, nh * g_vd, nh * g_vd)
    mut r = job_run()
    mut r = bias_block(g_o, g_h, g_h, g_layers[li].o_bias)
    mut r = add_block(g_layers[li].n_att_out)
}
