// The LLM library (lib/llm): the caches of keys and values of the layers
// of attention per head (ATT_STD), for both engines.
//
// Their numbers.  A cache keeps the key and the value of every head at
// every position as bf16 (--cache bf16, the default): half the memory of
// f32, and the numbers a model of bf16 attends with (transformers keeps
// its cache in the type of the model).  --cache f32 keeps them as the
// block computed them: the CPU engine then gives the bits it gave before
// the caches had a type.  The latents of latent attention (mla.al) and
// the states of linear attention (linear.al) stay f32.
//
// Their rows.  A cache has a row of hd numbers for every position of
// every key head, the rows of a head one after the other (head h, row j
// at (h * rows + j) * hd).  A layer that sees every position has a row
// for each of the --max-pos positions.  A layer with a window (Gemma 4's
// local layers, Mistral's, Qwen's from max_window_layers on) sees only
// the last g_window positions, and has g_ring rows: the window and as
// many again, or the window and a block when a block is longer.  Its row
// j is position g_ring_base + j.  When a block would go past the last
// row, the g_window - 1 positions before the block move down to the
// first rows and g_ring_base moves up (kv_room): the rows stay in the
// order of the positions, so an engine reads a window from its cache as
// it reads all the positions from the other.  When the window and a
// block are --max-pos or more, every layer has the rows of every
// position (g_ring 0), as before.  So a context of 128K positions costs
// the local layers of Gemma 4 E4B 40 MiB, and its global layers 2 GiB.
//
// Going back.  A block may start before the end of the last one
// (backend.al: /clear, the server when a request shares only the start of
// the last).  The positions before it that its window needs may have
// moved out of the rows by then (kv_need_back): the engine then goes
// back as it does for linear attention (states.al), to the latest slot
// at or before the start of the block, whose copy of the windows it
// takes, and runs the tokens from there to the start again.  A slot
// keeps the windows as they were at its position: the CPU engine copies
// the g_window - 1 positions before it (kv_save), the GPU keeps the
// arrays.
//
//   kv_setup()          after model_read, once g_bmax and g_max_pos are
//                       known: g_ring
//   kv_ring(li)         1 when layer li's cache (its own, or the one of
//                       the layer it takes its keys from) has g_ring rows
//   kv_rows(li)         its rows; kv_base(li) the position of its first
//   kv_need_back(pos)   1 when a block at pos needs positions that have
//                       moved out
//   kv_room(pos, n)     before a block of n tokens at pos: the new
//                       g_ring_base when the positions must move down
//                       first, else -1

let g_kv_f32: i64 = 0       // 1: --cache f32; 0: bf16
let g_ring: i64 = 0         // the rows of a layer with a window; 0: --max-pos
let g_ring_base: i64 = 0    // the position of the first of them
let g_kv_slot_base: [i64]   // the g_ring_base of each slot of states.al

fn kv_setup() (r: i64) {
    mut g_ring = 0
    mut g_ring_base = 0
    mut g_kv_slot_base = make([i64], RS_SLOTS)
    let any: i64 = 0
    let bad: i64 = 0
    let li: i64 = 0
    while li < g_nl {
        if g_layers[li].att == ATT_STD && g_layers[li].full == 0 {
            mut any = 1
        }
        // a layer that sees every position cannot read another's window
        if g_layers[li].att == ATT_STD && g_layers[li].full == 1 && g_layers[g_layers[li].kv_src].full == 0 {
            mut bad = 1
        }
        mut li = li + 1
    }
    let more: i64 = g_bmax
    if g_window > more {
        mut more = g_window
    }
    if any == 1 && bad == 0 && g_window >= 1 && g_window + more < g_max_pos {
        mut g_ring = g_window + more
    }
    mut r = 0
}

// The size of a number of the caches in bytes.
fn kv_esize() (r: i64) {
    mut r = 2
    if g_kv_f32 == 1 {
        mut r = 4
    }
}

