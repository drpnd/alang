// Gemma-4 CPU-only inference engine — no Metal, no MLX, no external deps.
// Pure C++ with standard library only.
//
// Build: clang++ -O2 -std=c++20 -shared -fPIC -o /tmp/gemma_cpu.so gemma_cpu.cpp
//   or:  clang++ -O2 -std=c++20 -o /tmp/gemma_cpu gemma_cpu.cpp -e main
//
// Usage: /tmp/gemma_cpu google/gemma-4-E2B "The capital of France is"
//        /tmp/gemma_cpu google/gemma-4-E2B --chat

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <vector>
#include <string>
#include <unordered_map>
#include <fcntl.h>
#include <unistd.h>
#include <dirent.h>
#include <termios.h>
#include <signal.h>
#include <chrono>
#include <algorithm>

// ============================================================
// Simple tensor: just a float array with shape info
// ============================================================
struct Tensor {
    std::vector<int> shape;
    std::vector<float> data;  // always float32

    Tensor() {}
    Tensor(std::vector<int> s) : shape(s) {
        size_t n = 1;
        for (int d : s) { if (d > 0) n *= (size_t)d; }
        data.resize(n, 0.0f);
    }

    size_t numel() const {
        size_t n = 1;
        for (int d : shape) { if (d > 0) n *= (size_t)d; }
        return n;
    }

    int rows() const { return shape.size() >= 2 ? shape[0] : 1; }
    int cols() const { return shape.size() >= 2 ? shape[1] : shape[0]; }
};

// Truncate float32 to bfloat16 precision (matches MLX behavior)
float to_bf16(float f) {
    uint32_t bits;
    memcpy(&bits, &f, 4);
    bits = bits & 0xFFFF0000;
    memcpy(&f, &bits, 4);
    return f;
}

// ============================================================
// CPU matrix operations
// ============================================================

// C[m,n] = A[m,k] @ B[k,n]  (A is row-major, B is row-major)
void matmul(const float* A, const float* B, float* C, int m, int k, int n) {
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < n; j++) {
            float sum = 0.0f;
            for (int l = 0; l < k; l++) {
                sum += A[i * k + l] * B[l * n + j];
            }
            C[i * n + j] = sum;
        }
    }
}

// C[m,n] = A[m,k] @ B^T[n,k]  (B is row-major, transposed)
__attribute__((noinline)) void matmul_transpose_b(const float* A, const float* B, float* C, int m, int k, int n) {
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < n; j++) {
            float sum = 0.0f;
            for (int l = 0; l < k; l++) {
                sum += A[i * k + l] * B[j * k + l];
            }
            C[i * n + j] = sum;
        }
    }
}

// Transpose: B[n,m] = A[m,n]
void transpose(const float* A, float* B, int m, int n) {
    for (int i = 0; i < m; i++)
        for (int j = 0; j < n; j++)
            B[j * m + i] = A[i * n + j];
}

// RMSNorm: y = x * rsqrt(mean(x^2) + eps) * weight
void rmsnorm(const float* x, const float* w, float* out, int n, float eps) {
    float ms = 0.0f;
    for (int i = 0; i < n; i++) ms += x[i] * x[i];
    ms /= n;
    float scale = 1.0f / sqrtf(ms + eps);
    for (int i = 0; i < n; i++)
        out[i] = x[i] * scale * w[i];
}

// GELU (tanh approximation)
void gelu(const float* x, float* out, int n) {
    for (int i = 0; i < n; i++) {
        float v = x[i];
        float inner = 0.7978845808f * (v + 0.044715f * v * v * v);
        out[i] = 0.5f * v * (1.0f + tanhf(inner));
    }
}

// Softmax along last dim
void softmax(float* x, int n) {
    float maxval = x[0];
    for (int i = 1; i < n; i++) if (x[i] > maxval) maxval = x[i];
    float sum = 0.0f;
    for (int i = 0; i < n; i++) {
        x[i] = expf(x[i] - maxval);
        sum += x[i];
    }
    for (int i = 0; i < n; i++) x[i] /= sum;
}

// Argmax
int argmax(const float* x, int n) {
    int best = 0;
    for (int i = 1; i < n; i++) if (x[i] > x[best]) best = i;
    return best;
}

// bf16 to float32
float bf16_to_f32(uint16_t b) {
    uint32_t bits = ((uint32_t)b) << 16;
    float f;
    memcpy(&f, &bits, 4);
    return f;
}

// ============================================================
// RoPE (split-half, standard)
// ============================================================
void apply_rope(float* q, int nh, int hd, int pos, float theta, float partial_rotary) {
    int rot_dim = (int)(hd * partial_rotary);
    if (rot_dim % 2) rot_dim--;
    int half = rot_dim / 2;
    if (!half) return;

    // Compute frequencies: inv_freq = theta^(-arange(0,half)/half)
    std::vector<float> freqs(half);
    for (int i = 0; i < half; i++)
        freqs[i] = 1.0f / powf(theta, (float)(i) / (float)half);

    // angles = pos * freqs
    std::vector<float> angles(half);
    for (int i = 0; i < half; i++)
        angles[i] = (float)pos * freqs[i];

    // Apply to each head
    for (int h = 0; h < nh; h++) {
        float* qh = q + h * hd;  // head h
        // Split-half: q1 = qh[0:half], q2 = qh[half:rot_dim]
        for (int i = 0; i < half; i++) {
            float q1 = qh[i];
            float q2 = qh[half + i];
            float c = cosf(angles[i]);
            float s = sinf(angles[i]);
            qh[i] = q1 * c - q2 * s;
            qh[half + i] = q1 * s + q2 * c;
        }
    }
}

// ============================================================
// Model structure
// ============================================================
struct LayerWeights {
    Tensor input_ln, post_attn_ln, pre_ff_ln, post_ff_ln, post_ple_ln;
    Tensor q_proj, k_proj, v_proj, o_proj, q_norm, k_norm;
    Tensor gate, up, down;
    Tensor ple_gate, ple_proj_layer;
    float layer_scalar;
    int head_dim;
    std::string layer_type;
    bool is_kv_shared;
    bool store_full_kv;
};

struct Model {
    int hidden_size, num_layers, num_heads, num_kv_heads;
    int vocab_size, intermediate_size, ple_dim, sliding_window;
    float logit_softcapping, rms_eps;
    int num_kv_shared, layers_per_cycle;
    float embed_scale, ple_embed_scale, ple_input_scale, ple_proj_scale;

    Tensor embed_tokens, ple_proj, ple_norm, norm;
    int embed_ple_fd; long embed_ple_offset; int embed_ple_row_size;
    Tensor lm_head;  // pre-computed

    std::vector<LayerWeights> layers;
    std::vector<std::vector<float>> kv_k, kv_v;  // KV cache: [layer][max_seq * nkv * hd]
    std::unordered_map<std::string, std::pair<std::vector<float>, std::vector<float>>> shared_kv;
    std::vector<std::pair<int,int>> shared_kv_shapes;  // (nkv*hd, kv_len) per layer type
    int max_seq = 2048;
};

static Model* g_model = nullptr;
static char g_model_id[256] = "google/gemma-4-E2B";

// ============================================================
// Safetensors loading
// ============================================================
struct SafetensorsFile {
    int fd;
    char* header;
    long header_len;
    long data_offset;
};

bool st_open(SafetensorsFile& st, const char* path) {
    st.fd = open(path, O_RDONLY);
    if (st.fd < 0) return false;

    uint64_t hlen;
    if (read(st.fd, &hlen, 8) != 8 || hlen > 100000000) { close(st.fd); return false; }
    st.header = (char*)malloc(hlen + 1);
    long total = 0;
    while (total < (long)hlen) {
        ssize_t n = read(st.fd, st.header + total, hlen - total);
        if (n <= 0) break;
        total += n;
    }
    st.header[total] = 0;
    st.header_len = hlen;
    st.data_offset = 8 + hlen;
    return true;
}

long st_get_offset(SafetensorsFile& st, const std::string& key) {
    std::string s = "\"" + key + "\":";
    char* found = strstr(st.header, s.c_str());
    if (!found) return -1;
    char* dao = strstr(found, "data_offsets");
    if (!dao) return -1;
    char* br = strchr(dao, '[');
    if (!br) return -1;
    return st.data_offset + atol(br + 1);
}

std::vector<int> st_get_shape(SafetensorsFile& st, const std::string& key) {
    std::string s = "\"" + key + "\":";
    char* found = strstr(st.header, s.c_str());
    if (!found) return {};
    char* sp = strstr(found, "shape");
    if (!sp || sp - found > 500) return {};
    char* br = strchr(sp, '[');
    if (!br) return {};
    std::vector<int> result;
    char* p = br + 1;
    while (*p && *p != ']') {
        while (*p && (*p == ' ' || *p == ',')) p++;
        if (*p == ']') break;
        result.push_back(atoi(p));
        while (*p && *p != ',' && *p != ']') p++;
    }
    return result;
}

// Load a bf16 tensor from safetensors
Tensor load_tensor(SafetensorsFile& st, const std::string& key, std::vector<int> expected_shape) {
    auto shape = st_get_shape(st, key);
    if (!shape.empty()) expected_shape = shape;
    if (shape.empty() && expected_shape.empty()) {
        fprintf(stderr, "Cannot find shape for %s\n", key.c_str());
        return Tensor();
    }

    long offset = st_get_offset(st, key);
    if (offset < 0) {
        fprintf(stderr, "Cannot find offset for %s\n", key.c_str());
        return Tensor();
    }

    Tensor t(expected_shape);
    size_t n = t.numel();


    // Read bf16 data and convert to float32
    std::vector<uint16_t> buf(n);
    lseek(st.fd, offset, SEEK_SET);
    size_t total = 0;
    size_t target = n * 2;
    while (total < target) {
        ssize_t r = read(st.fd, (char*)buf.data() + total, target - total);
        if (r <= 0) break;
        total += r;
    }
    for (size_t i = 0; i < n; i++) {
        t.data[i] = bf16_to_f32(buf[i]);
    }
    return t;
}

// Load a scalar (layer_scalar)
float load_scalar(SafetensorsFile& st, const std::string& key) {
    long offset = st_get_offset(st, key);
    if (offset < 0) return 1.0f;
    uint16_t buf;
    lseek(st.fd, offset, SEEK_SET);
    read(st.fd, &buf, 2);
    return bf16_to_f32(buf);
}


// Load a single row from a tensor (avoids loading entire huge tensors)
std::vector<float> load_tensor_row(SafetensorsFile& st, const std::string& key, int row_idx, int row_size) {
    long offset = st_get_offset(st, key);
    if (offset < 0) {
        fprintf(stderr, "Cannot find offset for %s\n", key.c_str());
        return std::vector<float>(row_size, 0.0f);
    }
    // Seek to the row: offset + row_idx * row_size * 2 (bf16 = 2 bytes each)
    long row_offset = offset + (long)row_idx * row_size * 2;
    std::vector<uint16_t> buf(row_size);
    lseek(st.fd, row_offset, SEEK_SET);
    size_t total = 0;
    size_t target = row_size * 2;
    while (total < target) {
        ssize_t r = read(st.fd, (char*)buf.data() + total, target - total);
        if (r <= 0) break;
        total += r;
    }
    std::vector<float> result(row_size);
    for (int i = 0; i < row_size; i++) {
        result[i] = bf16_to_f32(buf[i]);
    }
    return result;
}

