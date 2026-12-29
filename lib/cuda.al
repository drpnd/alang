// lib/cuda.al: NVIDIA's GPUs with CUDA, for programs in alang on Linux.
//
// The memory of the GPU, copies to it and from it, modules of PTX (the
// GPU's assembly, which the driver compiles for the GPU it has) and their
// kernels, and launches of the kernels on a grid of blocks of threads:
// the driver API of CUDA, at the level a program needs to run its own
// kernels.
//
//   import "lib/cuda.al"
//
//   fn main() (r: i64) {
//       if !cuda_open() { println(cuda_error()); return 1 }
//       let xs = [1.0, 2.0, 3.0, 4.0]          // a [f32]
//       let d = cuda_alloc(16)
//       cuda_put(d, xs.ptr, 16)
//       let m = cuda_module(PTX)               // the text of a module
//       let k = cuda_kernel(m, "twice")
//       let args = [d, 4]
//       cuda_launch(k, 1, 1, 1, 32, 1, 1, 0, args)
//       let ok = cuda_get(xs.ptr, d, 16)       // waits for the kernel
//       if !cuda_ok() { println(cuda_error()) }
//       mut r = 0
//   }
//
// The program of alang has no C library, and the driver of CUDA is one,
// so a small relay of C makes the calls of the driver for the program
// (tools/cuda/alang-cuda-relay.c; tools/cuda/build.sh builds it with cc,
// without the CUDA toolkit): cuda_open starts it, with a socket, and the
// commands go to it in batches.  Launches, copies on the GPU and zeros
// wait in the batch until something needs an answer (cuda_alloc,
// cuda_get, cuda_module, cuda_kernel, cuda_sync, cuda_flush), so that a
// thousand launches cost the program one message.  The GPU runs them in
// the order they were made, and a copy from the GPU waits for the
// launches before it.  The relay is looked for in ALANG_CUDA_RELAY,
// $ALANG_HOME/bin, ~/.alang/bin and /usr/local/bin, and ends with the
// program; ALANG_CUDA_DEVICE says which GPU (0, the first, when it is not
// set).  host_has("cuda") of lib/host.al says whether the relay and a
// driver are here, and the functions that reach the GPU say needs(cuda):
// a node of a graph that calls them runs on a host with an NVIDIA GPU
// (SYNTAX.md, "The hosts that a node needs"), and code that may run
// elsewhere asks host_has("cuda") first, as lib/llm does.
//
// The kernels' parameters are words of 8 bytes, [i64]: an address of the
// GPU, a whole number (a parameter of 4 bytes takes the low half), or a
// float as its bits (cuda_f32, cuda_f64).  The addresses of the GPU are
// i64 too.
//
// A failure (no GPU, no memory, a module that does not compile, a kernel
// that read where it should not) keeps the reason, which cuda_error()
// gives; the commands after it are left out until cuda_clear(), and those
// that answer a number answer 0, so a chain can be checked once at its end
// with cuda_ok().  A kernel's failure shows at the next answer of the GPU
// (cuda_sync, cuda_get), and the context of the GPU is then lost: the
// program must start again.
//
// Import it as import "lib/cuda.al".

import "lib/target.al"
import "lib/str.al"
import "lib/buf.al"
import "lib/host.al"

// The commands of the relay (tools/cuda/alang-cuda-relay.c).
const CUDA_OP_INFO = 1
const CUDA_OP_ALLOC = 2
const CUDA_OP_FREE = 3
const CUDA_OP_PUT = 4
const CUDA_OP_GET = 5
const CUDA_OP_COPY = 6
const CUDA_OP_ZERO = 7
const CUDA_OP_MODULE = 8
const CUDA_OP_FUNC = 9
const CUDA_OP_LAUNCH = 10
const CUDA_OP_SMEM = 11
const CUDA_OP_SYNC = 12
const CUDA_OP_MARK = 13
const CUDA_OP_ELAPSED = 14
const CUDA_OP_CLOCK = 15

