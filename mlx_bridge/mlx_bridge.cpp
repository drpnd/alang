// MLX Bridge for alang: GPU-accelerated Gemma-4-E2B inference.
#include <mlx/mlx.h>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <unistd.h>
#include <vector>
#include <unordered_map>
#include <string>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>

namespace mx = mlx::core;

static mx::array from_bf16(void* ptr, std::vector<int> shape) {
    // Create MLX array directly from bf16 memory (no conversion to f32)
    size_t n = 1;
    for (auto d : shape) n *= d;
    mx::Shape s(shape.begin(), shape.end());
    // Use the void* constructor with a deleter that frees the buffer
    // MLX bfloat16 is 2 bytes, matching our raw data
    return mx::array(ptr, s, mx::bfloat16, [ptr](void* p) { /* don't free - caller manages */ });
}

// Alternative: load directly as bfloat16 without intermediate buffer
static mx::array load_bf16_direct(int fd, long offset, std::vector<int> shape) {
    size_t n = 1;
    for (auto d : shape) n *= d;
    size_t nbytes = n * 2;
    void* buf = malloc(nbytes);
    if (!buf) { fprintf(stderr, "malloc failed for %zu bytes\n", nbytes); exit(1); }
    lseek(fd, offset, SEEK_SET);
    size_t total = 0;
    while (total < nbytes) {
        ssize_t rn = read(fd, (char*)buf + total, nbytes - total);
        if (rn <= 0) break;
        total += rn;
    }
    mx::Shape s(shape.begin(), shape.end());
    // Use the void*, Shape, Dtype, deleter constructor
    // MLX will copy data internally
    auto arr = mx::array(buf, s, mx::bfloat16, [](void* p) { free(p); });
    arr.eval();
    return arr;
}

static void* to_bf16(mx::array arr) {
    arr = mx::astype(arr, mx::bfloat16);
    arr.eval();
    void* out = malloc(arr.nbytes());
    std::memcpy(out, arr.data<void>(), arr.nbytes());
    return out;
}

static mx::array rmsnorm_op(const mx::array& x, const mx::array& w, float eps) {
    auto ms = mx::mean(x * x, std::vector<int>{-1}, true);
    return x * mx::rsqrt(ms + eps) * w;
}

static mx::array gelu_op(const mx::array& x) {
    auto inner = 0.7978845808f * (x + 0.044715f * x * x * x);
    return 0.5f * x * (1.0f + mx::tanh(inner));
}

static mx::array t2(const mx::array& a) { return mx::transpose(a, std::vector<int>{1, 0}); }

struct Gemma4Model {
    int hidden_size = 1536, num_layers = 35, num_heads = 8, num_kv_heads = 1;
    int vocab_size = 262144, intermediate_size = 6144, ple_dim = 256, sliding_window = 512;
    float logit_softcapping = 30.0f, rms_eps = 1e-6f, num_kv_shared = 20;
    float embed_scale = 39.1918f, ple_embed_scale = 16.0f;
    float ple_input_scale = 0.7071f, ple_proj_scale = 0.0255f;

    mx::array embed_tokens = mx::array(0);
    mx::array embed_ple = mx::array(0);
    mx::array ple_proj = mx::array(0);
    mx::array ple_norm = mx::array(0);
    mx::array norm = mx::array(0);

    std::vector<mx::array> ln1, post_attn_ln, pre_ff_ln, post_ff_ln, post_ple_ln;
    std::vector<mx::array> q_proj, k_proj, v_proj, o_proj, q_norm, k_norm;
    std::vector<mx::array> gate, up, down, ple_gate, ple_proj_layer;
    std::vector<float> layer_scalar;
    std::vector<int> head_dims;
    std::vector<std::string> layer_types;
    std::vector<mx::array> kv_k, kv_v;
    struct KVPair { mx::array k = mx::array(0); mx::array v = mx::array(0); bool valid = false; };
    std::unordered_map<std::string, KVPair> shared_kv;
    int max_seq = 4096;
};

static Gemma4Model* g_model = nullptr;

static mx::array load_tensor(int fd, long offset, std::vector<int> shape) {
    return load_bf16_direct(fd, offset, shape);
}

