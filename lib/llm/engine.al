// The LLM library (lib/llm): the CPU engine, a backend (backend.al) for
// every family of models the library knows.
//
//   PROGRAM MODEL [--tokens N] [--prompt T,T,...] [--workers W] [--bf16]
//           [--alang-kernels] [--batch B] [--block-kib K] [--max-pos P]
//           [--cache bf16|f32] [--shared S] [--trace] ...
//
// MODEL is a model.safetensors, one part of a model in parts
// (model-00001-of-00002.safetensors), or the folder of either.  The
// config.json next to it says which family the model is of and its
// sizes; the family's file (gemma4.al, glm5.al, decoder.al) fills the
// tables of model.al from it and from the shapes of the tensors.  A
// Gemma 4 E2B or E4B file alone, without config.json, is read by its
// shapes.
//
// The program maps the files into memory.  At the start every matrix
// that multiplies a vector becomes 8-bit (q8: a scale for every block of
// 32 weights and one signed byte per weight, dfvm/ASSEMBLY.md, "8-bit
// vectors"), half the bytes of bf16 to read per token; the vector is
// made q8 too before each product.  The matrices of experts are made
// 8-bit when a token first takes them.  With --bf16 the program computes
// with the weights where they lie in the file instead (bf16 and f32;
// f16 and fp8 weights become f32 copies), never 8-bit.  The embeddings
// are read from the file either way, and the norms, a few thousand
// floats, become f32 at the start.  Each matrix times a vector is one
// task of blocks of rows; every worker takes the next block from a
// counter until none is left, so fast and slow cores share a matrix by
// how fast they are (team.al).  Everything else is one vector kernel of
// the DFVM assembler per step (dfvm/ASSEMBLY.md, "Vector kernels"); no
// loop of the engine runs over the elements of a long vector.
//
// The prompt goes through the layers in blocks of up to 32 tokens (see
// "Blocks of tokens", attn.al).  Every token gets the bits that it gets
// alone, one forward pass per token, so the tokens are the same; only
// the time to the first token is shorter.
//
// The caches of keys and values are bf16, and a layer with a window
// keeps only the window and as much again (cache.al).
//
// A layer of linear attention (Qwen 3.5, linear.al) keeps a state for
// each head instead of the keys and values of the positions.  A block
// that starts before the end of the last one goes back to the states at
// a position at or before its start that the engine kept, and runs the
// tokens from there to its start again (cpu_back; states.al says which
// positions are kept).
//
// The options of every program of the library (--tokens, --prompt,
// --batch, --max-pos, --trace, --chat, --serve, --tokenizer, --encode,
// --decode) are described in main.al and serve.al.  The engine's own:
//
//   --bf16        compute with the weights of the file as floats (no
//                 8-bit copies: slower, less memory, the numbers of the
//                 model)
//   --alang-kernels  every matrix times a vector by the kernel functions
//                 of lib/kernels.al (kmatvec_q8, kmatvec_bf16), which
//                 are written in alang, in place of the assembler's
//                 kernels: the same bits, so the same tokens
//   --workers W   use W threads (default: one per processor, less two
//                 when there are 8 or more)
//   --block-kib K a worker takes K KiB of weights at a time (default:
//                 1/8 of its share of a matrix, 128 to 1024 KiB)
//   --shared S    Gemma 4 without config.json: the last S layers take
//                 their keys and values from an earlier layer (default
//                 18 when the hidden size is 2560, E4B, and 20
//                 otherwise, E2B)
//   --cache bf16  the caches of keys and values in bf16 (the default),
//   --cache f32   or in f32: the bits of the engine before they had a
//                 type (cache.al; for the GPU's engine too)
//
// The engine's functions are cpu_start, cpu_forward, cpu_option and
// cpu_usage; cpu.al makes them the backend's (be_*), and cpu_mlx.al
// chooses between them and the engine on Apple's GPU (mlx_engine.al),
// which reads the model with model_read too.  The program defines be_name
// (its name, for the messages) and imports one of the two and a template
// (turns.al for every family).

