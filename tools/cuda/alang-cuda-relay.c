// alang-cuda-relay: NVIDIA's GPUs for programs of alang (lib/cuda.al).
//
// A program of alang on Linux has no C library, and the driver of CUDA
// (libcuda.so.1) is one: it needs the loader, threads and the memory of
// threads of the C library.  So the program starts this relay with a
// socket as its descriptor 3, and the relay makes the calls of the
// driver for it: memory of the GPU, copies, modules of PTX, their
// kernels, launches.  The program sends its commands in batches, many
// launches at a time, and the relay answers each batch once: whether
// every command of it was done, the results (an address, a number), the
// bytes that it copied from the GPU, and the reason of a failure.
//
//   alang-cuda-relay
//
// with the environment ALANG_CUDA_FD (the socket, default 3) and
// ALANG_CUDA_DEVICE (the number of the GPU, default 0; CUDA_VISIBLE_DEVICES
// holds as for every program of CUDA).  The relay ends when the program
// closes the socket, and with it every allocation of the GPU.  It loads
// libcuda.so.1 with dlopen, so it needs no part of the CUDA toolkit, to
// build or to run: the driver of the GPU alone.  tools/cuda/build.sh
// builds it.
//
// A batch is a word of 8 bytes (little-endian, as every word here), the
// bytes of the commands that follow, and the commands.  A command is a
// word, op | words << 16 (words: the command's length in words, this one
// too), and its words.  The answer: status (0, or the error of CUDA, or
// one of the relay's own, ERR_*), the number of the command that failed,
// the number of words of results, the number of bytes of data, the
// length of the reason, then the results, the data and the reason.  A
// command after one that failed is not done.
//
//   OP_INFO     -> the driver's version, the number of GPUs, the GPU's
//                  number, its compute capability (major, minor), its
//                  processors (SMs), its memory and what of it is free,
//                  the most shared memory of a block (opt-in), its L2,
//                  the width of its memory's bus, the clock of the memory
//                  and of the GPU (kHz); its name as data
//   OP_ALLOC    bytes -> the address on the GPU
//   OP_FREE     address
//   OP_PUT      address, bytes, the bytes (to a word's end): to the GPU
//   OP_GET      address, bytes -> the bytes as data
//   OP_COPY     to, from, bytes: on the GPU, in the order of the launches
//   OP_ZERO     address, bytes: zero bytes, in the order of the launches
//   OP_MODULE   bytes, the text of PTX (0 at its end) -> the module's number
//   OP_FUNC     module, bytes, the name (0 at its end) -> the kernel's number
//   OP_LAUNCH   kernel, grid x y z, block x y z, shared bytes, n, n words:
//               the kernel's parameters, each in a word of its own (one of
//               4 bytes in the low half)
//   OP_SMEM     kernel, bytes: the shared memory that a launch may ask
//   OP_SYNC     wait until the GPU has done everything before
//   OP_MARK     n: event n (below MAX_EVENTS) when the GPU gets there
//   OP_ELAPSED  a, b -> the nanoseconds from event a to event b
//   OP_CLOCK    -> the relay's clock (CLOCK_MONOTONIC, nanoseconds): how
//               long the relay takes over the commands between two
//
// Copies to and from the GPU wait for the launches before them; launches
// go in order on the stream of the context (the legacy stream), so a
// batch of launches runs on the GPU while the program prepares the next.

#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

enum {
	OP_INFO = 1, OP_ALLOC = 2, OP_FREE = 3, OP_PUT = 4, OP_GET = 5,
	OP_COPY = 6, OP_ZERO = 7, OP_MODULE = 8, OP_FUNC = 9, OP_LAUNCH = 10,
	OP_SMEM = 11, OP_SYNC = 12, OP_MARK = 13, OP_ELAPSED = 14, OP_CLOCK = 15
};

// The relay's own errors (CUDA's are below 1000).
enum {
	ERR_COMMAND = 2001,	// a command that the relay does not know
	ERR_SHORT = 2002,	// a command shorter than its words
	ERR_NUMBER = 2003,	// no such module, kernel or event
	ERR_MEMORY = 2004	// the relay has no memory for a batch
};

#define MAX_EVENTS 64
#define MAX_PARAMS 64