extern "C" {

long mlx_load_model(const char* path) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;

    uint64_t header_len = 0;
    ssize_t rn = read(fd, &header_len, 8);
    if (rn != 8 || header_len > 100000000) {
        fprintf(stderr, "Error reading header length: rn=%zd, len=%llu\n", rn, header_len);
        close(fd);
        return -1;
    }
    char* hdr = (char*)malloc(header_len + 1);
    size_t total_read = 0;
    while (total_read < header_len) {
        rn = read(fd, hdr + total_read, header_len - total_read);
        if (rn <= 0) break;
        total_read += rn;
    }
    hdr[total_read] = '\0';
    long data_offset = 8 + header_len;

    auto get_off = [&](const std::string& key) -> long {
        std::string s = "\"" + key + "\":";
        char* found = strstr(hdr, s.c_str());
        if (!found) { fprintf(stderr, "  NOT FOUND: %s\n", key.c_str()); return -1; }
        char* dao = strstr(found, "data_offsets");
        if (!dao) { fprintf(stderr, "  NO data_offsets for %s\n", key.c_str()); return -1; }
        char* br = strchr(dao, '[');
        if (!br) return -1;
        long off = data_offset + atol(br + 1);

        return off;
    };

    auto* m = new Gemma4Model();
    std::string p = "model.language_model.";
    int h = m->hidden_size, nl = m->num_layers, nh = m->num_heads;
    int nkv = m->num_kv_heads, vocab = m->vocab_size, inter = m->intermediate_size, ple_d = m->ple_dim;
    for (int i = 0; i < nl; i++) {
        m->layer_types.push_back((i % 5 == 4) ? "full_attention" : "sliding_attention");
        m->head_dims.push_back((i % 5 == 4) ? 512 : 256);
    }
    m->embed_tokens = load_tensor(fd, get_off(p+"embed_tokens.weight"), {vocab, h});
    m->embed_ple = load_tensor(fd, get_off(p+"embed_tokens_per_layer.weight"), {vocab, nl*ple_d});

    m->ple_proj = load_tensor(fd, get_off(p+"per_layer_model_projection.weight"), {h, nl*ple_d});
    m->ple_norm = load_tensor(fd, get_off(p+"per_layer_projection_norm.weight"), {nl*ple_d});
    m->norm = load_tensor(fd, get_off(p+"norm.weight"), {h});

    for (int i = 0; i < nl; i++) {
        std::string lp = p + "layers." + std::to_string(i) + ".";
        int hd = m->head_dims[i];
        m->ln1.push_back(load_tensor(fd, get_off(lp+"input_layernorm.weight"), {h}));
        m->post_attn_ln.push_back(load_tensor(fd, get_off(lp+"post_attention_layernorm.weight"), {h}));
        m->pre_ff_ln.push_back(load_tensor(fd, get_off(lp+"pre_feedforward_layernorm.weight"), {h}));
        m->post_ff_ln.push_back(load_tensor(fd, get_off(lp+"post_feedforward_layernorm.weight"), {h}));
        m->post_ple_ln.push_back(load_tensor(fd, get_off(lp+"post_per_layer_input_norm.weight"), {h}));
        m->q_proj.push_back(load_tensor(fd, get_off(lp+"self_attn.q_proj.weight"), {nh*hd, h}));
        m->k_proj.push_back(load_tensor(fd, get_off(lp+"self_attn.k_proj.weight"), {nkv*hd, h}));
        m->v_proj.push_back(load_tensor(fd, get_off(lp+"self_attn.v_proj.weight"), {nkv*hd, h}));
        m->o_proj.push_back(load_tensor(fd, get_off(lp+"self_attn.o_proj.weight"), {h, nh*hd}));
        m->q_norm.push_back(load_tensor(fd, get_off(lp+"self_attn.q_norm.weight"), {hd}));
        m->k_norm.push_back(load_tensor(fd, get_off(lp+"self_attn.k_norm.weight"), {hd}));
        m->gate.push_back(load_tensor(fd, get_off(lp+"mlp.gate_proj.weight"), {inter, h}));
        m->up.push_back(load_tensor(fd, get_off(lp+"mlp.up_proj.weight"), {inter, h}));
        m->down.push_back(load_tensor(fd, get_off(lp+"mlp.down_proj.weight"), {h, inter}));
        m->ple_gate.push_back(load_tensor(fd, get_off(lp+"per_layer_input_gate.weight"), {ple_d, h}));
        m->ple_proj_layer.push_back(load_tensor(fd, get_off(lp+"per_layer_projection.weight"), {h, ple_d}));

        auto* ls_buf = (uint16_t*)malloc(2);
        lseek(fd, get_off(lp+"layer_scalar"), SEEK_SET);
        read(fd, ls_buf, 2);
        uint32_t ls_bits = ((uint32_t)ls_buf[0]) << 16;
        float ls_val; std::memcpy(&ls_val, &ls_bits, 4);
        m->layer_scalar.push_back(ls_val);
        free(ls_buf);
    }

    for (int i = 0; i < nl; i++) {
        int hd = m->head_dims[i];
        m->kv_k.push_back(mx::zeros({m->max_seq, nkv*hd}, mx::bfloat16));
        m->kv_v.push_back(mx::zeros({m->max_seq, nkv*hd}, mx::bfloat16));
    }

    free(hdr);
    close(fd);
    g_model = m;
    return (long)m;
}