// Row tok of the embeddings at addr (rows of x.len values of type ty)
// into x.
fn embed_row(x: [f32], addr: i64, ty: i64, tok: i64) (r: i64) {
    if tok < 0 || tok >= g_vocab {
        mut r = fail("a token is not in the vocabulary")
    }
    if ty == ST_BF16 {
        mut r = v_from_bf16(x, view([bf16], addr + tok * x.len * 2, x.len))
    } else {
        mut r = st_to_f32(x.ptr, addr + st_span(ty, tok * x.len), ty, x.len)
    }
}

// The buffers of a block; lrows: the vectors of logits a block computes
// at most.
fn alloc_buffers(lrows: i64) (r: i64) {
    let nb: i64 = g_bmax
    mut g_x = f32s(nb * g_h)
    mut g_xn = f32s(nb * g_h)
    mut g_q = f32s(nb * g_qn)
    let li: i64 = 0
    while li < g_nl {
        if g_layers[li].gated == 1 && g_qg.len == 0 {
            mut g_qg = f32s(nb * 2 * g_qn)
        }
        if g_layers[li].gated != 0 && g_gt.len == 0 {
            mut g_gt = f32s(nb * g_qn)
        }
        mut li = li + 1
    }
    mut g_k = f32s(nb * g_kvn)
    mut g_v = f32s(nb * g_kvn)
    mut g_att = f32s(nb * g_qn)
    mut g_o = f32s(nb * g_h)
    mut g_gate = f32s(nb * g_max_inter)
    mut g_up = f32s(nb * g_max_inter)
    mut g_mid = f32s(nb * g_max_inter)
    if g_pd > 0 {
        mut g_pg = f32s(nb * g_pd)
        mut g_ple_tok = f32s(nb * g_nl * g_pd)
        mut g_ple_ctx = f32s(nb * g_nl * g_pd)
        mut g_ple_in = f32s(nb * g_nl * g_pd)
    }
    if g_ne > 0 {
        mut g_h1 = f32s(nb * g_h)
        mut g_rin = f32s(g_h)
        mut g_rs = f32s(g_ne)
        mut g_x2 = f32s(g_h)
        mut g_egate = f32s(g_topk * g_moe_inter)
        mut g_eup = f32s(g_topk * g_moe_inter)
        mut g_emid = f32s(g_topk * g_moe_inter)
        mut g_eout = f32s(g_topk * g_h)
        mut g_eacc = f32s(g_h)
        mut g_sel = make([i64], g_topk)
        mut g_selw = make([f64], g_topk)
        mut g_rp = make([f64], g_ne)
        mut g_rc = make([f64], g_ne)
        mut g_gscore = make([f64], g_route_groups)
        mut g_gkeep = make([i64], g_route_groups)
    }
    // the heads of every token: all query heads, and the most key heads
    // of a layer
    let max_nkv: i64 = 0
    mut li = 0
    while li < g_nl {
        if g_layers[li].nkv > max_nkv {
            mut max_nkv = g_layers[li].nkv
        }
        mut li = li + 1
    }
    mut g_att_units = nb * g_nh
    mut g_att_sc = f32s(g_att_units * g_max_pos)
    mut g_att_tmp = f32s(g_att_units * g_max_pos)
    mut g_head_units = nb * (g_nh + max_nkv)
    mut g_head_tmp = f32s(g_head_units * ROPE_TMP * g_rope_m)
    mut g_rcos = f32s(g_nropes * nb * g_rope_m)
    mut g_rsin = f32s(g_nropes * nb * g_rope_m)
    mut g_lrows = lrows
    mut g_logits = f32s(lrows * g_vocab)
    mut g_bout = make([i64], nb)
    mut g_btop = make([i64], nb)
    mut g_one = make([i64], 1)
    mut r = 0
}

