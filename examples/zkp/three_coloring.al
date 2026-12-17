// examples/zkp/three_coloring.al: a proof that a graph can be colored
// with three colors, so that the ends of every edge differ, which shows
// nothing of the coloring (Goldreich, Micali and Wigderson 1986).
//
//   three_coloring demo                         rounds, cheats, and a
//                                               proof for the Petersen
//                                               graph
//   three_coloring prove EDGES COLORS ROUNDS    a proof (hex)
//   three_coloring forge EDGES COLORS ROUNDS    the same with colors that
//                                               are not a 3-coloring
//   three_coloring verify EDGES ROUNDS < PROOF  "valid" (status 0) or
//                                               "invalid" (status 1)
//
// EDGES is a list such as 0-1,1-2,2-0 (the vertices are 0 to n - 1),
// COLORS a digit 0, 1 or 2 for each vertex, such as 012.
//
// Any statement of NP can be written as such a graph, so this is a
// zero-knowledge proof for every statement of NP.  It needs no algebra,
// only commitments, here SHA-256(nonce, color) with 32 random bytes of
// nonce: they hide the color and bind the prover to it.
//
// A round:
//
//   1. the prover shuffles the three colors at random, and sends a
//      commitment to the color of every vertex
//   2. the verifier picks an edge at random
//   3. the prover opens the commitments of its two ends
//
// and the verifier accepts when the two colors are different colors.
//
// - Complete: with a 3-coloring the ends always differ.
// - Sound: without one, some edge has ends of the same color (or the
//   prover must open a commitment as another color, which SHA-256 does
//   not let it), and the verifier picks that edge with a chance of at
//   least 1/m for m edges.  After t rounds a cheat passes with a chance
//   of at most (1 - 1/m)^t.
// - Zero knowledge: the verifier sees two different colors, a pair
//   that is uniformly random because of the shuffle; it could have drawn
//   them itself.
//
// The Fiat-Shamir transform runs t rounds at once: the edges are taken
// from the hash of the graph and of all the commitments.  A proof is
// 32 n + 66 bytes for each round: the commitments, then the nonce and the
// color of the two ends.  With the 15 edges of the Petersen graph, 700
// rounds leave a cheat a chance below 2^-69 (14/15 to the 700th).
//
// An example to learn from, not reviewed cryptography (group.al).

import "examples/zkp/group.al"

// === Graphs ===

// The edges of the text s ("0-1,1-2,2-0") into e: u, v, u, v, ...  Their
// number, or -1 when s is no such list (or an edge has the same two
// ends).  e has room for s.len + 1 numbers.
fn parse_edges(s: [u8], e: [i64]) (r: i64) {
    let m: i64 = 0
    let cur: i64 = 0
    let digits: i64 = 0
    let half: i64 = 0
    let ok: i64 = 1
    for i in 0..s.len + 1 {
        // the end counts as a comma
        let c: i64 = ','
        if i < s.len {
            mut c = s[i]
        }
        if c >= '0' && c <= '9' && digits < 6 {
            mut cur = cur * 10 + c - '0'
            mut digits = digits + 1
        } else {
            if c == '-' && half == 0 && digits > 0 {
                mut e[2 * m] = cur
                mut half = 1
            } else {
                if c == ',' && half == 1 && digits > 0 {
                    mut e[2 * m + 1] = cur
                    if e[2 * m] == cur {
                        mut ok = 0
                    }
                    mut m = m + 1
                    mut half = 0
                } else {
                    mut ok = 0
                }
            }
            mut cur = 0
            mut digits = 0
        }
    }
    mut r = m
    if ok == 0 || m == 0 {
        mut r = 0 - 1
    }
}

// The number of vertices: the highest end of an edge, and 1.
fn vertices(e: [i64], m: i64) (r: i64) {
    mut r = 0
    for i in 0..2 * m {
        if e[i] >= r {
            mut r = e[i] + 1
        }
    }
}

