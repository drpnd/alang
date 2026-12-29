// The LLM library (lib/llm): the matrices of a model, and the team of
// workers that multiplies them.
//
// === Matrices ===
//
// A matrix of the model is an entry of g_mats (a number from 1; 0 is no
// matrix): where its values lie in the file, their type, and the form
// the engine computes with, which mat_ready makes when the matrix is
// first used:
//
//   MF_Q8    8-bit: a scale for every block of 32 weights and one signed
//            byte per weight (dfvm/ASSEMBLY.md, "8-bit vectors"), a copy
//            in memory of the program's own.  The default
//   MF_BF16  the bf16 values where they lie in the file, never copied
//            (--bf16)
//   MF_F32   f32 values: where they lie in the file, or, for f16 and fp8
//            weights with --bf16, a copy
//   MF_Q4K   the Q4_K, Q6_K or Q4_0 blocks of a GGUF file
//   MF_Q6K   (safetensors.al, "Blocks") where they lie in the file, never
//   MF_Q40   copied: the default for them (with --bf16 they become an
//            f32 copy).  The vector is made q8k (blocks of 256 values
//            with one scale, and the sums of their bytes; dfvm/
//            ASSEMBLY.md, "8-bit vectors of 256") for Q4_K and Q6_K, q8
//            for Q4_0, before each product
//
// The Q8_0 blocks of a GGUF file become an 8-bit copy as other weights
// do, without a rounding: a block of 32 has a scale and a byte for each
// value there too.
//
// The matrices of the layers are made ready when the model is read; the
// experts when a token first takes them, so that a model of hundreds of
// experts a layer copies only those it uses.  A matrix that chooses (a
// router) is never 8-bit: its choice must not move with the rounding.
// fp8 weights (F8_E4M3) come with a scale for every block of 128 x 128
// of them (NAME_scale_inv): a weight is its byte's value times the scale.

const MF_Q8 = 1
const MF_BF16 = 2
const MF_F32 = 3
const MF_Q4K = 4
const MF_Q6K = 5
const MF_Q40 = 6

const FP8_BLOCK = 128

struct Mat {
    src: i64,       // the address of its first value in the file
    ty: i64,        // ST_*
    rows: i64,
    cols: i64,
    scale: i64,     // fp8: f32 scales, FP8_BLOCK x FP8_BLOCK weights each (0: none)
    scols: i64,     // the scales of a row of blocks
    keep: i64,      // 1: never 8-bit
    lazy: i64,      // 1: made ready when it is first used (an expert)
    w: i64,         // the form the engine computes with; 0 until made
    form: i64       // MF_*
}

let g_mats: [Mat]
let g_nmats: i64 = 0
let g_q8: i64 = 1           // 1: 8-bit weights; 0: floats (--bf16)
let g_q8_bytes: i64 = 0     // the bytes of the 8-bit copies
let g_f32_bytes: i64 = 0    // the bytes of the f32 copies

// The bytes of a q8 vector of n values.
fn q8_size(n: i64) (r: i64) {
    mut r = (n + 31) / 32 * 4 + n
}

// The bytes of a q8k vector of n values (whole blocks of 256).
fn q8k_size(n: i64) (r: i64) {
    mut r = n / 256 * 304
}

// What the vector of a product with a matrix of the form becomes first:
// 1 q8, 2 q8k, 0 nothing (floats).
fn form_vec(form: i64) (r: i64) {
    mut r = 0
    if form == MF_Q8 || form == MF_Q40 {
        mut r = 1
    } else if form == MF_Q4K || form == MF_Q6K {
        mut r = 2
    }
}

// The bytes of a row of cols values of a matrix of the form.
fn form_row(form: i64, cols: i64) (r: i64) {
    mut r = cols * 2
    if form == MF_F32 {
        mut r = cols * 4
    } else if form == MF_Q8 {
        mut r = q8_size(cols)
    } else if form == MF_Q4K {
        mut r = st_span(ST_Q4_K, cols)
    } else if form == MF_Q6K {
        mut r = st_span(ST_Q6_K, cols)
    } else if form == MF_Q40 {
        mut r = st_span(ST_Q4_0, cols)
    }
}

// 1 for the forms of the blocks of GGUF files.
fn form_blocks(form: i64) (r: i64) {
    mut r = 0
    if form == MF_Q4K || form == MF_Q6K || form == MF_Q40 {
        mut r = 1
    }
}

// A new matrix of rows of cols values of type ty at src: its number.
fn mat_add(src: i64, ty: i64, rows: i64, cols: i64) (r: i64) {
    if g_mats.len == 0 {
        mut g_mats = make([Mat], 1024)
        mut g_nmats = 1
    }
    if g_nmats >= g_mats.len {
        let more: [Mat] = make([Mat], g_mats.len * 2)
        let i: i64 = 0
        while i < g_nmats {
            mut more[i] = g_mats[i]
            mut i = i + 1
        }
        mut g_mats = more
    }
    mut g_mats[g_nmats] = Mat { src: src, ty: ty, rows: rows, cols: cols }
    mut g_nmats = g_nmats + 1
    mut r = g_nmats - 1
}