// ============================================================
// Config parsing
// ============================================================
void parse_config(Model* m, const char* resolved_path) {
    // Try to find config.json
    std::string dir_path(resolved_path);
    size_t slash = dir_path.find_last_of('/');
    std::string dir = (slash != std::string::npos) ? dir_path.substr(0, slash) : ".";
    std::string config_path = dir + "/config.json";

    if (access(config_path.c_str(), R_OK) != 0) {
        // Try downloading
        std::string model_id = resolved_path;
        size_t mp = dir_path.find("models--");
        if (mp != std::string::npos) {
            std::string rest = dir_path.substr(mp + 8);
            std::string mid;
            for (size_t i = 0; i < rest.size(); i++) {
                if (rest[i] == '-' && i+1 < rest.size() && rest[i+1] == '-') {
                    mid += '/'; i++;
                } else if (rest[i] == '/') break;
                else mid += rest[i];
            }
            if (!mid.empty()) strncpy(g_model_id, mid.c_str(), 255);
        }
        char cmd[1024];
        snprintf(cmd, sizeof(cmd),
            "python3 -c \"from huggingface_hub import hf_hub_download; print(hf_hub_download('%s', 'config.json'))\" 2>/dev/null",
            g_model_id);
        FILE* fp = popen(cmd, "r");
        if (fp) {
            char resolved[1024];
            if (fgets(resolved, sizeof(resolved), fp)) {
                int len = strlen(resolved);
                while (len > 0 && (resolved[len-1] == '\n' || resolved[len-1] == '\r'))
                    resolved[--len] = 0;
                config_path = resolved;
            }
            pclose(fp);
        }
    }

    FILE* cf = fopen(config_path.c_str(), "r");
    if (!cf) {
        fprintf(stderr, "Warning: config.json not found, using defaults\n");
        m->embed_scale = sqrtf((float)m->hidden_size);
        m->ple_proj_scale = powf((float)m->hidden_size, -0.5f);
        return;
    }

    fseek(cf, 0, SEEK_END);
    long csz = ftell(cf);
    fseek(cf, 0, SEEK_SET);
    char* cbuf = (char*)malloc(csz + 1);
    fread(cbuf, 1, csz, cf);
    cbuf[csz] = 0;
    fclose(cf);

    auto extract_str = [&](const char* key) -> char* {
        std::string s = "\"" + std::string(key) + "\":";
        return strstr(cbuf, s.c_str());
    };

    char* tc = strstr(cbuf, "\"text_config\"");
    if (tc) {
        long tc_len = std::min((long)3000, csz - (tc - cbuf));
        char* tc_end = tc + tc_len;
        auto find_val = [&](const char* key) -> long {
            std::string s = "\"" + std::string(key) + "\":";
            char* f = strstr(tc, s.c_str());
            if (f && f < tc_end) return atol(f + s.size());
            return -1;
        };
        auto find_float = [&](const char* key) -> float {
            std::string s = "\"" + std::string(key) + "\":";
            char* f = strstr(tc, s.c_str());
            if (f && f < tc_end) return strtof(f + s.size(), nullptr);
            return -1.0f;
        };

        long v;
        if ((v = find_val("hidden_size")) > 0) m->hidden_size = v;
        if ((v = find_val("num_hidden_layers")) > 0) m->num_layers = v;
        if ((v = find_val("num_attention_heads")) > 0) m->num_heads = v;
        if ((v = find_val("num_key_value_heads")) > 0) m->num_kv_heads = v;
        if ((v = find_val("intermediate_size")) > 0) m->intermediate_size = v;
        if ((v = find_val("hidden_size_per_layer_input")) > 0) m->ple_dim = v;
        if ((v = find_val("sliding_window")) > 0) m->sliding_window = v;
        if ((v = find_val("num_kv_shared_layers")) > 0) m->num_kv_shared = v;
        if ((v = find_val("vocab_size")) > 0) m->vocab_size = v;
        float f;
        if ((f = find_float("final_logit_softcapping")) > 0) m->logit_softcapping = f;
        if ((f = find_float("rms_norm_eps")) > 0) m->rms_eps = f;

        // Detect layer pattern
        char* lt = strstr(tc, "\"layer_types\"");
        if (lt && lt < tc_end) {
            int full_count = 0, total = 0;
            char* p2 = lt;
            while (*p2 && *p2 != ']' && p2 < tc_end) {
                if (strncmp(p2, "full_attention", 14) == 0) { full_count++; total++; p2 += 14; }
                else if (strncmp(p2, "sliding_attention", 17) == 0) { total++; p2 += 17; }
                else p2++;
            }
            if (full_count > 0 && total > 0) m->layers_per_cycle = total / full_count;
        }
    }

    m->embed_scale = sqrtf((float)m->hidden_size);
    m->ple_embed_scale = sqrtf((float)m->ple_dim);
    m->ple_proj_scale = powf((float)m->hidden_size, -0.5f);
    m->ple_input_scale = powf(2.0f, -0.5f);


    free(cbuf);
}

// ============================================================
// Model loading
// ============================================================
extern "C" {

long mlx_load_model(const char* path) {
    // Resolve model path (same logic as mlx_bridge)
    char resolved_path[1536];
    strncpy(resolved_path, path, sizeof(resolved_path) - 1);
    resolved_path[sizeof(resolved_path)-1] = 0;

    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        const char* home = getenv("HOME");
        if (home) {
            char model_dir[512];
            int mi = 0;
            for (int i = 0; path[i] && mi < 500; i++) {
                if (path[i] == '/') { model_dir[mi++] = '-'; model_dir[mi++] = '-'; }
                else model_dir[mi++] = path[i];
            }
            model_dir[mi] = 0;

            char glob_path[1024];
            snprintf(glob_path, sizeof(glob_path), "%s/.cache/huggingface/hub/models--%s/snapshots", home, model_dir);
            DIR* dir = opendir(glob_path);
            if (dir) {
                struct dirent* entry;
                while ((entry = readdir(dir)) != nullptr) {
                    if (entry->d_name[0] == '.') continue;
                    snprintf(resolved_path, sizeof(resolved_path), "%s/%s/model.safetensors", glob_path, entry->d_name);
                    fd = open(resolved_path, O_RDONLY);
                    if (fd >= 0) {
                        fprintf(stderr, "Found model at: %s\n", resolved_path);
                        // Detect model ID
                        std::string dp(resolved_path);
                        size_t mp = dp.find("models--");
                        if (mp != std::string::npos) {
                            std::string rest = dp.substr(mp + 8);
                            std::string mid;
                            for (size_t i = 0; i < rest.size(); i++) {
                                if (rest[i] == '-' && i+1 < rest.size() && rest[i+1] == '-') { mid += '/'; i++; }
                                else if (rest[i] == '/') break;
                                else mid += rest[i];
                            }
                            if (!mid.empty()) strncpy(g_model_id, mid.c_str(), 255);
                        }
                        break;
                    }
                }
                closedir(dir);
            }
        }
        if (fd < 0) {
            fprintf(stderr, "Trying HuggingFace download for '%s'...\n", path);
            char cmd[1024];
            snprintf(cmd, sizeof(cmd),
                "python3 -c \"from huggingface_hub import hf_hub_download; print(hf_hub_download('%s', 'model.safetensors'))\" 2>/dev/null", path);
            FILE* fp = popen(cmd, "r");
            if (fp) {
                if (fgets(resolved_path, sizeof(resolved_path), fp)) {
                    int len = strlen(resolved_path);
                    while (len > 0 && (resolved_path[len-1] == '\n' || resolved_path[len-1] == '\r'))
                        resolved_path[--len] = 0;
                    fd = open(resolved_path, O_RDONLY);
                    if (fd >= 0) fprintf(stderr, "Found model at: %s\n", resolved_path);
                }
                pclose(fp);
            }
        }
        if (fd < 0) { fprintf(stderr, "Error: Cannot find model.\n"); return -1; }
    }
    close(fd);

    auto* m = new Model();
    m->hidden_size = 1536; m->num_layers = 35; m->num_heads = 8; m->num_kv_heads = 1;
    m->vocab_size = 262144; m->intermediate_size = 6144; m->ple_dim = 256; m->sliding_window = 512;
    m->logit_softcapping = 30.0f; m->rms_eps = 1e-6f; m->num_kv_shared = 20; m->layers_per_cycle = 5;

    parse_config(m, resolved_path);

    int h = m->hidden_size, nl = m->num_layers, nh = m->num_heads;
    int nkv = m->num_kv_heads, ple_d = m->ple_dim;

    SafetensorsFile st;
    if (!st_open(st, resolved_path)) { fprintf(stderr, "Failed to open safetensors\n"); return -1; }

    std::string p = "model.language_model.";

    // Set up layer types and head dims
    for (int i = 0; i < nl; i++) {
        LayerWeights lw;
        bool is_full = (i % m->layers_per_cycle == m->layers_per_cycle - 1);
        lw.layer_type = is_full ? "full_attention" : "sliding_attention";
        lw.head_dim = is_full ? 512 : 256;
        int first_kv_shared = nl - m->num_kv_shared;
        lw.is_kv_shared = (i >= first_kv_shared && first_kv_shared > 0);
        // Check if this is the last non-shared layer of its type
        lw.store_full_kv = !lw.is_kv_shared;
        if (lw.store_full_kv) {
            for (int j = i+1; j < first_kv_shared; j++) {
                // Need to check layer_types which we set up below...
            }
        }
        m->layers.push_back(lw);
    }
    // Fix store_full_kv: last non-shared layer of each type stores KV
    for (int i = 0; i < nl - m->num_kv_shared; i++) {
        m->layers[i].store_full_kv = false;
        bool is_last = true;
        for (int j = i+1; j < nl - m->num_kv_shared; j++) {
            if (m->layers[j].layer_type == m->layers[i].layer_type) { is_last = false; break; }
        }
        if (is_last) m->layers[i].store_full_kv = true;
    }

    // Load embeddings
    m->embed_tokens = load_tensor(st, p+"embed_tokens.weight", {m->vocab_size, h});
    // Scale embeddings and truncate to bf16 (matches MLX)
    for (auto& v : m->embed_tokens.data) v = to_bf16(v * m->embed_scale);

    // embed_ple is too large to load entirely (4.7GB). Load rows on demand.
    // Store the safetensors file descriptor and offset for lazy loading.
    m->embed_ple_fd = st.fd;  // Keep fd open
    m->embed_ple_offset = st_get_offset(st, p+"embed_tokens_per_layer.weight");
    m->embed_ple_row_size = nl * ple_d;
    // Dup the fd so closing st doesn't close it
    m->embed_ple_fd = dup(st.fd);
    // Set FD_CLOEXEC so child processes don't inherit this fd
    fcntl(m->embed_ple_fd, F_SETFD, FD_CLOEXEC);

    m->ple_proj = load_tensor(st, p+"per_layer_model_projection.weight", {nl*ple_d, h});
    m->ple_norm = load_tensor(st, p+"per_layer_projection_norm.weight", {ple_d});
    m->norm = load_tensor(st, p+"norm.weight", {h});

    // Pre-compute lm_head (tied embeddings / embed_scale, truncated to bf16)
    m->lm_head.shape = {m->vocab_size, h};
    m->lm_head.data.resize(m->vocab_size * h);
    for (int i = 0; i < m->vocab_size * h; i++)
        m->lm_head.data[i] = to_bf16(m->embed_tokens.data[i] / m->embed_scale);

    // Load per-layer weights
    for (int i = 0; i < nl; i++) {
        std::string lp = p + "layers." + std::to_string(i) + ".";
        auto& lw = m->layers[i];
        int hd = lw.head_dim;
        int inter = m->intermediate_size;

        lw.input_ln = load_tensor(st, lp+"input_layernorm.weight", {h});
        lw.post_attn_ln = load_tensor(st, lp+"post_attention_layernorm.weight", {h});
        lw.pre_ff_ln = load_tensor(st, lp+"pre_feedforward_layernorm.weight", {h});
        lw.post_ff_ln = load_tensor(st, lp+"post_feedforward_layernorm.weight", {h});
        lw.post_ple_ln = load_tensor(st, lp+"post_per_layer_input_norm.weight", {h});

        // Use actual shapes from safetensors
        auto q_shape = st_get_shape(st, lp+"self_attn.q_proj.weight");
        auto k_shape = st_get_shape(st, lp+"self_attn.k_proj.weight");
        auto v_shape = st_get_shape(st, lp+"self_attn.v_proj.weight");
        auto o_shape = st_get_shape(st, lp+"self_attn.o_proj.weight");
        auto gate_shape = st_get_shape(st, lp+"mlp.gate_proj.weight");
        auto down_shape = st_get_shape(st, lp+"mlp.down_proj.weight");

        lw.q_proj = load_tensor(st, lp+"self_attn.q_proj.weight", q_shape.empty() ? std::vector<int>{nh*hd, h} : q_shape);
        if (!lw.is_kv_shared) {
            lw.k_proj = load_tensor(st, lp+"self_attn.k_proj.weight", k_shape.empty() ? std::vector<int>{nkv*hd, h} : k_shape);
            lw.v_proj = load_tensor(st, lp+"self_attn.v_proj.weight", v_shape.empty() ? std::vector<int>{nkv*hd, h} : v_shape);
            lw.k_norm = load_tensor(st, lp+"self_attn.k_norm.weight", {hd});
        }
        lw.o_proj = load_tensor(st, lp+"self_attn.o_proj.weight", o_shape.empty() ? std::vector<int>{h, nh*hd} : o_shape);
        lw.q_norm = load_tensor(st, lp+"self_attn.q_norm.weight", {hd});

        lw.gate = load_tensor(st, lp+"mlp.gate_proj.weight", gate_shape.empty() ? std::vector<int>{inter, h} : gate_shape);
        lw.up = load_tensor(st, lp+"mlp.up_proj.weight", gate_shape.empty() ? std::vector<int>{inter, h} : gate_shape);
        lw.down = load_tensor(st, lp+"mlp.down_proj.weight", down_shape.empty() ? std::vector<int>{h, inter} : down_shape);

        lw.ple_gate = load_tensor(st, lp+"per_layer_input_gate.weight", {ple_d, h});
        lw.ple_proj_layer = load_tensor(st, lp+"per_layer_projection.weight", {h, ple_d});

        lw.layer_scalar = load_scalar(st, lp+"layer_scalar");
    }

    // Initialize KV cache
    for (int i = 0; i < nl; i++) {
        int hd = m->layers[i].head_dim;
        m->kv_k.push_back(std::vector<float>(m->max_seq * nkv * hd, 0.0f));
        m->kv_v.push_back(std::vector<float>(m->max_seq * nkv * hd, 0.0f));
    }

    free(st.header);
    close(st.fd);

    g_model = m;
    fprintf(stderr, "Model loaded (CPU engine). Vocab=%d, hidden=%d, layers=%d\n", m->vocab_size, h, nl);
    return (long)m;
}