// The types of the driver, without its header.
typedef int CUresult;
typedef int CUdevice;
typedef unsigned long long CUdeviceptr;
typedef void *CUcontext;
typedef void *CUmodule;
typedef void *CUfunction;
typedef void *CUstream;
typedef void *CUevent;

// Attributes of a device (cuDeviceGetAttribute) and of a function.
enum {
	ATTR_CLOCK = 13, ATTR_SMS = 16, ATTR_MEM_CLOCK = 36, ATTR_BUS = 37,
	ATTR_L2 = 38, ATTR_MAJOR = 75, ATTR_MINOR = 76, ATTR_SMEM_OPTIN = 97
};
#define FUNC_MAX_DYNAMIC_SHARED 8
// cuModuleLoadDataEx: the buffers of the JIT's messages.
#define JIT_INFO_BUFFER 3
#define JIT_INFO_SIZE 4
#define JIT_ERROR_BUFFER 5
#define JIT_ERROR_SIZE 6

static struct {
	CUresult (*Init)(unsigned);
	CUresult (*DriverGetVersion)(int *);
	CUresult (*DeviceGetCount)(int *);
	CUresult (*DeviceGet)(CUdevice *, int);
	CUresult (*DeviceGetName)(char *, int, CUdevice);
	CUresult (*DeviceGetAttribute)(int *, int, CUdevice);
	CUresult (*DeviceTotalMem)(size_t *, CUdevice);
	CUresult (*PrimaryCtxRetain)(CUcontext *, CUdevice);
	CUresult (*CtxSetCurrent)(CUcontext);
	CUresult (*CtxSynchronize)(void);
	CUresult (*MemGetInfo)(size_t *, size_t *);
	CUresult (*MemAlloc)(CUdeviceptr *, size_t);
	CUresult (*MemFree)(CUdeviceptr);
	CUresult (*MemAllocHost)(void **, size_t);
	CUresult (*MemFreeHost)(void *);
	CUresult (*MemcpyHtoD)(CUdeviceptr, const void *, size_t);
	CUresult (*MemcpyDtoH)(void *, CUdeviceptr, size_t);
	CUresult (*MemcpyDtoDAsync)(CUdeviceptr, CUdeviceptr, size_t, CUstream);
	CUresult (*MemsetD8Async)(CUdeviceptr, unsigned char, size_t, CUstream);
	CUresult (*ModuleLoadDataEx)(CUmodule *, const void *, unsigned, int *, void **);
	CUresult (*ModuleGetFunction)(CUfunction *, CUmodule, const char *);
	CUresult (*FuncSetAttribute)(CUfunction, int, int);
	CUresult (*LaunchKernel)(CUfunction, unsigned, unsigned, unsigned,
				 unsigned, unsigned, unsigned, unsigned,
				 CUstream, void **, void **);
	CUresult (*EventCreate)(CUevent *, unsigned);
	CUresult (*EventRecord)(CUevent, CUstream);
	CUresult (*EventSynchronize)(CUevent);
	CUresult (*EventElapsedTime)(float *, CUevent, CUevent);
	CUresult (*GetErrorName)(CUresult, const char **);
	CUresult (*GetErrorString)(CUresult, const char **);
} cu;

static int g_fd = 3;
static CUdevice g_dev;
static int g_devnum;
static int g_ready;			// 1 once the context is there
static CUresult g_init_err;		// why it is not,
static char g_init_why[1024];		// in words

static CUmodule *g_mods;
static int g_nmods, g_capmods;
static CUfunction *g_funcs;
static int g_nfuncs, g_capfuncs;
static CUevent g_events[MAX_EVENTS];

// The batch, the results, the data and the reason of the answer.  The
// batch and the data are in pinned memory once the context is there, so
// that copies to and from the GPU go straight from them.
static unsigned char *g_in;
static size_t g_incap;
static int g_in_pinned;
static unsigned char *g_data;
static size_t g_datacap, g_datalen;
// The most bytes of a batch, and of what one command reads from the GPU.
#define MOST_BYTES ((uint64_t)1 << 40)
static int g_data_pinned;
static uint64_t *g_res;
static size_t g_rescap, g_nres;
static char g_why[16384];

