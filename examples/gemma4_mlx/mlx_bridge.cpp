// The MLX bridge: Gemma 4 E2B and E4B on Apple's GPU, for gemma4_mlx (the
// program of examples/gemma4_cpu/fast/gemma4_fast.al with the forward pass
// here, see gpu_mlx.al) and for chat.py and the tests.  The C interface is
// in mlx_bridge.h.
//
// The forward pass follows Gemma 4 in Hugging Face transformers
// (models/gemma4/modeling_gemma4.py):
//
//   - local (sliding) layers attend to the last sliding_window positions,
//     global (full) layers to all of them;
//   - rotary positions: local layers turn every pair (i, i + hd/2) of a
//     head by pos * theta^(-2i/hd); global layers are "proportional": only
//     the first partial_rotary_factor * hd/2 pairs turn, at the same
//     frequencies theta^(-2i/hd) of the whole head, the others not at all;
//   - q, k and v are RMS-normalized per head (v without a weight) and the
//     attention has no further scale;
//   - the last num_kv_shared_layers layers take their keys and values from
//     the last earlier layer of their kind;
//   - per-layer inputs (PLE): a row of embed_tokens_per_layer for each
//     token, mixed with a projection of the embedding, gate each layer's
//     output;
//   - every layer ends with a multiplication by its layer_scalar; the
//     logits are capped by final_logit_softcapping.
//
// Numbers: the weights stay bf16 as in the file and every matrix product
// takes bf16 vectors (MLX sums in f32), as transformers computes a bf16
// model; the residual stream, the norms, the rotations and the attention
// are f32.  The cache of keys and values is bf16.
//
// Memory: the matrices and the embedding (one copy, also the output
// matrix) are read onto the GPU; the per-layer embedding table, 4.7 GB
// (E2B) or 5.6 GB (E4B), stays in the file and the rows of the tokens are
// read when they are needed.  The vision and audio towers are not read.

#include "mlx_bridge.h"

#include <mlx/mlx.h>

#include <algorithm>
#include <cctype>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

namespace mx = mlx::core;

namespace {

// ---------------------------------------------------------------------------
// A small JSON reader for config.json, generation_config.json and the
// header of the safetensors file.

struct Json {
    enum Kind { Null, Bool, Num, Str, Arr, Obj } kind = Null;
    bool b = false;
    double num = 0;
    std::string str;
    std::vector<Json> arr;
    std::vector<std::pair<std::string, Json>> obj;

    const Json *get(const std::string &key) const {
        if (kind != Obj) return nullptr;
        for (auto &kv : obj)
            if (kv.first == key) return &kv.second;
        return nullptr;
    }
    bool is_num() const { return kind == Num; }
};

class JsonParser {
  public:
    JsonParser(const char *p, const char *end) : p_(p), end_(end) {}

    bool parse(Json &out) {
        if (!value(out, 0)) return false;
        ws();
        return p_ == end_;
    }

  private:
    const char *p_, *end_;