int mlx_get_model_type() {
    if (!g_model) return 0;
    return (g_model->num_layers >= 40) ? 1 : 0;
}

void mlx_reset_context() {
    auto* m = g_model;
    if (!m) return;
    for (auto& kv : m->kv_k) std::fill(kv.begin(), kv.end(), 0.0f);
    for (auto& kv : m->kv_v) std::fill(kv.begin(), kv.end(), 0.0f);
    m->shared_kv.clear();
}

// ============================================================
// Forward pass
// ============================================================
int mlx_forward(int token_id, int pos) {
    auto* m = g_model;
    if (!m) return -1;

    int h = m->hidden_size, nl = m->num_layers, nh = m->num_heads;
    int nkv = m->num_kv_heads, ple_d = m->ple_dim;
    float eps = m->rms_eps;

    // Embedding
    std::vector<float> x(h);
    memcpy(x.data(), &m->embed_tokens.data[token_id * h], h * sizeof(float));

    // PLE
    // ple_tok = embed_ple[token_id] -> [nl, ple_d] (loaded on demand)
    std::vector<float> ple_tok(nl * ple_d);
    {
        long row_offset = m->embed_ple_offset + (long)token_id * nl * ple_d * 2;
        std::vector<uint16_t> buf(nl * ple_d);
        lseek(m->embed_ple_fd, row_offset, SEEK_SET);
        size_t total = 0, target = nl * ple_d * 2;
        while (total < target) { ssize_t r = read(m->embed_ple_fd, (char*)buf.data() + total, target - total); if (r <= 0) break; total += r; }
        for (int i = 0; i < nl * ple_d; i++) ple_tok[i] = bf16_to_f32(buf[i]);
        float pes = m->ple_embed_scale;
        for (auto& v : ple_tok) v = to_bf16(v * pes);
    }

    // ple_ctx = (x @ ple_proj^T) * scale -> [nl*ple_d] -> reshape [nl, ple_d]
    std::vector<float> ple_ctx(nl * ple_d);
    matmul_transpose_b(x.data(), m->ple_proj.data.data(), ple_ctx.data(), 1, h, nl * ple_d);
    for (auto& v : ple_ctx) v = to_bf16(v * m->ple_proj_scale);

    // rmsnorm ple_ctx with ple_norm
    for (int i = 0; i < nl; i++) {
        rmsnorm(&ple_ctx[i * ple_d], m->ple_norm.data.data(), &ple_ctx[i * ple_d], ple_d, eps);
    }

    // ple_input = (ple_ctx + ple_tok) * input_scale -> [nl, ple_d]
    std::vector<float> ple_input(nl * ple_d);
    for (int i = 0; i < nl * ple_d; i++)
        ple_input[i] = to_bf16((ple_ctx[i] + ple_tok[i]) * m->ple_input_scale);

    // Workspace buffers
    std::vector<float> normed(h), q_buf, k_buf, v_buf, attn_out, o_out(h);
    std::vector<float> mlp_gate, mlp_up, mlp_inter, mlp_out(h);
    std::vector<float> ple_g(h), ple_proj_out(h);

    for (int i = 0; i < nl; i++) {
        auto& lw = m->layers[i];
        int hd = lw.head_dim;
        bool is_full = (lw.layer_type == "full_attention");
        float rope_theta = is_full ? 1000000.0f : 10000.0f;
        float p_rot = is_full ? 0.25f : 1.0f;

        // --- Attention ---
        std::vector<float> residual = x;

        // normed = rmsnorm(x, input_ln)
        rmsnorm(x.data(), lw.input_ln.data.data(), normed.data(), h, eps);

        // Q = normed @ q_proj^T -> [nh*hd]
        q_buf.resize(nh * hd);
        matmul_transpose_b(normed.data(), lw.q_proj.data.data(), q_buf.data(), 1, h, nh * hd);
        // Q norm
        for (int hh = 0; hh < nh; hh++)
            rmsnorm(&q_buf[hh * hd], lw.q_norm.data.data(), &q_buf[hh * hd], hd, eps);
        // RoPE
        apply_rope(q_buf.data(), nh, hd, pos, rope_theta, p_rot);

        // K, V
        std::vector<float> k_all, v_all;
        int kv_len;

        if (lw.is_kv_shared && m->shared_kv.count(lw.layer_type)) {
            auto& skv = m->shared_kv[lw.layer_type];
            k_all = skv.first;
            v_all = skv.second;
            kv_len = k_all.size() / (nkv * hd);
        } else {
            k_buf.resize(nkv * hd);
            v_buf.resize(nkv * hd);
            matmul_transpose_b(normed.data(), lw.k_proj.data.data(), k_buf.data(), 1, h, nkv * hd);
            matmul_transpose_b(normed.data(), lw.v_proj.data.data(), v_buf.data(), 1, h, nkv * hd);

            // K norm
            for (int hh = 0; hh < nkv; hh++)
                rmsnorm(&k_buf[hh * hd], lw.k_norm.data.data(), &k_buf[hh * hd], hd, eps);

            // RoPE on K
            apply_rope(k_buf.data(), nkv, hd, pos, rope_theta, p_rot);

            // V norm (no scale)
            for (int hh = 0; hh < nkv; hh++) {
                float* vh = &v_buf[hh * hd];
                float ms = 0.0f;
                for (int d = 0; d < hd; d++) ms += vh[d] * vh[d];
                ms /= hd;
                float scale = 1.0f / sqrtf(ms + eps);
                for (int d = 0; d < hd; d++) vh[d] *= scale;
            }

            // Store in KV cache
            memcpy(&m->kv_k[i][pos * nkv * hd], k_buf.data(), nkv * hd * sizeof(float));
            memcpy(&m->kv_v[i][pos * nkv * hd], v_buf.data(), nkv * hd * sizeof(float));

            kv_len = pos + 1;
            k_all.resize(kv_len * nkv * hd);
            v_all.resize(kv_len * nkv * hd);
            for (int p2 = 0; p2 < kv_len; p2++) {
                memcpy(&k_all[p2 * nkv * hd], &m->kv_k[i][p2 * nkv * hd], nkv * hd * sizeof(float));
                memcpy(&v_all[p2 * nkv * hd], &m->kv_v[i][p2 * nkv * hd], nkv * hd * sizeof(float));
            }

            if (lw.store_full_kv) {
                m->shared_kv[lw.layer_type] = {k_all, v_all};
            }
        }

        // GQA: repeat KV heads
        int n_rep = nh / nkv;
        std::vector<float> k_exp(kv_len * nh * hd);
        std::vector<float> v_exp(kv_len * nh * hd);
        for (int p2 = 0; p2 < kv_len; p2++) {
            for (int hh = 0; hh < nh; hh++) {
                int src_h = hh / n_rep;
                memcpy(&k_exp[(p2 * nh + hh) * hd], &k_all[(p2 * nkv + src_h) * hd], hd * sizeof(float));
                memcpy(&v_exp[(p2 * nh + hh) * hd], &v_all[(p2 * nkv + src_h) * hd], hd * sizeof(float));
            }
        }

        // Attention: scores = Q @ K^T -> [nh, kv_len]
        // Q is [nh, hd], K is [kv_len, nh, hd]
        std::vector<float> scores(nh * kv_len);
        for (int hh = 0; hh < nh; hh++) {
            for (int p2 = 0; p2 < kv_len; p2++) {
                float sum = 0.0f;
                for (int d = 0; d < hd; d++)
                    sum += q_buf[hh * hd + d] * k_exp[(p2 * nh + hh) * hd + d];
                scores[hh * kv_len + p2] = sum;
            }
            softmax(&scores[hh * kv_len], kv_len);
        }

        // attn_out = scores @ V -> [nh, hd]
        attn_out.resize(nh * hd);
        for (int hh = 0; hh < nh; hh++) {
            for (int d = 0; d < hd; d++) {
                float sum = 0.0f;
                for (int p2 = 0; p2 < kv_len; p2++)
                    sum += scores[hh * kv_len + p2] * v_exp[(p2 * nh + hh) * hd + d];
                attn_out[hh * hd + d] = sum;
            }
        }

        // O projection
        matmul_transpose_b(attn_out.data(), lw.o_proj.data.data(), o_out.data(), 1, nh * hd, h);
        // post_attn_norm + residual
        std::vector<float> normed_o(h);
        rmsnorm(o_out.data(), lw.post_attn_ln.data.data(), normed_o.data(), h, eps);
        for (int d = 0; d < h; d++) x[d] = residual[d] + normed_o[d];

        // --- MLP ---
        residual = x;
        rmsnorm(x.data(), lw.pre_ff_ln.data.data(), normed.data(), h, eps);

        int inter = lw.gate.rows();
        mlp_gate.resize(inter);
        mlp_up.resize(inter);
        mlp_inter.resize(inter);
        matmul_transpose_b(normed.data(), lw.gate.data.data(), mlp_gate.data(), 1, h, inter);
        matmul_transpose_b(normed.data(), lw.up.data.data(), mlp_up.data(), 1, h, inter);
        gelu(mlp_gate.data(), mlp_inter.data(), inter);
        for (int d = 0; d < inter; d++) mlp_inter[d] *= mlp_up[d];
        matmul_transpose_b(mlp_inter.data(), lw.down.data.data(), mlp_out.data(), 1, inter, h);

        std::vector<float> normed_mlp(h);
        rmsnorm(mlp_out.data(), lw.post_ff_ln.data.data(), normed_mlp.data(), h, eps);
        for (int d = 0; d < h; d++) x[d] = residual[d] + normed_mlp[d];

        // --- PLE ---
        residual = x;
        // ple_in = ple_input[i] -> [ple_d]
        float* ple_in = &ple_input[i * ple_d];

        // gate = gelu(x @ ple_gate^T) -> [ple_d]
        matmul_transpose_b(x.data(), lw.ple_gate.data.data(), ple_g.data(), 1, h, ple_d);
        gelu(ple_g.data(), ple_g.data(), ple_d);
        for (int d = 0; d < ple_d; d++) ple_g[d] *= ple_in[d];

        // proj = ple_g @ ple_proj_layer^T -> [h]
        matmul_transpose_b(ple_g.data(), lw.ple_proj_layer.data.data(), ple_proj_out.data(), 1, ple_d, h);

        std::vector<float> normed_ple(h);
        rmsnorm(ple_proj_out.data(), lw.post_ple_ln.data.data(), normed_ple.data(), h, eps);
        for (int d = 0; d < h; d++) x[d] = residual[d] + normed_ple[d];
        for (int d = 0; d < h; d++) x[d] *= lw.layer_scalar;
    }

    // Final norm + LM head
    rmsnorm(x.data(), m->norm.data.data(), normed.data(), h, eps);

    // Truncate input to bf16 for lm_head (matches MLX bridge)
    for (int i = 0; i < h; i++) normed[i] = to_bf16(normed[i]);
    // logits = normed @ lm_head^T -> [vocab]
    std::vector<float> logits(m->vocab_size);
    matmul_transpose_b(normed.data(), m->lm_head.data.data(), logits.data(), 1, h, m->vocab_size);

    // Logit softcapping
    for (auto& v : logits) v = tanhf(v / m->logit_softcapping) * m->logit_softcapping;

    return argmax(logits.data(), m->vocab_size);
}