// Layer li for the tokens of the block.
fn layer(li: i64) (r: i64) {
    if g_layers[li].att == ATT_STD {
        mut r = attention(li)
    } else if g_layers[li].att == ATT_LINEAR {
        mut r = linear(li)
    } else {
        mut r = mla(li)
    }
    let f: i64 = g_layers[li].ffn
    if f == FFN_MLP {
        mut r = mlp(li)
    } else if f == FFN_GEMMA_MOE {
        mut r = ffn_gemma_moe(li)
    } else {
        mut r = ffn_ds_moe(li)
    }
    if g_layers[li].ple_gate != 0 {
        mut r = per_layer(li)
    }
    let sc: f64 = g_layers[li].scalar
    if sc != 1.0 {
        let b: i64 = 0
        while b < g_bn {
            let x: [f32] = tv(g_x, b, g_h, g_h)
            mut r = v_scale(x, x, sc)
            mut b = b + 1
        }
    }
}

let g_top: f64 = 0.0

// The tokens toks at the positions pos .. pos + toks.len - 1 through
// every layer (the caches of keys and values and the states of linear
// attention keep them), and the last norm: the hidden states of the
// block normed in g_xn.
fn cpu_layers(toks: [i64], pos: i64) (r: i64) {
    mut g_bn = toks.len
    mut g_bpos = pos
    mut g_mnt = g_bn
    let b: i64 = 0
    while b < g_bn {
        let x: [f32] = tv(g_x, b, g_h, g_h)
        mut r = embed_row(x, g_embed, g_embed_ty, toks[b])
        if g_embed_scale != 1.0 {
            mut r = v_scale(x, x, g_embed_scale)
        }
        if g_embed_norm == 1 {
            mut r = rmsnorm(x, x, 0)
        }
        mut b = b + 1
    }
    if g_pd > 0 {
        mut r = per_layer_inputs(toks)
    }
    mut r = rope_tables()
    mut r = kv_cpu_room(pos, g_bn)
    let li: i64 = 0
    while li < g_nl {
        mut r = layer(li)
        mut li = li + 1
    }
    mut r = norm_block(g_final_norm)
}

// Back to the states of linear attention and the windows of the caches
// at pos, which is before the end of the last block (states.al): from the
// latest slot at or before pos, the tokens from there to pos run again.
// Returns 1.
fn cpu_back(pos: i64) (r: i64) {
    let s: i64 = rs_from(pos)
    let from: i64 = 0
    if s >= 0 {
        mut from = g_rs_pos[s]
    }
    if g_rs_lin == 1 {
        mut r = linear_load(s)
    }
    mut r = kv_load(s, from)
    while from < pos {
        let n: i64 = pos - from
        if n > g_bmax {
            mut n = g_bmax
        }
        mut r = cpu_layers(g_rs_hist[from..from + n], from)
        mut from = from + n
    }
    mut r = 1
}

// The CPU engine's forward pass (be_forward, backend.al): the tokens
// toks at the positions pos .. pos + toks.len - 1.  g_bout[b] is the
// token after token b and g_btop[b] its logit times 10^6, for b from lf
// (the logits of the tokens before lf are not computed).  Returns the
// token after the last one.
fn cpu_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    let n: i64 = toks.len
    if n < 1 || n > g_bmax || lf < 0 || lf >= n || n - lf > g_lrows {
        mut r = fail("a block of tokens does not fit")
    }
    if pos < 0 || pos + n > g_max_pos {
        mut r = fail("the positions do not fit into --max-pos")
    }
    if g_rs_on == 1 {
        let back: i64 = 0
        if pos < g_rs_end {
            mut back = 1
            if rs_must_back(pos) == 1 {
                mut r = cpu_back(pos)
            } else {
                mut r = rs_forget(pos)
            }
        }
        let s: i64 = rs_take(n, pos, back)
        if s >= 0 {
            if g_rs_lin == 1 {
                mut r = linear_save(s)
            }
            mut r = kv_save(s, pos)
        }
    }
    mut r = cpu_layers(toks, pos)
    if g_rs_on == 1 {
        mut r = rs_ran(toks, pos)
    }
    mut g_mnt = g_bn - lf
    mut r = job_clear()
    mut r = mv(g_logits, g_vocab, g_vocab, g_head, g_xn[lf * g_h..], g_h, g_h)
    mut r = job_run()
    let b: i64 = lf
    while b < g_bn {
        let lg: [f32] = tv(g_logits, b - lf, g_vocab, g_vocab)
        if g_logit_scale != 1.0 {
            mut r = v_scale(lg, lg, g_logit_scale)
        }
        if g_softcap > 0.0 {
            mut r = v_scale(lg, lg, 1.0 / g_softcap)
            mut r = v_tanh(lg, lg)
            mut r = v_scale(lg, lg, g_softcap)
        }
        mut g_top = v_max(lg)
        mut g_btop[b] = __f2i(g_top * 1000000.0)
        mut g_bout[b] = v_argmax(lg)
        mut b = b + 1
    }
    mut r = g_bout[g_bn - 1]
}

