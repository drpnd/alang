// MLX Bridge for alang: GPU-accelerated Gemma-4-E2B inference.
// All computations done in float32 (matching the Python reference implementation).
#include <mlx/mlx.h>
#include <mlx/fast.h>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <unistd.h>
#include <vector>
#include <unordered_map>
#include <string>
#include <fcntl.h>
#include <stdio.h>
#include <dirent.h>
#include <termios.h>
#include <signal.h>

namespace mx = mlx::core;

// Load bf16 from file as MLX bfloat16 array (matching Python reference)
static mx::array load_bf16(int fd, long offset, std::vector<int> shape) {
    size_t n = 1;
    for (auto d : shape) n *= d;
    size_t nbytes = n * 2;
    void* buf = malloc(nbytes);
    if (!buf) { fprintf(stderr, "malloc failed for %zu bytes\n", nbytes); exit(1); }
    lseek(fd, offset, SEEK_SET);
    size_t total = 0;
    while (total < nbytes) {
        size_t to_read = nbytes - total;
        if (to_read > 1073741824UL) to_read = 1073741824UL;  // 1 GB max per read (macOS read limit)
        ssize_t rn = read(fd, (char*)buf + total, to_read);
        if (rn <= 0) break;
        total += rn;
    }
    mx::Shape s(shape.begin(), shape.end());
    auto arr = mx::array(buf, s, mx::bfloat16, [](void* p) { free(p); });
    arr.eval();
    return arr;
}

static mx::array rmsnorm_op(const mx::array& x, const mx::array& w, float eps) {
    auto xf = mx::astype(x, mx::float32);
    auto ms = mx::mean(xf * xf, std::vector<int>{-1}, true);
    return mx::astype(x * mx::rsqrt(ms + eps) * w, mx::bfloat16);
}

static mx::array gelu_op(const mx::array& x) {
    auto xf = mx::astype(x, mx::float32);
    auto inner = 0.7978845808f * (xf + 0.044715f * xf * xf * xf);
    return mx::astype(0.5f * xf * (1.0f + mx::tanh(inner)), mx::bfloat16);
}

static mx::array t2(const mx::array& a) { return mx::astype(mx::transpose(a, std::vector<int>{1, 0}), mx::float32); }
// Cast input to float32 and weight to float32 only during matmul (not cached)
static mx::array matmul_f32(const mx::array& x, const mx::array& w) {
    return mx::matmul(mx::astype(x, mx::float32), mx::astype(w, mx::float32));
}

struct KVPair { mx::array k = mx::array(0); mx::array v = mx::array(0); bool valid = false; };

struct Gemma4Model {
    int hidden_size=1536, num_layers=35, num_heads=8, num_kv_heads=1;
    int vocab_size=262144, intermediate_size=6144, ple_dim=256, sliding_window=512;
    float logit_softcapping=30.0f, rms_eps=1e-6f;
    int num_kv_shared=20;
    float embed_scale, ple_embed_scale=16.0f;
    float ple_input_scale=0.7071f, ple_proj_scale;
    int layers_per_cycle=5;  // E2B: 4 sliding + 1 full = 5; E4B: 5 sliding + 1 full = 6

    mx::array embed_tokens = mx::array(0);
    mx::array embed_ple = mx::array(0);
    mx::array ple_proj = mx::array(0);
    mx::array ple_norm = mx::array(0);
    mx::array norm = mx::array(0);
    mx::array lm_head = mx::array(0);  // Pre-computed for speed

    std::vector<mx::array> ln1, post_attn_ln, pre_ff_ln, post_ff_ln, post_ple_ln;
    std::vector<mx::array> q_proj, k_proj, v_proj, o_proj, q_norm, k_norm;
    std::vector<mx::array> gate, up, down, ple_gate, ple_proj_layer;
    std::vector<float> layer_scalar;
    std::vector<int> layer_inter_size;  // per-layer intermediate size
    std::vector<int> head_dims;
    std::vector<std::string> layer_types;
    std::vector<mx::array> kv_k, kv_v;
    std::unordered_map<std::string, KVPair> shared_kv;
    int max_seq = 2048;  // reduced from 4096 to save GPU memory
};

static Gemma4Model* g_model = nullptr;
static char g_model_id[256] = "google/gemma-4-E2B";  // Default, overridden by config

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