// ============================================================
// Tokenizer (cached Python subprocess)
// ============================================================
static int g_tok_fd_in = -1;
static FILE* g_tok_fp = nullptr;

long* mlx_tokenize(const char* text, int* out_n) {
    if (!g_tok_fp) {
        FILE* script = fopen("/tmp/_gemma_tok_cpu.py", "w");
        if (!script) { *out_n = 0; return nullptr; }
        fprintf(script, "import sys\nfrom transformers import AutoTokenizer\n");
        fprintf(script, "tok = AutoTokenizer.from_pretrained('%s')\n", g_model_id);
        fprintf(script, "while True:\n");
        fprintf(script, "    line = sys.stdin.readline()\n");
        fprintf(script, "    if not line: break\n");
        fprintf(script, "    ids = tok.encode(line.strip())\n");
        fprintf(script, "    print(ids, flush=True)\n");
        fclose(script);

        int pipe_in[2], pipe_out[2];
        if (pipe(pipe_in) != 0 || pipe(pipe_out) != 0) { *out_n = 0; return nullptr; }
        pid_t pid = fork();
        if (pid == 0) {
            dup2(pipe_in[0], 0); dup2(pipe_out[1], 1);
            close(pipe_in[0]); close(pipe_in[1]); close(pipe_out[0]); close(pipe_out[1]);
            // Close inherited model file descriptors
            if (g_model && g_model->embed_ple_fd > 2) close(g_model->embed_ple_fd);
            execlp("python3", "python3", "/tmp/_gemma_tok_cpu.py", nullptr);
            _exit(1);
        }
        close(pipe_in[0]); close(pipe_out[1]);
        g_tok_fd_in = pipe_in[1];
        g_tok_fp = fdopen(pipe_out[0], "r");
    }
    write(g_tok_fd_in, text, strlen(text));
    write(g_tok_fd_in, "\n", 1);
    char buf[65536];
    if (!fgets(buf, sizeof(buf), g_tok_fp)) { *out_n = 0; return nullptr; }
    int n = 0; long* tokens = (long*)malloc(256 * sizeof(long));
    char* p = buf; while (*p && *p != '[') p++; if (*p == '[') p++;
    while (*p && *p != ']') {
        while (*p && (*p==' '||*p==','||*p=='\n'||*p=='\t')) p++;
        if (*p == ']' || !*p) break;
        long val = strtol(p, &p, 10); if (n < 256) tokens[n] = val; n++;
    }
    *out_n = n; return tokens;
}

// ============================================================
// Detokenizer (cached Python subprocess, length-prefixed)
// ============================================================
static int g_detok_fd_in = -1;
static int g_detok_fd_out = -1;

int mlx_detokenize(int token_id) {
    if (g_detok_fd_in < 0) {
        FILE* script = fopen("/tmp/_gemma_detok_cpu.py", "w");
        if (!script) return 0;
        fprintf(script, "import sys, struct\nfrom transformers import AutoTokenizer\n");
        fprintf(script, "tok = AutoTokenizer.from_pretrained('%s')\n", g_model_id);
        fprintf(script, "while True:\n");
        fprintf(script, "    line = sys.stdin.readline()\n");
        fprintf(script, "    if not line: break\n");
        fprintf(script, "    tid = int(line.strip())\n");
        fprintf(script, "    text = tok.decode([tid])\n");
        fprintf(script, "    data = text.encode('utf-8')\n");
        fprintf(script, "    sys.stdout.buffer.write(struct.pack('<I', len(data)))\n");
        fprintf(script, "    sys.stdout.buffer.write(data)\n");
        fprintf(script, "    sys.stdout.buffer.flush()\n");
        fclose(script);

        int pipe_in[2], pipe_out[2];
        if (pipe(pipe_in) != 0 || pipe(pipe_out) != 0) return 0;
        pid_t pid = fork();
        if (pid == 0) {
            dup2(pipe_in[0], 0); dup2(pipe_out[1], 1);
            close(pipe_in[0]); close(pipe_in[1]); close(pipe_out[0]); close(pipe_out[1]);
            // Close inherited model file descriptors
            if (g_model && g_model->embed_ple_fd > 2) close(g_model->embed_ple_fd);
            execlp("python3", "python3", "/tmp/_gemma_detok_cpu.py", nullptr);
            _exit(1);
        }
        close(pipe_in[0]); close(pipe_out[1]);
        g_detok_fd_in = pipe_in[1];
        g_detok_fd_out = pipe_out[0];
    }
    char cmd[32]; snprintf(cmd, sizeof(cmd), "%d\n", token_id);
    write(g_detok_fd_in, cmd, strlen(cmd));
    // Wait for response with timeout
    fd_set rfds;
    struct timeval tv;
    FD_ZERO(&rfds);
    FD_SET(g_detok_fd_out, &rfds);
    tv.tv_sec = 30;
    tv.tv_usec = 0;
    int sel = select(g_detok_fd_out + 1, &rfds, NULL, NULL, &tv);
    if (sel <= 0) {
        return 0;
    }
    unsigned int length = 0;
    int n = read(g_detok_fd_out, &length, 4);
    if (n != 4) return 0;
    char buf[4096]; unsigned int total = 0, remaining = length;
    while (remaining > 0) {
        int to_read = remaining < sizeof(buf) ? remaining : (int)sizeof(buf);
        n = read(g_detok_fd_out, buf + total, to_read);
        if (n <= 0) break;
        total += n; remaining -= n;
    }
    if (total > 0) { fwrite(buf, 1, total, stdout); fflush(stdout); }
    return (int)total;
}

// ============================================================
// Terminal control
// ============================================================
static struct termios g_saved_termios;
static int g_termios_saved = 0;
static int g_echo_disabled = 0;
static int g_cleanup_registered = 0;

static void terminal_cleanup() {
    if (g_echo_disabled) { system("stty echo 2>/dev/null"); g_echo_disabled = 0; }
    system("stty sane 2>/dev/null");
}

static void signal_handler(int sig) {
    terminal_cleanup();
    signal(sig, SIG_DFL);
    raise(sig);
}

void mlx_terminal_init() { system("stty sane 2>/dev/null"); }
void mlx_terminal_restore() { terminal_cleanup(); }

void mlx_disable_echo() {
    if (g_echo_disabled) return;
    system("stty -echo 2>/dev/null");
    g_echo_disabled = 1;
    if (!g_cleanup_registered) {
        atexit(terminal_cleanup);
        signal(SIGINT, signal_handler);
        signal(SIGTERM, signal_handler);
        signal(SIGHUP, signal_handler);
        signal(SIGQUIT, signal_handler);
        signal(SIGABRT, signal_handler);
        signal(SIGSEGV, signal_handler);
        g_cleanup_registered = 1;
    }
}

void mlx_restore_echo() {
    if (!g_echo_disabled) return;
    system("stty echo 2>/dev/null");
    g_echo_disabled = 0;
}

long mlx_get_time_ms() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

