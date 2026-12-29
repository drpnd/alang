// The LLM library (lib/llm): the feed-forward part of a layer.
//
//   FFN_MLP        down (act(gate x) * (up x))
//   FFN_GEMMA_MOE  Gemma 4 26B-A4B: the MLP, and beside it experts (each
//                  an MLP of its own) that a router picks for the token:
//                  the softmax of its scores, the best g_topk, their
//                  weights made to sum to 1 and scaled per expert
//   FFN_DS_MOE     GLM-5 and DeepSeek: experts that a router picks by
//                  the sigmoid of its scores (g_topk of them, from the
//                  best groups when the experts come in groups), and a
//                  shared expert for every token
//
// An expert runs for one token at a time: its matrices times that
// token's vector, as tasks of one job for all the experts of the token.
// The matrices of an expert are made ready when a token first takes it.

let g_h1: [f32]         // FFN_GEMMA_MOE: the MLP's output while the experts run
let g_rin: [f32]        // the router's input (g_h)
let g_rs: [f32]         // its scores (g_ne)
let g_x2: [f32]         // the experts' input (g_h)
let g_egate: [f32]      // g_topk vectors of g_moe_inter each
let g_eup: [f32]
let g_emid: [f32]
let g_eout: [f32]       // g_topk vectors of g_h
let g_eacc: [f32]       // the experts' sum (g_h)
let g_sel: [i64]        // the experts of the token, in the order of their numbers
let g_selw: [f64]       // and their weights
let g_rp: [f64]         // g_ne numbers of the router
let g_rc: [f64]

// The MLP of layer li on g_xn into g_o, for the tokens of the block.
fn mlp_core(li: i64) (r: i64) {
    let inter: i64 = g_layers[li].inter
    let m: i64 = g_max_inter
    mut r = job_clear()
    mut r = mv_gated(g_gate, g_layers[li].gate, g_up, g_layers[li].up, g_mid, m, inter, g_xn, g_h, g_h)
    mut r = job_run()
    mut r = job_clear()
    mut r = mv(g_o, g_h, g_h, g_layers[li].down, g_mid, m, inter)
    mut r = job_run()
}

fn mlp(li: i64) (r: i64) {
    mut r = norm_block(g_layers[li].n_ffn_in)
    mut r = mlp_core(li)
    mut r = add_block_eps(g_layers[li].n_ffn_out, g_layers[li].post_eps)
}

// The g_topk largest of the n numbers c into g_sel, in the order of
// their places (the lowest of equal ones first).
fn top_experts(c: [f64], n: i64) (r: i64) {
    let k: i64 = 0
    while k < g_topk {
        let best: i64 = -1
        let i: i64 = 0
        while i < n {
            let taken: i64 = 0
            let j: i64 = 0
            while j < k {
                if g_sel[j] == i {
                    mut taken = 1
                }
                mut j = j + 1
            }
            if taken == 0 {
                if best < 0 {
                    mut best = i
                } else if c[i] > c[best] {
                    mut best = i
                }
            }
            mut i = i + 1
        }
        mut g_sel[k] = best
        mut k = k + 1
    }
    // into the order of their numbers
    mut k = 1
    while k < g_topk {
        let v: i64 = g_sel[k]
        let j: i64 = k
        while j > 0 && g_sel[j - 1] > v {
            mut g_sel[j] = g_sel[j - 1]
            mut j = j - 1
        }
        mut g_sel[j] = v
        mut k = k + 1
    }
    mut r = 0
}

// acc = the sum of weight * expert(x) over the experts g_sel of layer li,
// with the weights g_selw; x and acc are vectors of g_h.
fn experts(li: i64, x: [f32], acc: [f32]) (r: i64) {
    let inter: i64 = g_moe_inter
    let first: i64 = g_layers[li].e_first
    let nt: i64 = g_mnt
    let j: i64 = 0
    while j < g_topk {
        let e: i64 = first + g_sel[j] * 3
        mut r = mat_ready(e)
        mut r = mat_ready(e + 1)
        mut r = mat_ready(e + 2)
        mut j = j + 1
    }
    mut g_mnt = 1
    mut r = job_clear()
    mut j = 0
    while j < g_topk {
        let e: i64 = first + g_sel[j] * 3
        mut r = mv_gated(g_egate[j * inter..(j + 1) * inter], e, g_eup[j * inter..(j + 1) * inter], e + 1, g_emid[j * inter..(j + 1) * inter], inter, inter, x, g_h, g_h)
        mut j = j + 1
    }
    mut r = job_run()
    mut r = job_clear()
    mut j = 0
    while j < g_topk {
        let e: i64 = first + g_sel[j] * 3
        mut r = mv(g_eout[j * g_h..(j + 1) * g_h], g_h, g_h, e + 2, g_emid[j * inter..(j + 1) * inter], inter, inter)
        mut j = j + 1
    }
    mut r = job_run()
    mut g_mnt = nt
    mut r = v_fill(acc, 0.0)
    mut j = 0
    while j < g_topk {
        mut r = v_axpy(acc, g_selw[j], g_eout[j * g_h..(j + 1) * g_h])
        mut j = j + 1
    }
    mut r = 0
}

