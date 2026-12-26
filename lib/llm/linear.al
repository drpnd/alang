// The LLM library (lib/llm): linear attention (ATT_LINEAR) in the CPU
// engine: the Gated DeltaNet of Qwen 3.5.
//
// A layer of linear attention keeps no keys and values of positions:
// each of its value heads has a state, a matrix of dv rows of dk
// numbers, and the layer keeps the last g_ln_kern - 1 inputs of a short
// convolution over the positions.  For a token x (normed):
//
//   qkv = in_proj_qkv x; z = in_proj_z x; b = in_proj_b x; a = in_proj_a x
//   qkv = silu(each channel of qkv over the last g_ln_kern positions,
//         times the weights of the convolution)
//   q, k, v = the parts of qkv: nk heads of dk, nk heads of dk, nv of dv
//   q = q / |q| / sqrt(dk); k = k / |k|    (each head; |x| = sqrt(x.x + 1e-6))
//   beta = sigmoid(b); fade = exp(-exp(A_log) * softplus(a + dt_bias))
//   each value head h, with the key head h / (nv / nk):
//       S = fade S; then each row j of S learns its value along k:
//       S_j = S_j + beta (v_j - S_j . k) k;  o_j = S_j . q
//   o = rmsnorm(o) * w * silu(z), each head; the output out_proj o
//
// The numbers of a token before the heads (the convolution, the norms of
// q and k, beta and fade) are computed on the thread of the block, token
// by token; the heads are a task with a row for each value head, which
// takes the tokens of the block one after the other through its state
// (kdelta, kernels.al), then the norm and the gate of its outputs.  A
// token gets the bits it gets alone, whatever the block.
//
// The states of all the layers lie one after the other in g_ls (a
// layer's from its lstate): the inputs of the convolution, the input at
// position p in place p mod (g_ln_kern - 1), then the matrices of the
// value heads.  The slots of states.al are copies of all of g_ls.

let g_ls: [f32]             // the states of every layer of linear attention
let g_ls_slot: [i64]        // the copies of the slots of states.al (0: none yet)

let g_lqkv: [f32]           // the block's in_proj_qkv: g_ln_cd a token
let g_lmix: [f32]           // the same after the convolution
let g_lz: [f32]             // in_proj_z: nv * dv a token
let g_lb: [f32]             // in_proj_b: nv a token
let g_la: [f32]             // in_proj_a: nv a token
let g_lgb: [f32]            // fade and beta of every value head of every token
let g_lcore: [f32]          // the outputs of the heads: nv * dv a token
let g_ltmp: [f32]           // g_ln_cd floats of scratch
let g_lscr: [f32]           // dv floats of scratch for each value head

// The places of the states of the layers, g_ls, and the buffers.
fn linear_sizes() (r: i64) {
    mut r = 0
    if g_ln_nk == 0 {
        return
    }
    let per: i64 = (g_ln_kern - 1) * g_ln_cd + g_ln_nv * g_ln_dv * g_ln_dk
    let n: i64 = 0
    let li: i64 = 0
    while li < g_nl {
        if g_layers[li].att == ATT_LINEAR {
            mut g_layers[li].lstate = n
            mut n = n + per
        }
        mut li = li + 1
    }
    mut g_ls = f32s(n)
    mut r = v_fill(g_ls, 0.0)
    mut g_ls_slot = make([i64], RS_SLOTS)
    let nb: i64 = g_bmax
    let vd: i64 = g_ln_nv * g_ln_dv
    mut g_lqkv = f32s(nb * g_ln_cd)
    mut g_lmix = f32s(nb * g_ln_cd)
    mut g_lz = f32s(nb * vd)
    mut g_lb = f32s(nb * g_ln_nv)
    mut g_la = f32s(nb * g_ln_nv)
    mut g_lgb = f32s(nb * g_ln_nv * 2)
    mut g_lcore = f32s(nb * vd)
    mut g_ltmp = f32s(g_ln_cd)
    mut g_lscr = f32s(vd)
}

