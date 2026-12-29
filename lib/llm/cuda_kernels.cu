// The kernels of the engine of lib/llm on NVIDIA's GPUs (cuda_engine.al).
//
// lib/llm/cuda_embed.sh turns this file into PTX with nvcc and writes the
// text into lib/llm/cuda_kernels.al, which the engine gives the driver
// (lib/cuda.al): run it after every change here.  The PTX is for compute
// capability 8.0, and the driver compiles it for the GPU it finds
// (Ampere, Ada, Hopper, Blackwell and later).
//
// Products of matrices.  An 8-bit matrix (q8) is a byte for every
// weight and a scale (f32) for every block of 32 weights of a row: the
// numbers of the CPU engine's q8 copies (dfvm/ASSEMBLY.md, "8-bit
// vectors"), here with the bytes of all rows first and their scales
// behind them.  A vector that multiplies one is made q8 the same way
// (k_q8), and the dot product of a row and a vector is taken in the order
// of the CPU's kernel vec_matvec_q8: the whole number of a block, its
// term (that number times the product of the two scales), 8 partial sums
// of the terms of the first 256 * (cols / 256) values, folded in halves,
// and the terms that are left one by one.  The Q4_K and Q6_K blocks of a
// GGUF file multiply a vector of q8k blocks (256 values, a scale, and
// the sums of 16), and Q4_0 blocks a q8 vector, as vec_matvec_q4k,
// vec_matvec_q6k and vec_matvec_q4_0 do.  So every product is the CPU
// engine's to the last bit, and a token's numbers do not depend on how
// many tokens a block has.  Blocks of many tokens take the tensor cores
// (k_mm_q8_tc, k_mm_q4k_tc, k_mm_q6k_tc): an mma's whole numbers are
// exact, and the terms go into the sums in the same order.  bf16 and f32
// matrices (--bf16) multiply an f32 vector, in an order of their own
// (the same for every block).
//
// Every kernel computes a token's numbers the same way whatever the
// block it comes in: the norms by a row of their own, the attention of a
// token and a head by pieces of 64 positions that begin where the
// positions are multiples of 64.

#include <cuda_bf16.h>
#include <cuda_fp16.h>
#include <stdint.h>

#define EXT extern "C" __global__
#define FULL 0xffffffffu

// The types of the source of k_wq8.
#define SRC_BF16 0
#define SRC_F16 1
#define SRC_F32 2

// The activations of an MLP.
#define ACT_GELU 0
#define ACT_SILU 1

// The positions of a piece of the attention.
#define ATT_PIECE 64

// === Sums ===

__device__ __forceinline__ float warp_sum(float v)
{
	for (int o = 16; o > 0; o >>= 1)
		v += __shfl_xor_sync(FULL, v, o);
	return v;
}

__device__ __forceinline__ float warp_max(float v)
{
	for (int o = 16; o > 0; o >>= 1)
		v = fmaxf(v, __shfl_xor_sync(FULL, v, o));
	return v;
}

// The sum of v over the block (blockDim.x a multiple of 32, at most
// 1024), the same in every thread; part: 32 floats of shared memory.
__device__ float block_sum(float v, float *part)
{
	int lane = threadIdx.x & 31, w = threadIdx.x >> 5, nw = blockDim.x >> 5;
	v = warp_sum(v);
	__syncthreads();
	if (lane == 0)
		part[w] = v;
	__syncthreads();
	v = lane < nw ? part[lane] : 0.0f;
	return warp_sum(v);
}

__device__ float block_max(float v, float *part)
{
	int lane = threadIdx.x & 31, w = threadIdx.x >> 5, nw = blockDim.x >> 5;
	v = warp_max(v);
	__syncthreads();
	if (lane == 0)
		part[w] = v;
	__syncthreads();
	v = lane < nw ? part[lane] : -INFINITY;
	return warp_max(v);
}

// 1 / sqrt(s / n + eps) in double, as the CPU engine has it (attn.al,
// rmsnorm), computed by one thread and given to all (the GPU's doubles are
// slow); part: shared memory of the block.
__device__ float block_scale(float s, int n, double eps, float *part)
{
	__syncthreads();
	if (threadIdx.x == 0)
		part[0] = (float)(1.0 / sqrt((double)s / n + eps));
	__syncthreads();
	return part[0];
}

__device__ __forceinline__ float gelu_tanh(float x)
{
	const float k = 0.7978845608028654f;	// sqrt(2 / pi)
	return 0.5f * x * (1.0f + tanhf(k * (x + 0.044715f * x * x * x)));
}

__device__ __forceinline__ float silu(float x)
{
	return x / (1.0f + expf(-x));
}

// === 8-bit vectors ===

// The byte of v for the scale d (d not 0): v / d to the nearest, to even
// on a tie, within -127 .. 127.
__device__ __forceinline__ int q8_byte(float v, float d)
{
	float q = rintf(__fdiv_rn(v, d));
	q = fminf(fmaxf(q, -127.0f), 127.0f);
	return (int)q;
}

// x (rows of cols floats, xstride apart) as q8: the bytes of row t at
// qb + t * nb * 32 (nb = (cols + 31) / 32: a block that the row ends in
// is filled with zero bytes), the scales at qs + t * nb.  A warp for each
// block of 32.  Grid: (blocks / warps of a block, rows).
EXT void k_q8(int8_t *qb, float *qs, const float *x, int cols, long xstride)
{
	int lane = threadIdx.x & 31;
	int j = blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	int nb = (cols + 31) >> 5;
	if (j >= nb)
		return;
	long t = blockIdx.y;
	bool in = j * 32 + lane < cols;
	float v = in ? x[t * xstride + j * 32 + lane] : 0.0f;
	float a = warp_max(fabsf(v));
	float d = __fdiv_rn(a, 127.0f);
	int q = d == 0.0f || !in ? 0 : q8_byte(v, d);
	qb[t * nb * 32 + j * 32 + lane] = (int8_t)q;
	if (lane == 0)
		qs[t * nb + j] = d;
}

// The weights at src (rows of cols values of the type SRC_*) as q8, in
// the layout of k_q8 (bytes at qb, scales at qs, rows from row0 on).
// Grid: (blocks of 32 / warps, rows).
EXT void k_wq8(int8_t *qb, float *qs, const void *src, int type, int cols, long row0)
{
	int lane = threadIdx.x & 31;
	int j = blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	int nb = (cols + 31) >> 5;
	if (j >= nb)
		return;
	long t = blockIdx.y;
	long i = t * cols + j * 32 + lane;
	bool in = j * 32 + lane < cols;
	float v = 0.0f;
	if (!in)
		v = 0.0f;
	else if (type == SRC_BF16)
		v = __bfloat162float(((const __nv_bfloat16 *)src)[i]);
	else if (type == SRC_F16)
		v = __half2float(((const __half *)src)[i]);
	else
		v = ((const float *)src)[i];
	float a = warp_max(fabsf(v));
	float d = __fdiv_rn(a, 127.0f);
	int q = d == 0.0f || !in ? 0 : q8_byte(v, d);
	qb[(row0 + t) * nb * 32 + j * 32 + lane] = (int8_t)q;
	if (lane == 0)
		qs[(row0 + t) * nb + j] = d;
}

// x as q8k: blocks of 304 bytes (the 256 bytes, 16 sums of 16 of them as
// 16-bit numbers, the scale, 12 zero bytes), cols / 256 of them for each
// row, at q + t * (cols / 256) * 304.  A warp for each block, 8 values a
// thread.  Grid: (blocks / warps, rows).
EXT void k_q8k(uint8_t *q, const float *x, int cols, long xstride)
{
	int lane = threadIdx.x & 31;
	int j = blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	int nb = cols >> 8;
	if (j >= nb)
		return;
	long t = blockIdx.y;
	const float *xr = x + t * xstride + j * 256 + lane * 8;
	float v[8], a = 0.0f;
	for (int i = 0; i < 8; i++) {
		v[i] = xr[i];
		a = fmaxf(a, fabsf(v[i]));
	}
	a = warp_max(a);
	float d = __fdiv_rn(a, 127.0f);
	uint8_t *blk = q + (t * nb + j) * 304;
	int s = 0;
	uint32_t w0 = 0, w1 = 0;
	for (int i = 0; i < 8; i++) {
		int b = d == 0.0f ? 0 : q8_byte(v[i], d);
		s += b;
		if (i < 4)
			w0 |= (uint32_t)(b & 255) << (8 * i);
		else
			w1 |= (uint32_t)(b & 255) << (8 * (i - 4));
	}
	((uint32_t *)(blk + lane * 8))[0] = w0;
	((uint32_t *)(blk + lane * 8))[1] = w1;
	s += __shfl_xor_sync(FULL, s, 1);
	if ((lane & 1) == 0)
		((int16_t *)(blk + 256))[lane >> 1] = (int16_t)s;
	if (lane == 0)
		*(float *)(blk + 288) = d;
	if (lane < 3)
		((uint32_t *)(blk + 292))[lane] = 0;
}

// === Vectors made 8-bit where they are made ===
//
// The kernels that write a vector that a product takes next make it q8
// or q8k too (qmode QM_Q8, QM_Q8K; QM_NONE: not), in the layout of k_q8
// and k_q8k, so that the product needs no launch of its own for it.  A
// warp holds 32 values that follow each other, value i of the row in
// thread i mod 32, for q8; 8 warps that follow each other hold a block of
// q8k.

#define QM_NONE 0
#define QM_Q8 1
#define QM_Q8K 2

