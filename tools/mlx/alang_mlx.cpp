// alang_mlx: the C functions behind lib/mlx.al, arrays of MLX on Apple's
// GPU (Metal) for programs in alang.
//
// A program that imports lib/mlx.al is built with --libc (the C calling
// convention for its extern fn) and linked with this file and libmlx:
// tools/mlx/build.sh does both.  Every array lives here, in a table, and
// the program holds its number (a handle, never 0); 0 is the answer of a
// call that failed, and amx_error() says why.  A handle that is not
// freed (amx_free, or amx_release of a mark taken before it) keeps its
// array.  Operations are lazy as in MLX: the GPU runs when a result is
// read (amx_to_f32, amx_item) or evaluated (amx_eval).
//
// The arguments are those of lib/mlx.al's extern fn with the C types that
// --libc gives them: int64_t for i64, double for f64, float for f32, const
// char * for a string, and a pointer and an int64_t count for a slice.

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <optional>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "mlx/backend/metal/metal.h"
#include "mlx/fast.h"
#include "mlx/memory.h"
#include "mlx/mlx.h"
#include "mlx/version.h"
#if __has_include("mlx/config.h")
#include "mlx/config.h"
#define AMX_CONFIG 1
#endif

namespace mx = mlx::core;

namespace {

std::unordered_map<int64_t, mx::array> g_arrays;
std::unordered_set<int64_t> g_kept;
int64_t g_next = 1;
std::vector<mx::fast::CustomKernelFunction> g_kernels;
std::string g_error;
std::string g_text;

struct Failure {
	std::string what;
};

[[noreturn]] void fail(const std::string &what)
{
	throw Failure{what};
}

mx::array &get(int64_t h)
{
	auto it = g_arrays.find(h);
	if (it == g_arrays.end()) {
		if (h == 0)
			fail("an array that a call before did not make (handle 0)");
		fail("no array " + std::to_string(h) + " (freed?)");
	}
	return it->second;
}

int64_t put(mx::array a)
{
	int64_t h = g_next++;
	g_arrays.emplace(h, std::move(a));
	return h;
}

// The element types, numbered as lib/mlx.al's MLX_F32 ... MLX_U8.
mx::Dtype dtype_of(int64_t t)
{
	switch (t) {
	case 0: return mx::float32;
	case 1: return mx::float16;
	case 2: return mx::bfloat16;
	case 3: return mx::int32;
	case 4: return mx::uint32;
	case 5: return mx::bool_;
	case 6: return mx::int64;
	case 7: return mx::uint8;
	}
	fail("no element type " + std::to_string(t));
}

int64_t number_of(mx::Dtype d)
{
	if (d == mx::float32) return 0;
	if (d == mx::float16) return 1;
	if (d == mx::bfloat16) return 2;
	if (d == mx::int32) return 3;
	if (d == mx::uint32) return 4;
	if (d == mx::bool_) return 5;
	if (d == mx::int64) return 6;
	if (d == mx::uint8) return 7;
	return -1;
}

mx::Shape shape_of(const int64_t *p, int64_t n)
{
	mx::Shape s;
	for (int64_t i = 0; i < n; i++) {
		if (p[i] < 0 || p[i] > INT32_MAX)
			fail("a dimension of " + std::to_string(p[i]));
		s.push_back(static_cast<int32_t>(p[i]));
	}
	return s;
}

int64_t elements(const mx::Shape &s)
{
	int64_t n = 1;
	for (auto d : s)
		n *= d;
	return n;
}

// "a,b,c" as {"a", "b", "c"}; "" as {}.
std::vector<std::string> names_of(const char *text)
{
	std::vector<std::string> out;
	std::string t = text ? text : "";
	std::stringstream ss(t);
	std::string part;
	while (std::getline(ss, part, ','))
		if (!part.empty())
			out.push_back(part);
	return out;
}

// Run f: its handle, or 0 with the reason in g_error.
template <typename F>
int64_t guard(F f)
{
	try {
		return f();
	} catch (const Failure &e) {
		g_error = e.what;
	} catch (const std::exception &e) {
		g_error = e.what();
	} catch (...) {
		g_error = "an error of MLX";
	}
	return 0;
}

// As guard, for calls whose answer is a count or 0: -1 on a failure.
template <typename F>
int64_t guard_n(F f)
{
	try {
		return f();
	} catch (const Failure &e) {
		g_error = e.what;
	} catch (const std::exception &e) {
		g_error = e.what();
	} catch (...) {
		g_error = "an error of MLX";
	}
	return -1;
}

int axis_of(const mx::array &a, int64_t axis)
{
	int64_t n = a.ndim();
	if (axis < -n || axis >= n)
		fail("axis " + std::to_string(axis) + " of an array of " + std::to_string(n) + " dimensions");
	return static_cast<int>(axis);
}

// f32 is f32: the products of matrices in f32 do not take the TF32 of
// the neural accelerators of the GPU (M5 on, MLX 0.30 on), which keeps 10
// bits of the fraction, unless MLX_ENABLE_TF32 says so or the program asks
// (amx_fast_f32).
struct Precise {
	Precise()
	{
#ifdef AMX_CONFIG
		if (std::getenv("MLX_ENABLE_TF32") == nullptr)
			mx::config::update("MLX_ENABLE_TF32", 0);
#endif
	}
} g_precise;

} // namespace