static void put64(unsigned char *p, uint64_t v) { memcpy(p, &v, 8); }
static uint64_t get64(const unsigned char *p) { uint64_t v; memcpy(&v, p, 8); return v; }

static int write_all(const void *buf, size_t n)
{
	const unsigned char *p = buf;
	while (n > 0) {
		ssize_t k = write(g_fd, p, n);
		if (k < 0 && errno == EINTR)
			continue;
		if (k <= 0)
			return -1;
		p += k;
		n -= (size_t)k;
	}
	return 0;
}

// 1 when n bytes came, 0 at the end of the socket, -1 on a failure.
static int read_all(void *buf, size_t n)
{
	unsigned char *p = buf;
	size_t got = 0;
	while (got < n) {
		ssize_t k = read(g_fd, p + got, n - got);
		if (k < 0 && errno == EINTR)
			continue;
		if (k == 0 && got == 0)
			return 0;
		if (k <= 0)
			return -1;
		got += (size_t)k;
	}
	return 1;
}

static void *sym(void *lib, const char *name)
{
	void *f = dlsym(lib, name);
	if (f == NULL)
		snprintf(g_why, sizeof g_why, "libcuda.so.1 has no %s (a driver too old for this relay)", name);
	return f;
}

// The functions of the driver: 0, or -1 with the reason in g_why.
static int load_driver(void)
{
	void *lib = dlopen("libcuda.so.1", RTLD_NOW | RTLD_LOCAL);
	if (lib == NULL) {
		snprintf(g_why, sizeof g_why, "no driver of NVIDIA's GPUs here: %s", dlerror());
		return -1;
	}
#define GET(field, name) if ((*(void **)&cu.field = sym(lib, name)) == NULL) return -1
	GET(Init, "cuInit");
	GET(DriverGetVersion, "cuDriverGetVersion");
	GET(DeviceGetCount, "cuDeviceGetCount");
	GET(DeviceGet, "cuDeviceGet");
	GET(DeviceGetName, "cuDeviceGetName");
	GET(DeviceGetAttribute, "cuDeviceGetAttribute");
	GET(DeviceTotalMem, "cuDeviceTotalMem_v2");
	GET(PrimaryCtxRetain, "cuDevicePrimaryCtxRetain");
	GET(CtxSetCurrent, "cuCtxSetCurrent");
	GET(CtxSynchronize, "cuCtxSynchronize");
	GET(MemGetInfo, "cuMemGetInfo_v2");
	GET(MemAlloc, "cuMemAlloc_v2");
	GET(MemFree, "cuMemFree_v2");
	GET(MemAllocHost, "cuMemAllocHost_v2");
	GET(MemFreeHost, "cuMemFreeHost");
	GET(MemcpyHtoD, "cuMemcpyHtoD_v2");
	GET(MemcpyDtoH, "cuMemcpyDtoH_v2");
	GET(MemcpyDtoDAsync, "cuMemcpyDtoDAsync_v2");
	GET(MemsetD8Async, "cuMemsetD8Async");
	GET(ModuleLoadDataEx, "cuModuleLoadDataEx");
	GET(ModuleGetFunction, "cuModuleGetFunction");
	GET(FuncSetAttribute, "cuFuncSetAttribute");
	GET(LaunchKernel, "cuLaunchKernel");
	GET(EventCreate, "cuEventCreate");
	GET(EventRecord, "cuEventRecord");
	GET(EventSynchronize, "cuEventSynchronize");
	GET(EventElapsedTime, "cuEventElapsedTime");
	GET(GetErrorName, "cuGetErrorName");
	GET(GetErrorString, "cuGetErrorString");
#undef GET
	return 0;
}

// The reason of the error e of CUDA in g_why: what failed and CUDA's words.
static CUresult fail(CUresult e, const char *what)
{
	const char *name = NULL, *text = NULL;
	if (cu.GetErrorName != NULL)
		cu.GetErrorName(e, &name);
	if (cu.GetErrorString != NULL)
		cu.GetErrorString(e, &text);
	snprintf(g_why, sizeof g_why, "%s: %s (%s)", what, name != NULL ? name : "CUDA_ERROR",
		 text != NULL ? text : "no text");
	return e;
}