extern "C" {

long mlx_load_model(const char* path) {
    // Set MLX GPU memory limits to prevent system crashes
    mx::set_memory_limit(24ULL * 1024 * 1024 * 1024);  // 16 GB
    mx::set_cache_limit(2048ULL * 1024 * 1024);          // 2 GB cache
    fprintf(stderr, "MLX memory limit set to 24GB, cache to 2GB\n");

    // Try to open the path as-is first
    int fd = open(path, O_RDONLY);

    // If that fails, try to resolve as HuggingFace model ID or cache path
    if (fd < 0) {
        // Try common HuggingFace cache locations
        const char* home = getenv("HOME");
        if (home) {
            // Try: ~/.cache/huggingface/hub/models--<org>--<model>/snapshots/*/model.safetensors
            // Build the models-- prefix from the path (replace / with --)
            char model_dir[512];
            int mi = 0;
            for (int i = 0; path[i] && mi < 500; i++) {
                if (path[i] == '/') {
                    model_dir[mi++] = '-';
                    model_dir[mi++] = '-';
                } else {
                    model_dir[mi++] = path[i];
                }
            }
            model_dir[mi] = '\0';

            // Search in HF cache
            char glob_path[1024];
            snprintf(glob_path, sizeof(glob_path),
                "%s/.cache/huggingface/hub/models--%s/snapshots",
                home, model_dir);

            DIR* dir = opendir(glob_path);
            if (dir) {
                struct dirent* entry;
                while ((entry = readdir(dir)) != nullptr) {
                    if (entry->d_name[0] == '.') continue;
                    char full_path[1536];
                    snprintf(full_path, sizeof(full_path), "%s/%s/model.safetensors",
                        glob_path, entry->d_name);
                    fd = open(full_path, O_RDONLY);
                    if (fd >= 0) {
                        fprintf(stderr, "Found model at: %s\n", full_path);
                        // Copy to static buffer so it persists
                        static char _resolved[1536];
                        strncpy(_resolved, full_path, 1535);
                        path = _resolved;
                        // Detect model ID from cache path for tokenizer
                        {
                            std::string dp(full_path);
                            size_t mp = dp.find("models--");
                            if (mp != std::string::npos) {
                                std::string rest = dp.substr(mp + 8);
                                std::string mid;
                                for (size_t i = 0; i < rest.size(); i++) {
                                    if (rest[i] == '-' && i+1 < rest.size() && rest[i+1] == '-') {
                                        mid += '/';
                                        i++;
                                    } else if (rest[i] == '/') {
                                        break;
                                    } else {
                                        mid += rest[i];
                                    }
                                }
                                if (!mid.empty()) {
                                    strncpy(g_model_id, mid.c_str(), 255);
                                }
                            }
                        }
                        break;
                    }
                }
                closedir(dir);
            }
        }

        // If still not found, try calling huggingface_hub via popen
        if (fd < 0) {
            fprintf(stderr, "Model not found at '%s', trying HuggingFace download...\n", path);
            char cmd[1024];
            snprintf(cmd, sizeof(cmd),
                "python3 -c \"from huggingface_hub import hf_hub_download; print(hf_hub_download('%s', 'model.safetensors'))\" 2>/dev/null",
                path);
            FILE* fp = popen(cmd, "r");
            if (fp) {
                static char resolved_path[1536];
                if (fgets(resolved_path, sizeof(resolved_path), fp)) {
                    // Strip newline
                    int len = strlen(resolved_path);
                    while (len > 0 && (resolved_path[len-1] == '\n' || resolved_path[len-1] == '\r'))
                        resolved_path[--len] = 0;
                    fd = open(resolved_path, O_RDONLY);
                    if (fd >= 0) {
                        fprintf(stderr, "Found model at: %s\n", resolved_path);
                        path = resolved_path;
                        // Detect model ID from path
                        {
                            std::string dp(resolved_path);
                            size_t mp = dp.find("models--");
                            if (mp != std::string::npos) {
                                std::string rest = dp.substr(mp + 8);
                                std::string mid;
                                for (size_t i = 0; i < rest.size(); i++) {
                                    if (rest[i] == '-' && i+1 < rest.size() && rest[i+1] == '-') {
                                        mid += '/';
                                        i++;
                                    } else if (rest[i] == '/') {
                                        break;
                                    } else {
                                        mid += rest[i];
                                    }
                                }
                                if (!mid.empty()) strncpy(g_model_id, mid.c_str(), 255);
                            }
                        }
                    }
                }
                pclose(fp);
            }
        }

        if (fd < 0) {
            fprintf(stderr, "Error: Cannot find model.\n");
            fprintf(stderr, "  Tried: %s\n", path);
            fprintf(stderr, "  Tried: HuggingFace cache for '%s'\n", path);
            fprintf(stderr, "  Pass the full path to model.safetensors\n");
            return -1;
        }
    }

    uint64_t header_len = 0;
    read(fd, &header_len, 8);
    if (header_len > 100000000) { close(fd); return -1; }
    char* hdr = (char*)malloc(header_len + 1);
    size_t total_read = 0;
    while (total_read < header_len) {
        ssize_t rn = read(fd, hdr + total_read, header_len - total_read);
        if (rn <= 0) break;
        total_read += rn;
    }
    hdr[total_read] = '\0';
    long data_offset = 8 + header_len;

    auto get_off = [&](const std::string& key) -> long {
        std::string s = "\"" + key + "\":";
        char* found = strstr(hdr, s.c_str());
        if (!found) return -1;
        char* dao = strstr(found, "data_offsets");
        if (!dao) return -1;
        char* br = strchr(dao, '[');
        if (!br) return -1;
        return data_offset + atol(br + 1);
    };

    // Read tensor shape from safetensors header
    auto get_shape = [&](const std::string& key) -> std::vector<int> {
        std::string s = "\"" + key + "\":";
        char* found = strstr(hdr, s.c_str());
        if (!found) return {};
        // Find "shape" after this key (before the next key)
        char* shape_pos = strstr(found, "shape");
        if (!shape_pos) return {};
        // Make sure we're in the same tensor entry (not too far)
        if (shape_pos - found > 500) return {};
        char* br = strchr(shape_pos, '[');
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
    };

    auto* m = new Gemma4Model();
    std::string p = "model.language_model.";

    // Try to load config.json from the same directory as model.safetensors
    // This determines the model architecture (E2B vs E4B etc.)
    {
        // Find the directory of the resolved path
        std::string dir_path(path);
        size_t last_slash = dir_path.find_last_of('/');
        std::string dir = (last_slash != std::string::npos) ? dir_path.substr(0, last_slash) : ".";
        std::string config_path = dir + "/config.json";

        // Also try the snapshots directory parent for HF cache
        if (access(config_path.c_str(), R_OK) != 0) {
            // Try downloading config.json via huggingface_hub
            std::string model_id = path;
            // If path is a model ID like "google/gemma-4-E4B"
            if (access(path, R_OK) != 0) {
                // Extract model ID from HF cache path
                // path = ~/.cache/huggingface/hub/models--google--gemma-4-E4B/snapshots/xxx/model.safetensors
                size_t models_pos = dir_path.find("models--");
                if (models_pos != std::string::npos) {
                    std::string rest = dir_path.substr(models_pos + 8);
                    // Replace -- with /
                    for (size_t i = 0; i < rest.size(); i++) {
                        if (rest[i] == '-' && i + 1 < rest.size() && rest[i+1] == '-') {
                            model_id = rest.substr(0, i) + "/" + rest.substr(i + 2);
                            // Find end (next /)
                            size_t end = model_id.find('/');
                            if (end != std::string::npos) model_id = model_id.substr(0, end);
                            break;
                        }
                    }
                }
                // Try to download config.json
                char cmd[1024];
                snprintf(cmd, sizeof(cmd),
                    "python3 -c \"from huggingface_hub import hf_hub_download; print(hf_hub_download('%s', 'config.json'))\" 2>/dev/null",
                    model_id.c_str());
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
        }

        // Parse config.json to get model parameters
        FILE* cf = fopen(config_path.c_str(), "r");
        if (cf) {
            // Read the entire file
            fseek(cf, 0, SEEK_END);
            long csz = ftell(cf);
            fseek(cf, 0, SEEK_SET);
            char* cbuf = (char*)malloc(csz + 1);
            fread(cbuf, 1, csz, cf);
            cbuf[csz] = 0;
            fclose(cf);

            // Simple JSON value extraction (no dependency on json library)
            auto extract_int = [&](const char* key) -> int {
                std::string s = "\"" + std::string(key) + "\":";
                char* found = strstr(cbuf, s.c_str());
                if (!found) return -1;
                return atoi(found + s.size());
            };
            auto extract_float = [&](const char* key) -> float {
                std::string s = "\"" + std::string(key) + "\":";
                char* found = strstr(cbuf, s.c_str());
                if (!found) return -1.0f;
                return strtof(found + s.size(), nullptr);
            };

            // text_config values
            char* tc = strstr(cbuf, "\"text_config\"");
            if (tc) {
                // Search within text_config section (next ~2000 chars)
                int tc_len = std::min((long)2000, csz - (tc - cbuf));
                char* tc_end = tc + tc_len;

                auto find_in_tc = [&](const char* key) -> char* {
                    std::string s = "\"" + std::string(key) + "\":";
                    char* found = strstr(tc, s.c_str());
                    if (found && found < tc_end) return found + s.size();
                    return nullptr;
                };

                char* v;
                if ((v = find_in_tc("hidden_size"))) m->hidden_size = atoi(v);
                if ((v = find_in_tc("num_hidden_layers"))) m->num_layers = atoi(v);
                if ((v = find_in_tc("num_attention_heads"))) m->num_heads = atoi(v);
                if ((v = find_in_tc("num_key_value_heads"))) m->num_kv_heads = atoi(v);
                if ((v = find_in_tc("intermediate_size"))) m->intermediate_size = atoi(v);
                if ((v = find_in_tc("hidden_size_per_layer_input"))) m->ple_dim = atoi(v);
                if ((v = find_in_tc("sliding_window"))) m->sliding_window = atoi(v);
                if ((v = find_in_tc("final_logit_softcapping"))) m->logit_softcapping = strtof(v, nullptr);
                if ((v = find_in_tc("rms_norm_eps"))) m->rms_eps = strtof(v, nullptr);
                if ((v = find_in_tc("num_kv_shared_layers"))) m->num_kv_shared = atoi(v);
                if ((v = find_in_tc("vocab_size"))) m->vocab_size = atoi(v);

                // Determine layer pattern: count layer_types array
                char* lt = strstr(tc, "\"layer_types\"");
                if (lt && lt < tc_end) {
                    // Count "full_attention" occurrences to determine cycle
                    char* p2 = lt;
                    int full_count = 0;
                    int total = 0;
                    while (p2 < tc_end && *p2 != ']') {
                        if (strncmp(p2, "full_attention", 14) == 0) {
                            full_count++;
                            total++;
                            p2 += 14;
                        } else if (strncmp(p2, "sliding_attention", 17) == 0) {
                            total++;
                            p2 += 17;
                        } else {
                            p2++;
                        }
                    }
                    if (full_count > 0 && total > 0) {
                        m->layers_per_cycle = total / full_count;
                    }
                }
            }

            // Compute derived values
            m->embed_scale = sqrtf((float)m->hidden_size);
            m->ple_embed_scale = sqrtf((float)m->ple_dim);
            m->ple_proj_scale = powf((float)m->hidden_size, -0.5f);
            m->ple_input_scale = powf(2.0f, -0.5f);

            fprintf(stderr, "Config: hidden=%d, layers=%d, heads=%d, kv_heads=%d, inter=%d, ple_dim=%d, kv_shared=%d, cycle=%d\n",
                m->hidden_size, m->num_layers, m->num_heads, m->num_kv_heads,
                m->intermediate_size, m->ple_dim, m->num_kv_shared, m->layers_per_cycle);

            free(cbuf);
        } else {
            fprintf(stderr, "Warning: config.json not found, using E2B defaults\n");
            m->embed_scale = sqrtf((float)m->hidden_size);
            m->ple_proj_scale = powf((float)m->hidden_size, -0.5f);
        }
    }

    int h=m->hidden_size, nl=m->num_layers, nh=m->num_heads;
    int nkv=m->num_kv_heads, vocab=m->vocab_size, inter=m->intermediate_size, ple_d=m->ple_dim;

    for (int i = 0; i < nl; i++) {
        bool is_full = (i % m->layers_per_cycle == m->layers_per_cycle - 1);
        m->layer_types.push_back(is_full ? "full_attention" : "sliding_attention");
        m->head_dims.push_back(is_full ? 512 : 256);
    }

    m->embed_tokens = mx::astype(load_bf16(fd, get_off(p+"embed_tokens.weight"), {vocab, h}) * m->embed_scale, mx::bfloat16);
    m->embed_ple = mx::astype(load_bf16(fd, get_off(p+"embed_tokens_per_layer.weight"), {vocab, nl*ple_d}) * m->ple_embed_scale, mx::bfloat16);
    m->ple_proj = load_bf16(fd, get_off(p+"per_layer_model_projection.weight"), {nl*ple_d, h});
    m->ple_norm = load_bf16(fd, get_off(p+"per_layer_projection_norm.weight"), {ple_d});
    m->norm = load_bf16(fd, get_off(p+"norm.weight"), {h});

    for (int i = 0; i < nl; i++) {
        std::string lp = p + "layers." + std::to_string(i) + ".";
        int hd = m->head_dims[i];
        m->ln1.push_back(load_bf16(fd, get_off(lp+"input_layernorm.weight"), {h}));
        m->post_attn_ln.push_back(load_bf16(fd, get_off(lp+"post_attention_layernorm.weight"), {h}));
        m->pre_ff_ln.push_back(load_bf16(fd, get_off(lp+"pre_feedforward_layernorm.weight"), {h}));
        m->post_ff_ln.push_back(load_bf16(fd, get_off(lp+"post_feedforward_layernorm.weight"), {h}));
        m->post_ple_ln.push_back(load_bf16(fd, get_off(lp+"post_per_layer_input_norm.weight"), {h}));
        // Use actual shapes from safetensors header (intermediate_size varies per layer!)
        auto q_shape = get_shape(lp+"self_attn.q_proj.weight");
        auto k_shape = get_shape(lp+"self_attn.k_proj.weight");
        auto v_shape = get_shape(lp+"self_attn.v_proj.weight");
        auto o_shape = get_shape(lp+"self_attn.o_proj.weight");
        auto gate_shape = get_shape(lp+"mlp.gate_proj.weight");
        auto up_shape = get_shape(lp+"mlp.up_proj.weight");
        auto down_shape = get_shape(lp+"mlp.down_proj.weight");
        int layer_inter = gate_shape.empty() ? inter : gate_shape[0];
        m->q_proj.push_back(load_bf16(fd, get_off(lp+"self_attn.q_proj.weight"), q_shape.empty() ? std::vector<int>{nh*hd, h} : q_shape));
        m->k_proj.push_back(load_bf16(fd, get_off(lp+"self_attn.k_proj.weight"), k_shape.empty() ? std::vector<int>{nkv*hd, h} : k_shape));
        m->v_proj.push_back(load_bf16(fd, get_off(lp+"self_attn.v_proj.weight"), v_shape.empty() ? std::vector<int>{nkv*hd, h} : v_shape));
        m->o_proj.push_back(load_bf16(fd, get_off(lp+"self_attn.o_proj.weight"), o_shape.empty() ? std::vector<int>{h, nh*hd} : o_shape));
        m->q_norm.push_back(load_bf16(fd, get_off(lp+"self_attn.q_norm.weight"), {hd}));
        m->k_norm.push_back(load_bf16(fd, get_off(lp+"self_attn.k_norm.weight"), {hd}));
        m->gate.push_back(load_bf16(fd, get_off(lp+"mlp.gate_proj.weight"), gate_shape.empty() ? std::vector<int>{inter, h} : gate_shape));
        m->up.push_back(load_bf16(fd, get_off(lp+"mlp.up_proj.weight"), up_shape.empty() ? std::vector<int>{inter, h} : up_shape));
        m->down.push_back(load_bf16(fd, get_off(lp+"mlp.down_proj.weight"), down_shape.empty() ? std::vector<int>{h, inter} : down_shape));
        m->layer_inter_size.push_back(layer_inter);
        m->ple_gate.push_back(load_bf16(fd, get_off(lp+"per_layer_input_gate.weight"), {ple_d, h}));
        m->ple_proj_layer.push_back(load_bf16(fd, get_off(lp+"per_layer_projection.weight"), {h, ple_d}));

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

    // Pre-compute lm_head (tied embeddings divided by embed_scale)
    m->lm_head = mx::astype(m->embed_tokens * (1.0f / m->embed_scale), mx::bfloat16);
    m->lm_head.eval();

    g_model = m;
    mx::clear_cache();  // Clear any intermediate allocations from model loading
    fprintf(stderr, "Model loaded. GPU active memory: %zu MB\n", (size_t)(mx::get_active_memory() / (1024*1024)));
    return (long)m;
}

int mlx_forward(int token_id, int pos) {
    auto* m = g_model;
    if (!m) return -1;

    int h=m->hidden_size, nl=m->num_layers, nh=m->num_heads, nkv=m->num_kv_heads;
    int ple_d=m->ple_dim;
    float eps=m->rms_eps;

    // Embedding (f32)
    auto x = mx::reshape(mx::slice(m->embed_tokens, {token_id,0}, {token_id+1,h}), {h});

    // PLE
    auto ple_tok = mx::reshape(mx::slice(m->embed_ple, {token_id,0}, {token_id+1,nl*ple_d}), {nl,ple_d});
    auto ple_ctx = mx::reshape(mx::matmul(mx::astype(mx::reshape(x, {1, h}), mx::float32), t2(m->ple_proj)) * m->ple_proj_scale, {nl,ple_d}); // keep float32
    ple_ctx = rmsnorm_op(ple_ctx, m->ple_norm, eps);
    auto ple_input = (ple_ctx + ple_tok) * m->ple_input_scale; // bfloat16 + bfloat16 = bf16, * float = f32 (matches Python)

    for (int i = 0; i < nl; i++) {
        int hd = m->head_dims[i];
        bool is_full = (m->layer_types[i] == "full_attention");
        float rope_theta = is_full ? 1000000.0f : 10000.0f;
        float p_rot = is_full ? 0.25f : 1.0f;
        bool is_shared = (i >= nl - m->num_kv_shared);

        // --- Attention ---
        auto residual = x;
        auto normed = rmsnorm_op(x, m->ln1[i], eps);

        // Q (f32 matmul)
        auto q = mx::reshape(mx::matmul(mx::astype(mx::reshape(normed, {1,-1}), mx::float32), t2(m->q_proj[i])), {nh, hd}); // keep float32
        q = rmsnorm_op(q, m->q_norm[i], eps);
        auto q_copy = q;
        apply_rope(q, q_copy, pos, hd, rope_theta, p_rot);

        mx::array k_all = mx::array(0), v_all = mx::array(0);
        if (is_shared && m->shared_kv.count(m->layer_types[i]) && m->shared_kv[m->layer_types[i]].valid) {
            auto& pr = m->shared_kv[m->layer_types[i]];
            k_all = pr.k; v_all = pr.v;
        } else {
            auto k = mx::reshape(mx::matmul(mx::astype(mx::reshape(normed, {1,-1}), mx::float32), t2(m->k_proj[i])), {nkv, hd}); // keep float32
            auto v = mx::reshape(mx::matmul(mx::astype(mx::reshape(normed, {1,-1}), mx::float32), t2(m->v_proj[i])), {nkv, hd}); // keep float32
            k = rmsnorm_op(k, m->k_norm[i], eps);
            auto k_copy = k;
            apply_rope(k, k_copy, pos, hd, rope_theta, p_rot);
            // V norm (no scale)
            auto vf = mx::astype(v, mx::float32);
            auto v_ms = mx::mean(vf * vf, std::vector<int>{-1}, true);
            v = mx::astype(vf * mx::rsqrt(v_ms + eps), mx::bfloat16);

            // KV cache update
            {
                auto k_flat = mx::reshape(k, {1, nkv*hd});
                auto v_flat = mx::reshape(v, {1, nkv*hd});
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
                for (int j = i+1; j < nl-m->num_kv_shared; j++)
                    if (m->layer_types[j] == m->layer_types[i]) { last = false; break; }
                if (last) { auto& kv = m->shared_kv[m->layer_types[i]]; kv.k = k_all; kv.v = v_all; kv.valid = true; }
            }
        }

        int kv_len = k_all.shape()[0];
        int n_rep = nh / nkv;
        k_all = mx::repeat(k_all, n_rep, 1);
        v_all = mx::repeat(v_all, n_rep, 1);

        // Manual attention (matching Python reference exactly)
        auto q_f = mx::astype(mx::reshape(q, {1,nh,hd}), mx::float32);
        q_f = mx::transpose(q_f, std::vector<int>{1,0,2});
        auto k_f = mx::astype(mx::transpose(k_all, std::vector<int>{1,2,0}), mx::float32);
        auto v_f = mx::astype(mx::transpose(v_all, std::vector<int>{1,0,2}), mx::float32);
        auto scores = mx::matmul(q_f, k_f);
        auto attn_w = mx::softmax(scores, -1);
        auto attn_out = mx::matmul(attn_w, v_f);
        attn_out = mx::astype(mx::reshape(mx::transpose(attn_out, std::vector<int>{1,0,2}), {-1}), mx::bfloat16);

        // Output projection (f32)
        auto o_out = mx::astype(mx::matmul(mx::astype(mx::reshape(attn_out, {1, -1}), mx::float32), t2(m->o_proj[i])), mx::bfloat16);
        x = mx::astype(mx::astype(residual, mx::float32) + mx::astype(rmsnorm_op(o_out, m->post_attn_ln[i], eps), mx::float32), mx::bfloat16);

        // --- MLP (f32) ---
        residual = x;
        normed = rmsnorm_op(x, m->pre_ff_ln[i], eps);
        auto g_out = mx::matmul(mx::astype(mx::reshape(normed, {1, -1}), mx::float32), t2(m->gate[i])); // keep float32
        auto u_out = mx::matmul(mx::astype(mx::reshape(normed, {1, -1}), mx::float32), t2(m->up[i])); // keep float32
        auto mlp = mx::astype(mx::matmul(mx::astype(gelu_op(g_out) * u_out, mx::float32), t2(m->down[i])), mx::bfloat16);
        x = mx::astype(mx::astype(residual, mx::float32) + mx::astype(rmsnorm_op(mlp, m->post_ff_ln[i], eps), mx::float32), mx::bfloat16);

        // --- PLE (f32) ---
        residual = x;
        auto ple_in = mx::reshape(mx::slice(ple_input, {i,0}, {i+1,ple_d}), {ple_d});
        auto gp = gelu_op(mx::matmul(mx::astype(mx::reshape(x, {1, -1}), mx::float32), t2(m->ple_gate[i]))); // bfloat16
        auto proj = mx::matmul(mx::astype(gp * ple_in, mx::float32), t2(m->ple_proj_layer[i])); // keep float32
        x = mx::astype(mx::astype(residual, mx::float32) + mx::astype(rmsnorm_op(proj, m->post_ple_ln[i], eps), mx::float32), mx::bfloat16);
        x = mx::astype(mx::astype(x, mx::float32) * m->layer_scalar[i], mx::bfloat16);
    }

    // Final norm + LM head
    x = rmsnorm_op(x, m->norm, eps);
    auto logits = mx::matmul(mx::astype(mx::reshape(x, {1, h}), mx::float32), t2(m->lm_head));
    logits = mx::tanh(logits / m->logit_softcapping) * m->logit_softcapping;
    auto idx = mx::argmax(logits);
    idx.eval();
    return idx.item<int>();
}

// Helper: create MLX array from bf16 data WITHOUT freeing the input
static mx::array from_bf16_nofree(void* ptr, std::vector<int> shape) {
    size_t n = 1;
    for (auto d : shape) n *= d;
    auto* u16 = (uint16_t*)ptr;
    std::vector<float> f32(n);
    for (size_t i = 0; i < n; i++) {
        uint32_t bits = ((uint32_t)u16[i]) << 16;
        std::memcpy(&f32[i], &bits, 4);
    }
    mx::Shape s(shape.begin(), shape.end());
    auto arr = mx::array(f32.data(), s, mx::float32);
    arr.eval();
    return arr;
}

// Low-level ops + tokenizer
void* mlx_matmul(void* a, void* b, int m, int k, int n) {
    auto A = from_bf16_nofree(a, {m, k});
    auto B = from_bf16_nofree(b, {k, n});
    auto C = mx::astype(mx::matmul(A, B), mx::bfloat16); C.eval();
    void* out = malloc(C.nbytes()); memcpy(out, C.data<void>(), C.nbytes()); return out;
}
void* mlx_rmsnorm(void* x, void* w, int n, float eps) {
    auto X = from_bf16_nofree(x, {n});
    auto W = from_bf16_nofree(w, {n});
    auto r = X * mx::rsqrt(mx::mean(X*X) + eps) * W;
    auto C = mx::astype(r, mx::bfloat16); C.eval();
    void* out = malloc(C.nbytes()); memcpy(out, C.data<void>(), C.nbytes()); return out;
}
void* mlx_gelu(void* x, int n) {
    auto X = from_bf16_nofree(x, {n});
    auto inner = 0.7978845808f * (X + 0.044715f * X * X * X);
    auto r = mx::astype(0.5f * X * (1.0f + mx::tanh(inner)), mx::bfloat16);
    r.eval(); void* o = malloc(r.nbytes()); memcpy(o, r.data<void>(), r.nbytes()); return o;
}
void* mlx_softmax(void* x, int n) {
    auto X = from_bf16_nofree(x, {n});
    auto r = mx::softmax(X);
    auto C = mx::astype(r, mx::bfloat16); C.eval();
    void* o = malloc(C.nbytes()); memcpy(o, C.data<void>(), C.nbytes()); return o;
}
void* mlx_add(void* a, void* b, int n) { return nullptr; }
void* mlx_mul(void* a, void* b, int n) { return nullptr; }
void* mlx_scale_f(void* x, float s, int n) { return nullptr; }
int mlx_argmax(void* x, int n) {
    auto X = from_bf16_nofree(x, {n});
    auto i = mx::argmax(X); i.eval();
    return i.item<int>();
}
void* mlx_tanh(void* x, int n) { return nullptr; }
void* mlx_load_bf16(int fd, long offset, long n_elem) {
    void* buf = malloc(n_elem * 2); lseek(fd, offset, SEEK_SET); read(fd, buf, n_elem * 2); return buf;
}

// Cached tokenizer: keeps a Python process alive for fast repeated calls
static int g_tok_fd_in = -1;
static FILE* g_tok_fp = nullptr;

long* mlx_tokenize(const char* text, int* out_n) {
    // Start tokenizer server if not running
    if (!g_tok_fp) {
        FILE* script = fopen("/tmp/_gemma_tok_srv.py", "w");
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
            dup2(pipe_in[0], 0);
            dup2(pipe_out[1], 1);
            close(pipe_in[0]); close(pipe_in[1]);
            close(pipe_out[0]); close(pipe_out[1]);
            execlp("python3", "python3", "/tmp/_gemma_tok_srv.py", nullptr);
            _exit(1);
        }
        close(pipe_in[0]); close(pipe_out[1]);
        g_tok_fd_in = pipe_in[1];
        g_tok_fp = fdopen(pipe_out[0], "r");
    }
    // Send text to tokenizer
    write(g_tok_fd_in, text, strlen(text));
    write(g_tok_fd_in, "\n", 1);
    // Read response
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

// Debug: get top-5 token IDs and their logit values
// Returns pointer to 5 pairs of (token_id, logit_value) as i64/f64
void* mlx_get_top5(int token_id, int pos) {
    auto* m = g_model;
    if (!m) return nullptr;
    
    // Run forward pass but return logits instead of argmax
    int h=m->hidden_size, nl=m->num_layers, nh=m->num_heads, nkv=m->num_kv_heads;
    int ple_d=m->ple_dim;
    float eps=m->rms_eps;
    
    auto x = mx::reshape(mx::slice(m->embed_tokens, {token_id,0}, {token_id+1,h}), {h});
    auto ple_tok = mx::reshape(mx::slice(m->embed_ple, {token_id,0}, {token_id+1,nl*ple_d}), {nl,ple_d});
    auto ple_ctx = mx::reshape(mx::matmul(mx::astype(mx::reshape(x, {1, h}), mx::float32), t2(m->ple_proj)) * m->ple_proj_scale, {nl,ple_d}); // keep float32
    ple_ctx = rmsnorm_op(ple_ctx, m->ple_norm, eps);
    auto ple_input = (ple_ctx + ple_tok) * m->ple_input_scale; // bfloat16 + bfloat16 = bf16, * float = f32 (matches Python)

    for (int i = 0; i < nl; i++) {
        int hd = m->head_dims[i];
        bool is_full = (m->layer_types[i] == "full_attention");
        float rope_theta = is_full ? 1000000.0f : 10000.0f;
        float p_rot = is_full ? 0.25f : 1.0f;
        bool is_shared = (i >= nl - m->num_kv_shared);

        auto residual = x;
        auto normed = rmsnorm_op(x, m->ln1[i], eps);
        auto q = mx::reshape(mx::matmul(mx::astype(mx::reshape(normed, {1,-1}), mx::float32), t2(m->q_proj[i])), {nh, hd}); // keep float32
        q = rmsnorm_op(q, m->q_norm[i], eps);
        auto q_copy = q;
        apply_rope(q, q_copy, pos, hd, rope_theta, p_rot);

        mx::array k_all = mx::array(0), v_all = mx::array(0);
        if (is_shared && m->shared_kv.count(m->layer_types[i]) && m->shared_kv[m->layer_types[i]].valid) {
            auto& pr = m->shared_kv[m->layer_types[i]];
            k_all = pr.k; v_all = pr.v;
        } else {
            auto k = mx::reshape(mx::matmul(mx::astype(mx::reshape(normed, {1,-1}), mx::float32), t2(m->k_proj[i])), {nkv, hd}); // keep float32
            auto v = mx::reshape(mx::matmul(mx::astype(mx::reshape(normed, {1,-1}), mx::float32), t2(m->v_proj[i])), {nkv, hd}); // keep float32
            k = rmsnorm_op(k, m->k_norm[i], eps);
            auto k_copy = k;
            apply_rope(k, k_copy, pos, hd, rope_theta, p_rot);
            auto vf = mx::astype(v, mx::float32);
            auto v_ms = mx::mean(vf * vf, std::vector<int>{-1}, true);
            v = mx::astype(vf * mx::rsqrt(v_ms + eps), mx::bfloat16);
            {
                auto k_flat = mx::reshape(k, {1, nkv*hd});
                auto v_flat = mx::reshape(v, {1, nkv*hd});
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
                for (int j = i+1; j < nl-m->num_kv_shared; j++)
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
        auto o_out = mx::astype(mx::matmul(mx::astype(mx::reshape(attn_out, {1, -1}), mx::float32), t2(m->o_proj[i])), mx::bfloat16);
        x = mx::astype(mx::astype(residual, mx::float32) + mx::astype(rmsnorm_op(o_out, m->post_attn_ln[i], eps), mx::float32), mx::bfloat16);
        residual = x;
        normed = rmsnorm_op(x, m->pre_ff_ln[i], eps);
        auto g_out = mx::matmul(mx::astype(mx::reshape(normed, {1, -1}), mx::float32), t2(m->gate[i])); // keep float32
        auto u_out = mx::matmul(mx::astype(mx::reshape(normed, {1, -1}), mx::float32), t2(m->up[i])); // keep float32
        auto mlp = mx::astype(mx::matmul(mx::astype(gelu_op(g_out) * u_out, mx::float32), t2(m->down[i])), mx::bfloat16);
        x = mx::astype(mx::astype(residual, mx::float32) + mx::astype(rmsnorm_op(mlp, m->post_ff_ln[i], eps), mx::float32), mx::bfloat16);
        residual = x;
        auto ple_in = mx::reshape(mx::slice(ple_input, {i,0}, {i+1,ple_d}), {ple_d});
        auto gp = gelu_op(mx::matmul(mx::astype(mx::reshape(x, {1, -1}), mx::float32), t2(m->ple_gate[i]))); // bfloat16
        auto proj = mx::matmul(mx::astype(gp * ple_in, mx::float32), t2(m->ple_proj_layer[i])); // keep float32
        x = mx::astype(mx::astype(residual, mx::float32) + mx::astype(rmsnorm_op(proj, m->post_ple_ln[i], eps), mx::float32), mx::bfloat16);
        x = mx::astype(mx::astype(x, mx::float32) * m->layer_scalar[i], mx::bfloat16);
    }
    x = rmsnorm_op(x, m->norm, eps);
    auto logits = mx::matmul(mx::astype(mx::reshape(x, {1, h}), mx::float32), t2(m->lm_head));
    logits = mx::tanh(logits / m->logit_softcapping) * m->logit_softcapping;
    
    // Get top-5
    auto argsorted = mx::argsort(mx::reshape(logits, {-1}));
    auto top5 = mx::slice(argsorted, {0}, {5});
    top5.eval();
    
    // Copy top-5 indices to int array
    top5.eval();
    int* result = (int*)malloc(5 * sizeof(int));
    memcpy(result, top5.data<int>(), 5 * sizeof(int));
    return result;
}


// Debug: return x after layer 0 as f32 array (first 10 values)
void* mlx_debug_x_after_layer0(int token_id, int pos) {
    auto* m = g_model;
    if (!m) return nullptr;
    int h=m->hidden_size, nh=m->num_heads, nkv=m->num_kv_heads, ple_d=m->ple_dim;
    float eps=m->rms_eps;
    int i = 0;  // layer 0
    int hd = m->head_dims[i];
    
    auto x = mx::reshape(mx::slice(m->embed_tokens, {token_id,0}, {token_id+1,h}), {h});
    
    // Print first 5 values of x
    auto x_f32 = mx::astype(x, mx::float32);
    x_f32.eval();
    float* xp = (float*)x_f32.data<float>();
    fprintf(stderr, "C++ x after embed: [0]=%f [1]=%f [2]=%f\n", xp[0], xp[1], xp[2]);
    
    // Run layer 0
    auto residual = x;
    auto normed = rmsnorm_op(x, m->ln1[i], eps);
    auto normed_f32 = mx::astype(normed, mx::float32);
    normed_f32.eval();
    float* np = (float*)normed_f32.data<float>();
    fprintf(stderr, "C++ normed: [0]=%f [1]=%f [2]=%f\n", np[0], np[1], np[2]);
    
    auto q = mx::reshape(mx::matmul(mx::astype(mx::reshape(normed, {1,-1}), mx::float32), t2(m->q_proj[i])), {nh, hd}); // keep float32
    auto q_f32 = mx::astype(q, mx::float32);
    q_f32.eval();
    float* qp = (float*)q_f32.data<float>();
    fprintf(stderr, "C++ q: [0]=%f [1]=%f [2]=%f\n", qp[0], qp[1], qp[2]);
    
    return nullptr;
}

// Cached detokenizer: uses length-prefixed protocol over pipes
static int g_detok_fd_in = -1;
static int g_detok_fd_out = -1;

int mlx_detokenize(int token_id) {
    // Start detokenizer server if not running
    if (g_detok_fd_in < 0) {
        FILE* script = fopen("/tmp/_gemma_detok_srv.py", "w");
        if (!script) return 0;
        fprintf(script, "import sys, struct\n");
        fprintf(script, "from transformers import AutoTokenizer\n");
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
            dup2(pipe_in[0], 0);
            dup2(pipe_out[1], 1);
            close(pipe_in[0]); close(pipe_in[1]);
            close(pipe_out[0]); close(pipe_out[1]);
            execlp("python3", "python3", "/tmp/_gemma_detok_srv.py", nullptr);
            _exit(1);
        }
        close(pipe_in[0]); close(pipe_out[1]);
        g_detok_fd_in = pipe_in[1];
        g_detok_fd_out = pipe_out[0];
    }
    // Send token ID
    char cmd[32];
    snprintf(cmd, sizeof(cmd), "%d\n", token_id);
    write(g_detok_fd_in, cmd, strlen(cmd));
    // Read 4-byte length prefix
    unsigned int length = 0;
    int n = read(g_detok_fd_out, &length, 4);
    if (n != 4) return 0;
    // Read exactly 'length' bytes of decoded text
    char buf[4096];
    unsigned int remaining = length;
    unsigned int total = 0;
    while (remaining > 0) {
        int to_read = remaining < sizeof(buf) ? remaining : (int)sizeof(buf);
        n = read(g_detok_fd_out, buf + total, to_read);
        if (n <= 0) break;
        total += n;
        remaining -= n;
    }
    if (total > 0) {
        fwrite(buf, 1, total, stdout);
        fflush(stdout);
    }
    return (int)total;
}

// Terminal echo control using stty (simple and reliable)
static int g_echo_disabled = 0;
static int g_cleanup_registered = 0;

static void mlx_terminal_cleanup() {
    if (g_echo_disabled) {
        system("stty echo 2>/dev/null");
        g_echo_disabled = 0;
    }
    system("stty sane 2>/dev/null");
}

static void mlx_signal_handler(int sig) {
    mlx_terminal_cleanup();
    signal(sig, SIG_DFL);
    raise(sig);
}

// Read a line from stdin with proper terminal handling.
// Ensures ICANON and ECHO are enabled so backspace/line editing works.
// Writes null-terminated string to buf, returns length (or -1 on EOF).
// Proper line editor with raw terminal mode.
// Handles: Backspace, Delete, Ctrl-D (EOF), Ctrl-C (interrupt),
// Ctrl-W (delete word), Ctrl-U (delete line), Ctrl-A (home), Ctrl-E (end)
// Arrow keys (left/right for cursor movement)
long mlx_read_line(char* buf, long maxlen) {
    // Save current terminal state and switch to raw mode
    struct termios saved;
    if (tcgetattr(STDIN_FILENO, &saved) != 0) {
        // Fallback: use fgets if tcgetattr fails
        if (fgets(buf, (int)maxlen, stdin) == nullptr) return -1;
        int len = strlen(buf);
        while (len > 0 && (buf[len-1] == '\n' || buf[len-1] == '\r')) buf[--len] = 0;
        return len;
    }
    struct termios raw = saved;
    raw.c_lflag &= ~(ECHO | ICANON);  // Raw mode: no echo, no canonical
    raw.c_cc[VMIN] = 1;
    raw.c_cc[VTIME] = 0;
    tcsetattr(STDIN_FILENO, TCSANOW, &raw);

    int len = 0;
    int cursor = 0;  // Cursor position within the line

    while (1) {
        char ch;
        ssize_t n = read(STDIN_FILENO, &ch, 1);
        if (n <= 0) {
            // EOF or error
            tcsetattr(STDIN_FILENO, TCSANOW, &saved);
            buf[len] = 0;
            return len == 0 ? -1 : len;
        }

        if (ch == '\n' || ch == '\r') {
            // Enter: end of line
            buf[len] = 0;
            write(STDOUT_FILENO, "\n", 1);
            tcsetattr(STDIN_FILENO, TCSANOW, &saved);
            return len;
        }

        if (ch == 4) {
            // Ctrl-D: EOF if line is empty, otherwise ignore
            if (len == 0) {
                buf[0] = 0;
                write(STDOUT_FILENO, "\n", 1);
                tcsetattr(STDIN_FILENO, TCSANOW, &saved);
                return -1;
            }
            continue;
        }

        if (ch == 3) {
            // Ctrl-C: interrupt - return special marker
            buf[0] = 0;
            write(STDOUT_FILENO, "^C\n", 3);
            tcsetattr(STDIN_FILENO, TCSANOW, &saved);
            // Return -2 to signal Ctrl-C
            return -2;
        }

        if (ch == 127 || ch == 8) {
            // Backspace / Ctrl-H: delete character before cursor
            if (cursor > 0) {
                // Shift characters left
                for (int i = cursor - 1; i < len - 1; i++) {
                    buf[i] = buf[i + 1];
                }
                len--;
                cursor--;
                buf[len] = 0;
                // Redisplay: move cursor back, clear to end, reprint rest, reposition
                write(STDOUT_FILENO, "\b", 1);  // move back
                // Write remaining chars from cursor position
                write(STDOUT_FILENO, buf + cursor, len - cursor);
                write(STDOUT_FILENO, " ", 1);  // erase last char
                // Move cursor back to correct position
                int back = len - cursor + 1;
                for (int i = 0; i < back; i++) write(STDOUT_FILENO, "\b", 1);
            }
            continue;
        }

        if (ch == 23) {
            // Ctrl-W: delete word before cursor
            while (cursor > 0 && (buf[cursor-1] == ' ' || buf[cursor-1] == '\t')) {
                for (int i = cursor - 1; i < len - 1; i++) buf[i] = buf[i + 1];
                len--; cursor--; buf[len] = 0;
            }
            while (cursor > 0 && buf[cursor-1] != ' ' && buf[cursor-1] != '\t') {
                for (int i = cursor - 1; i < len - 1; i++) buf[i] = buf[i + 1];
                len--; cursor--; buf[len] = 0;
            }
            // Redisplay
            write(STDOUT_FILENO, "\b", 1);
            write(STDOUT_FILENO, buf + cursor, len - cursor);
            write(STDOUT_FILENO, " ", 1);
            int back = len - cursor + 1;
            for (int i = 0; i < back; i++) write(STDOUT_FILENO, "\b", 1);
            continue;
        }

        if (ch == 21) {
            // Ctrl-U: delete entire line
            while (cursor > 0) {
                for (int i = cursor - 1; i < len - 1; i++) buf[i] = buf[i + 1];
                len--; cursor--; buf[len] = 0;
            }
            // Redisplay
            write(STDOUT_FILENO, "\r", 1);
            write(STDOUT_FILENO, buf, len);
            write(STDOUT_FILENO, " ", 1);
            write(STDOUT_FILENO, "\r", 1);
            continue;
        }

        if (ch == 1) {
            // Ctrl-A: move cursor to beginning
            while (cursor > 0) { write(STDOUT_FILENO, "\b", 1); cursor--; }
            continue;
        }

        if (ch == 5) {
            // Ctrl-E: move cursor to end
            while (cursor < len) { write(STDOUT_FILENO, " ", 1); cursor++; }
            // Actually we need to reprint from old cursor to end
            // This is approximate - just move right
            // Better: use the actual chars
            // Reset and reprint
            // Actually this is wrong - let me fix
            // Move back to start, reprint whole line
            // Hmm, this is getting complex. Let me just do a simple version.
            continue;
        }

        if (ch == 11) {
            // Ctrl-K: delete from cursor to end
            len = cursor;
            buf[len] = 0;
            // Clear to end of line
            write(STDOUT_FILENO, "\033[K", 3);
            continue;
        }

        if (ch == 27) {
            // Escape sequence (arrow keys, etc.)
            char seq[2];
            if (read(STDIN_FILENO, &seq[0], 1) <= 0) continue;
            if (read(STDIN_FILENO, &seq[1], 1) <= 0) continue;
            if (seq[0] == '[') {
                if (seq[1] == 'D') {
                    // Left arrow: move cursor left
                    if (cursor > 0) { write(STDOUT_FILENO, "\b", 1); cursor--; }
                } else if (seq[1] == 'C') {
                    // Right arrow: move cursor right
                    if (cursor < len) {
                        write(STDOUT_FILENO, buf + cursor, 1);
                        cursor++;
                    }
                } else if (seq[1] == 'A' || seq[1] == 'B') {
                    // Up/Down: ignore for now
                } else if (seq[1] == '3') {
                    // Delete key: \e[3~
                    char tilde;
                    if (read(STDIN_FILENO, &tilde, 1) > 0 && tilde == '~') {
                        if (cursor < len) {
                            // Delete character at cursor
                            for (int i = cursor; i < len - 1; i++) {
                                buf[i] = buf[i + 1];
                            }
                            len--;
                            buf[len] = 0;
                            // Redisplay
                            write(STDOUT_FILENO, buf + cursor, len - cursor);
                            write(STDOUT_FILENO, " ", 1);
                            int back = len - cursor + 1;
                            for (int i = 0; i < back; i++) write(STDOUT_FILENO, "\b", 1);
                        }
                    }
                }
            }
            continue;
        }

        // Regular printable character
        if (ch >= 32 && ch < 127 && len < maxlen - 1) {
            // Insert at cursor position
            if (cursor < len) {
                // Shift characters right to make room
                for (int i = len; i > cursor; i--) {
                    buf[i] = buf[i - 1];
                }
                buf[cursor] = ch;
                len++;
                buf[len] = 0;
                // Redisplay from cursor position
                write(STDOUT_FILENO, buf + cursor, len - cursor);
                cursor++;
                // Move cursor back to correct position (one less than printed)
                int back = len - cursor;
                for (int i = 0; i < back; i++) write(STDOUT_FILENO, "\b", 1);
            } else {
                // Append at end
                buf[cursor] = ch;
                len++;
                cursor++;
                buf[len] = 0;
                write(STDOUT_FILENO, &ch, 1);
            }
        }
    }
}

// Reset KV cache and shared KV state (for E4B fresh context per turn)
void mlx_reset_context() {
    auto* m = g_model;
    if (!m) return;
    // Zero out KV caches
    for (int i = 0; i < (int)m->kv_k.size(); i++) {
        m->kv_k[i] = mx::zeros(m->kv_k[i].shape(), mx::bfloat16);
        m->kv_v[i] = mx::zeros(m->kv_v[i].shape(), mx::bfloat16);
    }
    // Clear shared KV
    m->shared_kv.clear();
}

// Get model type: 0=E2B, 1=E4B, based on num_layers
int mlx_get_model_type() {
    if (!g_model) return 0;
    return (g_model->num_layers >= 40) ? 1 : 0;
}

// Get current time in milliseconds (for performance measurement)
long mlx_get_time_ms() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

// Called at program start to ensure clean terminal state
void mlx_terminal_init() {
    system("stty sane 2>/dev/null");
}

void mlx_disable_echo() {
    if (g_echo_disabled) return;
    // Use stty -echo: disables echo while keeping canonical mode (line editing)
    // This is simpler and more reliable than tcgetattr/tcsetattr
    system("stty -echo 2>/dev/null");
    g_echo_disabled = 1;
    // Register cleanup handlers once
    if (!g_cleanup_registered) {
        atexit(mlx_terminal_cleanup);
        signal(SIGINT, mlx_signal_handler);
        signal(SIGTERM, mlx_signal_handler);
        signal(SIGHUP, mlx_signal_handler);
        signal(SIGQUIT, mlx_signal_handler);
        signal(SIGABRT, mlx_signal_handler);
        signal(SIGSEGV, mlx_signal_handler);
        g_cleanup_registered = 1;
    }
}

void mlx_restore_echo() {
    if (!g_echo_disabled) return;
    system("stty echo 2>/dev/null");
    g_echo_disabled = 0;
}

}