// Line editor with raw terminal mode
long mlx_read_line(char* buf, long maxlen) {
    if (!isatty(STDIN_FILENO)) {
        // Use read() directly instead of fgets to avoid C stdio buffering issues
        int len = 0;
        while (len < (int)maxlen - 1) {
            char ch;
            ssize_t n = read(STDIN_FILENO, &ch, 1);
            if (n <= 0) {
                if (len == 0) return -1;
                break;
            }
            if (ch == '\n' || ch == '\r') break;
            if (ch == 4 && len == 0) return -1; // Ctrl-D
            if (ch == 3) return -2; // Ctrl-C
            buf[len++] = ch;
        }
        buf[len] = 0;
        return len;
    }
    struct termios saved;
    if (tcgetattr(STDIN_FILENO, &saved) != 0) {
        if (fgets(buf, (int)maxlen, stdin) == nullptr) return -1;
        int len = strlen(buf);
        while (len > 0 && (buf[len-1] == '\n' || buf[len-1] == '\r')) buf[--len] = 0;
        return len;
    }
    struct termios raw = saved;
    raw.c_lflag &= ~(ECHO | ICANON);
    raw.c_cc[VMIN] = 1; raw.c_cc[VTIME] = 0;
    tcsetattr(STDIN_FILENO, TCSANOW, &raw);

    int len = 0, cursor = 0;
    while (1) {
        char ch;
        ssize_t n = read(STDIN_FILENO, &ch, 1);
        if (n <= 0) {
            tcsetattr(STDIN_FILENO, TCSANOW, &saved);
            buf[len] = 0;
            return len == 0 ? -1 : len;
        }
        if (ch == '\n' || ch == '\r') {
            buf[len] = 0;
            write(STDOUT_FILENO, "\n", 1);
            tcsetattr(STDIN_FILENO, TCSANOW, &saved);
            return len;
        }
        if (ch == 4) { // Ctrl-D
            if (len == 0) {
                buf[0] = 0; write(STDOUT_FILENO, "\n", 1);
                tcsetattr(STDIN_FILENO, TCSANOW, &saved);
                return -1;
            }
            continue;
        }
        if (ch == 3) { // Ctrl-C
            buf[0] = 0; write(STDOUT_FILENO, "^C\n", 3);
            tcsetattr(STDIN_FILENO, TCSANOW, &saved);
            return -2;
        }
        if (ch == 127 || ch == 8) { // Backspace
            if (cursor > 0) {
                for (int i = cursor-1; i < len-1; i++) buf[i] = buf[i+1];
                len--; cursor--; buf[len] = 0;
                write(STDOUT_FILENO, "\b", 1);
                write(STDOUT_FILENO, buf + cursor, len - cursor);
                write(STDOUT_FILENO, " ", 1);
                int back = len - cursor + 1;
                for (int i = 0; i < back; i++) write(STDOUT_FILENO, "\b", 1);
            }
            continue;
        }
        if (ch == 27) { // Escape sequence
            char seq[2];
            if (read(STDIN_FILENO, &seq[0], 1) <= 0) continue;
            if (read(STDIN_FILENO, &seq[1], 1) <= 0) continue;
            if (seq[0] == '[') {
                if (seq[1] == 'D' && cursor > 0) { write(STDOUT_FILENO, "\b", 1); cursor--; }
                else if (seq[1] == 'C' && cursor < len) { write(STDOUT_FILENO, buf + cursor, 1); cursor++; }
            }
            continue;
        }
        if (ch >= 32 && ch < 127 && len < maxlen - 1) {
            if (cursor < len) {
                for (int i = len; i > cursor; i--) buf[i] = buf[i-1];
                buf[cursor] = ch; len++; buf[len] = 0;
                write(STDOUT_FILENO, buf + cursor, len - cursor);
                cursor++;
                int back = len - cursor;
                for (int i = 0; i < back; i++) write(STDOUT_FILENO, "\b", 1);
            } else {
                buf[cursor] = ch; len++; cursor++; buf[len] = 0;
                write(STDOUT_FILENO, &ch, 1);
            }
        }
    }
}


// ============================================================
// Accessor functions for alang forward pass
// ============================================================

// Model config accessors
int cpu_get_hidden() { return g_model ? g_model->hidden_size : 0; }
int cpu_get_num_layers() { return g_model ? g_model->num_layers : 0; }
int cpu_get_num_heads() { return g_model ? g_model->num_heads : 0; }
int cpu_get_kv_heads() { return g_model ? g_model->num_kv_heads : 0; }
int cpu_get_vocab_size() { return g_model ? g_model->vocab_size : 0; }
int cpu_get_ple_dim() { return g_model ? g_model->ple_dim : 0; }
int cpu_get_num_kv_shared() { return g_model ? g_model->num_kv_shared : 0; }
int cpu_get_layers_per_cycle() { return g_model ? g_model->layers_per_cycle : 0; }
long cpu_get_rms_eps() { float v = g_model ? g_model->rms_eps : 0.0f; long r; memcpy(&r, &v, 4); return r; }
long cpu_get_logit_softcapping() { float v = g_model ? g_model->logit_softcapping : 0.0f; long r; memcpy(&r, &v, 4); return r; }
long cpu_get_embed_scale() { float v = g_model ? g_model->embed_scale : 0.0f; long r; memcpy(&r, &v, 4); return r; }
long cpu_get_ple_input_scale() { float v = g_model ? g_model->ple_input_scale : 0.0f; long r; memcpy(&r, &v, 4); return r; }
long cpu_get_ple_proj_scale() { float v = g_model ? g_model->ple_proj_scale : 0.0f; long r; memcpy(&r, &v, 4); return r; }

// Weight pointer accessors
long cpu_get_embed_ptr() { return g_model ? (long)g_model->embed_tokens.data.data() : 0; }
long cpu_get_ple_embed_ptr() { return 0; }  // No longer in memory
long cpu_get_ple_proj_ptr() { return g_model ? (long)g_model->ple_proj.data.data() : 0; }
long cpu_get_ple_norm_ptr() { return g_model ? (long)g_model->ple_norm.data.data() : 0; }
long cpu_get_norm_ptr() { return g_model ? (long)g_model->norm.data.data() : 0; }
long cpu_get_lm_head_ptr() { return g_model ? (long)g_model->lm_head.data.data() : 0; }

// Layer weight pointer accessor
// w_type: 0=input_ln, 1=post_attn_ln, 2=pre_ff_ln, 3=post_ff_ln, 4=post_ple_ln,
//         5=q_proj, 6=k_proj, 7=v_proj, 8=o_proj, 9=q_norm, 10=k_norm,
//         11=gate, 12=up, 13=down, 14=ple_gate, 15=ple_proj_layer
long cpu_get_layer_w_ptr(int layer_idx, int w_type) {
    if (!g_model || layer_idx < 0 || layer_idx >= (int)g_model->layers.size()) return 0;
    auto& lw = g_model->layers[layer_idx];
    float* p = nullptr;
    switch (w_type) {
        case 0: p = lw.input_ln.data.data(); break;
        case 1: p = lw.post_attn_ln.data.data(); break;
        case 2: p = lw.pre_ff_ln.data.data(); break;
        case 3: p = lw.post_ff_ln.data.data(); break;
        case 4: p = lw.post_ple_ln.data.data(); break;
        case 5: p = lw.q_proj.data.data(); break;
        case 6: p = lw.k_proj.data.data(); break;
        case 7: p = lw.v_proj.data.data(); break;
        case 8: p = lw.o_proj.data.data(); break;
        case 9: p = lw.q_norm.data.data(); break;
        case 10: p = lw.k_norm.data.data(); break;
        case 11: p = lw.gate.data.data(); break;
        case 12: p = lw.up.data.data(); break;
        case 13: p = lw.down.data.data(); break;
        case 14: p = lw.ple_gate.data.data(); break;
        case 15: p = lw.ple_proj_layer.data.data(); break;
    }
    return (long)p;
}

long cpu_get_layer_scalar(int layer_idx) {
    if (!g_model || layer_idx < 0 || layer_idx >= (int)g_model->layers.size()) return 0;
    float v = g_model->layers[layer_idx].layer_scalar;
    long r; memcpy(&r, &v, 4); return r;
}

int cpu_get_layer_head_dim(int layer_idx) {
    if (!g_model || layer_idx < 0 || layer_idx >= (int)g_model->layers.size()) return 0;
    return g_model->layers[layer_idx].head_dim;
}

// Returns 0 for full_attention, 1 for sliding_attention
int cpu_get_layer_type(int layer_idx) {
    if (!g_model || layer_idx < 0 || layer_idx >= (int)g_model->layers.size()) return 0;
    return (g_model->layers[layer_idx].layer_type == "full_attention") ? 0 : 1;
}

int cpu_get_layer_inter_size(int layer_idx) {
    if (!g_model || layer_idx < 0 || layer_idx >= (int)g_model->layers.size()) return 0;
    return g_model->layers[layer_idx].gate.rows();
}

int cpu_get_layer_kv_shared(int layer_idx) {
    if (!g_model || layer_idx < 0 || layer_idx >= (int)g_model->layers.size()) return 0;
    return g_model->layers[layer_idx].is_kv_shared ? 1 : 0;
}

int cpu_get_layer_store_full_kv(int layer_idx) {
    if (!g_model || layer_idx < 0 || layer_idx >= (int)g_model->layers.size()) return 0;
    return g_model->layers[layer_idx].store_full_kv ? 1 : 0;
}

// f32 math helpers (allocate and return pointer, matching mlx_* API)

// matmul_transpose_b: C[1,n] = A[1,k] @ B^T[n,k]
// Both A and B are f32 arrays. Returns newly allocated f32 output of size n.
long cpu_mm_t(float* a, float* b, int k, int n) {
    float* out = (float*)malloc(n * sizeof(float));
    for (int j = 0; j < n; j++) {
        float s = 0.0f;
        for (int l = 0; l < k; l++) s += a[l] * b[j * k + l];
        out[j] = s;
    }
    return (long)out;
}

// rmsnorm: out[n] = x * rsqrt(mean(x^2)+eps) * w. Returns newly allocated f32 output.
long cpu_rmsnorm_f32(float* x, float* w, int n, long eps_i) {
    float eps;
    memcpy(&eps, &eps_i, 4);
    float* out = (float*)malloc(n * sizeof(float));
    float ms = 0.0f;
    for (int i = 0; i < n; i++) ms += x[i] * x[i];
    float scale = 1.0f / sqrtf(ms / n + eps);
    for (int i = 0; i < n; i++) out[i] = x[i] * scale * w[i];
    return (long)out;
}

// gelu: out[n] = gelu(x[n]). Returns newly allocated f32 output.
long cpu_gelu_f32(float* x, int n) {
    float* out = (float*)malloc(n * sizeof(float));
    for (int i = 0; i < n; i++) {
        float v = x[i];
        float inner = 0.7978845808f * (v + 0.044715f * v * v * v);
        out[i] = 0.5f * v * (1.0f + tanhf(inner));
    }
    return (long)out;
}

// softmax in-place. Returns the same pointer.
long cpu_softmax_f32(float* x, int n) {
    float mx = x[0];
    for (int i = 1; i < n; i++) if (x[i] > mx) mx = x[i];
    float s = 0.0f;
    for (int i = 0; i < n; i++) { x[i] = expf(x[i] - mx); s += x[i]; }
    for (int i = 0; i < n; i++) x[i] /= s;
    return (long)x;
}