// The q8 block j of a row (cols values, row t) of which this warp holds
// v (0 where the row has ended: in is false).
__device__ __forceinline__ void quant_q8(float v, bool in, int j, int cols, long t, int8_t *qb, float *qs)
{
	int lane = threadIdx.x & 31;
	int nb = (cols + 31) >> 5;
	float a = warp_max(fabsf(v));
	float d = __fdiv_rn(a, 127.0f);
	int q = d == 0.0f || !in ? 0 : q8_byte(v, d);
	qb[t * nb * 32 + j * 32 + lane] = (int8_t)q;
	if (lane == 0)
		qs[t * nb + j] = d;
}

// The q8k block of 256 values that 8 warps of the block hold (warps
// 8 g .. 8 g + 7, value 32 (w mod 8) + lane of block j of row t), all
// threads of the block taking part; red: 8 floats of shared memory a
// group of 8 warps (32 floats in all).
__device__ __forceinline__ void quant_q8k(float v, int j, int cols, long t, uint8_t *q, float *red)
{
	int lane = threadIdx.x & 31, w = threadIdx.x >> 5;
	int nb = cols >> 8;
	float a = warp_max(fabsf(v));
	__syncthreads();
	if (lane == 0)
		red[w] = a;
	__syncthreads();
	int g = w & ~7;
	for (int k = 0; k < 8; k++)
		a = fmaxf(a, red[g + k]);
	float d = __fdiv_rn(a, 127.0f);
	int b = d == 0.0f ? 0 : q8_byte(v, d);
	uint8_t *blk = q + (t * nb + j) * 304;
	int i = 32 * (w & 7) + lane;
	blk[i] = (uint8_t)(b & 255);
	int s = b;
	s += __shfl_xor_sync(FULL, s, 1);
	s += __shfl_xor_sync(FULL, s, 2);
	s += __shfl_xor_sync(FULL, s, 4);
	s += __shfl_xor_sync(FULL, s, 8);
	if ((lane & 15) == 0)
		((int16_t *)(blk + 256))[i >> 4] = (int16_t)s;
	if (i == 0)
		*(float *)(blk + 288) = d;
	if (i < 3)
		((uint32_t *)(blk + 292))[i] = 0;
}

// The end of a part of a layer and the start of the next, for a row (a
// block each, of 512 threads at most; n values, stride apart, at most PV
// values a thread: 8192 in all):
//
//   when o is not 0:   o = rmsnorm(o) times wo (when wo is not 0, eps
//                      eo), x = (x + o) times scale (when it is not 1)
//   y = x, normed      (nflag: rmsnorm with the weights wn, or none when
//                      wn is 0, eps en), into y (when y is not 0)
//   y made 8-bit       (qmode) into qb and qs, or qk
#define PV 16

EXT void __launch_bounds__(512) k_post(float *x, const float *o, const float *wo, double eo, float scale,
		int nflag, const float *wn, double en, float *y, int qmode, int8_t *qb, float *qs, uint8_t *qk,
		int n, long stride)
{
	__shared__ float part[32];
	__shared__ float red[32];
	long r = blockIdx.x;
	float *xr = x + r * stride;
	float v[PV];
	int B = blockDim.x;
#pragma unroll
	for (int k = 0; k < PV; k++) {
		int i = k * B + threadIdx.x;
		v[k] = i < n ? xr[i] : 0.0f;
	}
	if (o != 0) {
		const float *orow = o + r * stride;
		float ov[PV];
		float s = 0.0f;
#pragma unroll
		for (int k = 0; k < PV; k++) {
			int i = k * B + threadIdx.x;
			ov[k] = i < n ? orow[i] : 0.0f;
			s += ov[k] * ov[k];
		}
		float so = 1.0f;
		if (wo != 0) {
			s = block_sum(s, part);
			so = block_scale(s, n, eo, part);
		}
#pragma unroll
		for (int k = 0; k < PV; k++) {
			int i = k * B + threadIdx.x;
			if (i < n) {
				float a = ov[k];
				if (wo != 0)
					a = __fmul_rn(__fmul_rn(a, so), wo[i]);
				float b = __fadd_rn(v[k], a);
				if (scale != 1.0f)
					b = __fmul_rn(b, scale);
				v[k] = b;
				xr[i] = b;
			}
		}
	}
	if (nflag) {
		float s = 0.0f;
#pragma unroll
		for (int k = 0; k < PV; k++)
			s += v[k] * v[k];
		s = block_sum(s, part);
		float sn = block_scale(s, n, en, part);
#pragma unroll
		for (int k = 0; k < PV; k++) {
			int i = k * B + threadIdx.x;
			if (i < n) {
				float a = __fmul_rn(v[k], sn);
				if (wn != 0)
					a = __fmul_rn(a, wn[i]);
				v[k] = a;
			}
		}
	}
	if (y != 0) {
		float *yr = y + r * stride;
#pragma unroll
		for (int k = 0; k < PV; k++) {
			int i = k * B + threadIdx.x;
			if (i < n)
				yr[i] = v[k];
		}
	}
	if (qmode == QM_Q8) {
		int nb32 = ((n + 31) >> 5) * 32;
#pragma unroll
		for (int k = 0; k < PV; k++) {
			int i = k * B + threadIdx.x;
			if (k * B + (threadIdx.x & ~31) < nb32)
				quant_q8(i < n ? v[k] : 0.0f, i < n, i >> 5, n, r, qb, qs);
		}
	} else if (qmode == QM_Q8K) {
#pragma unroll
		for (int k = 0; k < PV; k++) {
			int i = k * B + threadIdx.x;
			if (k * B < n)
				quant_q8k(v[k], i >> 8, n, r, qk, red);
		}
	}
}

// === Products of matrices ===
//
// dst[t * dstride + r] = row r of the matrix times vector t, for r < rows
// and t < ntok.  A warp for each row and every 4 tokens of the block;
// blockDim.x / 32 rows a block.  Grid: (rows / (blockDim.x / 32), the
// groups of 4 tokens, or fewer when the grid ends first: then a warp
// takes every gridDim.y-th group).

#define TT 4

// q8 times q8: the bytes of the rows at wb (nb * 32 a row, nb = (cols +
// 31) / 32: the layout of k_q8) and their scales at wsc (nb a row); the
// vectors' bytes at xb and their scales at xsc, the same way.  Each pair
// of threads takes a block of 32 (16 bytes each), so that a warp reads
// 16 blocks, two groups of 8, at a step; the 8 partial sums are in the
// even threads below 16 (partial q in thread 2 q), which add the term of
// their own block of the first group and then that of the second.

// The whole number of a pair's block: 16 bytes of each.
__device__ __forceinline__ int dot16(uint4 a, uint4 b)
{
	int s = __dp4a((int)a.x, (int)b.x, 0);
	s = __dp4a((int)a.y, (int)b.y, s);
	s = __dp4a((int)a.z, (int)b.z, s);
	s = __dp4a((int)a.w, (int)b.w, s);
	return s + __shfl_xor_sync(FULL, s, 1);
}

__device__ __forceinline__ void mm_q8_row(float *dst, const int8_t *wb, const float *wsc, const int8_t *xb,
					  const float *xsc, long r, int cols, int ntok, long dstride)
{
	int lane = threadIdx.x & 31;
	int nb = (cols + 31) >> 5, groups = cols >> 8, rest = nb - 8 * groups;
	int pr = lane >> 1, h = lane & 1;
	long rb = (long)nb * 32;
	const int8_t *wr = wb + r * rb;
	const float *ws = wsc + r * nb;
	const uint4 zero = make_uint4(0, 0, 0, 0);
	for (int t0 = blockIdx.y * TT; t0 < ntok; t0 += gridDim.y * TT) {
		int nt = ntok - t0 < TT ? ntok - t0 : TT;
		float p[TT];
		for (int u = 0; u < TT; u++)
			p[u] = 0.0f;
		// two groups a step, two steps at a time; an odd group last
		for (int g = 0; g < groups; g += 4) {
			uint4 w[2];
			float sw[2];
			bool here[2];
			for (int k = 0; k < 2; k++) {
				int j = 8 * (g + 2 * k) + pr;
				here[k] = j < 8 * groups;
				w[k] = here[k] ? *(const uint4 *)(wr + 32 * (long)j + 16 * h) : zero;
				sw[k] = here[k] ? ws[j] : 0.0f;
			}
			for (int u = 0; u < TT; u++) {
				float term[2];
				for (int k = 0; k < 2; k++) {
					int j = 8 * (g + 2 * k) + pr;
					uint4 x = zero;
					float sx = 0.0f;
					if (here[k] && u < nt) {
						x = *(const uint4 *)(xb + (t0 + u) * rb + 32 * (long)j + 16 * h);
						sx = xsc[(t0 + u) * (long)nb + j];
					}
					int sum = dot16(w[k], x);
					term[k] = __fmul_rn((float)sum, __fmul_rn(sw[k], sx));
				}
				for (int k = 0; k < 2; k++) {
					float o = __shfl_down_sync(FULL, term[k], 16);
					if (lane < 16 && h == 0 && g + 2 * k < groups) {
						p[u] = __fadd_rn(p[u], term[k]);
						if (g + 2 * k + 1 < groups)
							p[u] = __fadd_rn(p[u], o);
					}
				}
			}
		}
		for (int u = 0; u < TT; u++) {
			// partial q in thread 2 q, folded in halves
			float v = p[u], o;
			o = __shfl_down_sync(FULL, v, 8);
			if (lane < 8)
				v = __fadd_rn(v, o);
			o = __shfl_down_sync(FULL, v, 4);
			if (lane < 4)
				v = __fadd_rn(v, o);
			o = __shfl_down_sync(FULL, v, 2);
			if (lane < 2)
				v = __fadd_rn(v, o);
			p[u] = __shfl_sync(FULL, v, 0);
		}
		if (rest > 0) {
			int j = 8 * groups + pr;
			bool here = pr < rest;
			uint4 w = here ? *(const uint4 *)(wr + 32 * (long)j + 16 * h) : zero;
			float sw = here ? ws[j] : 0.0f;
			for (int u = 0; u < TT; u++) {
				uint4 x = zero;
				float sx = 0.0f;
				if (here && u < nt) {
					x = *(const uint4 *)(xb + (t0 + u) * rb + 32 * (long)j + 16 * h);
					sx = xsc[(t0 + u) * (long)nb + j];
				}
				int sum = dot16(w, x);
				float term = __fmul_rn((float)sum, __fmul_rn(sw, sx));
				for (int k = 0; k < rest; k++)
					p[u] = __fadd_rn(p[u], __shfl_sync(FULL, term, 2 * k));
			}
		}
		if (lane < nt)
			dst[(t0 + lane) * dstride + r] = lane == 0 ? p[0] : lane == 1 ? p[1] : lane == 2 ? p[2] : p[3];
	}
}