// The colors of the text s (one digit 0, 1 or 2 for each of the n
// vertices) into col: 1, or 0 when s is no such text.
fn parse_colors(s: [u8], col: [u8], n: i64) (r: i64) {
    mut r = 0
    if s.len == n {
        mut r = 1
        for i in 0..n {
            if s[i] < '0' || s[i] > '2' {
                mut r = 0
            }
            mut col[i] = s[i] & 3
        }
    }
}

// 1 when the ends of every edge have different colors.
fn proper(e: [i64], m: i64, col: [u8]) (r: i64) {
    mut r = 1
    for i in 0..m {
        if col[e[2 * i]] == col[e[2 * i + 1]] {
            mut r = 0
        }
    }
}

// === Rounds ===

// The commitment SHA-256(nonce, color) into out.
fn color_commit(out: [u8], nonce: [u8], color: i64) (r: i64) {
    let b: [u8] = view([u8], __alloca(40), 33)
    for i in 0..32 {
        mut b[i] = nonce[i]
    }
    mut b[32] = color
    mut r = sha256(b, out)
}

// Step 1 of a round: the colors col shuffled into shown, a nonce for
// each vertex into nonces (32 n bytes), and the commitments into q
// (32 n bytes).
fn round_commit(q: [u8], nonces: [u8], shown: [u8], col: [u8], n: i64) (r: i64) {
    // one of the 6 orders of the colors, at random
    let perm: [u8] = view([u8], __alloca(8), 3)
    let k: i64 = random_below(6)
    mut perm[0] = k / 2
    mut perm[1] = (k / 2 + 1 + (k & 1)) % 3
    mut perm[2] = 3 - perm[0] - perm[1]
    mut r = random_bytes(nonces)
    for v in 0..n {
        mut shown[v] = perm[col[v]]
        mut r = color_commit(q[32 * v..32 * v + 32], nonces[32 * v..32 * v + 32], shown[v])
    }
}

// Step 3: the opening of the ends u and v into o (66 bytes): nonce and
// color of u, nonce and color of v.
fn round_open(o: [u8], nonces: [u8], shown: [u8], u: i64, v: i64) (r: i64) {
    for i in 0..32 {
        mut o[i] = nonces[32 * u + i]
        mut o[33 + i] = nonces[32 * v + i]
    }
    mut o[32] = shown[u]
    mut o[65] = shown[v]
    mut r = 0
}

// The verifier's check of a round: 1 when the opening o of the ends u
// and v fits their commitments in q and shows two different colors.
fn round_check(q: [u8], o: [u8], u: i64, v: i64) (r: i64) {
    let h: [u8] = view([u8], __alloca(32), 32)
    mut r = 0
    if o[32] <= 2 && o[65] <= 2 && o[32] != o[65] {
        mut r = color_commit(h, o[0..32], o[32])
        mut r = same_bytes(h, q[32 * u..32 * u + 32])
        let e: i64 = color_commit(h, o[33..65], o[65])
        mut r = r & same_bytes(h, q[32 * v..32 * v + 32])
    }
}

// One round of the interactive protocol with a prover that has the
// colors col; the verifier picks edge i (-1: at random).  1 when the
// verifier accepts; the opened colors are written into seen.
fn round(e: [i64], m: i64, col: [u8], n: i64, i: i64, seen: [u8]) (r: i64) {
    let q: [u8] = make([u8], 32 * n)
    let nonces: [u8] = make([u8], 32 * n)
    let shown: [u8] = make([u8], n)
    let o: [u8] = view([u8], __alloca(72), 66)
    let k: i64 = i
    mut r = round_commit(q, nonces, shown, col, n)
    if k < 0 {
        mut k = random_below(m)
    }
    mut r = round_open(o, nonces, shown, e[2 * k], e[2 * k + 1])
    mut seen[0] = o[32]
    mut seen[1] = o[65]
    mut r = round_check(q, o, e[2 * k], e[2 * k + 1])
}

// === Fiat-Shamir ===