    void ws() {
        while (p_ < end_ && (*p_ == ' ' || *p_ == '\t' || *p_ == '\n' || *p_ == '\r')) p_++;
    }
    bool lit(const char *s) {
        size_t n = strlen(s);
        if ((size_t)(end_ - p_) < n || memcmp(p_, s, n) != 0) return false;
        p_ += n;
        return true;
    }
    static void utf8(std::string &s, unsigned c) {
        if (c < 0x80) {
            s += (char)c;
        } else if (c < 0x800) {
            s += (char)(0xC0 | (c >> 6));
            s += (char)(0x80 | (c & 0x3F));
        } else if (c < 0x10000) {
            s += (char)(0xE0 | (c >> 12));
            s += (char)(0x80 | ((c >> 6) & 0x3F));
            s += (char)(0x80 | (c & 0x3F));
        } else {
            s += (char)(0xF0 | (c >> 18));
            s += (char)(0x80 | ((c >> 12) & 0x3F));
            s += (char)(0x80 | ((c >> 6) & 0x3F));
            s += (char)(0x80 | (c & 0x3F));
        }
    }
    bool hex4(unsigned &c) {
        if (end_ - p_ < 4) return false;
        c = 0;
        for (int i = 0; i < 4; i++) {
            char h = *p_++;
            c <<= 4;
            if (h >= '0' && h <= '9') c |= h - '0';
            else if (h >= 'a' && h <= 'f') c |= h - 'a' + 10;
            else if (h >= 'A' && h <= 'F') c |= h - 'A' + 10;
            else return false;
        }
        return true;
    }
    bool string(std::string &s) {
        if (p_ >= end_ || *p_ != '"') return false;
        p_++;
        while (p_ < end_ && *p_ != '"') {
            char c = *p_++;
            if (c != '\\') {
                s += c;
                continue;
            }
            if (p_ >= end_) return false;
            char e = *p_++;
            switch (e) {
            case '"': s += '"'; break;
            case '\\': s += '\\'; break;
            case '/': s += '/'; break;
            case 'b': s += '\b'; break;
            case 'f': s += '\f'; break;
            case 'n': s += '\n'; break;
            case 'r': s += '\r'; break;
            case 't': s += '\t'; break;
            case 'u': {
                unsigned c1;
                if (!hex4(c1)) return false;
                if (c1 >= 0xD800 && c1 < 0xDC00 && end_ - p_ >= 6 && p_[0] == '\\' && p_[1] == 'u') {
                    p_ += 2;
                    unsigned c2;
                    if (!hex4(c2)) return false;
                    c1 = 0x10000 + ((c1 - 0xD800) << 10) + (c2 - 0xDC00);
                }
                utf8(s, c1);
                break;
            }
            default: return false;
            }
        }
        if (p_ >= end_) return false;
        p_++;
        return true;
    }
    bool value(Json &v, int depth) {
        if (depth > 64) return false;
        ws();
        if (p_ >= end_) return false;
        char c = *p_;
        if (c == '{') {
            p_++;
            v.kind = Json::Obj;
            ws();
            if (p_ < end_ && *p_ == '}') { p_++; return true; }
            for (;;) {
                ws();
                std::string key;
                if (!string(key)) return false;
                ws();
                if (p_ >= end_ || *p_ != ':') return false;
                p_++;
                v.obj.emplace_back(std::move(key), Json());
                if (!value(v.obj.back().second, depth + 1)) return false;
                ws();
                if (p_ < end_ && *p_ == ',') { p_++; continue; }
                if (p_ < end_ && *p_ == '}') { p_++; return true; }
                return false;
            }
        }
        if (c == '[') {
            p_++;
            v.kind = Json::Arr;
            ws();
            if (p_ < end_ && *p_ == ']') { p_++; return true; }
            for (;;) {
                v.arr.emplace_back();
                if (!value(v.arr.back(), depth + 1)) return false;
                ws();
                if (p_ < end_ && *p_ == ',') { p_++; continue; }
                if (p_ < end_ && *p_ == ']') { p_++; return true; }
                return false;
            }
        }
        if (c == '"') {
            v.kind = Json::Str;
            return string(v.str);
        }
        if (lit("true")) { v.kind = Json::Bool; v.b = true; return true; }
        if (lit("false")) { v.kind = Json::Bool; v.b = false; return true; }
        if (lit("null")) { v.kind = Json::Null; return true; }
        // a number
        std::string num;
        while (p_ < end_ && (isdigit((unsigned char)*p_) || *p_ == '-' || *p_ == '+' ||
                             *p_ == '.' || *p_ == 'e' || *p_ == 'E'))
            num += *p_++;
        if (num.empty()) return false;
        char *e = nullptr;
        v.kind = Json::Num;
        v.num = strtod(num.c_str(), &e);
        return e && *e == 0;
    }
};

bool read_file(const std::string &path, std::string &out) {
    FILE *f = fopen(path.c_str(), "rb");
    if (!f) return false;
    char buf[65536];
    size_t n;
    out.clear();
    while ((n = fread(buf, 1, sizeof buf, f)) > 0) out.append(buf, n);
    fclose(f);
    return true;
}

bool read_json(const std::string &path, Json &out) {
    std::string text;
    if (!read_file(path, text)) {
        fprintf(stderr, "gemma4_mlx: cannot read %s: %s\n", path.c_str(), strerror(errno));
        return false;
    }
    if (!JsonParser(text.data(), text.data() + text.size()).parse(out)) {
        fprintf(stderr, "gemma4_mlx: %s is not valid JSON\n", path.c_str());
        return false;
    }
    return true;
}

// ---------------------------------------------------------------------------
// Finding the model's files.

bool is_dir(const std::string &p) {
    struct stat st;
    return stat(p.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}

bool is_file(const std::string &p) {
    struct stat st;
    return stat(p.c_str(), &st) == 0 && S_ISREG(st.st_mode);
}

// The model.safetensors of `arg`: a file, a folder, or a Hugging Face id
// (org/name) in the local cache ($HF_HUB_CACHE, $HF_HOME/hub or
// ~/.cache/huggingface/hub), the snapshot that refs/main names first.
std::string find_model(const std::string &arg) {
    if (is_file(arg)) return arg;
    if (is_dir(arg)) {
        std::string p = arg + "/model.safetensors";
        if (is_file(p)) return p;
        fprintf(stderr, "gemma4_mlx: %s has no model.safetensors\n", arg.c_str());
        return "";
    }
    size_t slash = arg.find('/');
    bool id = !arg.empty() && arg[0] != '/' && arg[0] != '.' && slash != std::string::npos &&
              arg.find('/', slash + 1) == std::string::npos;
    if (id) {
        std::string hub;
        if (const char *c = getenv("HF_HUB_CACHE")) hub = c;
        else if (const char *h = getenv("HF_HOME")) hub = std::string(h) + "/hub";
        else if (const char *home = getenv("HOME")) hub = std::string(home) + "/.cache/huggingface/hub";
        std::string repo = hub + "/models--" + arg.substr(0, slash) + "--" + arg.substr(slash + 1);
        std::string ref;
        if (read_file(repo + "/refs/main", ref)) {
            while (!ref.empty() && (ref.back() == '\n' || ref.back() == '\r')) ref.pop_back();
            std::string p = repo + "/snapshots/" + ref + "/model.safetensors";
            if (is_file(p)) return p;
        }
        if (DIR *d = opendir((repo + "/snapshots").c_str())) {
            std::string found;
            while (struct dirent *e = readdir(d)) {
                if (e->d_name[0] == '.') continue;
                std::string p = repo + "/snapshots/" + e->d_name + "/model.safetensors";
                if (is_file(p)) { found = p; break; }
            }
            closedir(d);
            if (!found.empty()) return found;
        }
        fprintf(stderr,
                "gemma4_mlx: %s is not in the Hugging Face cache (%s)\n"
                "  download it with: hf download %s\n",
                arg.c_str(), hub.c_str(), arg.c_str());
        return "";
    }
    fprintf(stderr, "gemma4_mlx: no model at %s\n", arg.c_str());
    return "";
}

std::string dir_of(const std::string &path) {
    size_t s = path.rfind('/');
    return s == std::string::npos ? std::string(".") : path.substr(0, s);
}

// ---------------------------------------------------------------------------
// The tokenizer: tokenizer_helper.py with Hugging Face's tokenizers, one
// process per bridge, talking over two pipes (see the helper for the
// messages).

#ifndef GM_PYTHON
#define GM_PYTHON "python3"
#endif
#ifndef GM_HELPER
#define GM_HELPER ""
#endif

class Helper {
  public:
    ~Helper() { stop(); }

    bool start(const std::string &tokenizer_json) {
        const char *py = getenv("GEMMA4_MLX_PYTHON");
        if (!py || !*py) py = GM_PYTHON;
        const char *script = getenv("GEMMA4_MLX_HELPER");
        if (!script || !*script) script = GM_HELPER;
        if (!*script) {
            fprintf(stderr, "gemma4_mlx: set GEMMA4_MLX_HELPER to tokenizer_helper.py\n");
            return false;
        }
        int to[2], from[2];
        if (pipe(to) != 0) return false;
        if (pipe(from) != 0) { close(to[0]); close(to[1]); return false; }
        pid_t pid = fork();
        if (pid < 0) return false;
        if (pid == 0) {
            // The helper is not in the terminal's process group, so a
            // Ctrl-C meant for an answer does not reach it.
            setpgid(0, 0);
            signal(SIGINT, SIG_IGN);
            dup2(to[0], 0);
            dup2(from[1], 1);
            close(to[0]); close(to[1]); close(from[0]); close(from[1]);
            execlp(py, py, script, tokenizer_json.c_str(), (char *)nullptr);
            fprintf(stderr, "gemma4_mlx: cannot run %s: %s\n", py, strerror(errno));
            _exit(127);
        }
        close(to[0]);
        close(from[1]);
        pid_ = pid;
        to_ = to[1];
        from_ = from[0];
        uint32_t hello = 0;
        if (!get(&hello, 4) || hello != 0x6b6f7467u) {  // "gtok"
            fprintf(stderr, "gemma4_mlx: the tokenizer helper did not start (%s %s)\n", py, script);
            stop();
            return false;
        }
        return true;
    }

    void stop() {
        if (to_ >= 0) close(to_);
        if (from_ >= 0) close(from_);
        to_ = from_ = -1;
        if (pid_ > 0) waitpid(pid_, nullptr, 0);
        pid_ = -1;
    }

    // Send op with payload; the reply is a 4-byte count and that many
    // items of `item` bytes each.
    bool call(char op, const void *data, uint32_t len, std::string &reply, size_t item) {
        if (to_ < 0) return false;
        char head[5];
        head[0] = op;
        memcpy(head + 1, &len, 4);
        if (!put(head, 5) || !put(data, len)) return fail();
        uint32_t n = 0;
        if (!get(&n, 4)) return fail();
        reply.resize((size_t)n * item);
        if (n && !get(&reply[0], reply.size())) return fail();
        return true;
    }

  private:
    pid_t pid_ = -1;
    int to_ = -1, from_ = -1;

    bool fail() {
        fprintf(stderr, "gemma4_mlx: the tokenizer helper stopped\n");
        stop();
        return false;
    }
    bool put(const void *p, size_t n) {
        const char *c = (const char *)p;
        while (n > 0) {
            ssize_t w = write(to_, c, n);
            if (w < 0 && errno == EINTR) continue;
            if (w <= 0) return false;
            c += w;
            n -= w;
        }
        return true;
    }
    bool get(void *p, size_t n) {
        char *c = (char *)p;
        while (n > 0) {
            ssize_t r = read(from_, c, n);
            if (r < 0 && errno == EINTR) continue;
            if (r <= 0) return false;
            c += r;
            n -= r;
        }
        return true;
    }
};

// ---------------------------------------------------------------------------
// The model.

constexpr int kChunk = 512;  // the most tokens of one pass through the layers

struct Layer {
    bool full = false;        // a global (full attention) layer
    bool shared = false;      // takes its keys and values from layer kv_src
    int kv_src = 0;
    int hd = 0;               // head size
    float scalar = 1.0f;
    mx::array ln_in = mx::array(0.0f), ln_post_attn = mx::array(0.0f);
    mx::array ln_pre_ff = mx::array(0.0f), ln_post_ff = mx::array(0.0f);
    mx::array ln_post_ple = mx::array(0.0f);
    mx::array q_norm = mx::array(0.0f), k_norm = mx::array(0.0f);
    mx::array wq = mx::array(0.0f), wk = mx::array(0.0f), wv = mx::array(0.0f), wo = mx::array(0.0f);
    mx::array gate = mx::array(0.0f), up = mx::array(0.0f), down = mx::array(0.0f);
    mx::array ple_gate = mx::array(0.0f), ple_proj = mx::array(0.0f);
    mx::array kc = mx::array(0.0f), vc = mx::array(0.0f);  // [nkv, max_pos, hd] bf16
};

struct Model {
    int h = 0, nl = 0, nh = 0, nkv = 0, vocab = 0, pd = 0, window = 0, max_pos = 0;
    float eps = 1e-6f, softcap = 0.0f, embed_scale = 1.0f;
    std::vector<Layer> layers;
    mx::array embed = mx::array(0.0f);       // [vocab, h] bf16, also the output matrix
    mx::array final_norm = mx::array(0.0f);
    mx::array ple_model_proj = mx::array(0.0f), ple_norm = mx::array(0.0f);
    mx::array inv_freq_local = mx::array(0.0f), inv_freq_global = mx::array(0.0f);
    std::vector<int64_t> stop_ids;
    int fd = -1;              // the safetensors file, for the per-layer rows
    int64_t ple_offset = 0;   // where embed_tokens_per_layer starts in it
    Helper tok;               // started when it is first needed
    std::string tok_json;     // the tokenizer.json it reads
    bool tok_tried = false;
    std::string file;         // the model.safetensors that was read
    int shared = 0;           // layers that share keys and values
    std::vector<int64_t> answer;  // tokens of the answer being printed
    size_t answer_prefix = 0, answer_read = 0;

    ~Model() {
        if (fd >= 0) close(fd);
    }
};

std::unique_ptr<Model> g_model;

mx::array f32(const mx::array &a) { return mx::astype(a, mx::float32); }
mx::array bf16(const mx::array &a) { return mx::astype(a, mx::bfloat16); }

// x times the transpose of w: w is [out, in] as in the file.
mx::array linear(const mx::array &x, const mx::array &w) {
    return mx::matmul(bf16(x), mx::transpose(w));
}

mx::array rms(const mx::array &x, const mx::array &w, float eps) {
    return mx::fast::rms_norm(x, w, eps);
}

mx::array gelu_tanh(const mx::array &x) {
    auto x3 = x * x * x;
    return 0.5f * x * (1.0f + mx::tanh(0.7978845608028654f * (x + 0.044715f * x3)));
}

// Rotate the heads x [T, heads, hd] by the angles of cos and sin [T, hd/2]:
// pair (i, i + hd/2) turns by angle i.
mx::array rope(const mx::array &x, const mx::array &cs, const mx::array &sn) {
    int T = x.shape(0), H = x.shape(1), hd = x.shape(2), half = hd / 2;
    auto c = mx::reshape(cs, {T, 1, half});
    auto s = mx::reshape(sn, {T, 1, half});
    auto x1 = mx::slice(x, {0, 0, 0}, {T, H, half});
    auto x2 = mx::slice(x, {0, 0, half}, {T, H, hd});
    return mx::concatenate({x1 * c - x2 * s, x2 * c + x1 * s}, 2);
}

// 0 where query t (at pos + t) may see key j (at lo + j), -inf elsewhere.
mx::array attention_mask(int T, int pos, int lo, int L, int window) {
    std::vector<float> m((size_t)T * L);
    for (int t = 0; t < T; t++)
        for (int j = 0; j < L; j++) {
            int q = pos + t, k = lo + j;
            bool ok = k <= q && (window <= 0 || q - k < window);
            m[(size_t)t * L + j] = ok ? 0.0f : -INFINITY;
        }
    return mx::array(m.begin(), {T, L}, mx::float32);
}

const Json *path(const Json &j, std::initializer_list<const char *> keys) {
    const Json *v = &j;
    for (const char *k : keys) {
        v = v->get(k);
        if (!v) return nullptr;
    }
    return v;
}

int num_or(const Json &j, const char *key, int dflt) {
    const Json *v = j.get(key);
    return v && v->is_num() ? (int)v->num : dflt;
}

double dbl_or(const Json *v, double dflt) { return v && v->is_num() ? v->num : dflt; }

float bf16_round(float x) {
    uint32_t u;
    memcpy(&u, &x, 4);
    u = (u + 0x7FFF + ((u >> 16) & 1)) & 0xFFFF0000u;
    memcpy(&x, &u, 4);
    return x;
}

// The frequencies of a head of hd: theta^(-2i/hd) for the first `turned`
// pairs, 0 (no rotation) for the rest.
mx::array inv_freq(int hd, double theta, int turned) {
    std::vector<float> f(hd / 2, 0.0f);
    for (int i = 0; i < turned && i < hd / 2; i++) f[i] = (float)std::pow(theta, -2.0 * i / hd);
    return mx::array(f.begin(), {hd / 2}, mx::float32);
}

bool load(Model &m, const std::string &arg, int max_pos) {
    std::string file = find_model(arg);
    if (file.empty()) return false;
    std::string dir = dir_of(file);

    Json config;
    if (!read_json(dir + "/config.json", config)) return false;
    const Json *tcp = config.get("text_config");
    const Json &tc = tcp ? *tcp : config;
    m.h = num_or(tc, "hidden_size", 0);
    m.nl = num_or(tc, "num_hidden_layers", 0);
    m.nh = num_or(tc, "num_attention_heads", 0);
    m.nkv = num_or(tc, "num_key_value_heads", 0);
    m.vocab = num_or(tc, "vocab_size", 0);
    m.pd = num_or(tc, "hidden_size_per_layer_input", 0);
    m.window = num_or(tc, "sliding_window", 0);
    m.eps = (float)dbl_or(tc.get("rms_norm_eps"), 1e-6);
    m.softcap = (float)dbl_or(tc.get("final_logit_softcapping"), 0.0);
    int hd_local = num_or(tc, "head_dim", 256);
    int hd_global = num_or(tc, "global_head_dim", hd_local);
    int shared = num_or(tc, "num_kv_shared_layers", 0);
    m.shared = shared;
    m.file = file;
    const Json *types = tc.get("layer_types");
    auto flag = [&](const char *k) { const Json *v = tc.get(k); return v && v->kind == Json::Bool && v->b; };
    const Json *gkv = tc.get("num_global_key_value_heads");
    if (!m.h || !m.nl || !m.nh || !m.nkv || !m.vocab || !types || types->kind != Json::Arr ||
        (int)types->arr.size() != m.nl) {
        fprintf(stderr, "gemma4_mlx: %s/config.json is not a Gemma 4 text model's\n", dir.c_str());
        return false;
    }
    if (flag("attention_k_eq_v") || flag("enable_moe_block") || (gkv && gkv->is_num()) ||
        m.nh % m.nkv != 0) {
        fprintf(stderr, "gemma4_mlx: only Gemma 4 E2B and E4B are supported\n");
        return false;
    }
    double theta_local = dbl_or(path(tc, {"rope_parameters", "sliding_attention", "rope_theta"}), 10000.0);
    double theta_global = dbl_or(path(tc, {"rope_parameters", "full_attention", "rope_theta"}), 1000000.0);
    double partial = dbl_or(path(tc, {"rope_parameters", "full_attention", "partial_rotary_factor"}), 1.0);
    m.inv_freq_local = inv_freq(hd_local, theta_local, hd_local / 2);
    m.inv_freq_global = inv_freq(hd_global, theta_global, (int)(partial * hd_global / 2));
    // transformers multiplies the embedding by sqrt(hidden_size) in the
    // model's dtype, so by the bf16 nearest to it
    m.embed_scale = bf16_round(std::sqrt((float)m.h));

    m.stop_ids = {1, 106};
    Json gen;
    if (is_file(dir + "/generation_config.json") && read_json(dir + "/generation_config.json", gen)) {
        if (const Json *e = gen.get("eos_token_id")) {
            m.stop_ids.clear();
            if (e->is_num()) m.stop_ids.push_back((int64_t)e->num);
            for (auto &x : e->arr)
                if (x.is_num()) m.stop_ids.push_back((int64_t)x.num);
        }
    }

    // The per-layer embedding table stays in the file: find its offset.
    m.fd = open(file.c_str(), O_RDONLY);
    if (m.fd < 0) {
        fprintf(stderr, "gemma4_mlx: cannot open %s: %s\n", file.c_str(), strerror(errno));
        return false;
    }
    const std::string lm = "model.language_model.";
    if (m.pd > 0) {
        uint64_t hlen = 0;
        std::string head;
        if (pread(m.fd, &hlen, 8, 0) != 8 || hlen > (1u << 28)) {
            fprintf(stderr, "gemma4_mlx: %s is not a safetensors file\n", file.c_str());
            return false;
        }
        head.resize(hlen);
        if (pread(m.fd, &head[0], hlen, 8) != (ssize_t)hlen) return false;
        Json hdr;
        const Json *t = nullptr;
        if (JsonParser(head.data(), head.data() + head.size()).parse(hdr))
            t = hdr.get(lm + "embed_tokens_per_layer.weight");
        const Json *dt = t ? t->get("dtype") : nullptr;
        const Json *off = t ? t->get("data_offsets") : nullptr;
        const Json *shape = t ? t->get("shape") : nullptr;
        if (!dt || dt->str != "BF16" || !off || off->arr.size() != 2 || !shape ||
            shape->arr.size() != 2 || (int)shape->arr[0].num != m.vocab ||
            (int)shape->arr[1].num != m.nl * m.pd) {
            fprintf(stderr, "gemma4_mlx: no usable embed_tokens_per_layer in %s\n", file.c_str());
            return false;
        }
        m.ple_offset = 8 + (int64_t)hlen + (int64_t)off->arr[0].num;
    }

    auto st = mx::load_safetensors(file, mx::default_stream(mx::Device::cpu));
    auto &w = st.first;
    bool ok = true;
    auto get = [&](const std::string &name) -> mx::array {
        auto it = w.find(lm + name);
        if (it == w.end()) {
            fprintf(stderr, "gemma4_mlx: the model has no %s%s\n", lm.c_str(), name.c_str());
            ok = false;
            return mx::array(0.0f);
        }
        return it->second;
    };
    auto norm = [&](const std::string &name) { return f32(get(name)); };

    std::vector<mx::array> all;
    m.embed = get("embed_tokens.weight");
    m.final_norm = norm("norm.weight");
    all.push_back(m.embed);
    all.push_back(m.final_norm);
    if (m.pd > 0) {
        m.ple_model_proj = get("per_layer_model_projection.weight");
        m.ple_norm = norm("per_layer_projection_norm.weight");
        all.push_back(m.ple_model_proj);
        all.push_back(m.ple_norm);
    }
    int first_shared = m.nl - shared;
    m.layers.resize(m.nl);
    for (int i = 0; i < m.nl && ok; i++) {
        Layer &L = m.layers[i];
        std::string p = "layers." + std::to_string(i) + ".";
        L.full = types->arr[i].str == "full_attention";
        L.hd = L.full ? hd_global : hd_local;
        L.shared = shared > 0 && i >= first_shared;
        L.kv_src = i;
        if (L.shared) {
            L.kv_src = -1;
            for (int j = first_shared - 1; j >= 0; j--)
                if (m.layers[j].full == L.full) { L.kv_src = j; break; }
            if (L.kv_src < 0) {
                fprintf(stderr, "gemma4_mlx: layer %d has no layer to share keys with\n", i);
                return false;
            }
        }
        L.ln_in = norm(p + "input_layernorm.weight");
        L.ln_post_attn = norm(p + "post_attention_layernorm.weight");
        L.ln_pre_ff = norm(p + "pre_feedforward_layernorm.weight");
        L.ln_post_ff = norm(p + "post_feedforward_layernorm.weight");
        L.q_norm = norm(p + "self_attn.q_norm.weight");
        L.wq = get(p + "self_attn.q_proj.weight");
        L.wo = get(p + "self_attn.o_proj.weight");
        L.gate = get(p + "mlp.gate_proj.weight");
        L.up = get(p + "mlp.up_proj.weight");
        L.down = get(p + "mlp.down_proj.weight");
        all.insert(all.end(), {L.ln_in, L.ln_post_attn, L.ln_pre_ff, L.ln_post_ff, L.q_norm,
                               L.wq, L.wo, L.gate, L.up, L.down});
        if (!L.shared) {
            L.k_norm = norm(p + "self_attn.k_norm.weight");
            L.wk = get(p + "self_attn.k_proj.weight");
            L.wv = get(p + "self_attn.v_proj.weight");
            all.insert(all.end(), {L.k_norm, L.wk, L.wv});
        }
        if (m.pd > 0) {
            L.ln_post_ple = norm(p + "post_per_layer_input_norm.weight");
            L.ple_gate = get(p + "per_layer_input_gate.weight");
            L.ple_proj = get(p + "per_layer_projection.weight");
            all.insert(all.end(), {L.ln_post_ple, L.ple_gate, L.ple_proj});
        }
        auto s = get(p + "layer_scalar");
        if (ok) {
            s = f32(s);
            s.eval();
            L.scalar = s.data<float>()[0];
        }
        if (ok && (L.wq.shape(0) != m.nh * L.hd || (!L.shared && L.wk.shape(0) != m.nkv * L.hd))) {
            fprintf(stderr, "gemma4_mlx: layer %d does not have the head size of config.json\n", i);
            return false;
        }
    }
    if (!ok) return false;
    w.clear();  // the arrays we keep hold their own references

    // Read the weights now, a few hundred MB at a time.
    size_t batch = 0;
    std::vector<mx::array> part;
    for (auto &a : all) {
        part.push_back(a);
        batch += a.nbytes();
        if (batch > (512u << 20)) {
            mx::eval(part);
            part.clear();
            batch = 0;
        }
    }
    mx::eval(part);

    m.max_pos = max_pos > 0 ? max_pos : 8192;
    std::vector<mx::array> caches;
    for (auto &L : m.layers) {
        if (L.shared) continue;
        L.kc = mx::zeros({m.nkv, m.max_pos, L.hd}, mx::bfloat16);
        L.vc = mx::zeros({m.nkv, m.max_pos, L.hd}, mx::bfloat16);
        caches.push_back(L.kc);
        caches.push_back(L.vc);
    }
    mx::eval(caches);
    mx::clear_cache();

    m.tok_json = dir + "/tokenizer.json";
    return true;
}

// The per-layer embedding rows of the tokens, times sqrt(pd): [T, nl, pd].
mx::array ple_rows(Model &m, const int64_t *ids, int T) {
    size_t n = (size_t)m.nl * m.pd;
    std::vector<uint16_t> raw(n);
    std::vector<float> out((size_t)T * n);
    float scale = std::sqrt((float)m.pd);
    for (int t = 0; t < T; t++) {
        off_t at = m.ple_offset + (off_t)ids[t] * (off_t)n * 2;
        if (pread(m.fd, raw.data(), n * 2, at) != (ssize_t)(n * 2))
            memset(raw.data(), 0, n * 2);
        float *o = &out[(size_t)t * n];
        for (size_t i = 0; i < n; i++) {
            uint32_t u = (uint32_t)raw[i] << 16;
            float f;
            memcpy(&f, &u, 4);
            o[i] = f * scale;
        }
    }
    return mx::array(out.begin(), {T, m.nl, m.pd}, mx::float32);
}

// The last layer's output (after the final norm) of the tokens ids at
// pos .. pos + T - 1; the caches get their keys and values.
mx::array hidden(Model &m, const int64_t *ids, int T, int pos) {
    std::vector<int32_t> id32(ids, ids + T);
    auto idx = mx::array(id32.begin(), {T}, mx::int32);
    auto x = f32(mx::take(m.embed, idx, 0)) * m.embed_scale;  // [T, h]

    mx::array ple = mx::array(0.0f);
    if (m.pd > 0) {
        auto ctx = f32(linear(x, m.ple_model_proj)) * (1.0f / std::sqrt((float)m.h));
        ctx = rms(mx::reshape(ctx, {T, m.nl, m.pd}), m.ple_norm, m.eps);
        ple = (ctx + ple_rows(m, ids, T)) * (float)M_SQRT1_2;
    }

    // rotations of the positions, for each kind of layer
    auto p = mx::reshape(mx::arange((double)pos, (double)(pos + T), mx::float32), {T, 1});
    auto ang_l = p * mx::reshape(m.inv_freq_local, {1, -1});
    auto ang_g = p * mx::reshape(m.inv_freq_global, {1, -1});
    auto cos_l = mx::cos(ang_l), sin_l = mx::sin(ang_l);
    auto cos_g = mx::cos(ang_g), sin_g = mx::sin(ang_g);

    // the keys each kind of layer sees: [lo, pos + T)
    int lo_l = m.window > 0 ? std::max(0, pos - m.window + 1) : 0;
    int lo_g = 0;
    int end = pos + T;
    std::optional<mx::array> mask_l, mask_g;
    if (T > 1) {
        mask_l = attention_mask(T, pos, lo_l, end - lo_l, m.window);
        mask_g = attention_mask(T, pos, lo_g, end - lo_g, 0);
    }

    int rep = m.nh / m.nkv;
    for (int i = 0; i < m.nl; i++) {
        Layer &L = m.layers[i];
        int hd = L.hd;
        const auto &cs = L.full ? cos_g : cos_l;
        const auto &sn = L.full ? sin_g : sin_l;

        // attention
        auto xn = rms(x, L.ln_in, m.eps);
        auto q = mx::reshape(f32(linear(xn, L.wq)), {T, m.nh, hd});
        q = rope(rms(q, L.q_norm, m.eps), cs, sn);
        if (!L.shared) {
            auto k = mx::reshape(f32(linear(xn, L.wk)), {T, m.nkv, hd});
            auto v = mx::reshape(f32(linear(xn, L.wv)), {T, m.nkv, hd});
            k = rope(rms(k, L.k_norm, m.eps), cs, sn);
            v = mx::fast::rms_norm(v, std::nullopt, m.eps);
            L.kc = mx::slice_update(L.kc, bf16(mx::transpose(k, {1, 0, 2})), {0, pos, 0}, {m.nkv, end, hd});
            L.vc = mx::slice_update(L.vc, bf16(mx::transpose(v, {1, 0, 2})), {0, pos, 0}, {m.nkv, end, hd});
        }
        Layer &S = m.layers[L.kv_src];
        int lo = L.full ? lo_g : lo_l;
        auto K = f32(mx::slice(S.kc, {0, lo, 0}, {m.nkv, end, hd}));  // [nkv, n, hd]
        auto V = f32(mx::slice(S.vc, {0, lo, 0}, {m.nkv, end, hd}));
        // the heads of a key and value head are rep consecutive heads
        auto qg = mx::reshape(mx::transpose(q, {1, 0, 2}), {m.nkv, rep * T, hd});
        auto sc = mx::matmul(qg, mx::transpose(K, {0, 2, 1}));  // [nkv, rep*T, n]
        if (T > 1) {
            int n = end - lo;
            sc = mx::reshape(sc, {m.nkv, rep, T, n}) + (L.full ? *mask_g : *mask_l);
            sc = mx::reshape(sc, {m.nkv, rep * T, n});
        }
        auto att = mx::matmul(mx::softmax(sc, -1, true), V);  // [nkv, rep*T, hd]
        att = mx::reshape(mx::transpose(mx::reshape(att, {m.nh, T, hd}), {1, 0, 2}), {T, m.nh * hd});
        x = x + rms(f32(linear(att, L.wo)), L.ln_post_attn, m.eps);

        // MLP
        xn = rms(x, L.ln_pre_ff, m.eps);
        auto g = gelu_tanh(f32(linear(xn, L.gate))) * f32(linear(xn, L.up));
        x = x + rms(f32(linear(g, L.down)), L.ln_post_ff, m.eps);

        // per-layer input
        if (m.pd > 0) {
            auto pin = mx::reshape(mx::slice(ple, {0, i, 0}, {T, i + 1, m.pd}), {T, m.pd});
            auto gp = gelu_tanh(f32(linear(x, L.ple_gate))) * pin;
            x = x + rms(f32(linear(gp, L.ple_proj)), L.ln_post_ple, m.eps);
        }
        x = x * L.scalar;
    }
    return rms(x, m.final_norm, m.eps);
}

// Logits of the rows of xn [T, h], soft-capped.
mx::array logits(Model &m, const mx::array &xn) {
    auto lg = f32(linear(xn, m.embed));
    if (m.softcap > 0) lg = mx::tanh(lg * (1.0f / m.softcap)) * m.softcap;
    return lg;
}

std::vector<mx::array> cache_arrays(Model &m) {
    std::vector<mx::array> c;
    for (auto &L : m.layers)
        if (!L.shared) {
            c.push_back(L.kc);
            c.push_back(L.vc);
        }
    return c;
}

// The tokenizer's process, started at the first use: gemma4_mlx has its
// own tokenizer (gemma4_fast.al) and never starts it.
Helper *tokenizer(Model &m) {
    if (!m.tok_tried) {
        m.tok_tried = true;
        if (!m.tok.start(m.tok_json)) return nullptr;
    }
    return &m.tok;
}

bool check_tokens(Model &m, const int64_t *ids, int64_t n, int64_t pos) {
    if (n < 1 || pos < 0 || pos + n > m.max_pos) {
        fprintf(stderr, "gemma4_mlx: positions %lld..%lld are outside the cache (%d)\n",
                (long long)pos, (long long)(pos + n - 1), m.max_pos);
        return false;
    }
    for (int64_t i = 0; i < n; i++)
        if (ids[i] < 0 || ids[i] >= m.vocab) {
            fprintf(stderr, "gemma4_mlx: token %lld is outside the vocabulary\n", (long long)ids[i]);
            return false;
        }
    return true;
}

}  // namespace

// ---------------------------------------------------------------------------
// The C interface.

extern "C" {

int64_t gm_load(const char *model, int64_t max_pos) {
    signal(SIGPIPE, SIG_IGN);  // a stopped helper must not end the program
    g_model.reset();
    mx::set_cache_limit((size_t)1 << 30);
    auto m = std::make_unique<Model>();
    try {
        if (!load(*m, model ? model : "", (int)max_pos)) return -1;
    } catch (const std::exception &e) {
        fprintf(stderr, "gemma4_mlx: %s\n", e.what());
        return -1;
    }
    g_model = std::move(m);
    return 0;
}

int64_t gm_unload(void) {
    g_model.reset();
    mx::clear_cache();
    return 0;
}

int64_t gm_max_pos(void) { return g_model ? g_model->max_pos : 0; }

int64_t gm_forward(const int64_t *ids, int64_t n, int64_t pos) {
    if (!g_model || !check_tokens(*g_model, ids, n, pos)) return -1;
    Model &m = *g_model;
    try {
        int64_t next = -1;
        for (int64_t done = 0; done < n;) {
            int T = (int)std::min<int64_t>(kChunk, n - done);
            auto xn = hidden(m, ids + done, T, (int)(pos + done));
            done += T;
            if (done < n) {
                mx::eval(cache_arrays(m));
                continue;
            }
            auto last = mx::slice(xn, {T - 1, 0}, {T, m.h});
            auto best = mx::argmax(logits(m, last), -1);
            auto outs = cache_arrays(m);
            outs.push_back(best);
            mx::eval(outs);
            next = best.data<uint32_t>()[0];
        }
        return next;
    } catch (const std::exception &e) {
        fprintf(stderr, "gemma4_mlx: %s\n", e.what());
        return -1;
    }
}

int64_t gm_forward_rows(const int64_t *ids, int64_t n, int64_t pos, int64_t first, int64_t *out,
                        int64_t *top, float *last) {
    if (!g_model || !check_tokens(*g_model, ids, n, pos)) return -1;
    if (first < 0 || first > n) {
        fprintf(stderr, "gemma4_mlx: no token %lld in a block of %lld\n", (long long)first,
                (long long)n);
        return -1;
    }
    Model &m = *g_model;
    try {
        for (int64_t done = 0; done < n;) {
            int T = (int)std::min<int64_t>(kChunk, n - done);
            auto xn = hidden(m, ids + done, T, (int)(pos + done));
            int64_t from = std::max<int64_t>(first, done);  // the rows wanted here
            if (from >= done + T) {
                mx::eval(cache_arrays(m));
                done += T;
                continue;
            }
            int lo = (int)(from - done);
            auto lg = logits(m, mx::slice(xn, {lo, 0}, {T, m.h}));
            auto best = mx::argmax(lg, -1);
            auto big = mx::max(lg, -1);
            auto outs = cache_arrays(m);
            outs.push_back(best);
            outs.push_back(big);
            if (last && done + T == n) outs.push_back(lg);
            mx::eval(outs);
            const uint32_t *b = best.data<uint32_t>();
            const float *t = big.data<float>();
            for (int i = 0; i < T - lo; i++) {
                out[from + i] = b[i];
                // as gemma4_fast: the f32 logit as a double, times 10^6, cut
                if (top) top[from + i] = (int64_t)((double)t[i] * 1e6);
            }
            if (last && done + T == n) {
                auto row = mx::slice(lg, {T - lo - 1, 0}, {T - lo, m.vocab});
                row.eval();
                memcpy(last, row.data<float>(), (size_t)m.vocab * sizeof(float));
            }
            done += T;
        }
        return 0;
    } catch (const std::exception &e) {
        fprintf(stderr, "gemma4_mlx: %s\n", e.what());
        return -1;
    }
}

int64_t gm_forward_all(const int64_t *ids, int64_t n, int64_t pos, int64_t *out, int64_t *top) {
    return gm_forward_rows(ids, n, pos, 0, out, top, nullptr);
}

int64_t gm_dims(int64_t *out) {
    if (!g_model) return -1;
    Model &m = *g_model;
    int64_t d[8] = {m.nl, m.h, m.nh, m.nkv, m.vocab, m.shared, m.max_pos,
                    (int64_t)(mx::get_active_memory() >> 20)};
    memcpy(out, d, sizeof d);
    return 0;
}

const char *gm_model_file(void) { return g_model ? g_model->file.c_str() : ""; }

int64_t gm_is_stop(int64_t id) {
    if (!g_model) return 0;
    for (int64_t s : g_model->stop_ids)
        if (s == id) return 1;
    return 0;
}

int64_t gm_tokenize(const char *text, int64_t len, int64_t *out, int64_t max) {
    if (!g_model || len < 0 || len > 0x7fffffff) return -1;
    std::string reply;
    Helper *tok = tokenizer(*g_model);
    if (!tok || !tok->call('e', text, (uint32_t)len, reply, 4)) return -1;
    int64_t n = (int64_t)(reply.size() / 4);
    for (int64_t i = 0; i < n && i < max; i++) {
        int32_t v;
        memcpy(&v, &reply[i * 4], 4);
        out[i] = v;
    }
    return n;
}

int64_t gm_token_id(const char *text) {
    if (!g_model) return -1;
    std::string reply;
    Helper *tok = tokenizer(*g_model);
    if (!tok || !tok->call('e', text, (uint32_t)strlen(text), reply, 4) || reply.size() != 4) return -1;
    int32_t v;
    memcpy(&v, reply.data(), 4);
    return v;
}

}  // extern "C"

namespace {

// Decoded text of answer[from..to).
bool decode(Model &m, size_t from, size_t to, std::string &text) {
    std::vector<int32_t> ids(m.answer.begin() + from, m.answer.begin() + to);
    Helper *tok = tokenizer(m);
    return tok && tok->call('d', ids.data(), (uint32_t)(ids.size() * 4), text, 1);
}

int64_t print_bytes(const std::string &s) {
    size_t done = 0;
    while (done < s.size()) {
        ssize_t w = write(1, s.data() + done, s.size() - done);
        if (w < 0 && errno == EINTR) continue;
        if (w <= 0) break;
        done += w;
    }
    return (int64_t)done;
}

bool ends_in_replacement(const std::string &s) {
    return s.size() >= 3 && (unsigned char)s[s.size() - 3] == 0xEF &&
           (unsigned char)s[s.size() - 2] == 0xBF && (unsigned char)s[s.size() - 1] == 0xBD;
}

}  // namespace

extern "C" {

// The text of the answer comes as the difference of two decodings, from
// answer_prefix to answer_read (already printed) and from answer_prefix to
// the end; the new text waits while it ends in U+FFFD, a character whose
// bytes have not all come (the way text-generation-inference streams).
int64_t gm_print_token(int64_t id) {
    if (!g_model) return 0;
    Model &m = *g_model;
    m.answer.push_back(id);
    std::string before, now;
    if (!decode(m, m.answer_prefix, m.answer_read, before) ||
        !decode(m, m.answer_prefix, m.answer.size(), now))
        return 0;
    if (now.size() <= before.size() || ends_in_replacement(now)) return 0;
    m.answer_prefix = m.answer_read;
    m.answer_read = m.answer.size();
    return print_bytes(now.substr(before.size()));
}

int64_t gm_print_end(void) {
    if (!g_model) return 0;
    Model &m = *g_model;
    int64_t n = 0;
    std::string before, now;
    if (m.answer_read < m.answer.size() && decode(m, m.answer_prefix, m.answer_read, before) &&
        decode(m, m.answer_prefix, m.answer.size(), now) && now.size() > before.size())
        n = print_bytes(now.substr(before.size()));
    m.answer.clear();
    m.answer_prefix = m.answer_read = 0;
    return n;
}

}  // extern "C"