// The scores of the router of layer li for the vector x (g_h) into g_rs.
fn router_scores(li: i64, x: [f32]) (r: i64) {
    let nt: i64 = g_mnt
    mut g_mnt = 1
    mut r = job_clear()
    mut r = mv(g_rs, g_ne, g_ne, g_layers[li].router, x, g_h, g_h)
    mut r = job_run()
    mut g_mnt = nt
}

// Gemma 4's MLP with experts beside it (FFN_GEMMA_MOE).
fn ffn_gemma_moe(li: i64) (r: i64) {
    let hf: f64 = g_h
    let root: f64 = 1.0 / __fsqrt(hf)
    mut r = norm_block(g_layers[li].n_ffn_in)
    mut r = mlp_core(li)
    let b: i64 = 0
    while b < g_bn {
        let x: [f32] = tv(g_x, b, g_h, g_h)
        let o: [f32] = tv(g_o, b, g_h, g_h)
        mut r = rmsnorm(o, o, g_layers[li].n_mlp_out)
        // the router reads the hidden state as it was before the MLP
        mut r = rmsnorm(g_rin, x, 0)
        mut r = v_mul(g_rin, g_rin, view([f32], g_layers[li].r_scale, g_h))
        mut r = v_scale(g_rin, g_rin, root)
        mut r = router_scores(li, g_rin)
        // the softmax of the scores, the best g_topk of it, made to sum
        // to 1, each times the scale of its expert
        let top: f64 = v_max(g_rs)
        let sum: f64 = 0.0
        let e: i64 = 0
        while e < g_ne {
            mut g_rp[e] = exp64(g_rs[e] - top)
            mut sum = sum + g_rp[e]
            mut e = e + 1
        }
        mut r = top_experts(g_rp, g_ne)
        let part: f64 = 0.0
        let j: i64 = 0
        while j < g_topk {
            mut part = part + g_rp[g_sel[j]] / sum
            mut j = j + 1
        }
        let scales: [f32] = view([f32], g_layers[li].r_expert, g_ne)
        mut j = 0
        while j < g_topk {
            mut g_selw[j] = g_rp[g_sel[j]] / sum / part * scales[g_sel[j]]
            mut j = j + 1
        }
        mut r = rmsnorm(g_x2, x, g_layers[li].n_moe_in)
        mut r = experts(li, g_x2, g_eacc)
        mut r = rmsnorm(g_eacc, g_eacc, g_layers[li].n_moe_out)
        mut r = v_add(o, o, g_eacc)
        mut b = b + 1
    }
    mut r = add_block(g_layers[li].n_ffn_out)
}

// The experts of GLM-5 and DeepSeek with their shared expert
// (FFN_DS_MOE).
fn ffn_ds_moe(li: i64) (r: i64) {
    mut r = norm_block(g_layers[li].n_ffn_in)
    // the shared expert, for the whole block
    mut r = mlp_core(li)
    let per: i64 = g_ne / g_route_groups
    let b: i64 = 0
    while b < g_bn {
        let xn: [f32] = tv(g_xn, b, g_h, g_h)
        mut r = router_scores(li, xn)
        // an expert's weight is the sigmoid of its score; it is chosen by
        // that plus a number of its own
        let bias: [f32] = view([f32], g_layers[li].r_bias, g_ne)
        let e: i64 = 0
        while e < g_ne {
            mut g_rp[e] = 1.0 / (1.0 + exp64(0.0 - clamp_exp(g_rs[e])))
            mut g_rc[e] = g_rp[e] + bias[e]
            mut e = e + 1
        }
        if g_route_groups > 1 {
            mut r = route_groups(per)
        }
        mut r = top_experts(g_rc, g_ne)
        let sum: f64 = 0.0
        let j: i64 = 0
        while j < g_topk {
            mut sum = sum + g_rp[g_sel[j]]
            mut j = j + 1
        }
        mut j = 0
        while j < g_topk {
            let w: f64 = g_rp[g_sel[j]]
            if g_route_norm == 1 {
                mut w = w / (sum + 0.00000000000000000001)
            }
            mut g_selw[j] = w * g_route_scale
            mut j = j + 1
        }
        mut r = experts(li, xn, g_eacc)
        let o: [f32] = tv(g_o, b, g_h, g_h)
        mut r = v_add(o, g_eacc, o)
        mut b = b + 1
    }
    mut r = add_block(g_layers[li].n_ffn_out)
}