// The matrix of rows of cols that the tensor named in g_nm holds from
// its row first on (the tensor is rows of cols, whatever its dimensions:
// the experts of a layer lie one after the other in one tensor).  The
// program stops when the tensor is missing or too small.
fn mat_part(first: i64, rows: i64, cols: i64) (r: i64) {
    let t: i64 = find_tensor()
    if t < 0 {
        mut r = fail_about(g_nm.ptr, " is not in the file")
    }
    let ty: i64 = st_type(t)
    if st_known(ty) == 0 {
        mut r = fail_about(g_nm.ptr, " has a type that is not read (bf16, f32, f16, fp8 and of GGUF files Q4_0, Q8_0, Q4_K and Q6_K are)")
    }
    let all: i64 = st_dim(t, 0) * st_dim(t, 1) * st_dim(t, 2)
    if cols < 1 || all % cols != 0 || (first + rows) * cols > all || st_bytes(t) != st_span(ty, all) {
        mut r = st_bad_shape(t)
    }
    if cols % st_block(ty) != 0 {
        mut r = fail_about(g_nm.ptr, ": its rows are no whole blocks of its type")
    }
    mut r = mat_add(st_addr(t) + st_span(ty, first * cols), ty, rows, cols)
    if ty == ST_F8 {
        // the scales: NAME_scale_inv, one for every block
        if first != 0 || rows * cols != all {
            mut r = fail_about(g_nm.ptr, ": a part of an fp8 tensor is not read")
        }
        let m: i64 = r
        mut r = nm_add("_scale_inv")
        let sr: i64 = (rows + FP8_BLOCK - 1) / FP8_BLOCK
        let sc: i64 = (cols + FP8_BLOCK - 1) / FP8_BLOCK
        mut g_mats[m].scale = need_f32(sr * sc)
        mut g_mats[m].scols = sc
        mut r = nm_cut(10)
        mut r = m
    }
}

// The matrix of rows of cols that is the whole tensor named in g_nm.
fn mat_named(rows: i64, cols: i64) (r: i64) {
    let t: i64 = find_tensor()
    if t >= 0 {
        if st_dim(t, 0) * st_dim(t, 1) * st_dim(t, 2) != rows * cols {
            mut r = st_bad_shape(t)
        }
    }
    mut r = mat_part(0, rows, cols)
}

// A matrix whose values the program made itself: rows of cols at w, in
// the form form.
fn mat_made(w: i64, form: i64, rows: i64, cols: i64) (r: i64) {
    mut r = mat_add(0, 0, rows, cols)
    mut g_mats[r].w = w
    mut g_mats[r].form = form
}

// Matrix m is never made 8-bit.
fn mat_keep(m: i64) (r: i64) {
    mut g_mats[m].keep = 1
    mut r = m
}

// Make matrix m ready to compute with (see above); nothing when it is.
// It runs a job, so it is called before the job that uses the matrix is
// begun.
fn mat_ready(m: i64) (r: i64) {
    mut r = 0
    if m <= 0 || m >= g_nmats {
        mut r = fail("no such matrix")
    }
    if g_mats[m].w != 0 {
        return
    }
    let rows: i64 = g_mats[m].rows
    let cols: i64 = g_mats[m].cols
    let ty: i64 = g_mats[m].ty
    if g_q8 == 1 && (ty == ST_Q4_K || ty == ST_Q6_K || ty == ST_Q4_0) {
        mut g_mats[m].w = g_mats[m].src
        mut g_mats[m].form = MF_Q4K
        if ty == ST_Q6_K {
            mut g_mats[m].form = MF_Q6K
        } else if ty == ST_Q4_0 {
            mut g_mats[m].form = MF_Q40
        }
    } else if g_q8 == 1 && g_mats[m].keep == 0 {
        let bytes: i64 = rows * q8_size(cols)
        let q: i64 = __malloc(bytes + 64)
        if q <= 0 {
            mut r = fail("no memory for the 8-bit weights (--bf16 needs none)")
        }
        mut g_q8_bytes = g_q8_bytes + bytes
        mut r = job_clear()
        mut r = job_add_copy(JOB_Q8, q, m)
        mut r = job_run()
        mut g_mats[m].w = q
        mut g_mats[m].form = MF_Q8
    } else if ty == ST_BF16 {
        mut g_mats[m].w = g_mats[m].src
        mut g_mats[m].form = MF_BF16
    } else if ty == ST_F32 {
        mut g_mats[m].w = g_mats[m].src
        mut g_mats[m].form = MF_F32
    } else {
        let bytes: i64 = rows * cols * 4
        let f: i64 = __malloc(bytes + 64)
        if f <= 0 {
            mut r = fail("no memory for the weights as floats")
        }
        mut g_f32_bytes = g_f32_bytes + bytes
        mut r = job_clear()
        mut r = job_add_copy(JOB_F32, f, m)
        mut r = job_run()
        mut g_mats[m].w = f
        mut g_mats[m].form = MF_F32
    }
    mut r = 0
}