// argmax
int cpu_argmax_f32(float* x, int n) {
    int best = 0;
    for (int i = 1; i < n; i++) if (x[i] > x[best]) best = i;
    return best;
}

// RoPE (split-half)
void cpu_rope_f32(float* q, int nh, int hd, int pos, long theta_i, long partial_i) {
    float theta, partial;
    memcpy(&theta, &theta_i, 4);
    memcpy(&partial, &partial_i, 4);
    int rot_dim = (int)(hd * partial);
    if (rot_dim % 2) rot_dim--;
    int half = rot_dim / 2;
    if (!half) return;
    for (int h = 0; h < nh; h++) {
        float* qh = q + h * hd;
        for (int i = 0; i < half; i++) {
            float freq = 1.0f / powf(theta, (float)i / (float)half);
            float angle = (float)pos * freq;
            float c = cosf(angle), s = sinf(angle);
            float q1 = qh[i], q2 = qh[half + i];
            qh[i] = q1 * c - q2 * s;
            qh[half + i] = q1 * s + q2 * c;
        }
    }
}

// Truncate f32 to bf16 precision (returns as f32)
long cpu_to_bf16(long f_bits) {
    float f;
    memcpy(&f, &f_bits, 4);
    uint32_t bits;
    memcpy(&bits, &f, 4);
    bits = bits & 0xFFFF0000;
    memcpy(&f, &bits, 4);
    long ret;
    memcpy(&ret, &f, 4);
    return ret;
}

// Scale array: x[i] *= s
void cpu_scale_arr(float* x, long s_i, int n) {
    float s;
    memcpy(&s, &s_i, 4);
    for (int i = 0; i < n; i++) x[i] *= s;
}

// Element-wise multiply: out[i] = a[i] * b[i]. Returns newly allocated.
long cpu_mul_f32(float* a, float* b, int n) {
    float* out = (float*)malloc(n * sizeof(float));
    for (int i = 0; i < n; i++) out[i] = a[i] * b[i];
    return (long)out;
}

// Element-wise add: out[i] = a[i] + b[i]. Returns newly allocated.
long cpu_add_f32(float* a, float* b, int n) {
    float* out = (float*)malloc(n * sizeof(float));
    for (int i = 0; i < n; i++) out[i] = a[i] + b[i];
    return (long)out;
}

// Tanh in-place
long cpu_tanh_f32(float* x, int n) {
    for (int i = 0; i < n; i++) x[i] = tanhf(x[i]);
    return (long)x;
}

// Copy f32 array
long cpu_copy_f32(float* src, int n) {
    float* out = (float*)malloc(n * sizeof(float));
    memcpy(out, src, n * sizeof(float));
    return (long)out;
}

// Get f32 from weight array at index (for embedding lookup)
float cpu_get_f32(float* arr, int idx) {
    return arr[idx];
}

// Store f32 value to f32 array
void cpu_set_f32(float* arr, int idx, float val) {
    arr[idx] = val;
}

// Load embedding: copy h floats from embed_tokens[token_id * h]
long cpu_load_embedding(float* embed_table, int token_id, int h) {
    float* out = (float*)malloc(h * sizeof(float));
    memcpy(out, &embed_table[token_id * h], h * sizeof(float));
    return (long)out;
}


// String helpers for alang (avoids byte-by-byte string building)
long cpu_str_title() { return (long)"Gemma-4-E2B Inference (alang CPU engine)\n"; }
long cpu_str_loading() { return (long)"Loading model... "; }
long cpu_str_ok() { return (long)"OK\n"; }
long cpu_str_prompt_tokens() { return (long)"Prompt tokens: "; }
long cpu_str_output() { return (long)"Output:\n"; }
long cpu_str_done() { return (long)"Done.\n"; }
long cpu_str_you() { return (long)"You> "; }
long cpu_str_gemma() { return (long)"Gemma> "; }
long cpu_str_quit() { return (long)"quit"; }
long cpu_str_exit() { return (long)"exit"; }
long cpu_str_clear() { return (long)"clear"; }
long cpu_str_bye() { return (long)"Bye!\n"; }
long cpu_str_chat() { return (long)"--chat"; }
long cpu_str_banner1() { return (long)"\n=========="; }
long cpu_str_banner2() { return (long)"  Gemma-4 Interactive Chat (alang CPU engine)"; }
long cpu_str_tok_s() { return (long)" tok/s]"; }
long cpu_str_sp() { return (long)" tok, "; }
long cpu_str_bracket_open() { return (long)"["; }
long cpu_str_bracket_close() { return (long)"]"; }
long cpu_str_nl() { return (long)"\n"; }
long cpu_str_space() { return (long)" "; }


// Float constants as bit-cast long
long cpu_float_rope_theta_full() { float v = 1000000.0f; long r; memcpy(&r, &v, 4); return r; }
long cpu_float_rope_theta_slide() { float v = 10000.0f; long r; memcpy(&r, &v, 4); return r; }
long cpu_float_p_rot_full() { float v = 0.25f; long r; memcpy(&r, &v, 4); return r; }
long cpu_float_p_rot_slide() { float v = 1.0f; long r; memcpy(&r, &v, 4); return r; }
long cpu_inv_softcap(long softcap_bits) {
    float softcap; memcpy(&softcap, &softcap_bits, 4);
    float inv = 1.0f / softcap;
    long r; memcpy(&r, &inv, 4); return r;
}
long cpu_float_one() { float v = 1.0f; long r; memcpy(&r, &v, 4); return r; }
long cpu_float_zero() { float v = 0.0f; long r; memcpy(&r, &v, 4); return r; }


// Attention scoring: computes Q @ K^T, softmax, then scores @ V
// q_buf: [nh, hd], kv_k: [kv_len, nkv, hd], kv_v: [kv_len, nkv, hd]
// kv_base: offset into g_kv_k/g_kv_v for this layer
// Returns: attn_out [nh*hd] (malloc'd)
long cpu_attention(long q_buf_ptr, long kv_k_ptr, long kv_v_ptr,
                   int nh, int nkv, int hd, int kv_len, int li,
                   long max_pos) {
    float* q = (float*)q_buf_ptr;
    float* k_cache = (float*)kv_k_ptr;
    float* v_cache = (float*)kv_v_ptr;
    int n_rep = nh / nkv;
    
    float* attn_out = (float*)malloc(nh * hd * sizeof(float));
    
    for (int hi = 0; hi < nh; hi++) {
        int src_h = hi / n_rep;
        
        // Compute scores: Q[hi] . K[pos, src_h]
        float* scores = (float*)malloc(kv_len * sizeof(float));
        for (int p = 0; p < kv_len; p++) {
            float s = 0.0f;
            for (int d = 0; d < hd; d++) {
                s += q[hi * hd + d] * k_cache[(li * max_pos * nkv * 256 + p * nkv * hd + src_h * hd + d)];
            }
            scores[p] = s;
        }
        
        // Softmax
        float mx = scores[0];
        for (int p = 1; p < kv_len; p++) if (scores[p] > mx) mx = scores[p];
        float sum = 0.0f;
        for (int p = 0; p < kv_len; p++) { scores[p] = expf(scores[p] - mx); sum += scores[p]; }
        for (int p = 0; p < kv_len; p++) scores[p] /= sum;
        
        // Weighted sum: attn_out[hi, d] = sum_p scores[p] * V[p, src_h, d]
        for (int d = 0; d < hd; d++) {
            float s = 0.0f;
            for (int p = 0; p < kv_len; p++) {
                s += scores[p] * v_cache[(li * max_pos * nkv * 256 + p * nkv * hd + src_h * hd + d)];
            }
            attn_out[hi * hd + d] = s;
        }
        free(scores);
    }
    
    return (long)attn_out;
}


// Full attention computation: Q/K/V projection, normalization, RoPE, KV cache, scoring, O projection
// Returns: output [h] (malloc'd), ready to be added to residual
long cpu_full_attention(long x_ptr, int li, int pos, long kv_k_ptr, long kv_v_ptr, long max_pos) {
    if (!g_model) return 0;
    int h = g_model->hidden_size, nh = g_model->num_heads, nkv = g_model->num_kv_heads;
    int hd = g_model->layers[li].head_dim;
    int ltype = (g_model->layers[li].layer_type == "full_attention") ? 0 : 1;
    float eps = g_model->rms_eps;
    float* x = (float*)x_ptr;
    float* k_cache = (float*)kv_k_ptr;
    float* v_cache = (float*)kv_v_ptr;
    
    // RoPE params
    float rope_theta = (ltype == 0) ? 1000000.0f : 10000.0f;
    float p_rot = (ltype == 0) ? 0.25f : 1.0f;
    
    // residual = copy(x)
    float* residual = (float*)malloc(h * sizeof(float)); if (!residual) return 0;
    memcpy(residual, x, h * sizeof(float));
    
    // normed = rmsnorm(x, input_ln)
    float* ln_w = g_model->layers[li].input_ln.data.data();
    float* normed = (float*)malloc(h * sizeof(float)); if (!normed) return 0;
    if (!ln_w) { fprintf(stderr, "NULL ln_w li=%d\n", li); return 0; }
    rmsnorm(x, ln_w, normed, h, eps);
    
    // Q = normed @ q_proj^T
    float* q_buf = (float*)malloc(nh * hd * sizeof(float)); if (!q_buf) return 0;
    if (!g_model->layers[li].q_proj.data.data()) { fprintf(stderr, "NULL q_proj li=%d\n", li); return 0; }
    matmul_transpose_b(normed, g_model->layers[li].q_proj.data.data(), q_buf, 1, h, nh * hd);
    
    // Q norm per head
    float* q_norm_w = g_model->layers[li].q_norm.data.data();
    for (int hh = 0; hh < nh; hh++)
        rmsnorm(&q_buf[hh * hd], q_norm_w, &q_buf[hh * hd], hd, eps);
    
    // RoPE on Q
    apply_rope(q_buf, nh, hd, pos, rope_theta, p_rot);
    
    // K, V
    float* k_buf = (float*)malloc(nkv * hd * sizeof(float));
    float* v_buf = (float*)malloc(nkv * hd * sizeof(float));
    matmul_transpose_b(normed, g_model->layers[li].k_proj.data.data(), k_buf, 1, h, nkv * hd);
    matmul_transpose_b(normed, g_model->layers[li].v_proj.data.data(), v_buf, 1, h, nkv * hd);
    
    // K norm
    float* k_norm_w = g_model->layers[li].k_norm.data.data();
    for (int hh = 0; hh < nkv; hh++)
        rmsnorm(&k_buf[hh * hd], k_norm_w, &k_buf[hh * hd], hd, eps);
    
    // RoPE on K
    apply_rope(k_buf, nkv, hd, pos, rope_theta, p_rot);
    
    // Store K,V in KV cache
    int kv_base = li * max_pos * nkv * 256 + pos * nkv * hd;
    memcpy(&k_cache[kv_base], k_buf, nkv * hd * sizeof(float));
    memcpy(&v_cache[kv_base], v_buf, nkv * hd * sizeof(float));
    
    // Attention scoring
    int kv_len = pos + 1;
    int n_rep = nh / nkv;
    float* attn_out = (float*)malloc(nh * hd * sizeof(float));
    
    for (int hi = 0; hi < nh; hi++) {
        int src_h = hi / n_rep;
        float* scores = (float*)malloc(kv_len * sizeof(float));
        for (int p = 0; p < kv_len; p++) {
            float s = 0.0f;
            for (int d = 0; d < hd; d++)
                s += q_buf[hi * hd + d] * k_cache[li * max_pos * nkv * 256 + p * nkv * hd + src_h * hd + d];
            scores[p] = s;
        }
        softmax(scores, kv_len);
        for (int d = 0; d < hd; d++) {
            float s = 0.0f;
            for (int p = 0; p < kv_len; p++)
                s += scores[p] * v_cache[li * max_pos * nkv * 256 + p * nkv * hd + src_h * hd + d];
            attn_out[hi * hd + d] = s;
        }
        free(scores);
    }
    
    // O projection
    float* o_out = (float*)malloc(h * sizeof(float));
    matmul_transpose_b(attn_out, g_model->layers[li].o_proj.data.data(), o_out, 1, nh * hd, h);
    
    // post_attn_norm + residual
    float* post_attn_ln = g_model->layers[li].post_attn_ln.data.data();
    float* normed_o = (float*)malloc(h * sizeof(float));
    rmsnorm(o_out, post_attn_ln, normed_o, h, eps);
    for (int d = 0; d < h; d++) normed_o[d] += residual[d];
    
    // Cleanup
    free(residual); free(normed); free(q_buf); free(k_buf); free(v_buf);
    free(attn_out); free(o_out);
    
    return (long)normed_o;
}