// === Names of tensors ===

let g_pre: string = ""      // what the names of the text model start with

// Find the start of the names of the text model: the one of
// "model.language_model.", "model." and others with which
// embed_tokens.weight is there.
fn name_prefix() (r: i64) {
    mut r = 0
    let k: i64 = 0
    while k < 5 && r == 0 {
        let p: string = "model.language_model."
        if k == 1 {
            mut p = "model."
        }
        if k == 2 {
            mut p = "language_model.model."
        }
        if k == 3 {
            mut p = "language_model."
        }
        if k == 4 {
            mut p = ""
        }
        mut r = nm_start(p)
        mut r = nm_add("embed_tokens.weight")
        mut r = has_tensor()
        if r == 1 {
            mut g_pre = p
        }
        mut k = k + 1
    }
    if r == 0 {
        mut r = fail("embed_tokens.weight is not in the file (not a model the engine reads)")
    }
}

// "PREFIX NAME" in g_nm.
fn nm_model(name: string) (r: i64) {
    mut r = nm_start(g_pre)
    mut r = nm_add(name)
}

// "PREFIX layers.I.SUFFIX" in g_nm.
fn nm_layer(i: i64, suffix: string) (r: i64) {
    mut r = nm_start(g_pre)
    mut r = nm_add("layers.")
    mut r = nm_num(i)
    mut r = nm_add(".")
    mut r = nm_add(suffix)
}

// The matrix SUFFIX of layer i: d0 rows of d1.
fn layer_mat(i: i64, suffix: string, d0: i64, d1: i64) (r: i64) {
    mut r = nm_layer(i, suffix)
    mut r = mat_named(d0, d1)
}

// The vector SUFFIX of layer i as n floats.
fn layer_vec(i: i64, suffix: string, n: i64) (r: i64) {
    mut r = nm_layer(i, suffix)
    mut r = need_f32(n)
}

// The vector SUFFIX of layer i as n floats when the layer has it, else 0.
fn layer_vec_opt(i: i64, suffix: string, n: i64) (r: i64) {
    mut r = nm_layer(i, suffix)
    if has_tensor() == 1 {
        mut r = need_f32(n)
    } else {
        mut r = 0
    }
}

// 1 when layer i has the tensor SUFFIX.
fn layer_has(i: i64, suffix: string) (r: i64) {
    mut r = nm_layer(i, suffix)
    mut r = has_tensor()
}

// Dimension k of tensor SUFFIX of layer i, or 0.
fn layer_dim(i: i64, suffix: string, k: i64) (r: i64) {
    mut r = nm_layer(i, suffix)
    let t: i64 = find_tensor()
    mut r = 0
    if t >= 0 {
        mut r = st_dim(t, k)
    }
}

// The layers of the file: those with the tensor SUFFIX.
fn count_layers(suffix: string) (r: i64) {
    mut r = 0
    while layer_has(r, suffix) == 1 {
        mut r = r + 1
    }
    if r == 0 {
        mut r = fail("no layers in the file")
    }
}

// The embeddings and the output layer: g_embed, and g_head, the matrix
// lm_head.weight when the model has one of its own (tied == 0), else the
// embeddings.
fn embed_setup(tied: i64) (r: i64) {
    mut r = nm_model("embed_tokens.weight")
    let t: i64 = find_tensor()
    mut g_vocab = st_dim(t, 0)
    mut g_h = st_dim(t, 1)
    mut t = need_any(g_vocab * g_h)
    mut g_embed = st_addr(t)
    mut g_embed_ty = st_type(t)
    let own: i64 = 0
    if tied == 0 {
        mut r = nm_start("lm_head.weight")
        mut own = has_tensor()
    }
    if own == 0 {
        mut r = nm_model("embed_tokens.weight")
    }
    mut g_head = mat_named(g_vocab, g_h)
    mut r = 0
}