static int start(void)
{
	CUresult e;
	CUcontext ctx;
	int n = 0;
	const char *d = getenv("ALANG_CUDA_DEVICE");
	g_devnum = d != NULL ? atoi(d) : 0;
	if ((e = cu.Init(0)) != 0)
		return fail(e, "cuInit");
	if ((e = cu.DeviceGetCount(&n)) != 0)
		return fail(e, "cuDeviceGetCount");
	if (g_devnum < 0 || g_devnum >= n) {
		snprintf(g_why, sizeof g_why, "no GPU number %d here (%d of them)", g_devnum, n);
		return 101;	// CUDA_ERROR_INVALID_DEVICE
	}
	if ((e = cu.DeviceGet(&g_dev, g_devnum)) != 0)
		return fail(e, "cuDeviceGet");
	if ((e = cu.PrimaryCtxRetain(&ctx, g_dev)) != 0)
		return fail(e, "cuDevicePrimaryCtxRetain");
	if ((e = cu.CtxSetCurrent(ctx)) != 0)
		return fail(e, "cuCtxSetCurrent");
	g_ready = 1;
	return 0;
}

// Room for n bytes of a batch (pinned when it can be).
static int room_in(size_t n)
{
	void *p = NULL;
	if (n <= g_incap)
		return 0;
	n = n < (1u << 20) ? (1u << 20) : n + n / 4;
	if (g_ready && cu.MemAllocHost(&p, n) == 0) {
		if (g_in_pinned)
			cu.MemFreeHost(g_in);
		else
			free(g_in);
		g_in = p;
		g_in_pinned = 1;
	} else {
		p = malloc(n);
		if (p == NULL)
			return -1;
		if (g_in_pinned)
			cu.MemFreeHost(g_in);
		else
			free(g_in);
		g_in = p;
		g_in_pinned = 0;
	}
	g_incap = n;
	return 0;
}

// Room for n more bytes of data; their place, or NULL.
static unsigned char *room_data(size_t n)
{
	void *p = NULL;
	size_t want = g_datalen + n;
	if (want > g_datacap) {
		want = want < (1u << 20) ? (1u << 20) : want + want / 4;
		if (g_ready && cu.MemAllocHost(&p, want) == 0) {
			if (g_datalen > 0)
				memcpy(p, g_data, g_datalen);
			if (g_data_pinned)
				cu.MemFreeHost(g_data);
			else
				free(g_data);
			g_data_pinned = 1;
		} else {
			p = malloc(want);
			if (p == NULL)
				return NULL;
			if (g_datalen > 0)
				memcpy(p, g_data, g_datalen);
			if (g_data_pinned)
				cu.MemFreeHost(g_data);
			else
				free(g_data);
			g_data_pinned = 0;
		}
		g_data = p;
		g_datacap = want;
	}
	g_datalen += n;
	return g_data + g_datalen - n;
}

static int result(uint64_t v)
{
	if (g_nres == g_rescap) {
		size_t n = g_rescap < 64 ? 64 : 2 * g_rescap;
		uint64_t *p = realloc(g_res, n * 8);
		if (p == NULL)
			return -1;
		g_res = p;
		g_rescap = n;
	}
	g_res[g_nres++] = v;
	return 0;
}

static CUresult info(void)
{
	int v = 0, n = 0, a[8], i;
	size_t total = 0, freemem = 0;
	char name[256];
	static const int attrs[8] = {
		ATTR_MAJOR, ATTR_MINOR, ATTR_SMS, ATTR_SMEM_OPTIN, ATTR_L2,
		ATTR_BUS, ATTR_MEM_CLOCK, ATTR_CLOCK
	};
	CUresult e;
	unsigned char *p;
	if ((e = cu.DriverGetVersion(&v)) != 0)
		return fail(e, "cuDriverGetVersion");
	if ((e = cu.DeviceGetCount(&n)) != 0)
		return fail(e, "cuDeviceGetCount");
	for (i = 0; i < 8; i++) {
		a[i] = 0;
		if ((e = cu.DeviceGetAttribute(&a[i], attrs[i], g_dev)) != 0)
			return fail(e, "cuDeviceGetAttribute");
	}
	if ((e = cu.DeviceTotalMem(&total, g_dev)) != 0)
		return fail(e, "cuDeviceTotalMem");
	if ((e = cu.MemGetInfo(&freemem, &total)) != 0)
		return fail(e, "cuMemGetInfo");
	memset(name, 0, sizeof name);
	if ((e = cu.DeviceGetName(name, (int)sizeof name - 1, g_dev)) != 0)
		return fail(e, "cuDeviceGetName");
	if (result((uint64_t)v) || result((uint64_t)n) || result((uint64_t)g_devnum)
	    || result((uint64_t)a[0]) || result((uint64_t)a[1]) || result((uint64_t)a[2])
	    || result((uint64_t)total) || result((uint64_t)freemem) || result((uint64_t)a[3])
	    || result((uint64_t)a[4]) || result((uint64_t)a[5]) || result((uint64_t)a[6])
	    || result((uint64_t)a[7]))
		return ERR_MEMORY;
	p = room_data(sizeof name);
	if (p == NULL)
		return ERR_MEMORY;
	memcpy(p, name, sizeof name);
	return 0;
}