EXT void k_mm_q8(float *dst, const int8_t *wb, const float *wsc, const int8_t *xb, const float *xsc,
		 int rows, int cols, int ntok, long dstride)
{
	long r = (long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	if (r < rows)
		mm_q8_row(dst, wb, wsc, xb, xsc, r, cols, ntok, dstride);
}

// q8 times q8 for blocks of many tokens, on the tensor cores: the same
// numbers as k_mm_q8, to the bit.  An instruction mma of m16n8k32 takes
// one block of 32 values of 16 tokens and 8 rows: its whole numbers are
// those of the blocks, exact; each is made its term (times the two
// scales) and added to its partial sum as the CPU adds it.  So that a
// thread keeps one partial sum at a time, the blocks are taken by their
// partial sum (j mod 8), in the order of the fold: 0 and 4 (the sum of
// the two), 2 and 6, those two together, then 1, 5, 3, 7 the same way,
// and the halves; then the blocks behind the groups of 8 one by one.  A
// warp takes 32 tokens and 16 rows (2 x 2 tiles), 4 warps a block of the
// grid along the rows.  Grid: (rows / 64, tokens / 32).

#define TC_M 2              // the tiles of 16 tokens of a warp
#define TC_N 2              // the tiles of 8 rows
#define TC_E (TC_M * TC_N * 4)  // the values a thread keeps of a sum

__device__ __forceinline__ void mma_s8(int *c, const unsigned *a, const unsigned *b)
{
	asm volatile("mma.sync.aligned.m16n8k32.row.col.s32.s8.s8.s32 "
		     "{%0, %1, %2, %3}, {%4, %5, %6, %7}, {%8, %9}, {%10, %11, %12, %13};\n"
		     : "=r"(c[0]), "=r"(c[1]), "=r"(c[2]), "=r"(c[3])
		     : "r"(a[0]), "r"(a[1]), "r"(a[2]), "r"(a[3]), "r"(b[0]), "r"(b[1]),
		       "r"(0), "r"(0), "r"(0), "r"(0));
}

// The terms of block j for the thread's values (token tile m, row tile n,
// value i: token t0 + 16 m + g (+ 8 for i >= 2), row r0 + 8 n + 2 q + (i
// & 1)), added to p.
__device__ __forceinline__ void tc_block(float *p, int j, const int8_t *wb, const float *wsc, const int8_t *xb,
					 const float *xsc, long r0, long t0, int rows, int ntok, int nb)
{
	int lane = threadIdx.x & 31, g = lane >> 2, q = lane & 3;
	long rb = (long)nb * 32;
	unsigned a[TC_M][4], b[TC_N][2];
	float sx[TC_M][2], sw[TC_N][2];
	for (int m = 0; m < TC_M; m++) {
		long ta = t0 + 16 * m + g, tb = ta + 8;
		const int8_t *xa = xb + ta * rb + 32 * (long)j + 4 * q;
		const int8_t *xc = xb + tb * rb + 32 * (long)j + 4 * q;
		bool ina = ta < ntok, inb = tb < ntok;
		a[m][0] = ina ? *(const unsigned *)xa : 0;
		a[m][1] = inb ? *(const unsigned *)xc : 0;
		a[m][2] = ina ? *(const unsigned *)(xa + 16) : 0;
		a[m][3] = inb ? *(const unsigned *)(xc + 16) : 0;
		sx[m][0] = ina ? xsc[ta * nb + j] : 0.0f;
		sx[m][1] = inb ? xsc[tb * nb + j] : 0.0f;
	}
	for (int n = 0; n < TC_N; n++) {
		long rw = r0 + 8 * n + g;
		const int8_t *wr = wb + rw * rb + 32 * (long)j + 4 * q;
		bool in = rw < rows;
		b[n][0] = in ? *(const unsigned *)wr : 0;
		b[n][1] = in ? *(const unsigned *)(wr + 16) : 0;
		long rs = r0 + 8 * n + 2 * q;
		sw[n][0] = rs < rows ? wsc[rs * nb + j] : 0.0f;
		sw[n][1] = rs + 1 < rows ? wsc[(rs + 1) * nb + j] : 0.0f;
	}
	for (int m = 0; m < TC_M; m++) {
		for (int n = 0; n < TC_N; n++) {
			int c[4];
			mma_s8(c, a[m], b[n]);
			float *pp = p + (m * TC_N + n) * 4;
			for (int i = 0; i < 4; i++) {
				float sc = __fmul_rn(sw[n][i & 1], sx[m][i >> 1]);
				pp[i] = __fadd_rn(pp[i], __fmul_rn((float)c[i], sc));
			}
		}
	}
}

// The partial sum of class cls (the blocks j = cls, cls + 8, ...) into p,
// from 0.
__device__ __forceinline__ void tc_class(float *p, int cls, int groups, const int8_t *wb, const float *wsc,
					 const int8_t *xb, const float *xsc, long r0, long t0, int rows, int ntok, int nb)
{
	for (int e = 0; e < TC_E; e++)
		p[e] = 0.0f;
	for (int g = 0; g < groups; g++)
		tc_block(p, 8 * g + cls, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
}

EXT void __launch_bounds__(128) k_mm_q8_tc(float *dst, const int8_t *wb, const float *wsc, const int8_t *xb,
				   const float *xsc, int rows, int cols, int ntok, long dstride)
{
	int lane = threadIdx.x & 31, g = lane >> 2, q = lane & 3;
	long r0 = ((long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5)) * 8 * TC_N;
	long t0 = (long)blockIdx.y * 16 * TC_M;
	if (r0 >= rows)
		return;
	int nb = (cols + 31) >> 5, groups = cols >> 8;
	float p[TC_E], h0[TC_E], h1[TC_E], tot[TC_E];
	// (0 + 4) + (2 + 6)
	tc_class(p, 0, groups, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
	for (int e = 0; e < TC_E; e++)
		h0[e] = p[e];
	tc_class(p, 4, groups, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
	for (int e = 0; e < TC_E; e++)
		h0[e] = __fadd_rn(h0[e], p[e]);
	tc_class(p, 2, groups, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
	for (int e = 0; e < TC_E; e++)
		h1[e] = p[e];
	tc_class(p, 6, groups, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
	for (int e = 0; e < TC_E; e++)
		tot[e] = __fadd_rn(h0[e], __fadd_rn(h1[e], p[e]));
	// (1 + 5) + (3 + 7)
	tc_class(p, 1, groups, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
	for (int e = 0; e < TC_E; e++)
		h0[e] = p[e];
	tc_class(p, 5, groups, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
	for (int e = 0; e < TC_E; e++)
		h0[e] = __fadd_rn(h0[e], p[e]);
	tc_class(p, 3, groups, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
	for (int e = 0; e < TC_E; e++)
		h1[e] = p[e];
	tc_class(p, 7, groups, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
	for (int e = 0; e < TC_E; e++)
		tot[e] = __fadd_rn(tot[e], __fadd_rn(h0[e], __fadd_rn(h1[e], p[e])));
	// the blocks behind the groups, one by one
	for (int j = 8 * groups; j < nb; j++)
		tc_block(tot, j, wb, wsc, xb, xsc, r0, t0, rows, ntok, nb);
	for (int m = 0; m < TC_M; m++) {
		for (int n = 0; n < TC_N; n++) {
			for (int i = 0; i < 4; i++) {
				long t = t0 + 16 * m + g + 8 * (i >> 1);
				long r = r0 + 8 * n + 2 * q + (i & 1);
				if (t < ntok && r < rows)
					dst[t * dstride + r] = tot[(m * TC_N + n) * 4 + i];
			}
		}
	}
}

// Q4_0 times q8: the rows' 4-bit numbers (16 bytes for every block of 32:
// value i < 16 the low half of byte i, value i >= 16 the high half of
// byte i - 16, both less 8) at wb, rows * cols / 2 bytes, and the d of
// every block as f32 at wsc; then as k_mm_q8.
__device__ __forceinline__ void mm_q40_row(float *dst, const uint8_t *wb, const float *wsc, const int8_t *xb,
					   const float *xsc, long r, int cols, int ntok, long dstride)
{
	int lane = threadIdx.x & 31;
	int nb = cols >> 5, groups = cols >> 8, rest = nb - 8 * groups;
	int q = lane >> 2, sub = lane & 3;
	const uint8_t *wr = wb + r * (cols >> 1);
	const float *ws = wsc + r * nb;
	// values 8 sub .. 8 sub + 7: low (sub < 2) or high halves of bytes
	// 8 (sub & 1) .. 8 (sub & 1) + 7
	int shift = (sub >> 1) * 4, off = (sub & 1) * 8;
	for (int t0 = blockIdx.y * TT; t0 < ntok; t0 += gridDim.y * TT) {
		int nt = ntok - t0 < TT ? ntok - t0 : TT;
		float p[TT];
		for (int u = 0; u < TT; u++)
			p[u] = 0.0f;
		for (int g = 0; g < groups + (rest > 0); g++) {
			int j = 8 * g + q;
			bool here = g < groups || q < rest;
			int w0 = 0, w1 = 0;
			float sw = 0.0f;
			if (here) {
				const uint32_t *wv = (const uint32_t *)(wr + 16 * j + off);
				w0 = __vsub4((wv[0] >> shift) & 0x0f0f0f0fu, 0x08080808u);
				w1 = __vsub4((wv[1] >> shift) & 0x0f0f0f0fu, 0x08080808u);
				sw = ws[j];
			}
			for (int u = 0; u < TT; u++) {
				int s = 0;
				float sx = 0.0f;
				if (here && u < nt) {
					const int *xv = (const int *)(xb + (t0 + u) * (long)cols + 32 * j + 8 * sub);
					s = __dp4a(w0, xv[0], 0);
					s = __dp4a(w1, xv[1], s);
					sx = xsc[(t0 + u) * (long)nb + j];
				}
				s += __shfl_xor_sync(FULL, s, 1);
				s += __shfl_xor_sync(FULL, s, 2);
				float term = __fmul_rn((float)s, __fmul_rn(sw, sx));
				if (g < groups) {
					p[u] = __fadd_rn(p[u], term);
				} else {
					// fold the partial sums, then the rest one by one
					float v = p[u], o;
					o = __shfl_down_sync(FULL, v, 16);
					if (q < 4)
						v = __fadd_rn(v, o);
					o = __shfl_down_sync(FULL, v, 8);
					if (q < 2)
						v = __fadd_rn(v, o);
					o = __shfl_down_sync(FULL, v, 4);
					if (q < 1)
						v = __fadd_rn(v, o);
					v = __shfl_sync(FULL, v, 0);
					for (int k = 0; k < rest; k++)
						v = __fadd_rn(v, __shfl_sync(FULL, term, 4 * k));
					p[u] = v;
				}
			}
		}
		if (rest == 0) {
			for (int u = 0; u < TT; u++) {
				float v = p[u], o;
				o = __shfl_down_sync(FULL, v, 16);
				if (q < 4)
					v = __fadd_rn(v, o);
				o = __shfl_down_sync(FULL, v, 8);
				if (q < 2)
					v = __fadd_rn(v, o);
				o = __shfl_down_sync(FULL, v, 4);
				if (q < 1)
					v = __fadd_rn(v, o);
				p[u] = __shfl_sync(FULL, v, 0);
			}
		}
		if (lane < nt)
			dst[(t0 + lane) * dstride + r] = lane == 0 ? p[0] : lane == 1 ? p[1] : lane == 2 ? p[2] : p[3];
	}
}

EXT void k_mm_q40(float *dst, const uint8_t *wb, const float *wsc, const int8_t *xb, const float *xsc,
		  int rows, int cols, int ntok, long dstride)
{
	long r = (long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	if (r < rows)
		mm_q40_row(dst, wb, wsc, xb, xsc, r, cols, ntok, dstride);
}

// The 6-bit scale and min k of the 12 bytes s of a Q4_K block.
__device__ __forceinline__ void q4k_scale(const uint8_t *s, int k, int *sc, int *mn)
{
	if (k < 4) {
		*sc = s[k] & 63;
		*mn = s[k + 4] & 63;
	} else {
		*sc = (s[k + 4] & 15) | ((s[k - 4] >> 6) << 4);
		*mn = (s[k + 4] >> 4) | ((s[k] >> 6) << 4);
	}
}

// Q4_K times q8k: the rows' blocks as the file has them (144 bytes for
// every 256 values), x as k_q8k makes it.  8 threads a block (one part of
// 32 values each), 4 blocks a step of the warp; the row's sum takes the
// terms of its blocks one by one, in their order.
__device__ __forceinline__ void mm_q4k_row(float *dst, const uint8_t *w, const uint8_t *xq, long r, int cols,
					   int ntok, long dstride)
{
	int lane = threadIdx.x & 31;
	int nb = cols >> 8;
	int bi = lane >> 3, k = lane & 7;
	const uint8_t *wr = w + r * nb * 144;
	for (int t0 = blockIdx.y * TT; t0 < ntok; t0 += gridDim.y * TT) {
		int nt = ntok - t0 < TT ? ntok - t0 : TT;
		float total[TT];
		for (int u = 0; u < TT; u++)
			total[u] = 0.0f;
		for (int b0 = 0; b0 < nb; b0 += 4) {
			int b = b0 + bi;
			bool here = b < nb;
			uint4 qa = make_uint4(0, 0, 0, 0), qc = qa;
			int sc = 0, mn = 0;
			float d = 0.0f, dm = 0.0f;
			const uint8_t *blk = wr + (long)b * 144;
			if (here) {
				const uint4 *qv = (const uint4 *)(blk + 16 + 32 * (k >> 1));
				qa = qv[0];
				qc = qv[1];
				q4k_scale(blk + 4, k, &sc, &mn);
				d = __half2float(*(const __half *)blk);
				dm = __half2float(*(const __half *)(blk + 2));
			}
			int sh = 4 * (k & 1);
			uint32_t n0 = (qa.x >> sh) & 0x0f0f0f0fu, n1 = (qa.y >> sh) & 0x0f0f0f0fu;
			uint32_t n2 = (qa.z >> sh) & 0x0f0f0f0fu, n3 = (qa.w >> sh) & 0x0f0f0f0fu;
			uint32_t n4 = (qc.x >> sh) & 0x0f0f0f0fu, n5 = (qc.y >> sh) & 0x0f0f0f0fu;
			uint32_t n6 = (qc.z >> sh) & 0x0f0f0f0fu, n7 = (qc.w >> sh) & 0x0f0f0f0fu;
			for (int u = 0; u < TT; u++) {
				int S = 0, M = 0;
				float e = 0.0f;
				if (here && u < nt) {
					const uint8_t *xb = xq + ((t0 + u) * (long)nb + b) * 304;
					const uint4 *xv = (const uint4 *)(xb + 32 * k);
					uint4 xa = xv[0], xc = xv[1];
					int s = __dp4a((int)n0, (int)xa.x, 0);
					s = __dp4a((int)n1, (int)xa.y, s);
					s = __dp4a((int)n2, (int)xa.z, s);
					s = __dp4a((int)n3, (int)xa.w, s);
					s = __dp4a((int)n4, (int)xc.x, s);
					s = __dp4a((int)n5, (int)xc.y, s);
					s = __dp4a((int)n6, (int)xc.z, s);
					s = __dp4a((int)n7, (int)xc.w, s);
					const int16_t *xs = (const int16_t *)(xb + 256);
					S = sc * s;
					M = mn * (xs[2 * k] + xs[2 * k + 1]);
					e = *(const float *)(xb + 288);
				}
				S += __shfl_xor_sync(FULL, S, 1);
				S += __shfl_xor_sync(FULL, S, 2);
				S += __shfl_xor_sync(FULL, S, 4);
				M += __shfl_xor_sync(FULL, M, 1);
				M += __shfl_xor_sync(FULL, M, 2);
				M += __shfl_xor_sync(FULL, M, 4);
				float t2 = __fmul_rn(__fmul_rn(d, e), (float)S);
				float t4 = __fmul_rn(__fmul_rn(dm, e), (float)M);
				float term = __fsub_rn(t2, t4);
				for (int i = 0; i < 4 && b0 + i < nb; i++)
					total[u] = __fadd_rn(total[u], __shfl_sync(FULL, term, 8 * i));
			}
		}
		if (lane < nt)
			dst[(t0 + lane) * dstride + r] = lane == 0 ? total[0] : lane == 1 ? total[1] : lane == 2 ? total[2] : total[3];
	}
}

EXT void k_mm_q4k(float *dst, const uint8_t *w, const uint8_t *xq, int rows, int cols, int ntok, long dstride)
{
	long r = (long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	if (r < rows)
		mm_q4k_row(dst, w, xq, r, cols, ntok, dstride);
}

// Q6_K times q8k: the rows' blocks of 210 bytes each in 224 bytes (the
// rest zeros, so that every block begins at a multiple of 16; k_q6k_pad
// makes them), x as k_q8k makes it.  8 threads a block, 32 values each.
#define Q6K_PAD 224

__device__ __forceinline__ void mm_q6k_row(float *dst, const uint8_t *w, const uint8_t *xq, long r, int cols,
					   int ntok, long dstride)
{
	int lane = threadIdx.x & 31;
	int nb = cols >> 8;
	int bi = lane >> 3, j = lane & 7;
	// values 32 j .. 32 j + 31: half h, i = j mod 4
	int h = j >> 2, i = j & 3;
	const uint8_t *wr = w + r * nb * Q6K_PAD;
	for (int t0 = blockIdx.y * TT; t0 < ntok; t0 += gridDim.y * TT) {
		int nt = ntok - t0 < TT ? ntok - t0 : TT;
		float total[TT];
		for (int u = 0; u < TT; u++)
			total[u] = 0.0f;
		for (int b0 = 0; b0 < nb; b0 += 4) {
			int b = b0 + bi;
			bool here = b < nb;
			uint32_t v[8];
			int sc0 = 0, sc1 = 0;
			float d = 0.0f;
			for (int z = 0; z < 8; z++)
				v[z] = 0;
			if (here) {
				const uint8_t *blk = wr + (long)b * Q6K_PAD;
				const uint4 *lo = (const uint4 *)(blk + 64 * h + 32 * (i & 1));
				const uint4 *hi = (const uint4 *)(blk + 128 + 32 * h);
				uint4 l0 = lo[0], l1 = lo[1], h0 = hi[0], h1 = hi[1];
				uint32_t lw[8] = { l0.x, l0.y, l0.z, l0.w, l1.x, l1.y, l1.z, l1.w };
				uint32_t hw[8] = { h0.x, h0.y, h0.z, h0.w, h1.x, h1.y, h1.z, h1.w };
				int ls = i < 2 ? 0 : 4;
				for (int z = 0; z < 8; z++)
					v[z] = ((lw[z] >> ls) & 0x0f0f0f0fu) | (((hw[z] >> (2 * i)) & 0x03030303u) << 4);
				sc0 = (int8_t)blk[192 + 2 * j];
				sc1 = (int8_t)blk[192 + 2 * j + 1];
				d = __half2float(*(const __half *)(blk + 208));
			}
			for (int u = 0; u < TT; u++) {
				int S = 0;
				float e = 0.0f;
				if (here && u < nt) {
					const uint8_t *xb = xq + ((t0 + u) * (long)nb + b) * 304;
					const uint4 *xv = (const uint4 *)(xb + 32 * j);
					uint4 xa = xv[0], xc = xv[1];
					int s0 = __dp4a((int)v[0], (int)xa.x, 0);
					s0 = __dp4a((int)v[1], (int)xa.y, s0);
					s0 = __dp4a((int)v[2], (int)xa.z, s0);
					s0 = __dp4a((int)v[3], (int)xa.w, s0);
					int s1 = __dp4a((int)v[4], (int)xc.x, 0);
					s1 = __dp4a((int)v[5], (int)xc.y, s1);
					s1 = __dp4a((int)v[6], (int)xc.z, s1);
					s1 = __dp4a((int)v[7], (int)xc.w, s1);
					const int16_t *xs = (const int16_t *)(xb + 256);
					S = sc0 * (s0 - 32 * xs[2 * j]) + sc1 * (s1 - 32 * xs[2 * j + 1]);
					e = *(const float *)(xb + 288);
				}
				S += __shfl_xor_sync(FULL, S, 1);
				S += __shfl_xor_sync(FULL, S, 2);
				S += __shfl_xor_sync(FULL, S, 4);
				float term = __fmul_rn(__fmul_rn(d, e), (float)S);
				for (int z = 0; z < 4 && b0 + z < nb; z++)
					total[u] = __fadd_rn(total[u], __shfl_sync(FULL, term, 8 * z));
			}
		}
		if (lane < nt)
			dst[(t0 + lane) * dstride + r] = lane == 0 ? total[0] : lane == 1 ? total[1] : lane == 2 ? total[2] : total[3];
	}
}

EXT void k_mm_q6k(float *dst, const uint8_t *w, const uint8_t *xq, int rows, int cols, int ntok, long dstride)
{
	long r = (long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	if (r < rows)
		mm_q6k_row(dst, w, xq, r, cols, ntok, dstride);
}

// Several matrices that multiply the same vectors, in one launch (the
// queries, keys and values of a layer; the gate and up of an MLP): the
// table parts has for each of nparts (at most 4) its form (QM_Q8 for q8,
// 4 for Q4_0, 5 Q4_K, 6 Q6_K), the address of its weights, of their
// scales, its rows, the address of its products and their stride, 6 words
// each.  A warp for each row of them all; the vectors xb and xsc (q8), or
// xq (q8k).
EXT void k_mm_parts(const long *parts, int nparts, const int8_t *xb, const float *xsc, const uint8_t *xq,
		    int cols, int ntok)
{
	long r = (long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	for (int p = 0; p < nparts; p++) {
		const long *t = parts + 6 * p;
		long rows = t[3];
		if (r < rows) {
			int form = (int)t[0];
			float *dst = (float *)t[4];
			if (form == 1)
				mm_q8_row(dst, (const int8_t *)t[1], (const float *)t[2], xb, xsc, r, cols, ntok, t[5]);
			else if (form == 4)
				mm_q40_row(dst, (const uint8_t *)t[1], (const float *)t[2], xb, xsc, r, cols, ntok, t[5]);
			else if (form == 5)
				mm_q4k_row(dst, (const uint8_t *)t[1], xq, r, cols, ntok, t[5]);
			else
				mm_q6k_row(dst, (const uint8_t *)t[1], xq, r, cols, ntok, t[5]);
			return;
		}
		r -= rows;
	}
}

__device__ __forceinline__ void mma_s8_k16(int *c, const unsigned *a, unsigned b)
{
	asm volatile("mma.sync.aligned.m16n8k16.row.col.s32.s8.s8.s32 "
		     "{%0, %1, %2, %3}, {%4, %5}, {%6}, {%7, %8, %9, %10};\n"
		     : "=r"(c[0]), "=r"(c[1]), "=r"(c[2]), "=r"(c[3])
		     : "r"(a[0]), "r"(a[1]), "r"(b), "r"(0), "r"(0), "r"(0), "r"(0));
}

// Q4_K times q8k for blocks of many tokens, on the tensor cores: the
// numbers of k_mm_q4k, to the bit.  Each part of 32 values of a block is
// an mma of m16n8k32 (the 4-bit numbers as bytes); a part's whole number
// times its scale is added to the block's S, the mins times the vector's
// sums to its M (whole numbers, exact), and the block's term to the
// row's sum in the order of the blocks.  Tiles as k_mm_q8_tc.
EXT void __launch_bounds__(128) k_mm_q4k_tc(float *dst, const uint8_t *w, const uint8_t *xq, int rows, int cols,
				    int ntok, long dstride)
{
	int lane = threadIdx.x & 31, g = lane >> 2, q = lane & 3;
	long r0 = ((long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5)) * 8 * TC_N;
	long t0 = (long)blockIdx.y * 16 * TC_M;
	if (r0 >= rows)
		return;
	int nb = cols >> 8;
	float tot[TC_E];
	for (int e = 0; e < TC_E; e++)
		tot[e] = 0.0f;
	for (int b = 0; b < nb; b++) {
		int S[TC_E], M[TC_E];
		for (int e = 0; e < TC_E; e++) {
			S[e] = 0;
			M[e] = 0;
		}
		// the thread's rows: their blocks, scales and mins
		const uint8_t *blk[TC_N][2];
		int sc[TC_N][2][8], mn[TC_N][2][8];
		float d[TC_N][2], dm[TC_N][2];
		for (int n = 0; n < TC_N; n++) {
			for (int i = 0; i < 2; i++) {
				long r = r0 + 8 * n + 2 * q + i;
				if (r >= rows)
					r = rows - 1;
				blk[n][i] = w + (r * nb + b) * 144;
				for (int k = 0; k < 8; k++)
					q4k_scale(blk[n][i] + 4, k, &sc[n][i][k], &mn[n][i][k]);
				d[n][i] = __half2float(*(const __half *)blk[n][i]);
				dm[n][i] = __half2float(*(const __half *)(blk[n][i] + 2));
			}
		}
		// the tokens' blocks: their scales and the sums of 16
		float e[TC_M][2];
		int xs[TC_M][2][8];
		const uint8_t *xb[TC_M][2];
		bool tin[TC_M][2];
		for (int m = 0; m < TC_M; m++) {
			for (int i = 0; i < 2; i++) {
				long t = t0 + 16 * m + g + 8 * i;
				tin[m][i] = t < ntok;
				xb[m][i] = xq + ((tin[m][i] ? t : 0) * (long)nb + b) * 304;
				e[m][i] = tin[m][i] ? *(const float *)(xb[m][i] + 288) : 0.0f;
				const int16_t *s16 = (const int16_t *)(xb[m][i] + 256);
				for (int k = 0; k < 8; k++)
					xs[m][i][k] = tin[m][i] ? s16[2 * k] + s16[2 * k + 1] : 0;
			}
		}
		for (int k = 0; k < 8; k++) {
			unsigned a[TC_M][4], bb[TC_N][2];
			for (int m = 0; m < TC_M; m++) {
				const uint8_t *xa = xb[m][0] + 32 * k + 4 * q;
				const uint8_t *xc = xb[m][1] + 32 * k + 4 * q;
				a[m][0] = tin[m][0] ? *(const unsigned *)xa : 0;
				a[m][1] = tin[m][1] ? *(const unsigned *)xc : 0;
				a[m][2] = tin[m][0] ? *(const unsigned *)(xa + 16) : 0;
				a[m][3] = tin[m][1] ? *(const unsigned *)(xc + 16) : 0;
			}
			int sh = 4 * (k & 1);
			for (int n = 0; n < TC_N; n++) {
				// the B of the mma: column g is row r0 + 8 n + g
				long rw = r0 + 8 * n + g;
				const uint8_t *bw = w + ((rw < rows ? rw : rows - 1) * nb + b) * 144 + 16 + 32 * (k >> 1) + 4 * q;
				unsigned u0 = *(const unsigned *)bw, u1 = *(const unsigned *)(bw + 16);
				bb[n][0] = rw < rows ? (u0 >> sh) & 0x0f0f0f0fu : 0;
				bb[n][1] = rw < rows ? (u1 >> sh) & 0x0f0f0f0fu : 0;
			}
			for (int m = 0; m < TC_M; m++) {
				for (int n = 0; n < TC_N; n++) {
					int c[4];
					mma_s8(c, a[m], bb[n]);
					int *ss = S + (m * TC_N + n) * 4;
					for (int i = 0; i < 4; i++)
						ss[i] += sc[n][i & 1][k] * c[i];
				}
			}
		}
		for (int m = 0; m < TC_M; m++) {
			for (int n = 0; n < TC_N; n++) {
				for (int i = 0; i < 4; i++) {
					int ti = i >> 1, ri = i & 1;
					int mm = 0;
					for (int k = 0; k < 8; k++)
						mm += mn[n][ri][k] * xs[m][ti][k];
					int at = (m * TC_N + n) * 4 + i;
					M[at] = mm;
					float t2 = __fmul_rn(__fmul_rn(d[n][ri], e[m][ti]), (float)S[at]);
					float t4 = __fmul_rn(__fmul_rn(dm[n][ri], e[m][ti]), (float)M[at]);
					tot[at] = __fadd_rn(tot[at], __fsub_rn(t2, t4));
				}
			}
		}
	}
	for (int m = 0; m < TC_M; m++) {
		for (int n = 0; n < TC_N; n++) {
			for (int i = 0; i < 4; i++) {
				long t = t0 + 16 * m + g + 8 * (i >> 1);
				long r = r0 + 8 * n + 2 * q + (i & 1);
				if (t < ntok && r < rows)
					dst[t * dstride + r] = tot[(m * TC_N + n) * 4 + i];
			}
		}
	}
}

// Q6_K (in blocks of CU_Q6K_PAD bytes) times q8k for blocks of many
// tokens, on the tensor cores: the numbers of k_mm_q6k, to the bit.  Each
// part of 16 values (a scale of its own) is an mma of m16n8k16 of the
// 6-bit numbers (q + 32, 0 .. 63) as bytes; S of a block is the sum of
// the scales times (the part's whole number less 32 times the vector's
// sum of the part), and the blocks' terms are added in their order.
EXT void __launch_bounds__(128) k_mm_q6k_tc(float *dst, const uint8_t *w, const uint8_t *xq, int rows, int cols,
				    int ntok, long dstride)
{
	int lane = threadIdx.x & 31, g = lane >> 2, q = lane & 3;
	long r0 = ((long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5)) * 8 * TC_N;
	long t0 = (long)blockIdx.y * 16 * TC_M;
	if (r0 >= rows)
		return;
	int nb = cols >> 8;
	float tot[TC_E];
	for (int e = 0; e < TC_E; e++)
		tot[e] = 0.0f;
	for (int b = 0; b < nb; b++) {
		int S[TC_E];
		for (int e = 0; e < TC_E; e++)
			S[e] = 0;
		float d[TC_N][2];
		unsigned scw[TC_N][2][4];      // the 16 scales of a row, 4 a word
		for (int n = 0; n < TC_N; n++) {
			for (int i = 0; i < 2; i++) {
				long r = r0 + 8 * n + 2 * q + i;
				if (r >= rows)
					r = rows - 1;
				const uint8_t *bl = w + (r * nb + b) * 224;
				uint4 sv = *(const uint4 *)(bl + 192);
				scw[n][i][0] = sv.x;
				scw[n][i][1] = sv.y;
				scw[n][i][2] = sv.z;
				scw[n][i][3] = sv.w;
				d[n][i] = __half2float(*(const __half *)(bl + 208));
			}
		}
		float e[TC_M][2];
		const uint8_t *xb[TC_M][2];
		bool tin[TC_M][2];
		for (int m = 0; m < TC_M; m++) {
			for (int i = 0; i < 2; i++) {
				long t = t0 + 16 * m + g + 8 * i;
				tin[m][i] = t < ntok;
				xb[m][i] = xq + ((tin[m][i] ? t : 0) * (long)nb + b) * 304;
				e[m][i] = tin[m][i] ? *(const float *)(xb[m][i] + 288) : 0.0f;
			}
		}
#pragma unroll
		for (int k = 0; k < 16; k++) {
			// values v = 16 k + 4 q + j of the block: half h, i, l
			int v = 16 * k + 4 * q;
			int h = v >> 7, vv = v & 127, l = vv & 31, i2 = vv >> 5;
			unsigned a[TC_M][2], bb[TC_N];
			for (int m = 0; m < TC_M; m++) {
				a[m][0] = tin[m][0] ? *(const unsigned *)(xb[m][0] + 16 * k + 4 * q) : 0;
				a[m][1] = tin[m][1] ? *(const unsigned *)(xb[m][1] + 16 * k + 4 * q) : 0;
			}
			for (int n = 0; n < TC_N; n++) {
				long rw = r0 + 8 * n + g;
				const uint8_t *bl = w + ((rw < rows ? rw : rows - 1) * nb + b) * 224;
				unsigned lo = *(const unsigned *)(bl + 64 * h + l + 32 * (i2 & 1));
				unsigned hi = *(const unsigned *)(bl + 128 + 32 * h + l);
				unsigned u = ((lo >> (i2 < 2 ? 0 : 4)) & 0x0f0f0f0fu) | (((hi >> (2 * i2)) & 0x03030303u) << 4);
				bb[n] = rw < rows ? u : 0;
			}
			for (int m = 0; m < TC_M; m++) {
				for (int n = 0; n < TC_N; n++) {
					int c[4];
					mma_s8_k16(c, a[m], bb[n]);
					int *ss = S + (m * TC_N + n) * 4;
					for (int i = 0; i < 4; i++) {
						int sck = (int)(signed char)(scw[n][i & 1][k >> 2] >> (8 * (k & 3)));
						ss[i] += sck * c[i];
					}
				}
			}
		}
		// less 32 times the scales times the vector's sums of 16
		for (int m = 0; m < TC_M; m++) {
			for (int ti = 0; ti < 2; ti++) {
				int xs[16];
				const int16_t *s16 = (const int16_t *)(xb[m][ti] + 256);
#pragma unroll
				for (int k = 0; k < 16; k++)
					xs[k] = tin[m][ti] ? s16[k] : 0;
				for (int n = 0; n < TC_N; n++) {
					for (int ri = 0; ri < 2; ri++) {
						int corr = 0;
#pragma unroll
						for (int k = 0; k < 16; k++)
							corr += (int)(signed char)(scw[n][ri][k >> 2] >> (8 * (k & 3))) * xs[k];
						S[(m * TC_N + n) * 4 + 2 * ti + ri] -= 32 * corr;
					}
				}
			}
		}
		for (int at = 0; at < TC_E; at++) {
			int m = at / (TC_N * 4), n = (at / 4) % TC_N, i = at & 3;
			float t2 = __fmul_rn(__fmul_rn(d[n][i & 1], e[m][i >> 1]), (float)S[at]);
			tot[at] = __fadd_rn(tot[at], t2);
		}
	}
	for (int m = 0; m < TC_M; m++) {
		for (int n = 0; n < TC_N; n++) {
			for (int i = 0; i < 4; i++) {
				long t = t0 + 16 * m + g + 8 * (i >> 1);
				long r = r0 + 8 * n + 2 * q + (i & 1);
				if (t < ntok && r < rows)
					dst[t * dstride + r] = tot[(m * TC_N + n) * 4 + i];
			}
		}
	}
}

// Blocks of n bytes from src to blocks of 224 at dst, zeros behind each;
// count blocks.  A thread for each 16 bytes of a block of dst.
EXT void k_q6k_pad(uint8_t *dst, const uint8_t *src, long count)
{
	long b = blockIdx.x * (long)(blockDim.x / 14) + threadIdx.x / 14;
	int c = threadIdx.x % 14;
	if (threadIdx.x >= 14 * (blockDim.x / 14) || b >= count)
		return;
	for (int i = 0; i < 16; i++) {
		int at = 16 * c + i;
		dst[b * Q6K_PAD + at] = at < 210 ? src[b * 210 + at] : 0;
	}
}

// The Q4_0 blocks at src (18 bytes: d as f16, 16 bytes) of rows of cols
// values as the halves at wb and the d at wsc (f32) of k_mm_q40.  A
// thread for each block.
EXT void k_q40_split(uint8_t *wb, float *wsc, const uint8_t *src, long count)
{
	long b = blockIdx.x * (long)blockDim.x + threadIdx.x;
	if (b >= count)
		return;
	const uint8_t *s = src + b * 18;
	wsc[b] = __half2float(__ushort_as_half((unsigned short)(s[0] | (s[1] << 8))));
	for (int i = 0; i < 16; i++)
		wb[b * 16 + i] = s[2 + i];
}

// The Q8_0 blocks at src (34 bytes: d as f16, 32 signed bytes) as q8 in
// the layout of k_q8, the d as the scale: the CPU engine's copy of them.
// A thread for each block (count of them, from block b0 of the matrix).
EXT void k_q80_split(int8_t *qb, float *qs, const uint8_t *src, long count, long b0)
{
	long b = blockIdx.x * (long)blockDim.x + threadIdx.x;
	if (b >= count)
		return;
	const uint8_t *s = src + b * 34;
	qs[b0 + b] = __half2float(__ushort_as_half((unsigned short)(s[0] | (s[1] << 8))));
	for (int i = 0; i < 32; i++)
		qb[(b0 + b) * 32 + i] = (int8_t)s[2 + i];
}

// bf16 (k_mm_bf16) or f32 (k_mm_f32) rows times f32 vectors (xstride
// apart): each thread takes 8 values of every 256, in order; the warp's
// sum in halves.
EXT void k_mm_bf16(float *dst, const __nv_bfloat16 *w, const float *x, int rows, int cols, int ntok,
		   long dstride, long xstride)
{
	int lane = threadIdx.x & 31;
	long r = (long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	if (r >= rows)
		return;
	const __nv_bfloat16 *wr = w + r * cols;
	for (int t = blockIdx.y; t < ntok; t += gridDim.y) {
		const float *xr = x + t * xstride;
		float s = 0.0f;
		for (int c = 8 * lane; c < cols; c += 256) {
			for (int i = 0; i < 8 && c + i < cols; i++)
				s = fmaf(__bfloat162float(wr[c + i]), xr[c + i], s);
		}
		s = warp_sum(s);
		if (lane == 0)
			dst[t * dstride + r] = s;
	}
}

EXT void k_mm_f32(float *dst, const float *w, const float *x, int rows, int cols, int ntok,
		  long dstride, long xstride)
{
	int lane = threadIdx.x & 31;
	long r = (long)blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
	if (r >= rows)
		return;
	const float *wr = w + r * cols;
	for (int t = blockIdx.y; t < ntok; t += gridDim.y) {
		const float *xr = x + t * xstride;
		float s = 0.0f;
		for (int c = 8 * lane; c < cols; c += 256) {
			for (int i = 0; i < 8 && c + i < cols; i++)
				s = fmaf(wr[c + i], xr[c + i], s);
		}
		s = warp_sum(s);
		if (lane == 0)
			dst[t * dstride + r] = s;
	}
}

// === Heads ===

// The norms and rotations of the heads of a layer for the block's tokens,
// and their keys and values into the caches (attn.al, heads).  A block
// for each head (nh query heads, then nkv key heads unless the layer
// takes its keys from another: nkv 0) of each token (grid y).
//
//   qsrc, qsstride  the queries as the matrix gave them; with gate
//                   (gated 1) each head is its query and then its gate,
//                   2 hd values, and the gates go to gate (qstride a
//                   token)
//   q, qstride      the queries, normed and turned (q may be qsrc)
//   k, v, kvstride  the keys and values (v: k when k_eq_v)
//   qn, kn          the weights of the heads' norms (0: no norm)
//   flags           1 norms of the heads, 2 k = v, 4 a norm of v, 8 the
//                   caches are f32 (else bf16)
//   cs, sn          the rotation's cos and sin of the block's tokens,
//                   rstride a token; half pairs turn, the second of a
//                   pair fh further (kind 0) or its neighbour (kind 1)
//   kc, vc          the caches: head j's row p at (j * rows + p) * hd;
//                   token b's row is row0 + b
EXT void k_heads(const float *qsrc, long qsstride, float *q, long qstride, float *gate,
		 const float *k, const float *v, long kvstride,
		 const float *qn, const float *kn, int flags, int nh, int nkv, int hd,
		 const float *cs, const float *sn, long rstride, int kind, int half, int fh,
		 void *kc, void *vc, long rows, long row0, double eps)
{
	__shared__ float xs[1024];
	__shared__ float vs[1024];
	__shared__ float part[32];
	int head = blockIdx.x;
	long b = blockIdx.y;
	bool isq = head < nh;
	const float *src;
	const float *nw = isq ? qn : kn;
	if (isq) {
		src = qsrc + b * qsstride + (gate != 0 ? 2 * head * hd : head * hd);
	} else {
		src = k + b * kvstride + (head - nh) * hd;
	}
	for (int i = threadIdx.x; i < hd; i += blockDim.x) {
		xs[i] = src[i];
		if (!isq)
			vs[i] = (flags & 2) ? src[i] : v[b * kvstride + (head - nh) * hd + i];
	}
	__syncthreads();
	if (isq && gate != 0) {
		for (int i = threadIdx.x; i < hd; i += blockDim.x)
			gate[b * qstride + head * hd + i] = src[hd + i];
	}
	if (flags & 1) {
		float s = 0.0f;
		for (int i = threadIdx.x; i < hd; i += blockDim.x)
			s += xs[i] * xs[i];
		s = block_sum(s, part);
		float sc = block_scale(s, hd, eps, part);
		for (int i = threadIdx.x; i < hd; i += blockDim.x) {
			float x = __fmul_rn(xs[i], sc);
			if (nw != 0)
				x = __fmul_rn(x, nw[i]);
			xs[i] = x;
		}
		__syncthreads();
	}
	// the rotation
	const float *c = cs + b * rstride, *s = sn + b * rstride;
	if (kind == 0) {
		for (int i = threadIdx.x; i < half; i += blockDim.x) {
			float x1 = xs[i], x2 = xs[fh + i];
			xs[i] = __fsub_rn(__fmul_rn(x1, c[i]), __fmul_rn(x2, s[i]));
			xs[fh + i] = __fadd_rn(__fmul_rn(x1, s[i]), __fmul_rn(x2, c[i]));
		}
		__syncthreads();
	} else {
		float e[4], d[4];
		int m = 0;
		for (int i = threadIdx.x; i < half && m < 4; i += blockDim.x, m++) {
			e[m] = xs[2 * i];
			d[m] = xs[2 * i + 1];
		}
		__syncthreads();
		m = 0;
		for (int i = threadIdx.x; i < half && m < 4; i += blockDim.x, m++) {
			xs[i] = __fsub_rn(__fmul_rn(e[m], c[i]), __fmul_rn(d[m], s[i]));
			xs[half + i] = __fadd_rn(__fmul_rn(e[m], s[i]), __fmul_rn(d[m], c[i]));
		}
		__syncthreads();
	}
	if (isq) {
		float *dq = q + b * qstride + head * hd;
		for (int i = threadIdx.x; i < hd; i += blockDim.x)
			dq[i] = xs[i];
		return;
	}
	if (flags & 4) {
		float s2 = 0.0f;
		for (int i = threadIdx.x; i < hd; i += blockDim.x)
			s2 += vs[i] * vs[i];
		s2 = block_sum(s2, part);
		float sc = block_scale(s2, hd, eps, part);
		for (int i = threadIdx.x; i < hd; i += blockDim.x)
			vs[i] = __fmul_rn(vs[i], sc);
	}
	long at = ((long)(head - nh) * rows + row0 + b) * hd;
	for (int i = threadIdx.x; i < hd; i += blockDim.x) {
		if (flags & 8) {
			((float *)kc)[at + i] = xs[i];
			((float *)vc)[at + i] = vs[i];
		} else {
			((__nv_bfloat16 *)kc)[at + i] = __float2bfloat16_rn(xs[i]);
			((__nv_bfloat16 *)vc)[at + i] = __float2bfloat16_rn(vs[i]);
		}
	}
}

// === Attention ===

// A piece of the attention of token b (grid z) and query head h (grid
// y): the positions of piece p0 + blockIdx.x (ATT_PIECE of them, from a
// multiple of ATT_PIECE) that the token sees, lo .. its position.  Its
// largest score m, the sum l of exp(score - m), and the sum of the values
// times exp(score - m), at part ((b * nh + h) * npieces + blockIdx.x) *
// (hd + 2): m, l, then hd values (l 0: the piece has none of them).
//
//   q          the queries, qstride a token, hd a head
//   kc, vc     the caches of the layer (k_heads): rows rows a key head,
//              position p at row p - base; f32 when f32 is 1, else bf16
//   pos0       the position of the first token of the block (tokens b0 +
//              grid z)
//   window     0: every position; else the last window positions
//   scale      the scores times this
EXT void __launch_bounds__(128) k_att_part(float *part, const float *q, long qstride, const void *kc, const void *vc,
		    int f32, long rows, long base, int nh, int nkv, int hd, long pos0, int b0,
		    int window, float scale, int npieces)
{
	__shared__ float sc[ATT_PIECE];
	__shared__ float red[32];
	int h = blockIdx.y;
	long b = b0 + blockIdx.z;
	long pos = pos0 + b;
	long lo = 0;
	if (window > 0 && pos >= window)
		lo = pos - window + 1;
	long first = lo / ATT_PIECE;
	long piece = first + blockIdx.x;
	float *out = part + (((long)blockIdx.z * nh + h) * npieces + blockIdx.x) * (hd + 2);
	long a = piece * ATT_PIECE, e = a + ATT_PIECE - 1;
	if (a < lo)
		a = lo;
	if (e > pos)
		e = pos;
	if (a > e) {
		if (threadIdx.x == 0) {
			out[0] = -INFINITY;
			out[1] = 0.0f;
		}
		return;
	}
	int n = (int)(e - a + 1);
	int kvh = h / (nh / nkv);
	int lane = threadIdx.x & 31, w = threadIdx.x >> 5, nw = blockDim.x >> 5;
	// the query: 8 values of every 256 in each thread of a warp
	const float *qh = q + b * qstride + h * hd;
	float qr[4][8];
#pragma unroll
	for (int c = 0; c < 4; c++) {
		int d = 256 * c + 8 * lane;
#pragma unroll
		for (int i = 0; i < 8; i++)
			qr[c][i] = d + i < hd ? qh[d + i] : 0.0f;
	}
	long r0 = (long)kvh * rows + (a - base);
	// the scores: a warp for every key, the key's values 8 a thread
	for (int p = w; p < n; p += nw) {
		float s = 0.0f;
#pragma unroll
		for (int c = 0; c < 4; c++) {
			int d = 256 * c + 8 * lane;
			if (d < hd) {
				float kv[8];
				if (f32) {
					const float4 *kr = (const float4 *)((const float *)kc + (r0 + p) * hd + d);
					float4 x0 = kr[0], x1 = kr[1];
					kv[0] = x0.x; kv[1] = x0.y; kv[2] = x0.z; kv[3] = x0.w;
					kv[4] = x1.x; kv[5] = x1.y; kv[6] = x1.z; kv[7] = x1.w;
				} else {
					uint4 x = *(const uint4 *)((const __nv_bfloat16 *)kc + (r0 + p) * hd + d);
					unsigned u[4] = { x.x, x.y, x.z, x.w };
#pragma unroll
					for (int i = 0; i < 4; i++) {
						kv[2 * i] = __uint_as_float(u[i] << 16);
						kv[2 * i + 1] = __uint_as_float(u[i] & 0xffff0000u);
					}
				}
#pragma unroll
				for (int i = 0; i < 8; i++)
					s = fmaf(qr[c][i], kv[i], s);
			}
		}
		s = warp_sum(s);
		if (lane == 0)
			sc[p] = scale != 1.0f ? __fmul_rn(s, scale) : s;
	}
	__syncthreads();
	float m = -INFINITY;
	for (int p = threadIdx.x; p < n; p += blockDim.x)
		m = fmaxf(m, sc[p]);
	m = block_max(m, red);
	float l = 0.0f;
	for (int p = threadIdx.x; p < n; p += blockDim.x) {
		float x = expf(sc[p] - m);
		sc[p] = x;
		l += x;
	}
	l = block_sum(l, red);
	__syncthreads();
	// the values: two of a head a thread, the positions in their order
	for (int i = 2 * threadIdx.x; i < hd; i += 2 * blockDim.x) {
		float o0 = 0.0f, o1 = 0.0f;
		if (f32) {
			const float *vr = (const float *)vc + r0 * hd + i;
			for (int p = 0; p < n; p++) {
				float2 v = *(const float2 *)(vr + (long)p * hd);
				o0 = fmaf(sc[p], v.x, o0);
				o1 = fmaf(sc[p], v.y, o1);
			}
		} else {
			const __nv_bfloat16 *vr = (const __nv_bfloat16 *)vc + r0 * hd + i;
			for (int p = 0; p < n; p++) {
				unsigned u = *(const unsigned *)(vr + (long)p * hd);
				o0 = fmaf(sc[p], __uint_as_float(u << 16), o0);
				o1 = fmaf(sc[p], __uint_as_float(u & 0xffff0000u), o1);
			}
		}
		out[2 + i] = o0;
		if (i + 1 < hd)
			out[3 + i] = o1;
	}
	if (threadIdx.x == 0) {
		out[0] = m;
		out[1] = l;
	}
}

// The pieces of token b (grid y) and head h (grid x) together, in their
// order: the attention, into att (astride a token, hd a head), times
// sigmoid(gate) when gate is not 0 (gstride a token); made q8 for the
// next product into qb and qs when q8 is 1 (hd a multiple of 32: a q8
// block within a head; qcols the values of a token there).
EXT void k_att_join(float *att, long astride, const float *part, const float *gate, long gstride,
		    int nh, int hd, int npieces, int b0, int q8, int8_t *qb, float *qs, int qcols)
{
	int h = blockIdx.x;
	long b = b0 + blockIdx.y;
	const float *pp = part + ((long)blockIdx.y * nh + h) * npieces * (hd + 2);
	for (int i0 = 0; i0 < hd; i0 += blockDim.x) {
		int i = i0 + threadIdx.x;
		float y = 0.0f;
		if (i < hd) {
			float m = -INFINITY, l = 0.0f, o = 0.0f;
			for (int p = 0; p < npieces; p++) {
				const float *x = pp + (long)p * (hd + 2);
				float lp = x[1];
				if (lp == 0.0f)
					continue;
				float mp = x[0];
				if (l == 0.0f) {
					m = mp;
					l = lp;
					o = x[2 + i];
					continue;
				}
				float mm = fmaxf(m, mp);
				float fa = expf(m - mm), fb = expf(mp - mm);
				l = __fadd_rn(__fmul_rn(l, fa), __fmul_rn(lp, fb));
				o = __fadd_rn(__fmul_rn(o, fa), __fmul_rn(x[2 + i], fb));
				m = mm;
			}
			y = __fdiv_rn(o, l);
			if (gate != 0) {
				float g = gate[b * gstride + h * hd + i];
				y = __fdiv_rn(y, 1.0f + expf(-g));
			}
			att[b * astride + h * hd + i] = y;
		}
		if (q8 && i0 + (threadIdx.x & ~31) < hd)
			quant_q8(y, true, (h * hd + i) >> 5, qcols, b, qb, qs);
	}
}

// === The rest of a layer ===

// gate = act(gate) times up, n values a token (stride apart), ntok tokens
// (grid y), blocks of 256 threads; made 8-bit for the next product
// (qmode) into qb and qs, or qk.
EXT void k_act(float *gate, const float *up, long n, long stride, int act, int qmode,
	       int8_t *qb, float *qs, uint8_t *qk)
{
	__shared__ float red[32];
	long t = blockIdx.y;
	long i = blockIdx.x * (long)blockDim.x + threadIdx.x;
	float m = 0.0f;
	if (i < n) {
		float g = gate[t * stride + i];
		float a = act == ACT_GELU ? gelu_tanh(g) : silu(g);
		m = __fmul_rn(a, up[t * stride + i]);
		gate[t * stride + i] = m;
	}
	if (qmode == QM_Q8) {
		if (blockIdx.x * (long)blockDim.x + (threadIdx.x & ~31) < ((n + 31) & ~31L))
			quant_q8(m, i < n, (int)(i >> 5), (int)n, t, qb, qs);
	} else if (qmode == QM_Q8K) {
		quant_q8k(m, (int)(i >> 8), (int)n, t, qk, red);
	}
}

// x += bias, n values a token (stride apart).
EXT void k_bias(float *x, const float *bias, long n, long stride)
{
	long t = blockIdx.y;
	for (long i = blockIdx.x * (long)blockDim.x + threadIdx.x; i < n; i += (long)gridDim.x * blockDim.x)
		x[t * stride + i] = __fadd_rn(x[t * stride + i], bias[i]);
}

// The per-layer inputs of Gemma 4 E2B and E4B (ffn.al, per_layer_inputs):
// for token b (grid y) and layer l (grid x), c = the projection's ctx
// times pscale, normed (with w), plus the token's own row tok (already
// times its scale), times iscale, into pin.  pd values each, nl * pd a
// token.
EXT void __launch_bounds__(1024) k_ple_in(float *pin, const float *ctx, const float *tok, const float *w, int nl, int pd,
		  float pscale, double eps, float iscale)
{
	__shared__ float part[32];
	long at = (long)blockIdx.y * nl * pd + (long)blockIdx.x * pd;
	float s = 0.0f;
	for (int i = threadIdx.x; i < pd; i += blockDim.x) {
		float c = __fmul_rn(ctx[at + i], pscale);
		s += c * c;
	}
	s = block_sum(s, part);
	float sc = block_scale(s, pd, eps, part);
	for (int i = threadIdx.x; i < pd; i += blockDim.x) {
		float c = __fmul_rn(__fmul_rn(__fmul_rn(ctx[at + i], pscale), sc), w[i]);
		pin[at + i] = __fmul_rn(__fadd_rn(c, tok[at + i]), iscale);
	}
}

// pg = gelu(pg) times the per-layer input of layer li, pd values a token
// (grid y), blocks of 256 threads; made 8-bit (qmode) as by k_act.
EXT void k_ple_gate(float *pg, const float *pin, int li, int nl, int pd, int qmode,
		    int8_t *qb, float *qs, uint8_t *qk)
{
	__shared__ float red[32];
	long t = blockIdx.y;
	int i = blockIdx.x * blockDim.x + threadIdx.x;
	float m = 0.0f;
	if (i < pd) {
		float g = gelu_tanh(pg[t * pd + i]);
		m = __fmul_rn(g, pin[t * nl * pd + (long)li * pd + i]);
		pg[t * pd + i] = m;
	}
	if (qmode == QM_Q8) {
		if (blockIdx.x * blockDim.x + (threadIdx.x & ~31) < ((pd + 31) & ~31))
			quant_q8(m, i < pd, i >> 5, pd, t, qb, qs);
	} else if (qmode == QM_Q8K) {
		quant_q8k(m, i >> 8, pd, t, qk, red);
	}
}

// === Logits ===

// The best of two (value, place): the larger, the first of equal ones.
__device__ __forceinline__ void best_of(float *m, int *mi, float om, int oi)
{
	if (om > *m || (om == *m && oi < *mi)) {
		*m = om;
		*mi = oi;
	}
}

// For piece c (grid x, chunk logits each) of row r (grid y) of n logits:
// times scale (unless 1), then cap tanh(x / cap) (unless cap is 0); the
// largest of the piece (the first of equal ones) into pbest and ptop at
// r * gridDim.x + c.
EXT void k_logits(float *lg, int n, float scale, float cap, int chunk, int *pbest, float *ptop)
{
	__shared__ float bv[32];
	__shared__ int bi[32];
	float *row = lg + (long)blockIdx.y * n;
	float m = -INFINITY;
	int mi = 0x7fffffff;
	int a = blockIdx.x * chunk, e = a + chunk < n ? a + chunk : n;
	for (int i = a + threadIdx.x; i < e; i += blockDim.x) {
		float x = row[i];
		if (scale != 1.0f)
			x = __fmul_rn(x, scale);
		if (cap > 0.0f)
			x = __fmul_rn(tanhf(__fmul_rn(x, __fdiv_rn(1.0f, cap))), cap);
		row[i] = x;
		best_of(&m, &mi, x, i);
	}
	for (int o = 16; o > 0; o >>= 1)
		best_of(&m, &mi, __shfl_xor_sync(FULL, m, o), __shfl_xor_sync(FULL, mi, o));
	int lane = threadIdx.x & 31, w = threadIdx.x >> 5, nw = blockDim.x >> 5;
	if (lane == 0) {
		bv[w] = m;
		bi[w] = mi;
	}
	__syncthreads();
	if (w == 0) {
		m = lane < nw ? bv[lane] : -INFINITY;
		mi = lane < nw ? bi[lane] : 0x7fffffff;
		for (int o = 16; o > 0; o >>= 1)
			best_of(&m, &mi, __shfl_xor_sync(FULL, m, o), __shfl_xor_sync(FULL, mi, o));
		if (lane == 0) {
			pbest[blockIdx.y * gridDim.x + blockIdx.x] = mi;
			ptop[blockIdx.y * gridDim.x + blockIdx.x] = m;
		}
	}
}

// The best of the pieces of row r (a warp, grid x): best[r], top[r].
EXT void k_logits_join(const int *pbest, const float *ptop, int pieces, int *best, float *top)
{
	int lane = threadIdx.x & 31;
	float m = -INFINITY;
	int mi = 0x7fffffff;
	for (int c = lane; c < pieces; c += 32)
		best_of(&m, &mi, ptop[blockIdx.x * pieces + c], pbest[blockIdx.x * pieces + c]);
	for (int o = 16; o > 0; o >>= 1)
		best_of(&m, &mi, __shfl_xor_sync(FULL, m, o), __shfl_xor_sync(FULL, mi, o));
	if (lane == 0) {
		best[blockIdx.x] = mi;
		top[blockIdx.x] = m;
	}
}