static void apply_rope(mx::array& q, mx::array& k, int pos, int head_dim, float theta, float partial_rotary) {
    int rot_dim = (int)(head_dim * partial_rotary);
    if (rot_dim % 2) rot_dim--;
    int half = rot_dim / 2;
    if (!half) return;

    auto freqs = mx::power(mx::array(theta), -mx::arange(0, half, mx::float32) / mx::array((float)half));
    auto angles = mx::array({(float)pos}) * freqs;
    auto cos_v = mx::cos(angles), sin_v = mx::sin(angles);

    auto q1 = mx::slice(q, {0,0}, {q.shape()[0], half});
    auto q2 = mx::slice(q, {0,half}, {q.shape()[0], rot_dim});
    auto k1 = mx::slice(k, {0,0}, {k.shape()[0], half});
    auto k2 = mx::slice(k, {0,half}, {k.shape()[0], rot_dim});

    auto qn1 = q1*cos_v - q2*sin_v, qn2 = q1*sin_v + q2*cos_v;
    auto kn1 = k1*cos_v - k2*sin_v, kn2 = k1*sin_v + k2*cos_v;

    if (rot_dim < head_dim) {
        q = mx::concatenate({qn1, qn2, mx::slice(q, {0,rot_dim}, {q.shape()[0], head_dim})}, -1);
        k = mx::concatenate({kn1, kn2, mx::slice(k, {0,rot_dim}, {k.shape()[0], head_dim})}, -1);
    } else {
        q = mx::concatenate({qn1, qn2}, -1);
        k = mx::concatenate({kn1, kn2}, -1);
    }
}