fn kv_ring(li: i64) (r: i64) {
    mut r = 0
    if g_ring > 0 && g_layers[li].att == ATT_STD && g_layers[g_layers[li].kv_src].full == 0 {
        mut r = 1
    }
}

fn kv_rows(li: i64) (r: i64) {
    mut r = g_max_pos
    if kv_ring(li) == 1 {
        mut r = g_ring
    }
}

fn kv_base(li: i64) (r: i64) {
    mut r = 0
    if kv_ring(li) == 1 {
        mut r = g_ring_base
    }
}

// The first position a token at pos sees through a window.
fn kv_window_start(pos: i64) (r: i64) {
    mut r = 0
    if pos >= g_window {
        mut r = pos - g_window + 1
    }
}

fn kv_need_back(pos: i64) (r: i64) {
    mut r = 0
    if g_ring > 0 && kv_window_start(pos) < g_ring_base {
        mut r = 1
    }
}

fn kv_room(pos: i64, n: i64) (r: i64) {
    mut r = -1
    if g_ring > 0 && pos + n - g_ring_base > g_ring {
        mut r = kv_window_start(pos)
        if r < g_ring_base || pos + n - r > g_ring {
            mut r = fail("the window of a layer has lost positions it needs")
        }
    }
}

// === The CPU's caches ===

// The rows rows of hd numbers at src to dst, of every head of the caches
// at the addresses kc and vc of nkv heads of hrows rows each: row src + j
// becomes row dst + j, j going up (so dst below src may share rows with
// it).  The numbers are copied as their bits.
fn kv_move(kc: i64, vc: i64, nkv: i64, hrows: i64, hd: i64, src: i64, dst: i64, rows: i64) (r: i64) {
    mut r = 0
    let es: i64 = kv_esize()
    if (hd * es) % 4 != 0 {
        mut r = fail("a head of the cache is no whole number of words")
    }
    let w: i64 = hd * es / 4
    // a piece at a time that does not reach its own source
    let step: i64 = rows
    if dst < src && src - dst < step {
        mut step = src - dst
    }
    let h: i64 = 0
    while h < nkv {
        let j: i64 = 0
        while j < rows {
            let n: i64 = step
            if j + n > rows {
                mut n = rows - j
            }
            let a: i64 = ((h * hrows + src + j) * w) * 4
            let b: i64 = ((h * hrows + dst + j) * w) * 4
            mut r = kcopy32(view([u32], kc + b, n * w), view([u32], kc + a, n * w))
            mut r = kcopy32(view([u32], vc + b, n * w), view([u32], vc + a, n * w))
            mut j = j + n
        }
        mut h = h + 1
    }
    mut r = 0
}

// The rows of the caches of every layer of the CPU engine: memory for
// those a layer has of its own; a layer that takes its keys and values
// from another takes that one's.
fn kv_alloc() (r: i64) {
    let es: i64 = kv_esize()
    let li: i64 = 0
    while li < g_nl {
        if g_layers[li].att == ATT_STD && g_layers[li].shared == 0 {
            let n: i64 = kv_rows(li) * g_layers[li].nkv * g_layers[li].hd * es + 64
            mut g_layers[li].kc = __malloc(n)
            mut g_layers[li].vc = __malloc(n)
            if g_layers[li].kc <= 0 || g_layers[li].vc <= 0 {
                mut r = fail("no memory for the cache of keys and values (--max-pos)")
            }
        }
        mut li = li + 1
    }
    mut li = 0
    while li < g_nl {
        if g_layers[li].att == ATT_STD && g_layers[li].shared == 1 {
            let src: i64 = g_layers[li].kv_src
            mut g_layers[li].kc = g_layers[src].kc
            mut g_layers[li].vc = g_layers[src].vc
        }
        mut li = li + 1
    }
    mut r = 0
}