// What cuda_info(what) gives: the words that the relay answers OP_INFO
// with.
const CUDA_DRIVER = 0           // the driver's version: 13050 is CUDA 13.5
const CUDA_DEVICES = 1          // the GPUs here
const CUDA_DEVICE = 2           // the number of this one
const CUDA_MAJOR = 3            // its compute capability: 12 and 0 for
const CUDA_MINOR = 4            //   Blackwell's RTX, 9 and 0 for H100
const CUDA_SMS = 5              // its streaming multiprocessors
const CUDA_MEMORY = 6           // the bytes of its memory
const CUDA_FREE = 7             // and those free at the start
const CUDA_SHARED = 8           // the most shared memory of a block
const CUDA_L2 = 9               // the bytes of its L2 cache
const CUDA_BUS = 10             // the bits of its memory's bus
const CUDA_MEM_CLOCK = 11       // the clock of its memory, kHz
const CUDA_CLOCK = 12           // its own clock, kHz
const CUDA_INFO_WORDS = 13

// A copy to the GPU of more bytes than this goes from its own memory
// straight into the socket, in a batch of its own.
const CUDA_PUT_INLINE = 65536
// A batch is sent when it has more bytes than this, and a copy to the
// GPU goes in pieces of this many bytes at most.
const CUDA_BATCH_MAX = 33554432
const CUDA_PIECE = 268435456
// The parameters of a kernel, at most.
const CUDA_PARAMS_MAX = 64
// The events of cuda_mark.
const CUDA_EVENTS = 64

let g_cu_state: i64 = 0     // 0 not started, 1 ready, -1 no GPU
let g_cu_fd: i64 = -1       // the socket to the relay
let g_cu_pid: i64 = 0
let g_cu_batch: i64 = 0     // the batch: a word, its length, then commands
let g_cu_cap: i64 = 0       // the bytes of room for commands
let g_cu_len: i64 = 0       // the bytes of commands in it
let g_cu_err: string = ""   // the reason of the first failure, "" for none
let g_cu_res: [i64]         // the results of the last answer
let g_cu_nres: i64 = 0
let g_cu_info: [i64]        // OP_INFO's words
let g_cu_name: string = ""  // the GPU's name
let g_cu_word: [f32]        // for cuda_f32
let g_cu_double: [f64]      // and cuda_f64
let g_cu_head: i64 = 0      // 48 bytes for the header of an answer

// === Starting ===

// Start the relay and the GPU, once: true when the GPU is there (else the
// reason is cuda_error()).
fn cuda_open() (ok: bool) needs(cuda) {
    if g_cu_state != 0 {
        mut ok = g_cu_state == 1
        return
    }
    mut ok = false
    mut g_cu_state = -1
    mut g_cu_word = make([f32], 2)
    mut g_cu_double = make([f64], 1)
    mut g_cu_res = make([i64], 64)
    mut g_cu_head = __malloc(64)
    mut g_cu_cap = 1048576
    mut g_cu_batch = __malloc(g_cu_cap + 8)
    if __target_os() != TARGET_LINUX {
        cuda_fail("CUDA is for Linux: the driver of NVIDIA's GPUs")
        return
    }
    let relay = host_cuda_relay()
    if relay == 0 {
        cuda_fail("no alang-cuda-relay (tools/cuda/build.sh builds it)")
        return
    }
    if !cuda_spawn(relay) {
        return
    }
    // what the GPU is
    cuda_cmd(CUDA_OP_INFO, 1)
    let name = make([u8], 256)
    if !cuda_send(name.ptr, name.len) || g_cu_nres < CUDA_INFO_WORDS {
        free(name)
        return
    }
    mut g_cu_info = make([i64], CUDA_INFO_WORDS)
    for i in 0..CUDA_INFO_WORDS {
        mut g_cu_info[i] = g_cu_res[i]
    }
    let n = 0
    while n < name.len && name[n] != 0 {
        mut n = n + 1
    }
    mut g_cu_name = str_from(name[..n])
    free(name)
    mut g_cu_state = 1
    mut ok = true
}