int mlx_forward(int token_id, int pos) {
    auto* m = g_model;
    if (!m) return -1;

    int h=m->hidden_size, nl=m->num_layers, nh=m->num_heads, nkv=m->num_kv_heads;
    int vocab=m->vocab_size, ple_d=m->ple_dim;
    float eps=m->rms_eps;

    auto x = mx::reshape(mx::slice(m->embed_tokens, {token_id,0}, {token_id+1,h}), {h}) * m->embed_scale;
    auto ple_tok = mx::reshape(mx::slice(m->embed_ple, {token_id,0}, {token_id+1,nl*ple_d}), {nl,ple_d}) * m->ple_embed_scale;
    auto ple_ctx = mx::reshape(mx::matmul(mx::reshape(x, {1, h}), m->ple_proj) * m->ple_proj_scale, {nl,ple_d});
    ple_ctx = rmsnorm_op(ple_ctx, mx::reshape(m->ple_norm, {nl, ple_d}), eps);
    auto ple_input = (ple_ctx + ple_tok) * m->ple_input_scale;

    for (int i = 0; i < nl; i++) {
        int hd = m->head_dims[i];
        bool is_full = (m->layer_types[i] == "full_attention");
        float rope_theta = is_full ? 1000000.0f : 10000.0f;
        float p_rot = is_full ? 0.25f : 1.0f;
        bool is_shared = (i >= nl - (int)m->num_kv_shared);

        auto residual = x;
        auto normed = rmsnorm_op(x, m->ln1[i], eps);

        auto q = mx::reshape(mx::matmul(mx::reshape(normed, {1, -1}), t2(m->q_proj[i])), {nh, hd});
        q = rmsnorm_op(q, m->q_norm[i], eps);
        auto q_copy = q;
        apply_rope(q, q_copy, pos, hd, rope_theta, p_rot);

        mx::array k_all = mx::array(0), v_all = mx::array(0);
        if (is_shared && m->shared_kv.count(m->layer_types[i]) && m->shared_kv[m->layer_types[i]].valid) {
            auto& pr = m->shared_kv[m->layer_types[i]];
            k_all = pr.k; v_all = pr.v;
        } else {
            auto k = mx::reshape(mx::matmul(mx::reshape(normed, {1, -1}), t2(m->k_proj[i])), {nkv, hd});
            auto v = mx::reshape(mx::matmul(mx::reshape(normed, {1, -1}), t2(m->v_proj[i])), {nkv, hd});
            k = rmsnorm_op(k, m->k_norm[i], eps);
            auto k_copy = k;
            apply_rope(k, k_copy, pos, hd, rope_theta, p_rot);
            auto v_ms = mx::mean(v*v, std::vector<int>{-1}, true);
            v = v * mx::rsqrt(v_ms + eps);

            // Update KV cache: write k and v at position `pos`
            // Use concatenate + slice approach (simple but works)
            {
                auto k_flat = mx::reshape(k, {1, nkv*hd});
                auto v_flat = mx::reshape(v, {1, nkv*hd});
                // Build new cache: rows 0..pos-1 from old, pos from new, pos+1.. from old
                auto before_k = mx::slice(m->kv_k[i], {0, 0}, {pos, nkv*hd});
                auto after_k = mx::slice(m->kv_k[i], {pos+1, 0}, {m->max_seq, nkv*hd});
                m->kv_k[i] = mx::concatenate({before_k, k_flat, after_k}, 0);
                
                auto before_v = mx::slice(m->kv_v[i], {0, 0}, {pos, nkv*hd});
                auto after_v = mx::slice(m->kv_v[i], {pos+1, 0}, {m->max_seq, nkv*hd});
                m->kv_v[i] = mx::concatenate({before_v, v_flat, after_v}, 0);
            }

            int kv_len = pos + 1;
            k_all = mx::reshape(mx::slice(m->kv_k[i], {0,0}, {kv_len, nkv*hd}), {kv_len, nkv, hd});
            v_all = mx::reshape(mx::slice(m->kv_v[i], {0,0}, {kv_len, nkv*hd}), {kv_len, nkv, hd});

            if (!is_shared) {
                bool last = true;
                for (int j = i+1; j < nl-(int)m->num_kv_shared; j++)
                    if (m->layer_types[j] == m->layer_types[i]) { last = false; break; }
                if (last) { auto& kv = m->shared_kv[m->layer_types[i]]; kv.k = k_all; kv.v = v_all; kv.valid = true; }
            }
        }

        int n_rep = nh / nkv;
        k_all = mx::repeat(k_all, n_rep, 1);
        v_all = mx::repeat(v_all, n_rep, 1);
        int kv_len = k_all.shape()[0];

        auto q_f = mx::astype(mx::reshape(q, {1,nh,hd}), mx::float32);
        q_f = mx::transpose(q_f, std::vector<int>{1,0,2});
        auto k_f = mx::astype(mx::transpose(k_all, std::vector<int>{1,2,0}), mx::float32);
        auto v_f = mx::astype(mx::transpose(v_all, std::vector<int>{1,0,2}), mx::float32);

        auto scores = mx::matmul(q_f, k_f);
        auto attn_w = mx::softmax(scores, -1);
        auto attn_out = mx::matmul(attn_w, v_f);
        attn_out = mx::astype(mx::reshape(mx::transpose(attn_out, std::vector<int>{1,0,2}), {-1}), mx::bfloat16);

        auto o_out = mx::matmul(mx::reshape(attn_out, {1, -1}), t2(m->o_proj[i]));
        x = residual + rmsnorm_op(o_out, m->post_attn_ln[i], eps);

        residual = x;
        normed = rmsnorm_op(x, m->pre_ff_ln[i], eps);
        auto g_out = mx::matmul(mx::reshape(normed, {1, -1}), t2(m->gate[i]));
        auto u_out = mx::matmul(mx::reshape(normed, {1, -1}), t2(m->up[i]));
        auto mlp = mx::matmul(gelu_op(g_out) * u_out, t2(m->down[i]));
        x = residual + rmsnorm_op(mlp, m->post_ff_ln[i], eps);

        residual = x;
        auto ple_in = mx::reshape(mx::slice(ple_input, {i,0}, {i+1,ple_d}), {ple_d});
        auto gp = gelu_op(mx::matmul(mx::reshape(x, {1, -1}), t2(m->ple_gate[i])));
        auto proj = mx::matmul(mx::reshape(gp * ple_in, {1, -1}), t2(m->ple_proj_layer[i]));
        x = residual + rmsnorm_op(proj, m->post_ple_ln[i], eps);
        x = x * m->layer_scalar[i];
    }

    x = rmsnorm_op(x, m->norm, eps);
    auto lm_head = m->embed_tokens * (1.0f / m->embed_scale);
    auto logits = mx::matmul(mx::reshape(x, {1, h}), t2(lm_head));
    logits = mx::tanh(logits / m->logit_softcapping) * m->logit_softcapping;
    auto idx = mx::argmax(logits);
    idx.eval();
    return idx.item<int>();
}