// The states into slot s.
fn linear_save(s: i64) (r: i64) {
    let n: i64 = g_ls.len
    if g_ls_slot[s] == 0 {
        mut g_ls_slot[s] = __malloc(n * 4 + 64)
        if g_ls_slot[s] <= 0 {
            mut r = fail("no memory for a copy of the states of linear attention")
        }
    }
    mut r = v_scale(view([f32], g_ls_slot[s], n), g_ls, 1.0)
}

// The states of slot s, or those at position 0 (all zero) for s < 0.
fn linear_load(s: i64) (r: i64) {
    if s < 0 {
        mut r = v_fill(g_ls, 0.0)
    } else {
        mut r = v_scale(g_ls, view([f32], g_ls_slot[s], g_ls.len), 1.0)
    }
}

// softplus(x) = ln(1 + e^x), as torch has it (x itself above 20).
fn softplus(x: f64) (r: f64) {
    if x > 20.0 {
        mut r = x
    } else if x < -30.0 {
        mut r = exp64(clamp_exp(x))
    } else {
        mut r = ln64(1.0 + exp64(x))
    }
}

// Token b of the block through the convolution of layer li; the norms
// of its query and key heads; the fade and beta of its value heads.
fn linear_token(li: i64, b: i64) (r: i64) {
    let cd: i64 = g_ln_cd
    let kn: i64 = g_ln_kern
    let m: i64 = kn - 1
    let dk: i64 = g_ln_dk
    let kd: i64 = g_ln_nk * dk
    let nv: i64 = g_ln_nv
    let pos: i64 = g_bpos + b
    let ring: [f32] = g_ls[g_layers[li].lstate..g_layers[li].lstate + m * cd]
    let w: [f32] = view([f32], g_layers[li].lconv, kn * cd)
    let x: [f32] = tv(g_lqkv, b, cd, cd)
    let y: [f32] = tv(g_lmix, b, cd, cd)
    // y = w_0 in(pos - m) + ... + w_m in(pos), the oldest first
    let j: i64 = 0
    while j < kn {
        let src: [f32] = x
        if j < m {
            let p: i64 = (pos - m + j) % m
            if p < 0 {
                mut p = p + m
            }
            mut src = ring[p * cd..(p + 1) * cd]
        }
        if j == 0 {
            mut r = v_mul(y, w[..cd], src)
        } else {
            mut r = v_mul(g_ltmp, w[j * cd..(j + 1) * cd], src)
            mut r = v_add(y, y, g_ltmp)
        }
        mut j = j + 1
    }
    // the input of pos in place of the one of pos - m, which no later
    // token needs
    let p0: i64 = pos % m
    mut r = v_scale(ring[p0 * cd..(p0 + 1) * cd], x, 1.0)
    // silu
    mut r = v_scale(g_ltmp, y, -1.0)
    mut r = v_exp(g_ltmp, g_ltmp)
    mut r = ksilu(y, g_ltmp)
    // the queries and keys to length 1, the queries then over sqrt(dk)
    let dkf: f64 = dk
    let qs: f64 = 1.0 / __fsqrt(dkf)
    let h: i64 = 0
    while h < g_ln_nk {
        let q: [f32] = y[h * dk..(h + 1) * dk]
        mut r = v_scale(q, q, qs / __fsqrt(v_sumsq(q) + 0.000001))
        let k: [f32] = y[kd + h * dk..kd + (h + 1) * dk]
        mut r = v_scale(k, k, 1.0 / __fsqrt(v_sumsq(k) + 0.000001))
        mut h = h + 1
    }
    let neg_a: [f32] = view([f32], g_layers[li].lneg_a, nv)
    let dt: [f32] = view([f32], g_layers[li].ldt, nv)
    mut h = 0
    while h < nv {
        let av: f64 = g_la[b * nv + h]
        let bv: f64 = g_lb[b * nv + h]
        let na: f64 = neg_a[h]
        let dtv: f64 = dt[h]
        let g: f64 = na * softplus(av + dtv)
        mut g_lgb[(b * nv + h) * 2] = exp64(clamp_exp(g))
        mut g_lgb[(b * nv + h) * 2 + 1] = 1.0 / (1.0 + exp64(clamp_exp(0.0 - bv)))
        mut h = h + 1
    }
    mut r = 0
}