// The largest sizes of the layers that are ATT_STD (the others add
// theirs), and the caches of keys and values.
fn std_sizes() (r: i64) {
    let li: i64 = 0
    while li < g_nl {
        if g_layers[li].att == ATT_STD {
            let hd: i64 = g_layers[li].hd
            if hd > g_max_hd {
                mut g_max_hd = hd
            }
            if g_nh * hd > g_qn {
                mut g_qn = g_nh * hd
            }
            if g_layers[li].nkv * hd > g_kvn {
                mut g_kvn = g_layers[li].nkv * hd
            }
            if g_layers[li].nkv < 1 || g_nh % g_layers[li].nkv != 0 {
                mut r = fail("the key heads do not divide the query heads")
            }
        }
        if g_layers[li].inter > g_max_inter {
            mut g_max_inter = g_layers[li].inter
        }
        mut li = li + 1
    }
    // a layer's own caches; a layer that shares takes its source's
    mut r = kv_setup()
    mut r = kv_alloc()
}

let g_fam: string = ""      // the family of the model (model_read), for the messages

// Map MODEL, read its config and its header, and fill the tables of
// model.al by the family's file (gemma4.al, glm5.al, decoder.al): what
// every engine starts with (cpu_start, and mlxe_start in mlx_engine.al).
// Returns the path of the model's file.
fn model_read(model: i64) (file: i64) {
    mut file = st_open(model)
    let has_cfg: i64 = 0
    if g_gguf == 1 {
        mut has_cfg = cfg_load_text(g_gg_cfg)
    } else {
        mut has_cfg = cfg_load(file)
    }
    let r: i64 = name_prefix()
    let fam: string = ""
    if has_cfg == 0 {
        // a Gemma 4 E2B or E4B file alone
        mut r = gemma4_setup()
        mut fam = "Gemma 4"
    } else if cfg_family("gemma4") == 1 || cfg_family("gemma4_text") == 1 || cfg_family("gemma4_unified") == 1 || cfg_family("gemma4_unified_text") == 1 {
        mut r = gemma4_setup()
        mut fam = "Gemma 4"
    } else if cfg_family("glm_moe_dsa") == 1 || cfg_family("deepseek_v32") == 1 || cfg_family("deepseek_v3") == 1 {
        mut r = glm5_setup()
        mut fam = "GLM-5"
        if cfg_family("deepseek_v32") == 1 {
            mut fam = "DeepSeek-V3.2"
        }
        if cfg_family("deepseek_v3") == 1 {
            mut fam = "DeepSeek-V3"
        }
    } else if cfg_family("muse_glimmer") == 1 || cfg_family("muse_glimmer_text") == 1 {
        mut r = glimmer_setup()
        mut fam = "Muse Glimmer"
    } else if decoder_family() == 1 {
        mut r = decoder_setup()
        mut fam = "Llama"
        if cfg_family("mistral") == 1 {
            mut fam = "Mistral"
        }
        if cfg_family("qwen2") == 1 {
            mut fam = "Qwen 2"
        }
        if cfg_family("qwen3") == 1 {
            mut fam = "Qwen 3"
        }
        if cfg_family("qwen3_5") == 1 || cfg_family("qwen3_5_text") == 1 {
            mut fam = "Qwen 3.5"
        }
        if cfg_family("glm4_moe") == 1 {
            mut fam = "GLM-4.5"
        }
    } else {
        mut r = fail("config.json names a model_type the engine does not know (gemma4, glm_moe_dsa, deepseek_v3, deepseek_v32, glm4_moe, llama, mistral, muse_glimmer, qwen2, qwen3, qwen3_5)")
    }
    mut g_fam = fam
}