// The hash of the graph and of the commitments of all t rounds of the
// proof, from which the edges come.
fn fs_hash(out: [u8], proof: [u8], e: [i64], m: i64, n: i64, t: i64) (r: i64) {
    let b: i64 = tr_new("alang zkp: 3-coloring")
    let step: i64 = 32 * n + 66
    mut r = tr_number(b, n)
    mut r = tr_number(b, m)
    for i in 0..2 * m {
        mut r = tr_number(b, e[i])
    }
    mut r = tr_number(b, t)
    for j in 0..t {
        mut r = buf_add(b, proof[j * step..j * step + 32 * n])
    }
    mut r = sha256(buf_view(b), out)
    mut r = buf_free(b)
    mut r = __release(b, 24)
}

// The edge of round j: the first 7 bytes of SHA-256(hash, j) modulo m.
fn fs_edge(hash: [u8], j: i64, m: i64) (r: i64) {
    let b: [u8] = view([u8], __alloca(40), 40)
    let h: [u8] = view([u8], __alloca(32), 32)
    for i in 0..32 {
        mut b[i] = hash[i]
    }
    for i in 0..8 {
        mut b[32 + i] = (j >> (8 * i)) & 255
    }
    mut r = sha256(b, h)
    mut r = 0
    for i in 0..7 {
        mut r = r | (h[i] << (8 * i))
    }
    mut r = r % m
}

// A proof of t rounds (t (32 n + 66) bytes) for the graph e with m edges
// and n vertices and the colors col.
fn coloring_prove(proof: [u8], e: [i64], m: i64, n: i64, col: [u8], t: i64) (r: i64) {
    let step: i64 = 32 * n + 66
    let nonces: [u8] = make([u8], t * 32 * n)
    let shown: [u8] = make([u8], t * n)
    let hash: [u8] = view([u8], __alloca(32), 32)
    for j in 0..t {
        mut r = round_commit(proof[j * step..j * step + 32 * n], nonces[j * 32 * n..(j + 1) * 32 * n], shown[j * n..(j + 1) * n], col, n)
    }
    mut r = fs_hash(hash, proof, e, m, n, t)
    for j in 0..t {
        let k: i64 = fs_edge(hash, j, m)
        mut r = round_open(proof[j * step + 32 * n..(j + 1) * step], nonces[j * 32 * n..(j + 1) * 32 * n], shown[j * n..(j + 1) * n], e[2 * k], e[2 * k + 1])
    }
}

// 1 when proof shows in t rounds that the graph e (m edges, n
// vertices) has a 3-coloring.
fn coloring_verify(proof: [u8], e: [i64], m: i64, n: i64, t: i64) (r: i64) {
    let step: i64 = 32 * n + 66
    let hash: [u8] = view([u8], __alloca(32), 32)
    mut r = 0
    if t >= 1 && proof.len == t * step {
        mut r = fs_hash(hash, proof, e, m, n, t)
        mut r = 1
        for j in 0..t {
            let k: i64 = fs_edge(hash, j, m)
            let q: [u8] = proof[j * step..(j + 1) * step]
            mut r = r & round_check(q[0..32 * n], q[32 * n..step], e[2 * k], e[2 * k + 1])
        }
    }
}

// === The demo ===

fn count_line(label: string, ok: i64, all: i64) (r: i64) {
    let b: i64 = new_buf()
    mut r = buf_str(b, label)
    mut r = buf_num(b, ok)
    mut r = buf_str(b, " of ")
    mut r = buf_num(b, all)
    mut r = buf_str(b, " accepted")
    mut r = say(b)
    mut r = buf_free(b)
}

fn verdict(label: string, ok: i64) (r: i64) {
    let b: i64 = new_buf()
    mut r = buf_str(b, label)
    if ok == 1 {
        mut r = buf_str(b, "valid")
    } else {
        mut r = buf_str(b, "invalid")
    }
    mut r = say(b)
    mut r = buf_free(b)
}