static CUresult module(const unsigned char *w, uint64_t words)
{
	static char log[16384], ilog[1024];
	void *vals[4];
	int keys[4] = { JIT_ERROR_BUFFER, JIT_ERROR_SIZE, JIT_INFO_BUFFER, JIT_INFO_SIZE };
	uint64_t n = get64(w);
	CUmodule m;
	CUresult e;
	// the text and its zero lie in the words behind the count (the
	// caller has seen that there are three words or more)
	if (n == 0 || n > (words - 2) * 8 || w[8 + n - 1] != 0)
		return ERR_SHORT;
	log[0] = 0;
	vals[0] = log;
	vals[1] = (void *)(uintptr_t)sizeof log;
	vals[2] = ilog;
	vals[3] = (void *)(uintptr_t)sizeof ilog;
	e = cu.ModuleLoadDataEx(&m, w + 8, 4, keys, vals);
	if (e != 0) {
		fail(e, "cuModuleLoadDataEx");
		if (log[0] != 0) {
			size_t k = strlen(g_why);
			snprintf(g_why + k, sizeof g_why - k, "\n%s", log);
		}
		return e;
	}
	if (g_nmods == g_capmods) {
		int c = g_capmods < 8 ? 8 : 2 * g_capmods;
		CUmodule *p = realloc(g_mods, (size_t)c * sizeof *p);
		if (p == NULL)
			return ERR_MEMORY;
		g_mods = p;
		g_capmods = c;
	}
	g_mods[g_nmods++] = m;
	return result((uint64_t)g_nmods) ? ERR_MEMORY : 0;
}

static CUresult func(const unsigned char *w, uint64_t words)
{
	uint64_t mi, n;
	CUfunction f;
	CUresult e;
	if (words < 4)
		return ERR_SHORT;
	mi = get64(w);
	n = get64(w + 8);
	if (n == 0 || n > (words - 3) * 8 || w[16 + n - 1] != 0)
		return ERR_SHORT;
	if (mi < 1 || mi > (uint64_t)g_nmods) {
		snprintf(g_why, sizeof g_why, "no module number %llu", (unsigned long long)mi);
		return ERR_NUMBER;
	}
	e = cu.ModuleGetFunction(&f, g_mods[mi - 1], (const char *)w + 16);
	if (e != 0) {
		fail(e, "cuModuleGetFunction");
		size_t k = strlen(g_why);
		snprintf(g_why + k, sizeof g_why - k, ": %s", (const char *)w + 16);
		return e;
	}
	if (g_nfuncs == g_capfuncs) {
		int c = g_capfuncs < 64 ? 64 : 2 * g_capfuncs;
		CUfunction *p = realloc(g_funcs, (size_t)c * sizeof *p);
		if (p == NULL)
			return ERR_MEMORY;
		g_funcs = p;
		g_capfuncs = c;
	}
	g_funcs[g_nfuncs++] = f;
	return result((uint64_t)g_nfuncs) ? ERR_MEMORY : 0;
}

static CUfunction kernel(uint64_t k)
{
	if (k < 1 || k > (uint64_t)g_nfuncs) {
		snprintf(g_why, sizeof g_why, "no kernel number %llu", (unsigned long long)k);
		return NULL;
	}
	return g_funcs[k - 1];
}