// Low-level ops for alang
void* mlx_matmul(void* a, void* b, int m, int k, int n) {
    return to_bf16(mx::matmul(from_bf16(a,{m,k}), from_bf16(b,{k,n})));
}
void* mlx_rmsnorm(void* x, void* w, int n, float eps) {
    auto X=from_bf16(x,{n}), W=from_bf16(w,{n});
    return to_bf16(X * mx::rsqrt(mx::mean(X*X) + eps) * W);
}
void* mlx_gelu(void* x, int n) { return to_bf16(gelu_op(from_bf16(x,{n}))); }
void* mlx_softmax(void* x, int n) { return to_bf16(mx::softmax(from_bf16(x,{n}))); }
void* mlx_add(void* a, void* b, int n) { return to_bf16(from_bf16(a,{n})+from_bf16(b,{n})); }
void* mlx_mul(void* a, void* b, int n) { return to_bf16(from_bf16(a,{n})*from_bf16(b,{n})); }
void* mlx_scale_f(void* x, float s, int n) { return to_bf16(from_bf16(x,{n})*s); }
int mlx_argmax(void* x, int n) { auto i=mx::argmax(from_bf16(x,{n})); i.eval(); return i.item<int>(); }
void* mlx_tanh(void* x, int n) { return to_bf16(mx::tanh(from_bf16(x,{n}))); }
void* mlx_load_bf16(int fd, long offset, long n_elem) {
    void* buf=malloc(n_elem*2); lseek(fd,offset,SEEK_SET); read(fd,buf,n_elem*2); return buf;
}

// Tokenize text using Gemma tokenizer (via Python subprocess)
// Returns: malloc'd array of token IDs (i64 each), writes count to *out_n
long* mlx_tokenize(const char* text, int* out_n) {
    // Write a Python script to a temp file, then run it
    FILE* script = fopen("/tmp/_gemma_tok.py", "w");
    if (!script) { *out_n = 0; return nullptr; }
    fprintf(script, "from transformers import AutoTokenizer\n");
    fprintf(script, "import json, sys\n");
    fprintf(script, "tok = AutoTokenizer.from_pretrained('google/gemma-4-E2B')\n");
    fprintf(script, "ids = tok.encode(sys.argv[1])\n");
    fprintf(script, "print(json.dumps(ids))\n");
    fclose(script);

    // Build command: python3 /tmp/_gemma_tok.py "text"
    char cmd[8192];
    snprintf(cmd, sizeof(cmd), "python3 /tmp/_gemma_tok.py \"%s\" 2>/dev/null", text);

    FILE* fp = popen(cmd, "r");
    if (!fp) { *out_n = 0; return nullptr; }

    char buf[65536];
    if (!fgets(buf, sizeof(buf), fp)) { pclose(fp); *out_n = 0; return nullptr; }
    pclose(fp);

    // Parse JSON array: [2, 818, 5279, ...]
    int n = 0;
    long* tokens = (long*)malloc(256 * sizeof(long));
    char* p = buf;
    while (*p && *p != '[') p++;
    if (*p == '[') p++;
    while (*p && *p != ']') {
        while (*p && (*p == ' ' || *p == ',' || *p == '\n' || *p == '\t')) p++;
        if (*p == ']' || !*p) break;
        long val = strtol(p, &p, 10);
        if (n < 256) tokens[n] = val;
        n++;
    }
    *out_n = n;
    return tokens;
}

// Detokenize: decode a single token ID to text, write to stdout
int mlx_detokenize(int token_id) {
    char cmd[512];
    snprintf(cmd, sizeof(cmd),
        "python3 -c \"from transformers import AutoTokenizer; t=AutoTokenizer.from_pretrained('google/gemma-4-E2B'); import sys; sys.stdout.write(t.decode([%d]))\" 2>/dev/null",
        token_id);

    FILE* fp = popen(cmd, "r");
    if (!fp) return 0;

    char buf[4096];
    int total = 0;
    while (fgets(buf, sizeof(buf), fp)) {
        int len = strlen(buf);
        fwrite(buf, 1, len, stdout);
        fflush(stdout);
        total += len;
    }
    pclose(fp);
    return total;
}

}