fn demo() (r: i64) {
    let s: [u8] = view([u8], "0-1,1-2,2-3,3-4,4-0,0-5,1-6,2-7,3-8,4-9,5-7,7-9,9-6,6-8,8-5", 59)
    let e: [i64] = make([i64], s.len + 1)
    let m: i64 = parse_edges(s, e)
    let n: i64 = vertices(e, m)
    let col: [u8] = make([u8], n)
    let bad: [u8] = make([u8], n)
    let seen: [u8] = make([u8], 2)
    let b: i64 = new_buf()
    mut r = parse_colors(view([u8], "0101210221", 10), col, n)
    // the same colors with vertex 5 recolored: edge 0-5 has two ends of color 0
    mut r = parse_colors(view([u8], "0101200221", 10), bad, n)
    __print_str_ln("A proof that the Petersen graph has a 3-coloring, without showing one")
    mut r = buf_str(b, "the graph: ")
    mut r = buf_add(b, s)
    mut r = say(b)
    __print_str_ln("")

    __print_str_ln("1. A round: commitments to the shuffled colors, an edge, two openings.")
    let ok: i64 = 0
    for i in 0..300 {
        mut ok = ok + round(e, m, col, n, 0 - 1, seen)
    }
    mut r = count_line("   with a 3-coloring: ", ok, 300)
    mut ok = 0
    let caught: i64 = 0 - 1
    for i in 0..300 {
        let pass: i64 = round(e, m, bad, n, 0 - 1, seen)
        if pass == 0 && caught < 0 {
            mut caught = i + 1
        }
        mut ok = ok + pass
    }
    mut r = count_line("   with one edge of one color: ", ok, 300)
    mut r = buf_str(b, "   (about 14 in 15 rounds pass; the first was caught in round ")
    mut r = buf_num(b, caught)
    mut r = buf_str(b, ")")
    mut r = say(b)
    __print_str_ln("")

    __print_str_ln("2. What the verifier sees of edge 0-1 in 600 rounds: the two colors")
    __print_str_ln("   are a random pair of different colors, whatever the coloring is.")
    let tally: [i64] = make([i64], 9)
    for i in 0..600 {
        mut r = round(e, m, col, n, 0, seen)
        mut tally[seen[0] * 3 + seen[1]] = tally[seen[0] * 3 + seen[1]] + 1
    }
    mut r = buf_str(b, "  ")
    for i in 0..9 {
        if i / 3 != i % 3 {
            mut r = buf_str(b, " ")
            mut r = buf_num(b, i / 3)
            mut r = buf_num(b, i % 3)
            mut r = buf_str(b, ": ")
            mut r = buf_num(b, tally[i])
        }
    }
    mut r = say(b)
    __print_str_ln("")

    __print_str_ln("3. Fiat-Shamir: 700 rounds at once, the edges from a hash.")
    let t: i64 = 700
    let proof: [u8] = make([u8], t * (32 * n + 66))
    mut r = coloring_prove(proof, e, m, n, col, t)
    mut r = buf_str(b, "   a proof of ")
    mut r = buf_num(b, proof.len)
    mut r = buf_str(b, " bytes")
    mut r = say(b)
    mut r = verdict("   checked: ", coloring_verify(proof, e, m, n, t))
    mut proof[5 * (32 * n + 66) + 7] = proof[5 * (32 * n + 66) + 7] ^ 1
    mut r = verdict("   a commitment of round 5 changed: ", coloring_verify(proof, e, m, n, t))
    mut proof[5 * (32 * n + 66) + 7] = proof[5 * (32 * n + 66) + 7] ^ 1
    mut proof[9 * (32 * n + 66) + 32 * n + 32] = (proof[9 * (32 * n + 66) + 32 * n + 32] + 1) % 3
    mut r = verdict("   a color opened in round 9 changed: ", coloring_verify(proof, e, m, n, t))
    mut proof[9 * (32 * n + 66) + 32 * n + 32] = (proof[9 * (32 * n + 66) + 32 * n + 32] + 2) % 3
    mut r = verdict("   checked again: ", coloring_verify(proof, e, m, n, t))
    // the same proof for the graph with edge 0-2 more (it has 16 edges)
    let more: [i64] = make([i64], 2 * m + 2)
    for i in 0..2 * m {
        mut more[i] = e[i]
    }
    mut more[2 * m] = 0
    mut more[2 * m + 1] = 2
    mut r = verdict("   for the graph with edge 0-2 added: ", coloring_verify(proof, more, m + 1, n, t))
    mut r = coloring_prove(proof, e, m, n, bad, t)
    mut r = verdict("   made with one edge of one color: ", coloring_verify(proof, e, m, n, t))
    mut r = 0
}

