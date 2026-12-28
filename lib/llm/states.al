// The LLM library (lib/llm): where a block may start again when the
// model has layers of linear attention (linear.al), or layers with a
// window whose caches keep only the last positions (cache.al), for both
// engines.
//
// A layer of attention keeps the keys and values of every position, so a
// block may start at any position up to the end of the last one: the
// positions from there on are written again (backend.al).  A layer of
// linear attention keeps one state of a fixed size instead, the state
// after the last position: to start again at an earlier position it
// needs the state at that position.  So does a layer with a window when
// the positions its window needs have moved out of its cache: its cache
// is then a state too (kv_need_back).  So the engine keeps the tokens it
// ran (g_rs_hist) and the states at a few positions (RS_SLOTS slots),
// and a block that starts before the end of the last goes back to the
// latest slot at or before its position and runs the tokens from there
// to its position again.  The engine keeps the states of a slot itself
// (the CPU's: copies, linear.al; the GPU's: the arrays, mlx_engine.al);
// these functions say which slot.  The engines keep the windows of the
// caches of a slot too (cache.al).
//
// Which positions a slot keeps: the start of a block of more than one
// token (a prompt, a message) and the first token after one (the end of
// a prompt), so that the next request of the server, which shares its
// start with the last, finds a slot near where the two part.  Slot 0 is
// the start of the latest block of a prompt that goes on from the block
// before; the others keep where a prompt began, where an answer began,
// and where a block went back to, the slot written longest ago giving
// way.
//
//   rs_setup()             make the tables (after model_read and
//                          kv_setup)
//   rs_must_back(pos)      before a block at pos below g_rs_end: 1 when it
//                          must go back to a slot, 0 when the states are
//                          those at pos as they are (rs_forget(pos) then)
//   rs_from(pos)           before a block at pos that goes back (pos below
//                          g_rs_end): the slot to start from, -1 for the
//                          states at position 0 (all zero); the slots
//                          beyond pos are forgotten
//   rs_take(n, pos, back)  before a block of n tokens at pos (back: 1 when
//                          it went back): the slot to keep the states at
//                          pos in, or -1
//   rs_ran(toks, pos)      after the block: its tokens

const RS_SLOTS = 4

let g_rs_on: i64 = 0        // 1 when the model has layers of linear
                            // attention or caches with windows (g_ring)
let g_rs_lin: i64 = 0       // 1 when it has layers of linear attention
let g_rs_hist: [i64]        // the token at each position that has run
let g_rs_end: i64 = 0       // the states are those after positions 0 .. end - 1
let g_rs_last: i64 = 0      // the tokens of the last block
let g_rs_pos: [i64]         // the position of each slot's states; -1: none
let g_rs_when: [i64]        // when each slot was written
let g_rs_clock: i64 = 0

fn rs_setup() (r: i64) {
    mut g_rs_lin = 0
    let li: i64 = 0
    while li < g_nl {
        if g_layers[li].att == ATT_LINEAR {
            mut g_rs_lin = 1
        }
        mut li = li + 1
    }
    mut g_rs_on = g_rs_lin
    if g_ring > 0 {
        mut g_rs_on = 1
    }
    mut g_rs_hist = make([i64], g_max_pos + 1)
    mut g_rs_pos = make([i64], RS_SLOTS)
    mut g_rs_when = make([i64], RS_SLOTS)
    let s: i64 = 0
    while s < RS_SLOTS {
        mut g_rs_pos[s] = -1
        mut s = s + 1
    }
    mut g_rs_end = 0
    mut g_rs_last = 0
    mut r = 0
}

fn rs_must_back(pos: i64) (r: i64) {
    mut r = g_rs_lin
    if kv_need_back(pos) == 1 {
        mut r = 1
    }
}

// The slots beyond pos are forgotten: they are of positions that a block
// at pos writes again.
fn rs_forget(pos: i64) (r: i64) {
    if pos > g_rs_end {
        mut r = fail("a block starts behind the end of the last one")
    }
    let s: i64 = 0
    while s < RS_SLOTS {
        if g_rs_pos[s] > pos {
            mut g_rs_pos[s] = -1
        }
        mut s = s + 1
    }
    mut r = 0
}

fn rs_from(pos: i64) (r: i64) {
    mut r = rs_forget(pos)
    mut r = -1
    let s: i64 = 0
    while s < RS_SLOTS {
        if g_rs_pos[s] >= 0 {
            if r < 0 {
                mut r = s
            } else if g_rs_pos[s] > g_rs_pos[r] {
                mut r = s
            }
        }
        mut s = s + 1
    }
}

fn rs_take(n: i64, pos: i64, back: i64) (r: i64) {
    mut r = -1
    if pos == 0 || (n == 1 && g_rs_last == 1 && back == 0) {
        return
    }
    let s: i64 = 0
    while s < RS_SLOTS {
        if g_rs_pos[s] == pos {
            return
        }
        mut s = s + 1
    }
    if n > 1 && g_rs_last > 1 && back == 0 {
        // a prompt that goes on
        mut r = 0
    } else {
        mut r = 1
        mut s = 2
        while s < RS_SLOTS {
            // an empty slot, else the one written longest ago
            if g_rs_pos[r] >= 0 {
                if g_rs_pos[s] < 0 || g_rs_when[s] < g_rs_when[r] {
                    mut r = s
                }
            }
            mut s = s + 1
        }
    }
    mut g_rs_clock = g_rs_clock + 1
    mut g_rs_pos[r] = pos
    mut g_rs_when[r] = g_rs_clock
}

fn rs_ran(toks: [i64], pos: i64) (r: i64) {
    let b: i64 = 0
    while b < toks.len {
        mut g_rs_hist[pos + b] = toks[b]
        mut b = b + 1
    }
    mut g_rs_end = pos + toks.len
    mut g_rs_last = toks.len
    mut r = 0
}