// The relay with a socket as its descriptor 3, this process's environment,
// and its end when this one ends (Linux: PR_SET_PDEATHSIG).
fn cuda_spawn(relay: string) (ok: bool) {
    let pair = __malloc(16)
    // AF_UNIX 1, SOCK_STREAM 1
    let e = __socket_pair(1, 1, 0, pair)
    if e < 0 {
        __release(pair, 16)
        cuda_fail("no socket for the relay")
        mut ok = false
        return
    }
    let mine = __mem_load(pair) & 4294967295
    let its = (__mem_load(pair) >> 32) & 4294967295
    __release(pair, 16)
    let args: [string] = os_args()
    let envp = args.ptr + (args.len + 1) * 8
    let argv = __malloc(16)
    __mem_store(argv, relay)
    __mem_store(argv + 8, 0)
    let pid = __os_fork()
    if pid == 0 {
        let k = __os_dup2(its, 3)
        if __target_os() == TARGET_LINUX {
            // close_range(4, ~0, 0), else one at a time
            mut k = __syscall(436, 4, 4294967295, 0, 0, 0)
            if k < 0 {
                for i in 4..1024 {
                    mut k = __os_close(i)
                }
            }
            // prctl(PR_SET_PDEATHSIG, SIGKILL)
            if __target_cpu() == TARGET_X86_64 {
                mut k = __syscall(157, 1, 9, 0, 0, 0)
            } else {
                mut k = __syscall(167, 1, 9, 0, 0, 0)
            }
        }
        mut k = __os_exec(relay, argv, envp)
        __os_exit(127)
    }
    __release(argv, 16)
    let c = __os_close(its)
    if pid < 0 {
        let d = __os_close(mine)
        cuda_fail("cannot start alang-cuda-relay")
        mut ok = false
        return
    }
    mut g_cu_fd = mine
    mut g_cu_pid = pid
    mut ok = true
}

// The end of the relay: every allocation of the GPU goes with it.
fn cuda_close() {
    if g_cu_fd >= 0 {
        let k = __os_close(g_cu_fd)
        mut k = __os_wait(g_cu_pid, 0)
        mut g_cu_fd = -1
    }
    mut g_cu_state = 0
}

// === The GPU ===

// The GPU's name, such as "NVIDIA RTX PRO 6000 Blackwell Server Edition".
fn cuda_device_name() (r: string) { mut r = g_cu_name }

// A number of the GPU (CUDA_MEMORY, CUDA_SMS, ...); 0 before cuda_open.
fn cuda_info(what: i64) (r: i64) {
    mut r = 0
    if g_cu_state == 1 && what >= 0 && what < CUDA_INFO_WORDS {
        mut r = g_cu_info[what]
    }
}

// The reason of the first failure, "" when none came since cuda_clear().
fn cuda_error() (r: string) { mut r = g_cu_err }
fn cuda_ok() (yes: bool) { mut yes = __str_len(g_cu_err) == 0 }

// Forget the failure: the commands after it are made again.
fn cuda_clear() {
    if __str_len(g_cu_err) > 0 {
        str_free(g_cu_err)
        mut g_cu_err = ""
    }
}

// === Memory ===

// bytes of the GPU's memory: their address, or 0 (no memory: cuda_error).
fn cuda_alloc(bytes: i64) (d: i64) {
    mut d = 0
    if bytes <= 0 { return }
    if cuda_cmd(CUDA_OP_ALLOC, 2) {
        cuda_word(bytes)
        if cuda_send(0, 0) && g_cu_nres > 0 {
            mut d = g_cu_res[g_cu_nres - 1]
        }
    }
}

// Give back the memory at d (of cuda_alloc); with the next batch.
fn cuda_free(d: i64) {
    if d != 0 && cuda_cmd(CUDA_OP_FREE, 2) {
        cuda_word(d)
    }
}

// bytes from the address src of this program to d on the GPU.  A few
// bytes go with the batch; more go at once, from where they are.
fn cuda_put(d: i64, src: i64, bytes: i64) {
    let at = 0
    while at < bytes && cuda_ok() {
        let n = bytes - at
        if n > CUDA_PIECE {
            mut n = CUDA_PIECE
        }
        let words = (n + 7) / 8
        if n <= CUDA_PUT_INLINE {
            if cuda_cmd(CUDA_OP_PUT, 3 + words) {
                cuda_word(d + at)
                cuda_word(n)
                // the last word whole, then the bytes over it
                __mem_store(g_cu_batch + 8 + g_cu_len + (words - 1) * 8, 0)
                let c = buf_copy(g_cu_batch + 8 + g_cu_len, src + at, n)
                mut g_cu_len = g_cu_len + words * 8
            }
        } else {
            // the batch so far, this command, and its bytes from src
            if cuda_cmd(CUDA_OP_PUT, 3 + words) {
                cuda_word(d + at)
                cuda_word(n)
                let ok = cuda_send_with(src + at, n, 0, 0)
            }
        }
        mut at = at + n
    }
}