static CUresult launch(unsigned char *w, uint64_t words)
{
	void *params[MAX_PARAMS];
	uint64_t n, i;
	CUfunction f;
	CUresult e;
	if (words < 10)
		return ERR_SHORT;
	n = get64(w + 64);
	if (n > MAX_PARAMS || words != 10 + n)
		return ERR_SHORT;
	if ((f = kernel(get64(w))) == NULL)
		return ERR_NUMBER;
	for (i = 0; i < n; i++)
		params[i] = w + 72 + 8 * i;
	e = cu.LaunchKernel(f, (unsigned)get64(w + 8), (unsigned)get64(w + 16), (unsigned)get64(w + 24),
			    (unsigned)get64(w + 32), (unsigned)get64(w + 40), (unsigned)get64(w + 48),
			    (unsigned)get64(w + 56), NULL, params, NULL);
	return e != 0 ? fail(e, "cuLaunchKernel") : 0;
}

static CUresult event(uint64_t i, CUevent *ev)
{
	CUresult e;
	if (i >= MAX_EVENTS) {
		snprintf(g_why, sizeof g_why, "no event number %llu", (unsigned long long)i);
		return ERR_NUMBER;
	}
	if (g_events[i] == NULL && (e = cu.EventCreate(&g_events[i], 0)) != 0)
		return fail(e, "cuEventCreate");
	*ev = g_events[i];
	return 0;
}

// One command of words words at w (its header first).
static CUresult command(unsigned char *w, uint64_t words)
{
	unsigned op = (unsigned)(get64(w) & 0xffff);
	unsigned char *a = w + 8;
	CUdeviceptr d;
	CUresult e;
	CUevent ea, eb;
	float ms;
	unsigned char *p;
	uint64_t n;
	if (!g_ready) {
		snprintf(g_why, sizeof g_why, "%s", g_init_why);
		return g_init_err != 0 ? g_init_err : 100;
	}
	switch (op) {
	case OP_INFO:
		return info();
	case OP_ALLOC:
		if (words != 2)
			return ERR_SHORT;
		d = 0;
		if ((e = cu.MemAlloc(&d, (size_t)get64(a))) != 0)
			return fail(e, "cuMemAlloc");
		return result((uint64_t)d) ? ERR_MEMORY : 0;
	case OP_FREE:
		if (words != 2)
			return ERR_SHORT;
		return (e = cu.MemFree((CUdeviceptr)get64(a))) != 0 ? fail(e, "cuMemFree") : 0;
	case OP_PUT:
		if (words < 3)
			return ERR_SHORT;
		n = get64(a + 8);
		if (n > (words - 3) * 8)
			return ERR_SHORT;
		e = cu.MemcpyHtoD((CUdeviceptr)get64(a), a + 16, (size_t)n);
		return e != 0 ? fail(e, "cuMemcpyHtoD") : 0;
	case OP_GET:
		if (words != 3)
			return ERR_SHORT;
		n = get64(a + 8);
		// (as much as a batch may be long: a count beyond it would
		// wrap around where it is made whole words)
		if (n > MOST_BYTES)
			return ERR_MEMORY;
		p = room_data((size_t)((n + 7) & ~(uint64_t)7));
		if (p == NULL)
			return ERR_MEMORY;
		e = cu.MemcpyDtoH(p, (CUdeviceptr)get64(a), (size_t)n);
		return e != 0 ? fail(e, "cuMemcpyDtoH") : 0;
	case OP_COPY:
		if (words != 4)
			return ERR_SHORT;
		e = cu.MemcpyDtoDAsync((CUdeviceptr)get64(a), (CUdeviceptr)get64(a + 8), (size_t)get64(a + 16), NULL);
		return e != 0 ? fail(e, "cuMemcpyDtoDAsync") : 0;
	case OP_ZERO:
		if (words != 3)
			return ERR_SHORT;
		e = cu.MemsetD8Async((CUdeviceptr)get64(a), 0, (size_t)get64(a + 8), NULL);
		return e != 0 ? fail(e, "cuMemsetD8Async") : 0;
	case OP_MODULE:
		if (words < 3)
			return ERR_SHORT;
		return module(a, words);
	case OP_FUNC:
		return func(a, words);
	case OP_LAUNCH:
		return launch(a, words);
	case OP_SMEM: {
		CUfunction f;
		if (words != 3)
			return ERR_SHORT;
		if ((f = kernel(get64(a))) == NULL)
			return ERR_NUMBER;
		e = cu.FuncSetAttribute(f, FUNC_MAX_DYNAMIC_SHARED, (int)get64(a + 8));
		return e != 0 ? fail(e, "cuFuncSetAttribute") : 0;
	}
	case OP_SYNC:
		return (e = cu.CtxSynchronize()) != 0 ? fail(e, "the GPU") : 0;
	case OP_MARK:
		if (words != 2)
			return ERR_SHORT;
		if ((e = event(get64(a), &ea)) != 0)
			return e;
		return (e = cu.EventRecord(ea, NULL)) != 0 ? fail(e, "cuEventRecord") : 0;
	case OP_ELAPSED:
		if (words != 3)
			return ERR_SHORT;
		if ((e = event(get64(a), &ea)) != 0 || (e = event(get64(a + 8), &eb)) != 0)
			return e;
		if ((e = cu.EventSynchronize(eb)) != 0)
			return fail(e, "the GPU");
		ms = 0;
		if ((e = cu.EventElapsedTime(&ms, ea, eb)) != 0)
			return fail(e, "cuEventElapsedTime");
		return result((uint64_t)(int64_t)((double)ms * 1e6)) ? ERR_MEMORY : 0;
	case OP_CLOCK: {
		struct timespec ts;
		clock_gettime(CLOCK_MONOTONIC, &ts);
		return result((uint64_t)ts.tv_sec * 1000000000u + (uint64_t)ts.tv_nsec) ? ERR_MEMORY : 0;
	}
	default:
		snprintf(g_why, sizeof g_why, "no command %u", op);
		return ERR_COMMAND;
	}
}