// Row i of the n values of a row of matrix m (cols from c0) as floats at
// dst: for the copies, and for the rows of matrices that are turned over.
fn mat_row_f32(dst: i64, m: i64, i: i64, c0: i64, n: i64) (r: i64) {
    let ty: i64 = g_mats[m].ty
    let cols: i64 = g_mats[m].cols
    mut r = st_to_f32(dst, g_mats[m].src + st_span(ty, i * cols + c0), ty, n)
    let sc: i64 = g_mats[m].scale
    if sc != 0 {
        let srow: i64 = sc + (i / FP8_BLOCK) * g_mats[m].scols * 4
        let j: i64 = c0
        while j < c0 + n {
            let e: i64 = (j / FP8_BLOCK + 1) * FP8_BLOCK
            if e > c0 + n {
                mut e = c0 + n
            }
            let p: i64 = dst + (j - c0) * 4
            mut r = __vec_scale_f32(p, p, __mem_load_f32(srow + (j / FP8_BLOCK) * 4), e - j)
            mut j = e
        }
    }
    mut r = 0
}

// === Work for all cores ===
//
// A job is up to JOB_TASKS tasks of rows; the workers take pieces of rows
// from a counter until none is left.  g_job: +0 the counter, +8 the rows
// of all tasks, +16 the number of tasks, +24 the bytes of weights times
// the vectors, +32 the rows done; task t at +JOB_HEAD + JOB_TASK t, with
// the fields T_* below.
//
// JOB_MV: dst = w x.  JOB_GATED, the first half of an MLP: dst = w x
// (the gate), up results = up x, output = act(dst) * up results, piece by
// piece on the worker that computed it.  JOB_Q8: dst = the q8 copy of a
// matrix of the file.  JOB_F32: its copy in floats.  JOB_ATT: the
// attention of a layer, a row for each head of each token (attn.al).
// JOB_HEADS: the norms and rotations of the heads of a layer, a row for
// each head of each token (attn.al).  JOB_GROUPS: dst = w x where the
// rows come in groups and every group has a vector x of its own (the
// heads of latent attention, mla.al).  JOB_MLA: latent attention, a row
// for each head of each token.  JOB_INDEX: the scores of the index of a
// token, a row for each position (mla.al).  A row of the kinds that
// multiply no matrix counts the bytes it reads as its bytes of weights,
// so that a job of a few short rows runs on the thread that makes it
// (job_run).
//
// A task of JOB_MV or JOB_GATED multiplies its matrix with every vector
// of x (the tokens of a block of the prompt): one vector by the matrix
// times a vector, several by kmatmul_q8 or kmatmul_bf16 of
// lib/kernels.al, which read a row of weights from memory once for all
// of them and give the bits of the matrix times each vector.
//
// For an 8-bit matrix job_add makes x q8 once for the tasks that share
// it (g_xq: room for the q8 copies of the vectors of every task, g_bmax
// vectors each, g_xq_size bytes apart).
//
// The counter is the generation of the job times 2^24 plus the next row
// to take (job_take).  Every job has a generation of its own, and while a
// job is being made its counter says that no row is left.  So a worker
// that comes late, still with the generation of an earlier job, takes
// nothing from the next one, and no worker takes a row of a job that is
// not complete.  The thread that runs the job waits until all its rows
// are done, not until every worker has looked at it: a worker that the
// system has stopped for a while holds nothing up unless it holds rows.
//
// A piece is 1/(2 W) of the rows left (W workers), at least 64 KiB of
// weights and at most 1 MiB (--block-kib: always that much).  The pieces
// are large while much is left and small at the end, so a slow core that
// takes one of the last pieces is done about when the fast ones are.

const JOB_MV = 0
const JOB_GATED = 1
const JOB_Q8 = 2
const JOB_ATT = 3
const JOB_HEADS = 4
const JOB_GROUPS = 5
const JOB_MLA = 6
const JOB_INDEX = 7
const JOB_F32 = 8
const JOB_LINEAR = 9

const JOB_HEAD = 64         // the bytes of a job before its tasks
const JOB_TASK = 192        // the bytes of a task
const JOB_TASKS = 32        // the most tasks of a job
const JOB_ROWS = 16777215   // a job has fewer rows than this (2^24 - 1)
const JOB_GEN = 16777216

// The fields of a task.  JOB_ATT, JOB_HEADS, JOB_MLA, JOB_INDEX and
// JOB_LINEAR give some of them another meaning, which their makers name.
const T_KIND = 0
const T_DST = 8
const T_W = 16
const T_X = 24
const T_ROWS = 32
const T_COLS = 40
const T_ROWB = 48           // the bytes of weights of a row
const T_FIRST = 56          // its first row in the job
const T_XQ = 64             // the q8 copy of x (0: the matrix is not 8-bit)
const T_UPW = 72            // JOB_GATED: the up matrix,
const T_UPD = 80            // its results,
const T_OUT = 88            // and the output
const T_DS = 96             // the bytes from one vector of results to the next
const T_XS = 104            // the same for x
const T_NT = 112            // the vectors
const T_FORM = 120          // MF_* of the matrices
const T_A = 128             // what the kind needs more
const T_B = 136
const T_C = 144
const T_D = 152

let g_job: i64 = 0
let g_gen: i64 = 0          // the generation of the last job
let g_workers: i64 = 0
let g_workers_opt: i64 = 0  // --workers (0: the default)
let g_block_bytes: i64 = 0
let g_alang_k: i64 = 0      // 1: the kernels of lib/kernels.al
let g_xq: i64 = 0
let g_xq_size: i64 = 0