// The f32 xs to d on the GPU.
fn cuda_put_f32(d: i64, xs: [f32]) { cuda_put(d, xs.ptr, xs.len * 4) }

// bytes from d on the GPU to the address dst of this program, once the
// GPU has done everything before: true when it came.
fn cuda_get(dst: i64, d: i64, bytes: i64) (ok: bool) {
    mut ok = false
    if bytes <= 0 {
        mut ok = cuda_ok()
        return
    }
    if cuda_cmd(CUDA_OP_GET, 3) {
        cuda_word(d)
        cuda_word(bytes)
        mut ok = cuda_send(dst, bytes)
    }
}

fn cuda_get_f32(xs: [f32], d: i64) (ok: bool) { mut ok = cuda_get(xs.ptr, d, xs.len * 4) }

// bytes from s to d, both on the GPU, in the order of the launches.
fn cuda_copy(d: i64, s: i64, bytes: i64) {
    if bytes > 0 && cuda_cmd(CUDA_OP_COPY, 4) {
        cuda_word(d)
        cuda_word(s)
        cuda_word(bytes)
    }
}

// bytes of zeros at d, in the order of the launches.
fn cuda_zero(d: i64, bytes: i64) {
    if bytes > 0 && cuda_cmd(CUDA_OP_ZERO, 3) {
        cuda_word(d)
        cuda_word(bytes)
    }
}

// === Kernels ===

// A module of the text of PTX: its number, or 0 (cuda_error() has what
// the driver's compiler said).
fn cuda_module(ptx: string) (m: i64) {
    mut m = cuda_module_bytes(str_bytes(ptx))
}

fn cuda_module_bytes(ptx: [u8]) (m: i64) {
    mut m = 0
    let n = ptx.len + 1
    let words = (n + 7) / 8
    if cuda_room(8 * (2 + words)) && cuda_cmd(CUDA_OP_MODULE, 2 + words) {
        cuda_word(n)
        __mem_store(g_cu_batch + 8 + g_cu_len + (words - 1) * 8, 0)
        let c = buf_copy(g_cu_batch + 8 + g_cu_len, ptx.ptr, ptx.len)
        __byte_store(g_cu_batch + 8 + g_cu_len, ptx.len, 0)
        mut g_cu_len = g_cu_len + words * 8
        if cuda_send(0, 0) && g_cu_nres > 0 {
            mut m = g_cu_res[g_cu_nres - 1]
        }
    }
}

// The kernel name of module m: its number, or 0.
fn cuda_kernel(m: i64, name: string) (k: i64) {
    mut k = 0
    let n = __str_len(name) + 1
    let words = (n + 7) / 8
    if cuda_cmd(CUDA_OP_FUNC, 3 + words) {
        cuda_word(m)
        cuda_word(n)
        __mem_store(g_cu_batch + 8 + g_cu_len + (words - 1) * 8, 0)
        let c = buf_copy(g_cu_batch + 8 + g_cu_len, name, n)
        mut g_cu_len = g_cu_len + words * 8
        if cuda_send(0, 0) && g_cu_nres > 0 {
            mut k = g_cu_res[g_cu_nres - 1]
        }
    }
}

// Launches of kernel k may ask for bytes of shared memory (more than the
// 48 KiB a launch gets without asking).
fn cuda_shared(k: i64, bytes: i64) {
    if cuda_cmd(CUDA_OP_SMEM, 3) {
        cuda_word(k)
        cuda_word(bytes)
    }
}

// Kernel k on a grid of gx * gy * gz blocks of bx * by * bz threads, with
// shared bytes of shared memory (dynamic) and the parameters args; with
// the next batch.
fn cuda_launch(k: i64, gx: i64, gy: i64, gz: i64, bx: i64, by: i64, bz: i64, shared: i64, args: [i64]) {
    if args.len > CUDA_PARAMS_MAX {
        cuda_fail("a kernel takes 64 parameters at most")
        return
    }
    if cuda_cmd(CUDA_OP_LAUNCH, 10 + args.len) {
        let p = g_cu_batch + 8 + g_cu_len
        __mem_store(p, k)
        __mem_store(p + 8, gx)
        __mem_store(p + 16, gy)
        __mem_store(p + 24, gz)
        __mem_store(p + 32, bx)
        __mem_store(p + 40, by)
        __mem_store(p + 48, bz)
        __mem_store(p + 56, shared)
        __mem_store(p + 64, args.len)
        for i in 0..args.len {
            __mem_store(p + 72 + i * 8, args[i])
        }
        mut g_cu_len = g_cu_len + 72 + args.len * 8
    }
}