// Full MLP computation
long cpu_full_mlp(long x_ptr, int li) {
    if (!g_model) return 0;
    int h = g_model->hidden_size;
    float eps = g_model->rms_eps;
    float* x = (float*)x_ptr;
    int inter = g_model->layers[li].gate.rows();
    
    float* residual = (float*)malloc(h * sizeof(float)); if (!residual) return 0;
    memcpy(residual, x, h * sizeof(float));
    
    float* normed = (float*)malloc(h * sizeof(float)); if (!normed) return 0;
    rmsnorm(x, g_model->layers[li].pre_ff_ln.data.data(), normed, h, eps);
    
    float* gate = (float*)malloc(inter * sizeof(float));
    float* up = (float*)malloc(inter * sizeof(float));
    matmul_transpose_b(normed, g_model->layers[li].gate.data.data(), gate, 1, h, inter);
    matmul_transpose_b(normed, g_model->layers[li].up.data.data(), up, 1, h, inter);
    gelu(gate, gate, inter);
    for (int d = 0; d < inter; d++) gate[d] *= up[d];
    
    float* out = (float*)malloc(h * sizeof(float));
    matmul_transpose_b(gate, g_model->layers[li].down.data.data(), out, 1, inter, h);
    
    float* normed_mlp = (float*)malloc(h * sizeof(float));
    rmsnorm(out, g_model->layers[li].post_ff_ln.data.data(), normed_mlp, h, eps);
    for (int d = 0; d < h; d++) normed_mlp[d] += residual[d];
    
    free(residual); free(normed); free(gate); free(up); free(out);
    return (long)normed_mlp;
}

// Full PLE layer computation
long cpu_full_ple_layer(long x_ptr, int li, long ple_input_ptr) {
    if (!g_model) return 0;
    int h = g_model->hidden_size, ple_d = g_model->ple_dim;
    float eps = g_model->rms_eps;
    float* x = (float*)x_ptr;
    float* ple_in = (float*)ple_input_ptr;
    
    float* residual = (float*)malloc(h * sizeof(float)); if (!residual) return 0;
    memcpy(residual, x, h * sizeof(float));
    
    float* ple_g = (float*)malloc(ple_d * sizeof(float));
    matmul_transpose_b(x, g_model->layers[li].ple_gate.data.data(), ple_g, 1, h, ple_d);
    gelu(ple_g, ple_g, ple_d);
    for (int d = 0; d < ple_d; d++) ple_g[d] *= ple_in[d];
    
    float* ple_proj_out = (float*)malloc(h * sizeof(float));
    matmul_transpose_b(ple_g, g_model->layers[li].ple_proj_layer.data.data(), ple_proj_out, 1, ple_d, h);
    
    float* normed_ple = (float*)malloc(h * sizeof(float));
    rmsnorm(ple_proj_out, g_model->layers[li].post_ple_ln.data.data(), normed_ple, h, eps);
    for (int d = 0; d < h; d++) normed_ple[d] += residual[d];
    
    float ls = g_model->layers[li].layer_scalar;
    for (int d = 0; d < h; d++) normed_ple[d] *= ls;
    
    free(residual); free(ple_g); free(ple_proj_out);
    return (long)normed_ple;
}


// Full layer computation (attention + MLP + PLE) - self-contained
__attribute__((noinline)) long cpu_full_layer(long x_ptr, int li, int pos, long ple_input_ptr,
                    long kv_k_ptr, long kv_v_ptr, long max_pos) {
    if (!g_model || li < 0 || li >= (int)g_model->layers.size()) return 0;
    auto& lw = g_model->layers[li];
    int h = g_model->hidden_size, nh = g_model->num_heads, nkv = g_model->num_kv_heads;
    int hd = lw.head_dim, ple_d = g_model->ple_dim, inter = lw.gate.rows();
    float eps = g_model->rms_eps;
    bool is_full = (lw.layer_type == "full_attention");
    float rope_theta = is_full ? 1000000.0f : 10000.0f;
    float p_rot = is_full ? 0.25f : 1.0f;
    
    // Cache weight pointers before any malloc/free
    float * volatile w_input_ln = lw.input_ln.data.data();
    float * volatile w_q_proj = lw.q_proj.data.data();
    float * volatile w_q_norm = lw.q_norm.data.data();
    float * volatile w_k_proj = lw.k_proj.data.data();
    float * volatile w_v_proj = lw.v_proj.data.data();
    float * volatile w_k_norm = lw.k_norm.data.data();
    float * volatile w_o_proj = lw.o_proj.data.data();
    float * volatile w_post_attn_ln = lw.post_attn_ln.data.data();
    float * volatile w_pre_ff_ln = lw.pre_ff_ln.data.data();
    float * volatile w_gate = lw.gate.data.data();
    float * volatile w_up = lw.up.data.data();
    float * volatile w_down = lw.down.data.data();
    float * volatile w_post_ff_ln = lw.post_ff_ln.data.data();
    float * volatile w_ple_gate = lw.ple_gate.data.data();
    float * volatile w_ple_proj = lw.ple_proj_layer.data.data();
    float * volatile w_post_ple_ln = lw.post_ple_ln.data.data();

    
    float* x = (float*)malloc(h * sizeof(float));
    memcpy(x, (float*)x_ptr, h * sizeof(float));
    float* k_cache = (float*)kv_k_ptr;
    float* v_cache = (float*)kv_v_ptr;
    float* ple_in = (float*)ple_input_ptr;
    
    // --- Attention ---
    float* residual = (float*)malloc(h * sizeof(float));
    memcpy(residual, x, h * sizeof(float));
    float* normed = (float*)malloc(h * sizeof(float));
    rmsnorm(x, w_input_ln, normed, h, eps);
    float* q_buf = (float*)malloc(nh * hd * sizeof(float));
    matmul_transpose_b(normed, w_q_proj, q_buf, 1, h, nh * hd);
    for (int hh = 0; hh < nh; hh++) rmsnorm(&q_buf[hh * hd], w_q_norm, &q_buf[hh * hd], hd, eps);
    apply_rope(q_buf, nh, hd, pos, rope_theta, p_rot);
    float* k_buf = (float*)malloc(nkv * hd * sizeof(float));
    float* v_buf = (float*)malloc(nkv * hd * sizeof(float));
    matmul_transpose_b(normed, w_k_proj, k_buf, 1, h, nkv * hd);
    matmul_transpose_b(normed, w_v_proj, v_buf, 1, h, nkv * hd);
    for (int hh = 0; hh < nkv; hh++) rmsnorm(&k_buf[hh * hd], w_k_norm, &k_buf[hh * hd], hd, eps);
    apply_rope(k_buf, nkv, hd, pos, rope_theta, p_rot);
    int kv_base = li * max_pos * nkv * 256 + pos * nkv * hd;
    memcpy(&k_cache[kv_base], k_buf, nkv * hd * sizeof(float));
    memcpy(&v_cache[kv_base], v_buf, nkv * hd * sizeof(float));
    int kv_len = pos + 1;
    int n_rep = nh / nkv;
    float* attn_out = (float*)malloc(nh * hd * sizeof(float));
    for (int hi = 0; hi < nh; hi++) {
        int src_h = hi / n_rep;
        float* scores = (float*)malloc(kv_len * sizeof(float));
        for (int p = 0; p < kv_len; p++) {
            float s = 0.0f;
            for (int d = 0; d < hd; d++) s += q_buf[hi*hd+d] * k_cache[li*max_pos*nkv*256+p*nkv*hd+src_h*hd+d];
            scores[p] = s;
        }
        softmax(scores, kv_len);
        for (int d = 0; d < hd; d++) {
            float s = 0.0f;
            for (int p = 0; p < kv_len; p++) s += scores[p] * v_cache[li*max_pos*nkv*256+p*nkv*hd+src_h*hd+d];
            attn_out[hi*hd+d] = s;
        }
        free(scores);
    }
    float* o_out = (float*)malloc(h * sizeof(float));
    matmul_transpose_b(attn_out, w_o_proj, o_out, 1, nh*hd, h);
    float* normed_o = (float*)malloc(h * sizeof(float));
    rmsnorm(o_out, w_post_attn_ln, normed_o, h, eps);
    for (int d = 0; d < h; d++) x[d] = residual[d] + normed_o[d];
    free(residual); free(normed); free(q_buf); free(k_buf); free(v_buf);
    free(attn_out); free(o_out); free(normed_o);
    
    // --- MLP ---
    residual = (float*)malloc(h * sizeof(float));
    memcpy(residual, x, h * sizeof(float));
    normed = (float*)malloc(h * sizeof(float));
    rmsnorm(x, w_pre_ff_ln, normed, h, eps);
    float* gate = (float*)malloc(inter * sizeof(float));
    float* up = (float*)malloc(inter * sizeof(float));
    matmul_transpose_b(normed, w_gate, gate, 1, h, inter);
    matmul_transpose_b(normed, w_up, up, 1, h, inter);
    gelu(gate, gate, inter);
    for (int d = 0; d < inter; d++) gate[d] *= up[d];
    float* mlp_out = (float*)malloc(h * sizeof(float));
    matmul_transpose_b(gate, w_down, mlp_out, 1, inter, h);
    float* normed_mlp = (float*)malloc(h * sizeof(float));
    rmsnorm(mlp_out, w_post_ff_ln, normed_mlp, h, eps);
    for (int d = 0; d < h; d++) x[d] = residual[d] + normed_mlp[d];
    free(residual); free(normed); free(gate); free(up); free(mlp_out); free(normed_mlp);
    
    // --- PLE ---
    residual = (float*)malloc(h * sizeof(float));
    memcpy(residual, x, h * sizeof(float));
    float* ple_g = (float*)malloc(ple_d * sizeof(float));
    matmul_transpose_b(x, w_ple_gate, ple_g, 1, h, ple_d);
    gelu(ple_g, ple_g, ple_d);
    for (int d = 0; d < ple_d; d++) ple_g[d] *= ple_in[d];
    float* ple_proj_out = (float*)malloc(h * sizeof(float));
    matmul_transpose_b(ple_g, w_ple_proj, ple_proj_out, 1, ple_d, h);
    float* normed_ple = (float*)malloc(h * sizeof(float));
    rmsnorm(ple_proj_out, w_post_ple_ln, normed_ple, h, eps);
    for (int d = 0; d < h; d++) x[d] = residual[d] + normed_ple[d];
    for (int d = 0; d < h; d++) x[d] *= lw.layer_scalar;
    free(residual); free(ple_g); free(ple_proj_out); free(normed_ple);
    
    #undef w_input_ln
    #undef w_q_proj
    #undef w_q_norm
    #undef w_k_proj
    #undef w_v_proj
    #undef w_k_norm
    #undef w_o_proj
    #undef w_post_attn_ln
    #undef w_pre_ff_ln
    #undef w_gate
    #undef w_up
    #undef w_down
    #undef w_post_ff_ln
    #undef w_ple_gate
    #undef w_ple_proj
    #undef w_post_ple_ln
    return (long)x;
}