// The CPU engine's start (be_start, backend.al): read the model
// (model_read), make the buffers (lrows vectors of logits), start the
// workers and the 8-bit copies, and say so; returns the path of the
// model's file.
fn cpu_start(model: i64, lrows: i64, t0: i64) (r: i64) {
    let file: i64 = model_read(model)
    mut r = std_sizes()
    mut r = mla_sizes()
    mut r = alloc_buffers(lrows)
    mut r = mla_buffers()
    mut r = rs_setup()
    mut r = linear_sizes()
    // the longest vector a matrix multiplies
    let longest: i64 = 64
    let m: i64 = 1
    while m < g_nmats {
        if g_mats[m].cols > longest {
            mut longest = g_mats[m].cols
        }
        mut m = m + 1
    }
    mut r = team_start(longest)
    let tq: i64 = __clock_ns()
    mut m = 1
    while m < g_nmats {
        if g_mats[m].lazy == 0 {
            mut r = mat_ready(m)
        }
        mut m = m + 1
    }
    mut r = mla_ready()
    let t1: i64 = __clock_ns()

    mut r = put_str(2, be_name())
    mut r = put_str(2, ": ")
    mut r = put_str(2, g_fam)
    mut r = put_str(2, ", ")
    mut r = put_num(2, g_nl)
    mut r = put_str(2, " layers, hidden ")
    mut r = put_num(2, g_h)
    mut r = put_str(2, ", heads ")
    mut r = put_num(2, g_nh)
    mut r = put_str(2, ", vocabulary ")
    mut r = put_num(2, g_vocab)
    if g_ne > 0 {
        mut r = put_str(2, ", ")
        mut r = put_num(2, g_topk)
        mut r = put_str(2, " of ")
        mut r = put_num(2, g_ne)
        mut r = put_str(2, " experts")
    }
    if g_st_parts > 1 {
        mut r = put_str(2, ", ")
        mut r = put_num(2, g_st_parts)
        mut r = put_str(2, " files")
    }
    mut r = put_str(2, ", ")
    mut r = put_num(2, g_workers)
    mut r = put_str(2, " workers; ready in ")
    let ms: f64 = (t1 - t0) / 1000000.0
    mut r = put_fixed1(2, ms)
    mut r = put_str(2, " ms")
    if g_q8 == 1 {
        mut r = put_str(2, " (8-bit weights: ")
        mut r = put_num(2, g_q8_bytes / 1048576)
        mut r = put_str(2, " MiB in ")
        let qms: f64 = (t1 - tq) / 1000000.0
        mut r = put_fixed1(2, qms)
        mut r = put_str(2, " ms)")
    } else {
        mut r = put_str(2, " (the weights of the file)")
    }
    mut r = put_char(2, 10)
    mut r = file
}

// 1 when the model_type of the text model, or of the file, is name.
fn cfg_family(name: string) (r: i64) {
    mut r = cfg_is("model_type", name)
    if r == 0 {
        mut r = cfg_top_is("model_type", name)
    }
}

// The CPU engine's options (be_option, backend.al).
fn cpu_option(a: i64, v: i64) (r: i64) {
    mut r = 0
    if arg_is(a, "--bf16") == 1 || arg_is(a, "--float") == 1 {
        mut g_q8 = 0
        mut r = 1
    }
    if arg_is(a, "--alang-kernels") == 1 {
        mut g_alang_k = 1
        mut r = 1
    }
    if arg_is(a, "--workers") == 1 {
        mut g_workers_opt = arg_num(v)
        mut r = 2
    }
    if arg_is(a, "--block-kib") == 1 {
        mut g_block_bytes = arg_num(v) * 1024
        mut r = 2
    }
    if arg_is(a, "--shared") == 1 {
        mut g_nshared = arg_num(v)
        mut r = 2
    }
    if arg_is(a, "--cache") == 1 {
        if v != 0 && arg_is(v, "bf16") == 1 {
            mut g_kv_f32 = 0
        } else if v != 0 && arg_is(v, "f32") == 1 {
            mut g_kv_f32 = 1
        } else {
            mut r = fail("--cache takes bf16 or f32")
        }
        mut r = 2
    }
}

fn cpu_usage() (r: string) {
    mut r = " [--workers W] [--bf16] [--alang-kernels] [--block-kib K] [--shared S] [--cache bf16|f32]"
}