// The bits of x as an f32, for a parameter of a kernel.
fn cuda_f32(x: f64) (bits: i64) {
    mut g_cu_word[0] = x
    mut bits = __mem_load(g_cu_word.ptr) & 4294967295
}

// The bits of x (a double of the kernel).
fn cuda_f64(x: f64) (bits: i64) {
    mut g_cu_double[0] = x
    mut bits = __mem_load(g_cu_double.ptr)
}

// === Answers ===

// Send the batch: true when everything in it was done.
fn cuda_flush() (ok: bool) {
    mut ok = cuda_ok()
    if g_cu_len > 0 && ok {
        mut ok = cuda_send(0, 0)
    }
}

// Wait until the GPU has done everything: true when it did, without a
// failure.
fn cuda_sync() (ok: bool) {
    mut ok = false
    if cuda_cmd(CUDA_OP_SYNC, 1) {
        mut ok = cuda_send(0, 0)
    }
}

// Event n (below CUDA_EVENTS) when the GPU gets here, for cuda_elapsed.
fn cuda_mark(n: i64) {
    if cuda_cmd(CUDA_OP_MARK, 2) {
        cuda_word(n)
    }
}

// The nanoseconds of the GPU from event a to event b, once it got to b.
fn cuda_elapsed(a: i64, b: i64) (ns: i64) {
    mut ns = 0
    if cuda_cmd(CUDA_OP_ELAPSED, 3) {
        cuda_word(a)
        cuda_word(b)
        if cuda_send(0, 0) && g_cu_nres > 0 {
            mut ns = g_cu_res[g_cu_nres - 1]
        }
    }
}

// The relay's clock (nanoseconds) when it gets to this command of the
// batch: a result of the next answer (cuda_result), for how long the
// relay takes over the commands between two.
fn cuda_clock() {
    let ok = cuda_cmd(CUDA_OP_CLOCK, 1)
}

// Result i of the last answer: the words that its commands answered
// (an address, a number, a time), in their order; 0 when there is none.
fn cuda_result(i: i64) (r: i64) {
    mut r = 0
    if i >= 0 && i < g_cu_nres {
        mut r = g_cu_res[i]
    }
}

// === The batch ===

// The reason of a failure, unless one is there.
fn cuda_fail(why: string) {
    if __str_len(g_cu_err) == 0 {
        mut g_cu_err = str_from(str_bytes(why))
    }
}

// Room for bytes more of commands: the batch goes when it would grow
// past CUDA_BATCH_MAX, and grows for a command larger than that.
fn cuda_room(bytes: i64) (ok: bool) {
    mut ok = true
    if g_cu_len + bytes <= g_cu_cap {
        return
    }
    if g_cu_len > 0 && g_cu_len + bytes > CUDA_BATCH_MAX {
        mut ok = cuda_send(0, 0)
        if !ok { return }
        if bytes <= g_cu_cap { return }
    }
    let cap = g_cu_cap * 2
    while cap < g_cu_len + bytes {
        mut cap = cap * 2
    }
    let p = __malloc(cap + 8)
    if p < 4096 {
        cuda_fail("no memory for a batch of the GPU")
        mut ok = false
        return
    }
    if g_cu_len > 0 {
        let c = buf_copy(p + 8, g_cu_batch + 8, g_cu_len)
    }
    __release(g_cu_batch, g_cu_cap + 8)
    mut g_cu_batch = p
    mut g_cu_cap = cap
}

// A command of words words (its header too) at the end of the batch: its
// header is written, the caller writes the rest.  false after a failure,
// or before the GPU is there.
fn cuda_cmd(op: i64, words: i64) (ok: bool) needs(cuda) {
    mut ok = false
    if g_cu_fd < 0 {
        cuda_fail("no GPU: cuda_open first")
        return
    }
    if !cuda_ok() { return }
    // a copy that goes at once needs room for its header alone
    let bytes = words * 8
    if op == CUDA_OP_PUT && bytes > CUDA_PUT_INLINE + 24 {
        mut bytes = 24
    }
    if !cuda_room(bytes) { return }
    __mem_store(g_cu_batch + 8 + g_cu_len, op | (words << 16))
    mut g_cu_len = g_cu_len + 8
    mut ok = true
}