fn job_clear() (r: i64) {
    mut g_gen = g_gen + 1
    __atomic_store(g_job, g_gen * JOB_GEN + JOB_ROWS)
    __mem_store(g_job + 8, 0)
    __mem_store(g_job + 16, 0)
    __mem_store(g_job + 24, 0)
    __atomic_store(g_job + 32, 0)
    mut r = 0
}

// The address of a new task of the job, of rows rows that read rb bytes
// each; the program stops when the job is full.
fn job_task_new(kind: i64, rows: i64, rb: i64) (r: i64) {
    let n: i64 = __mem_load(g_job + 16)
    if n >= JOB_TASKS {
        mut r = fail("a job has too many tasks")
    }
    let t: i64 = g_job + JOB_HEAD + n * JOB_TASK
    let i: i64 = 0
    while i < JOB_TASK {
        __mem_store(t + i, 0)
        mut i = i + 8
    }
    __mem_store(t + T_KIND, kind)
    __mem_store(t + T_ROWS, rows)
    __mem_store(t + T_ROWB, rb)
    __mem_store(t + T_FIRST, __mem_load(g_job + 8))
    __mem_store(t + T_NT, 1)
    __mem_store(g_job + 8, __mem_load(g_job + 8) + rows)
    __mem_store(g_job + 16, n + 1)
    if __mem_load(g_job + 8) >= JOB_ROWS {
        mut r = fail("a job has too many rows")
    }
    mut r = t
}

// A task of the job for nt vectors at x, xs bytes apart, and their
// results at dst, ds bytes apart (as the up results and the output):
// JOB_MV with the matrix m, or JOB_GATED with the matrices m and up
// (both of rows of cols, ready).
fn job_add(kind: i64, dst: i64, m: i64, x: i64, rows: i64, cols: i64, up: i64, upd: i64, out: i64, nt: i64, ds: i64, xs: i64) (r: i64) {
    let n: i64 = __mem_load(g_job + 16)
    let form: i64 = g_mats[m].form
    let w: i64 = g_mats[m].w
    if w == 0 {
        mut r = fail("a matrix is used before it is ready")
    }
    if g_mats[m].rows != rows || g_mats[m].cols != cols {
        mut r = fail("a matrix is not of the size it is used with")
    }
    let upw: i64 = 0
    if kind == JOB_GATED {
        if g_mats[up].w == 0 || g_mats[up].form != form || g_mats[up].rows != rows || g_mats[up].cols != cols {
            mut r = fail("the two matrices of an MLP differ")
        }
        mut upw = g_mats[up].w
    }
    let row_bytes: i64 = form_row(form, cols)
    let xq: i64 = 0
    if nt < 1 || nt > g_bmax {
        mut r = fail("a job has too many vectors")
    }
    let fv: i64 = form_vec(form)
    if fv != 0 {
        // the q8 (or q8k) copies of x: those of an earlier task with the
        // same x, or new ones
        let j: i64 = 0
        while j < n {
            let tj: i64 = g_job + JOB_HEAD + j * JOB_TASK
            if __mem_load(tj + T_KIND) <= JOB_GATED && __mem_load(tj + T_X) == x && __mem_load(tj + T_COLS) == cols && __mem_load(tj + T_XS) == xs && __mem_load(tj + T_NT) == nt && __mem_load(tj + T_XQ) != 0 && form_vec(__mem_load(tj + T_FORM)) == fv {
                mut xq = __mem_load(tj + T_XQ)
            }
            mut j = j + 1
        }
        if xq == 0 {
            if q8_size(cols) > g_xq_size || q8k_size(cols) > g_xq_size {
                mut r = fail("a vector is too long for its q8 copy")
            }
            mut xq = g_xq + n * g_bmax * g_xq_size
            let b: i64 = 0
            while b < nt {
                if fv == 1 {
                    mut r = __vec_f32_to_q8(xq + b * g_xq_size, x + b * xs, cols)
                } else {
                    mut r = __vec_f32_to_q8k(xq + b * g_xq_size, x + b * xs, cols)
                }
                mut b = b + 1
            }
        }
    }
    if kind == JOB_GATED {
        mut row_bytes = row_bytes * 2
    }
    let t: i64 = job_task_new(kind, rows, row_bytes)
    __mem_store(t + T_DST, dst)
    __mem_store(t + T_W, w)
    __mem_store(t + T_X, x)
    __mem_store(t + T_COLS, cols)
    __mem_store(t + T_XQ, xq)
    __mem_store(t + T_UPW, upw)
    __mem_store(t + T_UPD, upd)
    __mem_store(t + T_OUT, out)
    __mem_store(t + T_DS, ds)
    __mem_store(t + T_XS, xs)
    __mem_store(t + T_NT, nt)
    __mem_store(t + T_FORM, form)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + rows * row_bytes * nt)
    mut r = 0
}