long cpu_compute_ple(long x_ptr, int token_id) {
    if (!g_model) return 0;
    int h = g_model->hidden_size, nl = g_model->num_layers, ple_d = g_model->ple_dim;
    float eps = g_model->rms_eps;
    float* x = (float*)x_ptr;
    float* ple_tok = (float*)malloc(nl * ple_d * sizeof(float));
    { long row_offset = g_model->embed_ple_offset + (long)token_id * nl * ple_d * 2;
    std::vector<uint16_t> buf(nl * ple_d);
    lseek(g_model->embed_ple_fd, row_offset, SEEK_SET);
    size_t total = 0, target = nl * ple_d * 2;
    while (total < target) { ssize_t r = read(g_model->embed_ple_fd, (char*)buf.data() + total, target - total); if (r <= 0) break; total += r; }
    for (int i = 0; i < nl * ple_d; i++) ple_tok[i] = bf16_to_f32(buf[i]);
    float pes = g_model->ple_embed_scale;
    for (int i = 0; i < nl * ple_d; i++) ple_tok[i] = to_bf16(ple_tok[i] * pes); }
    float* ple_ctx = (float*)malloc(nl * ple_d * sizeof(float));
    matmul_transpose_b(x, g_model->ple_proj.data.data(), ple_ctx, 1, h, nl * ple_d);
    float scale = g_model->ple_proj_scale;
    for (int i = 0; i < nl * ple_d; i++) ple_ctx[i] = to_bf16(ple_ctx[i] * scale);
    float* ple_norm = g_model->ple_norm.data.data();
    for (int i = 0; i < nl; i++) rmsnorm(&ple_ctx[i*ple_d], &ple_norm[i*ple_d], &ple_ctx[i*ple_d], ple_d, eps);
    float iscale = g_model->ple_input_scale;
    for (int i = 0; i < nl * ple_d; i++) ple_ctx[i] = to_bf16((ple_ctx[i] + ple_tok[i]) * iscale);
    free(ple_tok);
    return (long)ple_ctx;
}

int cpu_compute_logits(long x_ptr) {
    if (!g_model) return 0;
    int h = g_model->hidden_size, vocab = g_model->vocab_size;
    float eps = g_model->rms_eps;
    float* x = (float*)x_ptr;
    float* normed = (float*)malloc(h * sizeof(float));
    rmsnorm(x, g_model->norm.data.data(), normed, h, eps);
    for (int i = 0; i < h; i++) normed[i] = to_bf16(normed[i]);
    float* logits = (float*)malloc(vocab * sizeof(float));
    matmul_transpose_b(normed, g_model->lm_head.data.data(), logits, 1, h, vocab);
    float sc = g_model->logit_softcapping;
    for (int i = 0; i < vocab; i++) logits[i] = tanhf(logits[i] / sc) * sc;
    int result = argmax(logits, vocab);
    free(normed); free(logits);
    return result;
}


// Run chat loop in C (avoids alang register allocator issues with large loops)
void mlx_run_chat() {
    setvbuf(stdout, NULL, _IONBF, 0);  // Disable buffering for chat mode
    printf("\n==========\n  Gemma-4 Interactive Chat (alang CPU engine)\n==========\n");
    
    int h = g_model->hidden_size, nl = g_model->num_layers;
    int mtype = (g_model->num_kv_heads == 1 && nl == 35) ? 0 : 1;
    
    // Allocate history buffer
    long* hist = (long*)malloc(8 * 4096);
    int pos = 0, gen = 0;
    char input[4096];
    
    // Forward BOS
    int last_token = mlx_forward(2, 0);
    pos = 1;
    
    while (1) {
        printf("You> ");
        fflush(stdout);
        
        long len = mlx_read_line(input, 4096);
        if (len < 0) { printf("Bye!\n"); break; }
        if (strcasecmp(input, "quit") == 0 || strcasecmp(input, "exit") == 0) {
            printf("Bye!\n");
            break;
        }
        if (strcasecmp(input, "clear") == 0) {
            mlx_reset_context();
            pos = 0; gen = 0;
            last_token = mlx_forward(2, 0);
            pos = 1;
            continue;
        }
        
        // Tokenize
        int n_tok = 0;
        long* tokens = mlx_tokenize(input, &n_tok);
        if (n_tok <= 0) continue;
        
        // Save old gen before building turn
        int old_gen = gen;
        
        // Build turn tokens
        if (mtype == 0) {
            // E2B: 105(user) 2364(user_role) 108(nl) <tokens> 106(end) 108(nl) 105(model) 4368(model_role) 108(nl)
            hist[gen++] = 105;
            hist[gen++] = 2364;
            hist[gen++] = 108;
            for (int i = 0; i < n_tok; i++) {
                if (i == 0 && tokens[i] == 2) continue; // Skip BOS
                hist[gen++] = tokens[i];
            }
            hist[gen++] = 106;
            hist[gen++] = 108;
            hist[gen++] = 105;
            hist[gen++] = 4368;
            hist[gen++] = 108;
        } else {
            // E4B
            hist[gen++] = 108;
            hist[gen++] = 3689;
            hist[gen++] = 236787;
            hist[gen++] = 236743;
            for (int i = 0; i < n_tok; i++) {
                hist[gen++] = tokens[i];
            }
            hist[gen++] = 107;
            hist[gen++] = 236776;
            hist[gen++] = 236787;
            hist[gen++] = 236743;
        }
        
        // Forward prompt tokens (from old_gen to gen, at positions starting from pos)
        for (int i = old_gen; i < gen; i++) {
            last_token = mlx_forward(hist[i], pos);
            pos++;
        }
        
        // Generate response
        printf("Gemma> ");
        fflush(stdout);
        long start = mlx_get_time_ms();
        int ngen = 0;
        int max_gen = 50;
        
        while (ngen < max_gen) {
            hist[gen++] = last_token;
            ngen++;
            mlx_detokenize(last_token);
            
            if (last_token == 106 || last_token == 1) break;
            
            // Repetition: check consecutive same token
            if (ngen >= 3 && hist[gen-1] == hist[gen-2] && hist[gen-2] == hist[gen-3]) break;
            // Double newline
            if (ngen >= 2 && last_token == 108 && hist[gen-2] == 108) break;
            // Sliding window n-gram repetition: check if last N tokens (N=3..15)
            // match any earlier window of the same size
            {
                int max_check = gen < 15 ? gen : 15;
                for (int n = 3; n <= max_check; n++) {
                    if (gen < n * 2) continue;
                    int match = 1;
                    for (int j = 0; j < n; j++) {
                        if (hist[gen-1-j] != hist[gen-1-j-n]) { match = 0; break; }
                    }
                    if (match) goto chat_stop_gen;
                }
            }
            
            last_token = mlx_forward(last_token, pos);
            pos++;
            continue;
            
        chat_stop_gen:
            break;
        }
        
        long end = mlx_get_time_ms();
        printf(" [%d toks, %ld tok/s]\n", ngen, (end-start) > 0 ? (ngen * 1000 / (end-start)) : 0);
        printf("\n");
        fflush(stdout);
    }
    
    free(hist);
    terminal_cleanup();
}

// Run single prompt in C (avoids alang register allocator issues, has n-gram repetition detection)
void mlx_run_single_prompt(const char* prompt) {
    if (!g_model) return;
    
    // Tokenize prompt
    int n_tok = 0;
    long* tokens = mlx_tokenize(prompt, &n_tok);
    if (n_tok <= 0) { printf("No tokens\n"); return; }
    
    printf("Prompt tokens: %d\n", n_tok);
    printf("Output:\n");
    fflush(stdout);
    
    // Forward prompt tokens
    int pos = 0;
    int last_token = 0;
    for (int i = 0; i < n_tok; i++) {
        last_token = mlx_forward((int)tokens[i], pos);
        pos++;
    }
    
    // Generate response with n-gram repetition detection
    long* hist = (long*)malloc(8 * 256);
    int gen = 0;
    int max_gen = 100;
    int mtype = (g_model->num_kv_heads == 1 && g_model->num_layers == 35) ? 0 : 1;
    
    long start = mlx_get_time_ms();
    
    while (gen < max_gen) {
        hist[gen++] = last_token;
        fprintf(stderr, "TOK[%d]=%d\n", gen-1, last_token);
        mlx_detokenize(last_token);
        
        // Stop on end-of-turn or EOS
        if (last_token == 106 || last_token == 107 || last_token == 1) break;
        
        // Consecutive same token (3+)
        if (gen >= 3 && hist[gen-1] == hist[gen-2] && hist[gen-2] == hist[gen-3]) break;
        
        // Double newline
        if (gen >= 2 && last_token == 108 && hist[gen-2] == 108) break;
        
        // Sliding window n-gram repetition: check if last N tokens (N=3..15)
        // match any earlier window of the same size
        {
            int max_check = gen < 15 ? gen : 15;
            for (int n = 3; n <= max_check; n++) {
                if (gen < n * 2) continue;
                int match = 1;
                for (int j = 0; j < n; j++) {
                    if (hist[gen-1-j] != hist[gen-1-j-n]) { match = 0; break; }
                }
                if (match) { fprintf(stderr, "REP: gen=%d n=%d matched\n", gen, n); goto stop_gen; }
            }
        }
        
        last_token = mlx_forward(last_token, pos);
        pos++;
        continue;
        
    stop_gen:
        break;
    }
    
    long end = mlx_get_time_ms();
    long elapsed = end - start;
    printf("\n[%d toks, %ld tok/s]\n", gen, elapsed > 0 ? (gen * 1000 / elapsed) : 0);
    printf("Done.\n");
    fflush(stdout);
    
    free(hist);
    terminal_cleanup();
}

} // extern "C"