fn cuda_word(w: i64) {
    __mem_store(g_cu_batch + 8 + g_cu_len, w)
    mut g_cu_len = g_cu_len + 8
}

// Send the batch and read the answer: the data of an OP_GET into dst
// (dbytes of it), the results into g_cu_res.  true when every command was
// done.
fn cuda_send(dst: i64, dbytes: i64) (ok: bool) {
    mut ok = cuda_send_with(0, 0, dst, dbytes)
}

// The same with the n bytes at src after the batch (the bytes of its last
// command, an OP_PUT whose header is the end of the batch).
fn cuda_send_with(src: i64, n: i64, dst: i64, dbytes: i64) (ok: bool) {
    mut ok = false
    let pad = (8 - n % 8) % 8
    __mem_store(g_cu_batch, g_cu_len + n + pad)
    let all = g_cu_len + 8
    mut g_cu_len = 0
    if !cuda_write(g_cu_batch, all) { return }
    if n > 0 {
        if !cuda_write(src, n) { return }
        if pad > 0 {
            __mem_store(g_cu_head, 0)
            if !cuda_write(g_cu_head, pad) { return }
        }
    }
    // status, the command that failed, results, data, reason
    if !cuda_read(g_cu_head, 40) { return }
    let status = __mem_load(g_cu_head)
    let nres = __mem_load(g_cu_head + 8 * 2)
    let ndata = __mem_load(g_cu_head + 8 * 3)
    let nwhy = __mem_load(g_cu_head + 8 * 4)
    if nres > g_cu_res.len {
        free(g_cu_res)
        mut g_cu_res = make([i64], nres)
    }
    mut g_cu_nres = nres
    if nres > 0 && !cuda_read(g_cu_res.ptr, nres * 8) { return }
    if ndata > 0 {
        // the data into dst, as far as it goes; the rest is read and dropped
        let take = ndata
        if take > dbytes {
            mut take = dbytes
        }
        if take > 0 && !cuda_read(dst, take) { return }
        if ndata > take && !cuda_skip(ndata - take) { return }
    }
    if nwhy > 0 {
        let why = make([u8], nwhy)
        if !cuda_read(why.ptr, nwhy) { return }
        cuda_fail_bytes(why)
        free(why)
    }
    if status != 0 {
        if nwhy == 0 {
            cuda_fail(format("the relay failed (status {status})"))
        }
        return
    }
    mut ok = true
}

fn cuda_fail_bytes(why: [u8]) {
    if __str_len(g_cu_err) == 0 {
        mut g_cu_err = str_from(why)
    }
}

// The relay has ended: say so and stop sending.
fn cuda_lost() {
    cuda_fail("the relay of the GPU ended (alang-cuda-relay)")
    if g_cu_fd >= 0 {
        let k = __os_close(g_cu_fd)
        mut g_cu_fd = -1
    }
}

fn cuda_write(p: i64, n: i64) (ok: bool) {
    let at = 0
    mut ok = true
    while at < n {
        // MSG_NOSIGNAL
        let k = __socket_send(g_cu_fd, p + at, n - at, 16384)
        if k == -4 {
            mut k = 0
        } else if k <= 0 {
            cuda_lost()
            mut ok = false
            return
        }
        mut at = at + k
    }
}

fn cuda_read(p: i64, n: i64) (ok: bool) {
    let at = 0
    mut ok = true
    while at < n {
        let k = __socket_recv(g_cu_fd, p + at, n - at, 0)
        if k == -4 {
            mut k = 0
        } else if k <= 0 {
            cuda_lost()
            mut ok = false
            return
        }
        mut at = at + k
    }
}

fn cuda_skip(n: i64) (ok: bool) {
    let b = make([u8], 65536)
    let left = n
    mut ok = true
    while left > 0 && ok {
        let k = left
        if k > b.len {
            mut k = b.len
        }
        mut ok = cuda_read(b.ptr, k)
        mut left = left - k
    }
    free(b)
}