static int answer(CUresult status, uint64_t at)
{
	unsigned char h[40];
	size_t why = status != 0 ? strlen(g_why) : 0;
	put64(h, (uint64_t)status);
	put64(h + 8, at);
	put64(h + 16, (uint64_t)g_nres);
	put64(h + 24, (uint64_t)g_datalen);
	put64(h + 32, (uint64_t)why);
	if (write_all(h, sizeof h) < 0)
		return -1;
	if (g_nres > 0 && write_all(g_res, g_nres * 8) < 0)
		return -1;
	if (g_datalen > 0 && write_all(g_data, g_datalen) < 0)
		return -1;
	if (why > 0 && write_all(g_why, why) < 0)
		return -1;
	return 0;
}

int main(void)
{
	const char *fd = getenv("ALANG_CUDA_FD");
	if (fd != NULL)
		g_fd = atoi(fd);
	g_why[0] = 0;
	if (load_driver() == 0) {
		g_init_err = start();
	} else {
		g_init_err = 100;	// CUDA_ERROR_NO_DEVICE
	}
	if (!g_ready) {
		if (g_why[0] == 0)
			snprintf(g_why, sizeof g_why, "the driver did not start");
		snprintf(g_init_why, sizeof g_init_why, "no GPU: %s", g_why);
	}
	g_why[0] = 0;
	for (;;) {
		unsigned char h[8];
		uint64_t len, off = 0, at = 0;
		CUresult status = 0;
		int k = read_all(h, 8);
		if (k <= 0)
			break;
		len = get64(h);
		if (len % 8 != 0 || len > MOST_BYTES || room_in((size_t)len) < 0)
			break;
		if (read_all(g_in, (size_t)len) != 1)
			break;
		g_nres = 0;
		g_datalen = 0;
		while (off < len && status == 0) {
			uint64_t words = get64(g_in + off) >> 16;
			if (words == 0 || words > (len - off) / 8) {
				snprintf(g_why, sizeof g_why, "a command longer than its batch");
				status = ERR_SHORT;
				break;
			}
			status = command(g_in + off, words);
			if (status == ERR_SHORT && g_why[0] == 0)
				snprintf(g_why, sizeof g_why, "a command shorter than its words");
			if (status != 0)
				break;
			off += words * 8;
			at++;
		}
		if (answer(status, at) < 0)
			break;
		g_why[0] = 0;
	}
	return 0;
}