// === Commands ===

// The proof on the standard input (hex digits, and a line end) into
// proof: 1, or 0 when it is not proof.len bytes.
fn read_proof(proof: [u8]) (r: i64) {
    let b: i64 = new_buf()
    let go: i64 = 1
    while go == 1 {
        mut r = buf_room(b, 65536)
        let got: i64 = __os_read(0, buf_ptr(b) + buf_len(b), 65536)
        if got > 0 {
            __mem_store(b + 8, buf_len(b) + got)
        } else {
            mut go = 0
        }
    }
    let t: [u8] = buf_view(b)
    // without the line end
    let k: i64 = t.len
    let more: i64 = 1
    while more == 1 {
        mut more = 0
        if k > 0 {
            if t[k - 1] == 10 || t[k - 1] == 13 {
                mut k = k - 1
                mut more = 1
            }
        }
    }
    mut r = hex_read(proof, t[0..k])
    let e: i64 = buf_free(b)
}

fn main(argc: i32, argv: i64) (r: i32) {
    let e: i64 = group_setup()
    let argn: i64 = argc
    let b: i64 = new_buf()
    mut r = 2
    if argn >= 2 {
        let what: [u8] = arg(argv, 1)
        if text_is(what, "demo") == 1 && argn == 2 {
            mut e = demo()
            mut r = 0
        }
        let cheat: i64 = text_is(what, "forge")
        if (text_is(what, "prove") == 1 || cheat == 1) && argn == 5 {
            let s: [u8] = arg(argv, 2)
            let edges: [i64] = make([i64], s.len + 1)
            let m: i64 = parse_edges(s, edges)
            let n: i64 = vertices(edges, m)
            let t: i64 = number(arg(argv, 4))
            let col: [u8] = make([u8], n + 1)
            if m > 0 && t >= 1 && parse_colors(arg(argv, 3), col[0..n], n) == 1 {
                if cheat == 0 && proper(edges, m, col) == 0 {
                    __print_str_ln("the colors are not a 3-coloring of the graph")
                    mut r = 1
                } else {
                    let proof: [u8] = make([u8], t * (32 * n + 66))
                    mut e = coloring_prove(proof, edges, m, n, col, t)
                    mut e = hex_add(b, proof)
                    mut e = say(b)
                    mut r = 0
                }
            }
        }
        if text_is(what, "verify") == 1 && argn == 4 {
            let s: [u8] = arg(argv, 2)
            let edges: [i64] = make([i64], s.len + 1)
            let m: i64 = parse_edges(s, edges)
            let n: i64 = vertices(edges, m)
            let t: i64 = number(arg(argv, 3))
            let ok: i64 = 0
            if m > 0 && t >= 1 {
                let proof: [u8] = make([u8], t * (32 * n + 66))
                mut ok = read_proof(proof)
                if ok == 1 {
                    mut ok = coloring_verify(proof, edges, m, n, t)
                }
            }
            if ok == 1 {
                __print_str_ln("valid")
                mut r = 0
            } else {
                __print_str_ln("invalid")
                mut r = 1
            }
        }
    }
    if r == 2 {
        __print_str_ln("usage: three_coloring demo | prove EDGES COLORS ROUNDS | forge EDGES COLORS ROUNDS | verify EDGES ROUNDS < PROOF")
    }
}