// A task that copies matrix m of the file to dst: kind JOB_Q8 (8-bit) or
// JOB_F32 (floats).  T_A is the matrix.
fn job_add_copy(kind: i64, dst: i64, m: i64) (r: i64) {
    let cols: i64 = g_mats[m].cols
    let t: i64 = job_task_new(kind, g_mats[m].rows, st_span(g_mats[m].ty, cols))
    __mem_store(t + T_DST, dst)
    __mem_store(t + T_W, g_mats[m].src)
    __mem_store(t + T_COLS, cols)
    __mem_store(t + T_A, m)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + g_mats[m].rows * cols)
    mut r = 0
}

// A task dst = w x for a matrix m whose rows come in groups of per rows:
// group g multiplies the vector at x + g * xs (cols floats) into the per
// floats at dst + g * per * 4.  gq is room for the q8 copies of the
// vectors (g_xq_size bytes each).
fn job_add_groups(dst: i64, m: i64, x: i64, xs: i64, groups: i64, per: i64, cols: i64, gq: i64) (r: i64) {
    let form: i64 = g_mats[m].form
    if g_mats[m].w == 0 {
        mut r = fail("a matrix is used before it is ready")
    }
    if g_mats[m].rows != groups * per || g_mats[m].cols != cols {
        mut r = fail("a matrix is not of the size it is used with")
    }
    if form_blocks(form) == 1 {
        mut r = fail("latent attention with matrices of a GGUF file is not built")
    }
    let row_bytes: i64 = form_row(form, cols)
    let xq: i64 = 0
    if form == MF_Q8 {
        if q8_size(cols) > g_xq_size {
            mut r = fail("a vector is too long for its q8 copy")
        }
        mut xq = gq
        let g: i64 = 0
        while g < groups {
            mut r = __vec_f32_to_q8(xq + g * g_xq_size, x + g * xs, cols)
            mut g = g + 1
        }
    }
    let t: i64 = job_task_new(JOB_GROUPS, groups * per, row_bytes)
    __mem_store(t + T_DST, dst)
    __mem_store(t + T_W, g_mats[m].w)
    __mem_store(t + T_X, x)
    __mem_store(t + T_COLS, cols)
    __mem_store(t + T_XQ, xq)
    __mem_store(t + T_XS, xs)
    __mem_store(t + T_FORM, form)
    __mem_store(t + T_A, per)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + groups * per * row_bytes)
    mut r = 0
}

// The vectors of a block buffer s for the job: nt vectors of n floats,
// one every stride floats from the first; stops the program when s is
// too short.
fn blk_check(s: [f32], nt: i64, stride: i64, n: i64) (r: i64) {
    if n > stride || (nt - 1) * stride + n > s.len {
        mut r = fail("a block buffer is too short")
    }
    mut r = 0
}

let g_mnt: i64 = 1          // the vectors of the next mv or mv_gated

// dst = w x for the g_mnt vectors of x (cols floats, xs apart) into
// those of dst (rows floats, ds apart): the matrix m has rows of cols.
fn mv(dst: [f32], ds: i64, rows: i64, m: i64, x: [f32], xs: i64, cols: i64) (r: i64) {
    mut r = blk_check(dst, g_mnt, ds, rows)
    mut r = blk_check(x, g_mnt, xs, cols)
    mut r = job_add(JOB_MV, dst.ptr, m, x.ptr, rows, cols, 0, 0, 0, g_mnt, ds * 4, xs * 4)
}

// The first half of an MLP for the g_mnt vectors of x: gate = wg x, up =
// wu x, out = act(gate) * up, piece by piece on the worker that computed
// it; gate, up and out have rows floats a vector, ds apart.
fn mv_gated(gate: [f32], wg: i64, up: [f32], wu: i64, out: [f32], ds: i64, rows: i64, x: [f32], xs: i64, cols: i64) (r: i64) {
    mut r = blk_check(gate, g_mnt, ds, rows)
    mut r = blk_check(up, g_mnt, ds, rows)
    mut r = blk_check(out, g_mnt, ds, rows)
    mut r = blk_check(x, g_mnt, xs, cols)
    mut r = job_add(JOB_GATED, gate.ptr, wg, x.ptr, rows, cols, wu, up.ptr, out.ptr, g_mnt, ds * 4, xs * 4)
}

// The task of row v of the job.  It looks at JOB_TASKS tasks at most:
// job_piece may ask while the job is being made anew (see job_take).
fn job_task(job: i64, v: i64) (r: i64) {
    mut r = job + JOB_HEAD
    let i: i64 = 1
    while i < JOB_TASKS && v >= __mem_load(r + T_FIRST) + __mem_load(r + T_ROWS) {
        mut r = r + JOB_TASK
        mut i = i + 1
    }
}

// The number of rows of the next piece when the job's next row is v.
// While the job is being made anew the numbers it reads may be any, and
// so may the result; job_take then does not use it.
fn job_piece(job: i64, v: i64) (r: i64) {
    let t: i64 = job_task(job, v)
    let rb: i64 = __mem_load(t + T_ROWB)
    if rb < 1 {
        mut rb = 1
    }
    let lo: i64 = 65536 / rb
    let hi: i64 = 1048576 / rb
    if g_block_bytes > 0 {
        mut lo = g_block_bytes / rb
        mut hi = lo
    }
    mut r = (__mem_load(job + 8) - v) / (2 * g_workers)
    if r > hi {
        mut r = hi
    }
    if r < lo {
        mut r = lo
    }
    if r < 1 {
        mut r = 1
    }
    // a piece ends with its task
    let left: i64 = __mem_load(t + T_FIRST) + __mem_load(t + T_ROWS) - v
    if r > left {
        mut r = left
    }
}