extern "C" {

// Products of matrices in f32 with TF32 (1) or in f32 (0): 0, or -1 when
// this MLX has no such choice (which is no failure).
int64_t amx_fast_f32(int64_t on)
{
#ifdef AMX_CONFIG
	return guard_n([&] {
		mx::config::update("MLX_ENABLE_TF32", on ? 1 : 0);
		return int64_t{0};
	});
#else
	(void)on;
	return -1;
#endif
}

// === The machine ===

// 1 when MLX has the GPU (Metal), and it is the device that runs.
int64_t amx_gpu(void)
{
	return guard_n([] {
		return static_cast<int64_t>(mx::metal::is_available()
					    && mx::default_device() == mx::Device::gpu);
	});
}

// Run on the GPU (1) or the CPU (0): 0, or -1 when there is no GPU.
int64_t amx_use_gpu(int64_t on)
{
	return guard_n([&] {
		if (on && !mx::metal::is_available())
			fail("no Metal GPU here");
		mx::set_default_device(on ? mx::Device::gpu : mx::Device::cpu);
		return int64_t{0};
	});
}

// A value of the GPU's description (device_name, architecture,
// memory_size, max_recommended_working_set_size, max_buffer_length, ...)
// as text, "" when there is none.
const char *amx_info(const char *key)
{
	g_text.clear();
	guard_n([&] {
		if (!mx::metal::is_available())
			return int64_t{0};
#if MLX_VERSION_MAJOR > 0 || MLX_VERSION_MINOR >= 30
		// MLX 0.30 on: one function for every device
		auto &info = mx::device_info(mx::Device(mx::Device::gpu));
#else
		auto &info = mx::metal::device_info();
#endif
		auto it = info.find(key ? key : "");
		if (it != info.end()) {
			if (auto s = std::get_if<std::string>(&it->second))
				g_text = *s;
			else
				g_text = std::to_string(std::get<size_t>(it->second));
		}
		return int64_t{0};
	});
	return g_text.c_str();
}

// Bytes of memory: 0 in arrays now, 1 the most since the start or the
// last reset (2), 3 the cache of freed buffers; 4 clears the cache.
int64_t amx_memory(int64_t which)
{
	return guard_n([&] {
		switch (which) {
		case 0: return static_cast<int64_t>(mx::get_active_memory());
		case 1: return static_cast<int64_t>(mx::get_peak_memory());
		case 2: mx::reset_peak_memory(); return int64_t{0};
		case 3: return static_cast<int64_t>(mx::get_cache_memory());
		case 4: mx::clear_cache(); return int64_t{0};
		}
		fail("no memory " + std::to_string(which));
	});
}

// The reason of the last failure, "" when none came since amx_clear.
const char *amx_error(void)
{
	return g_error.c_str();
}

void amx_clear(void)
{
	g_error.clear();
}

// === Handles ===

void amx_free(int64_t h)
{
	g_arrays.erase(h);
	g_kept.erase(h);
}

// The number the next array will get: amx_release(mark) frees every
// array made from then on but those amx_keep kept.
int64_t amx_mark(void)
{
	return g_next;
}

int64_t amx_release(int64_t mark)
{
	int64_t n = 0;
	for (auto it = g_arrays.begin(); it != g_arrays.end();) {
		if (it->first >= mark && g_kept.count(it->first) == 0) {
			it = g_arrays.erase(it);
			n++;
		} else {
			++it;
		}
	}
	return n;
}

void amx_keep(int64_t h)
{
	if (g_arrays.count(h))
		g_kept.insert(h);
}

// How many arrays there are.
int64_t amx_count(void)
{
	return static_cast<int64_t>(g_arrays.size());
}

// === Making arrays ===

int64_t amx_from_f32(const float *p, int64_t n, const int64_t *shape, int64_t dims)
{
	return guard([&] {
		auto s = shape_of(shape, dims);
		if (elements(s) != n)
			fail("a shape of " + std::to_string(elements(s)) + " elements for " + std::to_string(n) + " values");
		return put(mx::array(p, s, mx::float32));
	});
}

int64_t amx_from_i32(const int32_t *p, int64_t n, const int64_t *shape, int64_t dims)
{
	return guard([&] {
		auto s = shape_of(shape, dims);
		if (elements(s) != n)
			fail("a shape of " + std::to_string(elements(s)) + " elements for " + std::to_string(n) + " values");
		return put(mx::array(p, s, mx::int32));
	});
}

int64_t amx_scalar(double x, int64_t type)
{
	return guard([&] { return put(mx::astype(mx::array(static_cast<float>(x)), dtype_of(type))); });
}

// 0 zeros, 1 ones, 2 the value x everywhere.
int64_t amx_fill(const int64_t *shape, int64_t dims, int64_t what, double x, int64_t type)
{
	return guard([&] {
		auto s = shape_of(shape, dims);
		auto t = dtype_of(type);
		if (what == 0)
			return put(mx::zeros(s, t));
		if (what == 1)
			return put(mx::ones(s, t));
		return put(mx::full(s, mx::array(static_cast<float>(x)), t));
	});
}

int64_t amx_arange(double start, double stop, double step, int64_t type)
{
	return guard([&] { return put(mx::arange(start, stop, step, dtype_of(type))); });
}

int64_t amx_eye(int64_t n, int64_t type)
{
	return guard([&] { return put(mx::eye(static_cast<int>(n), static_cast<int>(n), 0, dtype_of(type))); });
}

// 0 normal (mean a, deviation b), 1 uniform in [a, b), from the seed.
int64_t amx_random(const int64_t *shape, int64_t dims, int64_t what, double a, double b, int64_t seed)
{
	return guard([&] {
		auto s = shape_of(shape, dims);
		auto key = mx::random::key(static_cast<uint64_t>(seed));
		if (what == 0)
			return put(mx::random::normal(s, mx::float32, mx::array(static_cast<float>(a)),
						      mx::array(static_cast<float>(b)), key));
		return put(mx::random::uniform(mx::array(static_cast<float>(a)), mx::array(static_cast<float>(b)),
					       s, mx::float32, key));
	});
}

// The array of a .npy file, or 0.
int64_t amx_load(const char *path)
{
	return guard([&] { return put(mx::load(std::string(path))); });
}

int64_t amx_save(int64_t h, const char *path)
{
	return guard_n([&] {
		mx::save(std::string(path), get(h));
		return int64_t{0};
	});
}

// === Reading arrays ===

// Run what the array needs: 0, or -1.
int64_t amx_eval(int64_t h)
{
	return guard_n([&] {
		mx::eval(get(h));
		return int64_t{0};
	});
}

// The elements as f32, in the order of the rows, into out (at most n):
// how many the array has, or -1.
int64_t amx_to_f32(int64_t h, float *out, int64_t n)
{
	return guard_n([&] {
		auto a = mx::astype(mx::contiguous(get(h)), mx::float32);
		mx::eval(a);
		int64_t size = static_cast<int64_t>(a.size());
		std::memcpy(out, a.data<float>(), sizeof(float) * static_cast<size_t>(size < n ? size : n));
		return size;
	});
}

int64_t amx_to_i32(int64_t h, int32_t *out, int64_t n)
{
	return guard_n([&] {
		auto a = mx::astype(mx::contiguous(get(h)), mx::int32);
		mx::eval(a);
		int64_t size = static_cast<int64_t>(a.size());
		std::memcpy(out, a.data<int32_t>(), sizeof(int32_t) * static_cast<size_t>(size < n ? size : n));
		return size;
	});
}

// The one element of an array of one, as a double (NaN on a failure).
double amx_item(int64_t h)
{
	double r = __builtin_nan("");
	guard_n([&] {
		auto &a = get(h);
		if (a.size() != 1)
			fail("item of an array of " + std::to_string(a.size()) + " elements");
		r = mx::astype(a, mx::float32).item<float>();
		return int64_t{0};
	});
	return r;
}

// The dimensions into out (at most n): how many there are, or -1.
int64_t amx_shape(int64_t h, int64_t *out, int64_t n)
{
	return guard_n([&] {
		auto &a = get(h);
		int64_t d = a.ndim();
		for (int64_t i = 0; i < d && i < n; i++)
			out[i] = a.shape(static_cast<int>(i));
		return d;
	});
}

int64_t amx_size(int64_t h)
{
	return guard_n([&] { return static_cast<int64_t>(get(h).size()); });
}

int64_t amx_dtype(int64_t h)
{
	return guard_n([&] { return number_of(get(h).dtype()); });
}

// === Operations ===

// a OP b, with the broadcasting of MLX.
int64_t amx_op2(int64_t op, int64_t a, int64_t b)
{
	return guard([&] {
		auto &x = get(a);
		auto &y = get(b);
		switch (op) {
		case 0: return put(mx::add(x, y));
		case 1: return put(mx::subtract(x, y));
		case 2: return put(mx::multiply(x, y));
		case 3: return put(mx::divide(x, y));
		case 4: return put(mx::matmul(x, y));
		case 5: return put(mx::maximum(x, y));
		case 6: return put(mx::minimum(x, y));
		case 7: return put(mx::power(x, y));
		case 8: return put(mx::equal(x, y));
		case 9: return put(mx::less(x, y));
		case 10: return put(mx::greater(x, y));
		case 11: return put(mx::less_equal(x, y));
		case 12: return put(mx::greater_equal(x, y));
		case 13: return put(mx::not_equal(x, y));
		case 14: return put(mx::remainder(x, y));
		}
		fail("no operation " + std::to_string(op) + " of two arrays");
	});
}

// OP a, element by element.
int64_t amx_op1(int64_t op, int64_t a)
{
	return guard([&] {
		auto &x = get(a);
		switch (op) {
		case 0: return put(mx::negative(x));
		case 1: return put(mx::exp(x));
		case 2: return put(mx::log(x));
		case 3: return put(mx::sqrt(x));
		case 4: return put(mx::rsqrt(x));
		case 5: return put(mx::tanh(x));
		case 6: return put(mx::sigmoid(x));
		case 7: return put(mx::abs(x));
		case 8: return put(mx::sin(x));
		case 9: return put(mx::cos(x));
		case 10: return put(mx::square(x));
		case 11: return put(mx::floor(x));
		case 12: return put(mx::erf(x));
		case 13: return put(mx::maximum(x, mx::array(0.0f, x.dtype())));
		case 14: return put(mx::multiply(x, mx::sigmoid(x)));
		case 15: {
			// GELU: x Φ(x)
			auto half = mx::array(0.5f, x.dtype());
			auto r2 = mx::array(0.70710678118654752f, x.dtype());
			return put(mx::multiply(mx::multiply(x, half), mx::add(mx::array(1.0f, x.dtype()), mx::erf(mx::multiply(x, r2)))));
		}
		case 16: return put(mx::reciprocal(x));
		case 17: return put(mx::round(x));
		case 18: return put(mx::logical_not(x));
		}
		fail("no operation " + std::to_string(op) + " of an array");
	});
}

// OP over axis (ALL: -1000 for every element), keeping it as a
// dimension of 1 when keep is 1.
int64_t amx_reduce(int64_t op, int64_t a, int64_t axis, int64_t keep)
{
	return guard([&] {
		auto &x = get(a);
		bool k = keep != 0;
		if (axis == -1000) {
			switch (op) {
			case 0: return put(mx::sum(x, k));
			case 1: return put(mx::mean(x, k));
			case 2: return put(mx::max(x, k));
			case 3: return put(mx::min(x, k));
			case 4: return put(mx::argmax(x, k));
			case 5: return put(mx::argmin(x, k));
			case 6: return put(mx::prod(x, k));
			case 7: return put(mx::logsumexp(x, k));
			}
		} else {
			int ax = axis_of(x, axis);
			switch (op) {
			case 0: return put(mx::sum(x, ax, k));
			case 1: return put(mx::mean(x, ax, k));
			case 2: return put(mx::max(x, ax, k));
			case 3: return put(mx::min(x, ax, k));
			case 4: return put(mx::argmax(x, ax, k));
			case 5: return put(mx::argmin(x, ax, k));
			case 6: return put(mx::prod(x, ax, k));
			case 7: return put(mx::logsumexp(x, ax, k));
			}
		}
		fail("no reduction " + std::to_string(op));
	});
}

int64_t amx_softmax(int64_t a, int64_t axis)
{
	return guard([&] {
		auto &x = get(a);
		return put(mx::softmax(x, axis_of(x, axis), true));
	});
}

int64_t amx_where(int64_t c, int64_t a, int64_t b)
{
	return guard([&] { return put(mx::where(get(c), get(a), get(b))); });
}

int64_t amx_astype(int64_t a, int64_t type)
{
	return guard([&] { return put(mx::astype(get(a), dtype_of(type))); });
}

int64_t amx_reshape(int64_t a, const int64_t *shape, int64_t dims)
{
	return guard([&] {
		mx::Shape s;
		for (int64_t i = 0; i < dims; i++)
			s.push_back(static_cast<int32_t>(shape[i]));
		return put(mx::reshape(get(a), s));
	});
}

// The axes in the order of axes; none (n 0): the reverse.
int64_t amx_transpose(int64_t a, const int64_t *axes, int64_t n)
{
	return guard([&] {
		if (n == 0)
			return put(mx::transpose(get(a)));
		std::vector<int> ax;
		for (int64_t i = 0; i < n; i++)
			ax.push_back(static_cast<int>(axes[i]));
		return put(mx::transpose(get(a), ax));
	});
}

int64_t amx_expand(int64_t a, int64_t axis)
{
	return guard([&] { return put(mx::expand_dims(get(a), static_cast<int>(axis))); });
}

// The part from start up to stop (each a value for every dimension).
int64_t amx_slice(int64_t a, const int64_t *start, int64_t n, const int64_t *stop, int64_t m)
{
	return guard([&] {
		auto &x = get(a);
		if (n != static_cast<int64_t>(x.ndim()) || m != static_cast<int64_t>(x.ndim()))
			fail("a slice of " + std::to_string(n) + " starts and " + std::to_string(m)
			     + " ends of an array of " + std::to_string(x.ndim()) + " dimensions");
		mx::Shape s0, s1;
		for (int64_t i = 0; i < n; i++) {
			s0.push_back(static_cast<int32_t>(start[i]));
			s1.push_back(static_cast<int32_t>(stop[i]));
		}
		return put(mx::slice(x, s0, s1));
	});
}

// The rows of a whose numbers the i32 array idx holds, along axis.
int64_t amx_take(int64_t a, int64_t idx, int64_t axis)
{
	return guard([&] {
		auto &x = get(a);
		return put(mx::take(x, get(idx), axis_of(x, axis)));
	});
}

int64_t amx_concat(const int64_t *hs, int64_t n, int64_t axis)
{
	return guard([&] {
		std::vector<mx::array> xs;
		for (int64_t i = 0; i < n; i++)
			xs.push_back(get(hs[i]));
		return put(mx::concatenate(xs, static_cast<int>(axis)));
	});
}

// x normalized over its last axis: RMS (b 0) or layer norm with bias b,
// times w (0: none).
int64_t amx_norm(int64_t kind, int64_t x, int64_t w, int64_t b, double eps)
{
	return guard([&] {
		std::optional<mx::array> wo, bo;
		if (w != 0)
			wo = get(w);
		if (b != 0)
			bo = get(b);
		if (kind == 0)
			return put(mx::fast::rms_norm(get(x), wo, static_cast<float>(eps)));
		return put(mx::fast::layer_norm(get(x), wo, bo, static_cast<float>(eps)));
	});
}

// === Kernels of Metal ===

// A kernel of Metal Shading Language: the body of the function named
// name, whose inputs and outputs are the comma-separated names (they
// become its parameters, as mx.fast.metal_kernel makes them); header is
// code before the function.  Its number (from 1), or 0.
int64_t amx_kernel(const char *name, const char *inputs, const char *outputs,
		   const char *source, const char *header)
{
	return guard([&] {
		g_kernels.push_back(mx::fast::metal_kernel(name, names_of(inputs), names_of(outputs),
							   source, header ? header : "", true, false));
		return static_cast<int64_t>(g_kernels.size());
	});
}

// Run kernel k on the arrays ins over the threads grid (x, y, z) in groups
// of group: outputs whose shapes are in shapes (the number of
// dimensions, then each, for every output) and whose types are types;
// templ is "T=f32,N=4,B=true" (types, whole numbers, true and false).
// The handles of the outputs go to outs: how many, or -1.
int64_t amx_kernel_run(int64_t k, const int64_t *ins, int64_t nin, const int64_t *shapes,
		       int64_t nshapes, const int64_t *types, int64_t ntypes, const int64_t *grid,
		       int64_t ngrid, const int64_t *group, int64_t ngroup, const char *templ,
		       int64_t *outs, int64_t nouts)
{
	return guard_n([&] {
		if (k < 1 || k > static_cast<int64_t>(g_kernels.size()))
			fail("no kernel " + std::to_string(k));
		if (ngrid != 3 || ngroup != 3)
			fail("a grid and a group of three numbers each");
		std::vector<mx::array> in;
		for (int64_t i = 0; i < nin; i++)
			in.push_back(get(ins[i]));
		std::vector<mx::Shape> out_shapes;
		for (int64_t i = 0; i < nshapes;) {
			int64_t d = shapes[i++];
			if (d < 0 || i + d > nshapes)
				fail("the shapes of the outputs are cut");
			out_shapes.push_back(shape_of(shapes + i, d));
			i += d;
		}
		std::vector<mx::Dtype> out_types;
		for (int64_t i = 0; i < ntypes; i++)
			out_types.push_back(dtype_of(types[i]));
		if (out_types.size() != out_shapes.size())
			fail("outputs with " + std::to_string(out_shapes.size()) + " shapes and "
			     + std::to_string(out_types.size()) + " types");
		std::vector<std::pair<std::string, mx::fast::TemplateArg>> targs;
		for (auto &part : names_of(templ)) {
			auto eq = part.find('=');
			if (eq == std::string::npos)
				fail("a template argument without =: " + part);
			std::string key = part.substr(0, eq), v = part.substr(eq + 1);
			static const std::unordered_map<std::string, int64_t> types_by_name = {
				{"f32", 0}, {"float", 0}, {"f16", 1}, {"half", 1}, {"bf16", 2},
				{"i32", 3}, {"int", 3}, {"u32", 4}, {"uint", 4}, {"bool", 5},
				{"i64", 6}, {"u8", 7}};
			if (v == "true" || v == "false")
				targs.emplace_back(key, mx::fast::TemplateArg(v == "true"));
			else if (types_by_name.count(v))
				targs.emplace_back(key, mx::fast::TemplateArg(dtype_of(types_by_name.at(v))));
			else
				targs.emplace_back(key, mx::fast::TemplateArg(std::stoi(v)));
		}
		auto res = g_kernels[k - 1](in, out_shapes, out_types,
					    {static_cast<int>(grid[0]), static_cast<int>(grid[1]), static_cast<int>(grid[2])},
					    {static_cast<int>(group[0]), static_cast<int>(group[1]), static_cast<int>(group[2])},
					    targs, std::nullopt, false, {});
		int64_t n = 0;
		for (auto &a : res) {
			int64_t h = put(a);
			if (n < nouts)
				outs[n] = h;
			n++;
		}
		return n;
	});
}

} // extern "C"
