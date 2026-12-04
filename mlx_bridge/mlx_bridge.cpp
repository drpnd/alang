// MLX Bridge for alang: exposes MLX GPU operations as extern "C" functions.
#include <mlx/mlx.h>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <unistd.h>
#include <vector>

namespace mx = mlx::core;

static mx::Device dev = mx::default_device();

static mx::array from_bf16(void* ptr, std::vector<int> shape) {
    int n = 1;
    for (auto d : shape) n *= d;
    auto* u16 = (uint16_t*)ptr;
    std::vector<float> f32(n);
    for (int i = 0; i < n; i++) {
        uint32_t bits = ((uint32_t)u16[i]) << 16;
        std::memcpy(&f32[i], &bits, 4);
    }
    // Create array on CPU then move to device
    mx::Shape mlx_shape(shape.begin(), shape.end()); auto arr = mx::array(f32.data(), mlx_shape, mx::float32);
    return mx::astype(arr, mx::float32);
}

static void* to_bf16(mx::array arr) {
    arr = mx::astype(arr, mx::bfloat16);
    arr.eval();
    size_t n = arr.nbytes();
    void* out = malloc(n);
    std::memcpy(out, arr.data<void>(), n);
    return out;
}

extern "C" {

void* mlx_matmul(void* a, void* b, int m, int k, int n) {
    auto A = from_bf16(a, {m, k});
    auto B = from_bf16(b, {k, n});
    auto C = mx::matmul(A, B);
    return to_bf16(C);
}

void* mlx_rmsnorm(void* x, void* w, int n, float eps) {
    auto X = from_bf16(x, {n});
    auto W = from_bf16(w, {n});
    auto ms = mx::mean(X * X);
    auto scale = mx::rsqrt(ms + eps);
    auto out = X * scale * W;
    return to_bf16(out);
}

void* mlx_gelu(void* x, int n) {
    auto X = from_bf16(x, {n});
    auto inner = 0.7978845808f * (X + 0.044715f * X * X * X);
    auto out = 0.5f * X * (1.0f + mx::tanh(inner));
    return to_bf16(out);
}

void* mlx_softmax(void* x, int n) {
    auto X = from_bf16(x, {n});
    auto out = mx::softmax(X);
    return to_bf16(out);
}

void* mlx_add(void* a, void* b, int n) {
    auto A = from_bf16(a, {n});
    auto B = from_bf16(b, {n});
    auto out = A + B;
    return to_bf16(out);
}

void* mlx_mul(void* a, void* b, int n) {
    auto A = from_bf16(a, {n});
    auto B = from_bf16(b, {n});
    auto out = A * B;
    return to_bf16(out);
}

void* mlx_scale_f(void* x, float s, int n) {
    auto X = from_bf16(x, {n});
    auto out = X * s;
    return to_bf16(out);
}

int mlx_argmax(void* x, int n) {
    auto X = from_bf16(x, {n});
    auto idx = mx::argmax(X);
    idx.eval();
    return idx.item<int>();
}

void* mlx_tanh(void* x, int n) {
    auto X = from_bf16(x, {n});
    auto out = mx::tanh(X);
    return to_bf16(out);
}

void* mlx_load_bf16(int fd, long offset, long n_elem) {
    void* buf = malloc(n_elem * 2);
    lseek(fd, offset, SEEK_SET);
    read(fd, buf, n_elem * 2);
    return buf;
}

}
