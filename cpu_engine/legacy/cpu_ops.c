// CPU numerical operations for alang inference engine
// These are simple C functions called from alang via builtins
#include <math.h>
#include <string.h>
#include <stdlib.h>

// Matrix multiply: C[m,n] = A[m,k] @ B[k,n] (or B^T if trans_b=1)
void cpu_matmul(const float* A, const float* B, float* C, int m, int k, int n, int trans_b) {
    if (trans_b) {
        // C[m,n] = A[m,k] @ B[n,k]^T
        for (int i = 0; i < m; i++)
            for (int j = 0; j < n; j++) {
                float s = 0;
                for (int l = 0; l < k; l++) s += A[i*k+l] * B[j*k+l];
                C[i*n+j] = s;
            }
    } else {
        for (int i = 0; i < m; i++)
            for (int j = 0; j < n; j++) {
                float s = 0;
                for (int l = 0; l < k; l++) s += A[i*k+l] * B[l*n+j];
                C[i*n+j] = s;
            }
    }
}

// RMSNorm: out[n] = x[n] * rsqrt(mean(x^2)+eps) * w[n]
void cpu_rmsnorm(const float* x, const float* w, float* out, int n, float eps) {
    float ms = 0;
    for (int i = 0; i < n; i++) ms += x[i]*x[i];
    float scale = 1.0f / sqrtf(ms / n + eps);
    for (int i = 0; i < n; i++) out[i] = x[i] * scale * w[i];
}

// GELU (tanh approximation)
void cpu_gelu(const float* x, float* out, int n) {
    for (int i = 0; i < n; i++) {
        float v = x[i];
        float inner = 0.7978845808f * (v + 0.044715f*v*v*v);
        out[i] = 0.5f * v * (1.0f + tanhf(inner));
    }
}

// Softmax in-place
void cpu_softmax(float* x, int n) {
    float mx = x[0];
    for (int i = 1; i < n; i++) if (x[i] > mx) mx = x[i];
    float s = 0;
    for (int i = 0; i < n; i++) { x[i] = expf(x[i]-mx); s += x[i]; }
    for (int i = 0; i < n; i++) x[i] /= s;
}

// Argmax
int cpu_argmax(const float* x, int n) {
    int b = 0;
    for (int i = 1; i < n; i++) if (x[i] > x[b]) b = i;
    return b;
}

// RoPE (split-half)
void cpu_rope(float* q, int nh, int hd, int pos, float theta, float partial) {
    int rot = (int)(hd * partial); if (rot%2) rot--;
    int half = rot/2; if (!half) return;
    for (int h = 0; h < nh; h++) {
        float* qh = q + h*hd;
        for (int i = 0; i < half; i++) {
            float freq = 1.0f / powf(theta, (float)i / half);
            float angle = pos * freq;
            float c = cosf(angle), s = sinf(angle);
            float q1 = qh[i], q2 = qh[half+i];
            qh[i] = q1*c - q2*s;
            qh[half+i] = q1*s + q2*c;
        }
    }
}

// Convert bf16 buffer to f32
void cpu_bf16_to_f32(const void* src, float* dst, int n) {
    const uint16_t* s = (const uint16_t*)src;
    for (int i = 0; i < n; i++) {
        uint32_t bits = ((uint32_t)s[i]) << 16;
        memcpy(&dst[i], &bits, 4);
    }
}

// Read file with chunked reads (macOS 2GB limit)
long cpu_read_file(int fd, void* buf, long nbytes) {
    long total = 0;
    while (total < nbytes) {
        long to_read = nbytes - total;
        if (to_read > 1073741824L) to_read = 1073741824L;
        long n = read(fd, (char*)buf + total, to_read);
        if (n <= 0) break;
        total += n;
    }
    return total;
}

// Truncate float to bf16 precision
float cpu_to_bf16(float f) {
    uint32_t bits;
    memcpy(&bits, &f, 4);
    bits &= 0xFFFF0000;
    memcpy(&f, &bits, 4);
    return f;
}

// Truncate array to bf16
void cpu_truncate_bf16(float* arr, int n) {
    for (int i = 0; i < n; i++) arr[i] = cpu_to_bf16(arr[i]);
}

// Vector add: out[n] = a[n] + b[n]
void cpu_vec_add(const float* a, const float* b, float* out, int n) {
    for (int i = 0; i < n; i++) out[i] = a[i] + b[i];
}

// Vector scale: out[n] = a[n] * s
void cpu_vec_scale(const float* a, float s, float* out, int n) {
    for (int i = 0; i < n; i++) out[i] = a[i] * s;
}

// Vector multiply: out[n] = a[n] * b[n]
void cpu_vec_mul(const float* a, const float* b, float* out, int n) {
    for (int i = 0; i < n; i++) out[i] = a[i] * b[i];
}

// Copy memory
void cpu_memcpy(float* dst, const float* src, int n) {
    memcpy(dst, src, n * sizeof(float));
}

// Zero memory
void cpu_memzero(float* dst, int n) {
    memset(dst, 0, n * sizeof(float));
}