// Before a block of n tokens at pos (cpu_layers): the positions its
// windows need down to the first rows, when the block would go past the
// last.
fn kv_cpu_room(pos: i64, n: i64) (r: i64) {
    let nb: i64 = kv_room(pos, n)
    mut r = 0
    if nb < 0 {
        return
    }
    let li: i64 = 0
    while li < g_nl {
        if kv_ring(li) == 1 && g_layers[li].shared == 0 {
            mut r = kv_move(g_layers[li].kc, g_layers[li].vc, g_layers[li].nkv, g_ring, g_layers[li].hd, nb - g_ring_base, 0, pos - nb)
        }
        mut li = li + 1
    }
    mut g_ring_base = nb
}

let g_kv_slot: [i64]        // the CPU's copies of the windows of each slot (0: none yet)

// The numbers of a copy of the windows of every layer: the g_window - 1
// rows of every head.
fn kv_slot_bytes() (r: i64) {
    mut r = 0
    let li: i64 = 0
    while li < g_nl {
        if kv_ring(li) == 1 && g_layers[li].shared == 0 {
            mut r = r + 2 * g_layers[li].nkv * (g_window - 1) * g_layers[li].hd * kv_esize()
        }
        mut li = li + 1
    }
}

// The windows before a block at pos into slot s: the positions from its
// window's start to pos - 1.
fn kv_save(s: i64, pos: i64) (r: i64) {
    mut r = 0
    if g_ring == 0 {
        return
    }
    if g_kv_slot.len == 0 {
        mut g_kv_slot = make([i64], RS_SLOTS)
    }
    if g_kv_slot[s] == 0 {
        mut g_kv_slot[s] = __malloc(kv_slot_bytes() + 64)
        if g_kv_slot[s] <= 0 {
            mut r = fail("no memory for a copy of the windows of the caches")
        }
    }
    let from: i64 = kv_window_start(pos)
    let rows: i64 = pos - from
    let at: i64 = g_kv_slot[s]
    let li: i64 = 0
    while li < g_nl {
        if kv_ring(li) == 1 && g_layers[li].shared == 0 {
            let hd: i64 = g_layers[li].hd
            let nkv: i64 = g_layers[li].nkv
            let w: i64 = hd * kv_esize() / 4
            let h: i64 = 0
            while h < nkv {
                let a: i64 = ((h * g_ring + from - g_ring_base) * w) * 4
                let b: i64 = at + (h * (g_window - 1) * w) * 4
                mut r = kcopy32(view([u32], b, rows * w), view([u32], g_layers[li].kc + a, rows * w))
                mut r = kcopy32(view([u32], b + nkv * (g_window - 1) * w * 4, rows * w), view([u32], g_layers[li].vc + a, rows * w))
                mut h = h + 1
            }
            mut at = at + 2 * nkv * (g_window - 1) * w * 4
        }
        mut li = li + 1
    }
    mut g_kv_slot_base[s] = from
}

// The windows of slot s, whose position is pos, back into the first rows;
// for s < 0 those at position 0 (none).
fn kv_load(s: i64, pos: i64) (r: i64) {
    mut r = 0
    mut g_ring_base = 0
    if g_ring == 0 || s < 0 {
        return
    }
    let from: i64 = g_kv_slot_base[s]
    let rows: i64 = pos - from
    let at: i64 = g_kv_slot[s]
    let li: i64 = 0
    while li < g_nl {
        if kv_ring(li) == 1 && g_layers[li].shared == 0 {
            let hd: i64 = g_layers[li].hd
            let nkv: i64 = g_layers[li].nkv
            let w: i64 = hd * kv_esize() / 4
            let h: i64 = 0
            while h < nkv {
                let a: i64 = ((h * g_ring) * w) * 4
                let b: i64 = at + (h * (g_window - 1) * w) * 4
                mut r = kcopy32(view([u32], g_layers[li].kc + a, rows * w), view([u32], b, rows * w))
                mut r = kcopy32(view([u32], g_layers[li].vc + a, rows * w), view([u32], b + nkv * (g_window - 1) * w * 4, rows * w))
                mut h = h + 1
            }
            mut at = at + 2 * nkv * (g_window - 1) * w * 4
        }
        mut li = li + 1
    }
    mut g_ring_base = from
}