// Take the next piece of job generation gen: the result is its first
// row times 2^24 plus its number of rows, or -1 when nothing is left.
fn job_take(job: i64, gen: i64) (r: i64) {
    mut r = -2
    while r == -2 {
        let c: i64 = __atomic_load(job)
        if c / JOB_GEN != gen {
            mut r = -1
        } else {
            let v: i64 = c % JOB_GEN
            if v >= __mem_load(job + 8) {
                mut r = -1
            } else {
                // c holds rows of this generation, so the job is complete
                // unless the thread that runs it has moved on to the next
                // one meanwhile; then the counter has changed and the
                // exchange fails
                let n: i64 = job_piece(job, v)
                if __atomic_cas(job, c, c + n) == c {
                    mut r = v * JOB_GEN + n
                }
            }
        }
    }
}

// out = act(gate) * up for n floats; gate is changed.
fn act_mul(out: i64, gate: i64, up: i64, n: i64) (r: i64) {
    if g_act == ACT_GELU {
        mut r = __vec_gelu_tanh_f32(gate, gate, n)
    } else {
        // silu: gate / (1 + exp(-gate)), with out as scratch
        mut r = __vec_scale_f32(out, gate, 0.0 - 1.0, n)
        mut r = __vec_exp_f32(out, out, n)
        mut r = ksilu(view([f32], gate, n), view([f32], out, n))
    }
    mut r = __vec_mul_f32(out, gate, up, n)
}

// Rows i0 .. i0 + n of the copy task t (JOB_Q8 or JOB_F32).
fn job_rows_copy(t: i64, i0: i64, n: i64) (r: i64) {
    let kind: i64 = __mem_load(t + T_KIND)
    let m: i64 = __mem_load(t + T_A)
    let cols: i64 = __mem_load(t + T_COLS)
    let dst: i64 = __mem_load(t + T_DST)
    let qs: i64 = q8_size(cols)
    let i: i64 = i0
    if kind == JOB_Q8 && g_mats[m].ty == ST_Q8_0 {
        // a block of 32: its scale as f32, its bytes as they are
        let nb: i64 = cols / 32
        while i < i0 + n {
            let src: [u8] = view([u8], __mem_load(t + T_W) + i * nb * 34, nb * 34)
            let sc: [f32] = view([f32], dst + i * qs, nb)
            let by: [u8] = view([u8], dst + i * qs + nb * 4, cols)
            let j: i64 = 0
            while j < nb {
                mut sc[j] = g_f16[src[j * 34] + src[j * 34 + 1] * 256]
                let e: i64 = mem_copy(by[j * 32..j * 32 + 32], src[j * 34 + 2..j * 34 + 34])
                mut j = j + 1
            }
            mut i = i + 1
        }
    } else if kind == JOB_Q8 && g_mats[m].ty == ST_BF16 {
        while i < i0 + n {
            mut r = __vec_bf16_to_q8(dst + i * qs, __mem_load(t + T_W) + i * cols * 2, cols)
            mut i = i + 1
        }
    } else if kind == JOB_Q8 {
        let tmp: i64 = __malloc(cols * 4 + 64)
        while i < i0 + n {
            mut r = mat_row_f32(tmp, m, i, 0, cols)
            mut r = __vec_f32_to_q8(dst + i * qs, tmp, cols)
            mut i = i + 1
        }
        __release(tmp, cols * 4 + 64)
    } else {
        while i < i0 + n {
            mut r = mat_row_f32(dst + i * cols * 4, m, i, 0, cols)
            mut i = i + 1
        }
    }
    mut r = 0
}

// One matrix times one vector: rows r0 .. r0 + n of the matrix at w in
// the form form (rows of cols), times x (its q8 copy xq for an 8-bit
// matrix), into dst.
fn rows_mv(form: i64, dst: i64, w: i64, r0: i64, n: i64, cols: i64, x: i64, xq: i64) (r: i64) {
    if form == MF_Q8 {
        let qs: i64 = q8_size(cols)
        if g_alang_k == 1 {
            mut r = kmatvec_q8(view([f32], dst, n), view([i8], w + r0 * qs, n * qs), view([i8], xq, qs), cols)
        } else {
            mut r = __vec_matvec_q8(dst, w + r0 * qs, xq, n, cols)
        }
    } else if form == MF_Q4K {
        mut r = __vec_matvec_q4k(dst, w + r0 * form_row(form, cols), xq, n, cols)
    } else if form == MF_Q6K {
        mut r = __vec_matvec_q6k(dst, w + r0 * form_row(form, cols), xq, n, cols)
    } else if form == MF_Q40 {
        mut r = __vec_matvec_q4_0(dst, w + r0 * form_row(form, cols), xq, n, cols)
    } else if form == MF_BF16 {
        if g_alang_k == 1 {
            mut r = kmatvec_bf16(view([f32], dst, n), view([bf16], w + r0 * cols * 2, n * cols), view([f32], x, cols))
        } else {
            mut r = __vec_matvec_bf16_f32(dst, w + r0 * cols * 2, x, n, cols)
        }
    } else {
        mut r = kmatvec_f32(view([f32], dst, n), view([f32], w + r0 * cols * 4, n * cols), view([f32], x, cols))
    }
}