// x kept where exp64 is good (the sigmoid is 0 or 1 beyond).
fn clamp_exp(x: f64) (r: f64) {
    mut r = x
    if r > 600.0 {
        mut r = 600.0
    }
    if r < -600.0 {
        mut r = -600.0
    }
}

// The experts in groups of per: a group's score is the sum of its two
// best numbers of g_rc; only the experts of the g_route_top_groups best
// groups can be chosen (the others get a number below every other).
let g_gscore: [f64]     // a number for every group
let g_gkeep: [i64]

fn route_groups(per: i64) (r: i64) {
    let ng: i64 = g_route_groups
    let g: i64 = 0
    while g < ng {
        let a: f64 = -1.0e300
        let b: f64 = -1.0e300
        let i: i64 = g * per
        while i < (g + 1) * per {
            let v: f64 = g_rc[i]
            if v > a {
                mut b = a
                mut a = v
            } else if v > b {
                mut b = v
            }
            mut i = i + 1
        }
        if per < 2 {
            mut b = 0.0
        }
        mut g_gscore[g] = a + b
        mut g_gkeep[g] = 0
        mut g = g + 1
    }
    let k: i64 = 0
    while k < g_route_top_groups {
        let best: i64 = -1
        mut g = 0
        while g < ng {
            if g_gkeep[g] == 0 {
                if best < 0 {
                    mut best = g
                } else if g_gscore[g] > g_gscore[best] {
                    mut best = g
                }
            }
            mut g = g + 1
        }
        if best >= 0 {
            mut g_gkeep[best] = 1
        }
        mut k = k + 1
    }
    mut g = 0
    while g < ng {
        if g_gkeep[g] == 0 {
            let i: i64 = g * per
            while i < (g + 1) * per {
                mut g_rc[i] = -1.0e300
                mut i = i + 1
            }
        }
        mut g = g + 1
    }
    mut r = 0
}

// === Per-layer inputs (Gemma 4 E2B and E4B) ===

let g_pg: [f32]         // the per-layer gates
let g_ple_tok: [f32]
let g_ple_ctx: [f32]
let g_ple_in: [f32]     // the per-layer inputs of all layers

// The per-layer part of layer li: x = x + norm(proj(gelu(gate x) * the
// layer's input)).
fn per_layer(li: i64) (r: i64) {
    let n: i64 = g_nl * g_pd
    let b: i64 = 0
    mut r = job_clear()
    mut r = mv(g_pg, g_pd, g_pd, g_layers[li].ple_gate, g_x, g_h, g_h)
    mut r = job_run()
    while b < g_bn {
        let pg: [f32] = tv(g_pg, b, g_pd, g_pd)
        mut r = v_gelu(pg, pg)
        mut r = v_mul(pg, pg, g_ple_in[b * n + li * g_pd..b * n + (li + 1) * g_pd])
        mut b = b + 1
    }
    mut r = job_clear()
    mut r = mv(g_o, g_h, g_h, g_layers[li].ple_proj, g_pg, g_pd, g_pd)
    mut r = job_run()
    mut r = add_block(g_layers[li].n_ple)
}

// The per-layer inputs of all layers for the tokens toks of the block
// (g_x holds their embeddings).
fn per_layer_inputs(toks: [i64]) (r: i64) {
    let n: i64 = g_nl * g_pd
    let b: i64 = 0
    while b < g_bn {
        let pt: [f32] = tv(g_ple_tok, b, n, n)
        mut r = embed_row(pt, g_ple_embed, g_ple_embed_ty, toks[b])
        mut r = v_scale(pt, pt, g_ple_embed_scale)
        mut b = b + 1
    }
    mut r = job_clear()
    mut r = mv(g_ple_ctx, n, n, g_ple_proj, g_x, g_h, g_h)
    mut r = job_run()
    mut b = 0
    while b < g_bn {
        let ctx: [f32] = tv(g_ple_ctx, b, n, n)
        mut r = v_scale(ctx, ctx, g_ple_proj_scale)
        let l: i64 = 0
        while l < g_nl {
            let c = ctx[l * g_pd..(l + 1) * g_pd]
            mut r = rmsnorm(c, c, g_ple_norm)
            mut l = l + 1
        }
        let pin: [f32] = tv(g_ple_in, b, n, n)
        mut r = v_add(pin, ctx, tv(g_ple_tok, b, n, n))
        mut r = v_scale(pin, pin, g_ple_in_scale)
        mut b = b + 1
    }
}