// The heads of layer li for the tokens of the block as a task: row h is
// value head h.  T_A is the layer, T_B the tokens of the block; a row
// counts its state read and written for every token as its bytes.
fn job_add_linear(li: i64) (r: i64) {
    let rows: i64 = g_ln_nv
    let rb: i64 = g_bn * g_ln_dv * g_ln_dk * 8
    let t: i64 = job_task_new(JOB_LINEAR, rows, rb)
    __mem_store(t + T_A, li)
    __mem_store(t + T_B, g_bn)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + rows * rb)
    mut r = 0
}

// Row h of the linear attention task t: value head h takes the tokens of
// the block one after the other through its state; then the norm of
// each output and its gate.
fn linear_head(t: i64, h: i64) (r: i64) {
    let li: i64 = __mem_load(t + T_A)
    let bn: i64 = __mem_load(t + T_B)
    let dk: i64 = g_ln_dk
    let dv: i64 = g_ln_dv
    let nv: i64 = g_ln_nv
    let cd: i64 = g_ln_cd
    let kd: i64 = g_ln_nk * dk
    let vd: i64 = nv * dv
    let kh: i64 = h / (nv / g_ln_nk)
    let s0: i64 = g_layers[li].lstate + (g_ln_kern - 1) * cd + h * dv * dk
    let s: [f32] = g_ls[s0..s0 + dv * dk]
    let e: [f32] = g_lscr[h * dv..(h + 1) * dv]
    let b: i64 = 0
    while b < bn {
        let y: [f32] = tv(g_lmix, b, cd, cd)
        let o: [f32] = g_lcore[b * vd + h * dv..b * vd + (h + 1) * dv]
        let gb: i64 = (b * nv + h) * 2
        mut r = kdelta(s, y[kh * dk..(kh + 1) * dk], y[kd + kh * dk..kd + (kh + 1) * dk], y[2 * kd + h * dv..2 * kd + (h + 1) * dv], o, g_lgb[gb..gb + 2])
        mut r = rmsnorm(o, o, g_layers[li].lnorm)
        let z: [f32] = g_lz[b * vd + h * dv..b * vd + (h + 1) * dv]
        mut r = v_scale(e, z, -1.0)
        mut r = v_exp(e, e)
        mut r = ksilu(z, e)
        mut r = v_mul(o, o, z)
        mut b = b + 1
    }
    mut r = 0
}

// The linear attention of layer li for the tokens of the block.
fn linear(li: i64) (r: i64) {
    let cd: i64 = g_ln_cd
    let nv: i64 = g_ln_nv
    let vd: i64 = nv * g_ln_dv
    mut r = norm_block(g_layers[li].n_att_in)
    mut r = job_clear()
    mut r = mv(g_lqkv, cd, cd, g_layers[li].lqkv, g_xn, g_h, g_h)
    mut r = mv(g_lz, vd, vd, g_layers[li].lz, g_xn, g_h, g_h)
    mut r = mv(g_lb, nv, nv, g_layers[li].lb, g_xn, g_h, g_h)
    mut r = mv(g_la, nv, nv, g_layers[li].la, g_xn, g_h, g_h)
    mut r = job_run()
    let b: i64 = 0
    while b < g_bn {
        mut r = linear_token(li, b)
        mut b = b + 1
    }
    mut r = job_clear()
    mut r = job_add_linear(li)
    mut r = job_run()
    mut r = job_clear()
    mut r = mv(g_o, g_h, g_h, g_layers[li].o, g_lcore, vd, vd)
    mut r = job_run()
    mut r = add_block(g_layers[li].n_att_out)
}