// Rows v .. v + n of the job (all of one task).
fn job_rows(job: i64, v: i64, n: i64) (r: i64) {
    let t: i64 = job_task(job, v)
    let kind: i64 = __mem_load(t + T_KIND)
    let cols: i64 = __mem_load(t + T_COLS)
    let r0: i64 = v - __mem_load(t + T_FIRST)
    let x: i64 = __mem_load(t + T_X)
    let xq: i64 = __mem_load(t + T_XQ)
    let form: i64 = __mem_load(t + T_FORM)
    if kind == JOB_ATT {
        let u: i64 = r0
        while u < r0 + n {
            mut r = attend(t, u)
            mut u = u + 1
        }
    } else if kind == JOB_HEADS {
        let u: i64 = r0
        while u < r0 + n {
            mut r = heads(t, u)
            mut u = u + 1
        }
    } else if kind == JOB_MLA {
        let u: i64 = r0
        while u < r0 + n {
            mut r = mla_attend(t, u)
            mut u = u + 1
        }
    } else if kind == JOB_INDEX {
        mut r = index_rows(t, r0, n)
    } else if kind == JOB_LINEAR {
        let u: i64 = r0
        while u < r0 + n {
            mut r = linear_head(t, u)
            mut u = u + 1
        }
    } else if kind == JOB_Q8 || kind == JOB_F32 {
        mut r = job_rows_copy(t, r0, n)
    } else if kind == JOB_GROUPS {
        // the rows of a piece group by group
        let per: i64 = __mem_load(t + T_A)
        let xs: i64 = __mem_load(t + T_XS)
        let i: i64 = r0
        while i < r0 + n {
            let g: i64 = i / per
            let e: i64 = (g + 1) * per
            if e > r0 + n {
                mut e = r0 + n
            }
            mut r = rows_mv(form, __mem_load(t + T_DST) + i * 4, __mem_load(t + T_W), i, e - i, cols, x + g * xs, xq + g * g_xq_size)
            mut i = e
        }
    } else {
        let dst: i64 = __mem_load(t + T_DST) + r0 * 4
        let ud: i64 = __mem_load(t + T_UPD) + r0 * 4
        let nt: i64 = __mem_load(t + T_NT)
        let ds: i64 = __mem_load(t + T_DS)
        if nt > 1 {
            mut r = job_rows_block(t, dst, ud, r0, n)
        } else {
            mut r = rows_mv(form, dst, __mem_load(t + T_W), r0, n, cols, x, xq)
            if kind == JOB_GATED {
                mut r = rows_mv(form, ud, __mem_load(t + T_UPW), r0, n, cols, x, xq)
            }
        }
        if kind == JOB_GATED {
            let b: i64 = 0
            while b < nt {
                mut r = act_mul(__mem_load(t + T_OUT) + r0 * 4 + b * ds, dst + b * ds, ud + b * ds, n)
                mut b = b + 1
            }
        }
    }
    mut r = 0
}

// The products of job_rows for several vectors: rows r0 .. r0 + n of the
// matrix of task t (and of its second matrix, for gate and up) times
// every vector of the task, by kmatmul_q8 or kmatmul_bf16 of
// lib/kernels.al, on slices over the weights and the vectors (an f32
// matrix: vector by vector).
fn job_rows_block(t: i64, dst: i64, ud: i64, r0: i64, n: i64) (r: i64) {
    let cols: i64 = __mem_load(t + T_COLS)
    let xq: i64 = __mem_load(t + T_XQ)
    let qs: i64 = q8_size(cols)
    let nt: i64 = __mem_load(t + T_NT)
    let os: i64 = __mem_load(t + T_DS) / 4
    let form: i64 = __mem_load(t + T_FORM)
    let o: [f32] = view([f32], dst, (nt - 1) * os + n)
    let u: [f32] = view([f32], ud, (nt - 1) * os + n)
    if form_blocks(form) == 1 {
        // the vectors one after the other over the rows of the piece
        let b: i64 = 0
        while b < nt {
            mut r = rows_mv(form, dst + b * os * 4, __mem_load(t + T_W), r0, n, cols, 0, xq + b * g_xq_size)
            if __mem_load(t + T_KIND) == JOB_GATED {
                mut r = rows_mv(form, ud + b * os * 4, __mem_load(t + T_UPW), r0, n, cols, 0, xq + b * g_xq_size)
            }
            mut b = b + 1
        }
    } else if form == MF_Q8 {
        let xs: [i8] = view([i8], xq, (nt - 1) * g_xq_size + qs)
        mut r = kmatmul_q8(o, os, view([i8], __mem_load(t + T_W) + r0 * qs, n * qs), xs, g_xq_size, nt, cols)
        if __mem_load(t + T_KIND) == JOB_GATED {
            mut r = kmatmul_q8(u, os, view([i8], __mem_load(t + T_UPW) + r0 * qs, n * qs), xs, g_xq_size, nt, cols)
        }
    } else if form == MF_BF16 {
        let xf: i64 = __mem_load(t + T_XS) / 4
        let xv: [f32] = view([f32], __mem_load(t + T_X), (nt - 1) * xf + cols)
        mut r = kmatmul_bf16(o, os, view([bf16], __mem_load(t + T_W) + r0 * cols * 2, n * cols), xv, xf, nt, cols)
        if __mem_load(t + T_KIND) == JOB_GATED {
            mut r = kmatmul_bf16(u, os, view([bf16], __mem_load(t + T_UPW) + r0 * cols * 2, n * cols), xv, xf, nt, cols)
        }
    } else {
        let xb: i64 = __mem_load(t + T_XS)
        let b: i64 = 0
        while b < nt {
            mut r = rows_mv(form, dst + b * os * 4, __mem_load(t + T_W), r0, n, cols, __mem_load(t + T_X) + b * xb, 0)
            if __mem_load(t + T_KIND) == JOB_GATED {
                mut r = rows_mv(form, ud + b * os * 4, __mem_load(t + T_UPW), r0, n, cols, __mem_load(t + T_X) + b * xb, 0)
            }
            mut b = b + 1
        }
    }
    mut r = 0
}

// One worker on job generation gen: pieces until none is left.
fn job_part(job: i64, gen: i64) (r: i64) {
    let p: i64 = job_take(job, gen)
    while p >= 0 {
        let n: i64 = p % JOB_GEN
        mut r = job_rows(job, p / JOB_GEN, n)
        mut r = __atomic_add(job + 32, n)
        mut p = job_take(job, gen)
    }
    mut r = 0
}

// === The team of workers ===
//
// g_workers - 1 threads that wait for jobs: g_team +0 the generation of
// the last job given to the team, +8 the number of workers asleep.  A
// worker looks at the generation g_team_spin times (about a millisecond)
// before it sleeps on it; the thread that gives a job wakes the sleepers,
// if there are any.  So between the matrices of a forward pass the
// workers are awake, and between the messages of a chat they sleep.
// (__par_for starts and ends every part on a thread from its list of
// idle threads, which cost about 70 to 100 microseconds per matrix here,
// a fourth of the time of a token.)

let g_team: i64 = 0
let g_team_n: i64 = 0
let g_team_spin: i64 = 200000

fn team_worker(k: i64) (r: i64) {
    let seen: i64 = 0
    let n: i64 = 0
    let g: i64 = 0
    while k > 0 {
        mut n = 0
        mut g = __atomic_load(g_team)
        while g == seen {
            mut n = n + 1
            if n > g_team_spin {
                // count this worker as asleep, then sleep while the
                // generation is still the one seen (job_run looks at the
                // count after it has stored the generation)
                mut r = __atomic_add(g_team + 8, 1)
                mut r = __thread_wait(g_team, seen)
                mut r = __atomic_add(g_team + 8, -1)
                mut n = 0
            }
            mut g = __atomic_load(g_team)
        }
        mut seen = g
        mut r = job_part(g_job, g)
    }
}

// The workers: --workers W, else one per processor, less two when there
// are 8 or more (two processors stay for the rest of the system: a
// worker that the system stops while it holds rows holds up the whole
// matrix).  Room for the q8 copies of the vectors of a job: longest is
// the longest vector a matrix multiplies.
fn team_start(longest: i64) (r: i64) {
    if g_workers_opt > 0 {
        mut r = __par_set_workers(g_workers_opt)
    }
    mut g_workers = __par_workers()
    if g_workers_opt == 0 {
        if g_workers >= 8 {
            mut g_workers = g_workers - 2
        }
    }
    mut g_job = __malloc(JOB_HEAD + JOB_TASKS * JOB_TASK + 64)
    mut g_xq_size = q8_size(longest)
    if q8k_size(longest) > g_xq_size {
        mut g_xq_size = q8k_size(longest)
    }
    mut g_xq_size = (g_xq_size + 63) / 64 * 64
    mut g_xq = __malloc(JOB_TASKS * g_bmax * g_xq_size + 64)
    if g_job <= 0 || g_xq <= 0 {
        mut r = fail("no memory for the jobs")
    }
    mut g_team = __malloc(64)
    mut g_team_n = 0
    let k: i64 = 1
    while k < g_workers {
        if __thread_spawn(team_worker, k) == 1 {
            mut g_team_n = g_team_n + 1
        }
        mut k = k + 1
    }
    mut r = 0
}

// Run the job: on this thread alone when it is small.
fn job_run() (r: i64) {
    let total: i64 = __mem_load(g_job + 8)
    __atomic_store(g_job, g_gen * JOB_GEN)
    if g_team_n == 0 {
        mut r = job_part(g_job, g_gen)
    } else if __mem_load(g_job + 24) < 262144 {
        mut r = job_part(g_job, g_gen)
    } else {
        __atomic_store(g_team, g_gen)
        if __atomic_load(g_team + 8) > 0 {
            mut r = __thread_wake(g_team, 1024)
        }
        mut r = job_part(g_job, g_gen)
        while __atomic_load(g_job + 32) < total {
            mut r = r + 1
        }
    }
    mut r = 0
}
