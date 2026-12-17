// examples/zkp/schnorr.al: Schnorr's proof that one knows the secret
// number x behind a public point X = x B, which tells nothing about x.
//
//   schnorr demo                          the protocol, and why it is a
//                                         proof and tells nothing
//   schnorr keygen                        a secret x and its X (hex)
//   schnorr prove SECRET MESSAGE          X and a proof bound to MESSAGE
//   schnorr verify PUBLIC PROOF MESSAGE   "valid" (status 0) or
//                                         "invalid" (status 1)
//
// The protocol has three messages (a sigma protocol):
//
//   1. the prover draws a random k and sends R = k B (its commitment)
//   2. the verifier draws a random scalar c and sends it (the challenge)
//   3. the prover sends s = k + c x (the response)
//
// and the verifier accepts when s B = R + c X.
//
// - Complete: an honest prover is accepted, as s B = k B + c x B.
// - Sound: who can answer two challenges c and c' for one R knows x,
//   x = (s - s') / (c - c').  Who does not know x answers one challenge
//   at most, and the verifier picks it: 1 chance in l (special
//   soundness).
// - Zero knowledge: anybody can make transcripts (R, c, s) that look
//   like real ones without x: pick c and s first and take
//   R = s B - c X.  So a transcript tells the verifier nothing that it
//   could not have made itself (with an honest verifier, which draws c
//   at random).
//
// The Fiat-Shamir transform makes the proof one message that anybody can
// check: the challenge is the hash of X, R and a message, so the prover
// cannot choose R after c.  The proof is R and s, 64 bytes.  (This is
// almost a signature of Ed25519, which hashes with SHA-512 and draws k
// from the secret and the message instead.)
//
// An example to learn from, not reviewed cryptography (group.al).

import "examples/zkp/group.al"

// === The verifier's check ===

// 1 when s B = R + c X (X and R are points).
fn schnorr_check(xp: [i64], rp: [i64], c: [i64], s: [i64]) (r: i64) {
    let left: [i64] = view([i64], __alloca(320), 40)
    let right: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_mul_base(left, s)
    mut r = pt_mul(right, xp, c)
    mut r = pt_add(right, right, rp)
    mut r = pt_eq(left, right)
}

// === The interactive protocol ===
//
// The prover and the verifier are coroutines that talk over two
// channels; a message is the address of its 32 bytes.

fn hex_line(label: string, p: [u8]) (r: i64) {
    let b: i64 = new_buf()
    mut r = buf_str(b, label)
    mut r = hex_add(b, p)
    mut r = say(b)
    mut r = buf_free(b)
}

// The prover knows the scalar x at the address secret.
coro prover(talk: chan<i64>, hear: chan<i64>, secret: i64) {
    let x: [i64] = view([i64], secret, 8)
    let k: [i64] = sc_new()
    let s: [i64] = sc_new()
    let rp: [i64] = pt_new()
    let msg: [u8] = make([u8], 32)
    let e: i64 = sc_random(k)
    // 1. the commitment R = k B
    mut e = pt_mul_base(rp, k)
    mut e = pt_bytes(msg, rp)
    mut e = hex_line("   prover -> verifier   R = ", msg)
    mut e = __chan_send_b(talk, msg.ptr)
    // 3. the response s = k + c x
    let c: [i64] = sc_new()
    mut e = sc_read(c, view([u8], __chan_recv_b(hear), 32))
    mut e = sc_mul(s, c, x)
    mut e = sc_add(s, s, k)
    let out: [u8] = make([u8], 32)
    mut e = sc_bytes(out, s)
    mut e = hex_line("   prover -> verifier   s = ", out)
    mut e = __chan_send_b(talk, out.ptr)
}

// The verifier knows the 32 bytes of X at the address public; it writes
// 1 at the address verdict when it accepts.
coro verifier(hear: chan<i64>, talk: chan<i64>, public: i64, verdict: i64) {
    let xp: [i64] = pt_new()
    let rp: [i64] = pt_new()
    let c: [i64] = sc_new()
    let s: [i64] = sc_new()
    let msg: [u8] = make([u8], 32)
    let ok: i64 = pt_read(xp, view([u8], public, 32))
    // 2. the challenge, drawn after R has come
    mut ok = ok & pt_read(rp, view([u8], __chan_recv_b(hear), 32))
    let e: i64 = sc_random(c)
    mut e = sc_bytes(msg, c)
    mut e = hex_line("   verifier -> prover   c = ", msg)
    mut e = __chan_send_b(talk, msg.ptr)
    mut ok = ok & sc_read(s, view([u8], __chan_recv_b(hear), 32))
    mut ok = ok & schnorr_check(xp, rp, c, s)
    if ok == 1 {
        __print_str_ln("   verifier: s B = R + c X, accepted")
    } else {
        __print_str_ln("   verifier: rejected")
    }
    __mem_store(verdict, ok)
}

// One run of the protocol between the two coroutines: 1 when the
// verifier accepts.
fn talk_once(x: [i64], public: [u8]) (r: i64) {
    let to_verifier: i64 = __chan_create(1)
    let to_prover: i64 = __chan_create(1)
    let verdict: i64 = __malloc(8)
    let q: i64 = __sched_create()
    __mem_store(verdict, 0)
    __sched_spawn(q, __coro_create(prover, to_verifier, to_prover, x.ptr))
    __sched_spawn(q, __coro_create(verifier, to_verifier, to_prover, public.ptr, verdict))
    __sched_run(q)
    mut r = __mem_load(verdict)
}

// === Many rounds, with provers that cheat ===

// A random challenge of the given bits (256: any scalar).
fn challenge(c: [i64], bits: i64) (r: i64) {
    if bits >= 256 {
        mut r = sc_random(c)
    } else {
        mut r = sc_set(c, random_below(1 << bits))
    }
}

// One round with a prover that plays how: 0 knows x and is honest; 1
// does not know x and answers with a random s; 2 does not know x and
// guesses the challenge before it commits, as the simulator does.  1 when
// the verifier accepts.
fn round(how: i64, x: [i64], xp: [i64], bits: i64) (r: i64) {
    let k: [i64] = view([i64], __alloca(64), 8)
    let c: [i64] = view([i64], __alloca(64), 8)
    let s: [i64] = view([i64], __alloca(64), 8)
    let rp: [i64] = view([i64], __alloca(320), 40)
    let t: [i64] = view([i64], __alloca(320), 40)
    // 1. the commitment
    if how == 2 {
        // R = s B - c' X for a guess c' and any s
        mut r = challenge(c, bits)
        mut r = sc_random(s)
        mut r = pt_mul_base(rp, s)
        mut r = pt_mul(t, xp, c)
        mut r = pt_sub(rp, rp, t)
    } else {
        mut r = sc_random(k)
        mut r = pt_mul_base(rp, k)
    }
    // 2. the challenge
    mut r = challenge(c, bits)
    // 3. the response
    if how == 0 {
        mut r = sc_mul(s, c, x)
        mut r = sc_add(s, s, k)
    }
    if how == 1 {
        mut r = sc_random(s)
    }
    mut r = schnorr_check(xp, rp, c, s)
}

// How many of n rounds the verifier accepts, as a line of the demo.
fn rounds(label: string, how: i64, x: [i64], xp: [i64], bits: i64, n: i64) (r: i64) {
    let b: i64 = new_buf()
    let ok: i64 = 0
    for i in 0..n {
        mut ok = ok + round(how, x, xp, bits)
    }
    mut r = buf_str(b, label)
    mut r = buf_num(b, ok)
    mut r = buf_str(b, " of ")
    mut r = buf_num(b, n)
    mut r = buf_str(b, " accepted")
    mut r = say(b)
    mut r = buf_free(b)
    mut r = ok
}

// === Fiat-Shamir ===

// The challenge of a proof: the hash of X, R and the message.
fn fs_challenge(c: [i64], public: [u8], rb: [u8], msg: [u8]) (r: i64) {
    let t: i64 = tr_new("alang zkp: schnorr")
    mut r = buf_add(t, public)
    mut r = buf_add(t, rb)
    mut r = buf_add(t, msg)
    mut r = tr_challenge(c, t)
}

// The 64 bytes of a proof that the prover knows x, bound to the message
// msg, into proof (R, then s), and the 32 bytes of X into public.
fn schnorr_prove(proof: [u8], public: [u8], x: [i64], msg: [u8]) (r: i64) {
    let k: [i64] = view([i64], __alloca(64), 8)
    let c: [i64] = view([i64], __alloca(64), 8)
    let s: [i64] = view([i64], __alloca(64), 8)
    let p: [i64] = view([i64], __alloca(320), 40)
    mut r = pt_mul_base(p, x)
    mut r = pt_bytes(public, p)
    mut r = sc_random(k)
    mut r = pt_mul_base(p, k)
    mut r = pt_bytes(proof[0..32], p)
    mut r = fs_challenge(c, public, proof[0..32], msg)
    mut r = sc_mul(s, c, x)
    mut r = sc_add(s, s, k)
    mut r = sc_bytes(proof[32..64], s)
}

// 1 when proof (64 bytes) shows that its maker knows the x of public (32
// bytes), for the message msg.
fn schnorr_verify(public: [u8], proof: [u8], msg: [u8]) (r: i64) {
    let c: [i64] = view([i64], __alloca(64), 8)
    let s: [i64] = view([i64], __alloca(64), 8)
    let xp: [i64] = view([i64], __alloca(320), 40)
    let rp: [i64] = view([i64], __alloca(320), 40)
    mut r = 0
    if public.len == 32 && proof.len == 64 {
        mut r = pt_read(xp, public)
        mut r = r & pt_read(rp, proof[0..32])
        mut r = r & sc_read(s, proof[32..64])
    }
    if r == 1 {
        mut r = fs_challenge(c, public, proof[0..32], msg)
        mut r = schnorr_check(xp, rp, c, s)
    }
}

// === The demo ===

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
    let x: [i64] = sc_new()
    let xp: [i64] = pt_new()
    let public: [u8] = make([u8], 32)
    let msg: [u8] = make([u8], 32)
    mut r = sc_random(x)
    mut r = pt_mul_base(xp, x)
    mut r = pt_bytes(public, xp)
    __print_str_ln("Schnorr's proof of knowledge of x, for X = x B on edwards25519")
    mut r = hex_line("the prover's public point X = ", public)
    __print_str_ln("")

    __print_str_ln("1. The protocol: the prover and the verifier are coroutines")
    __print_str_ln("   that send each other their messages over channels.")
    mut r = talk_once(x, public)
    __print_str_ln("")

    __print_str_ln("2. Complete: the verifier accepts an honest prover.")
    mut r = rounds("   honest prover: ", 0, x, xp, 256, 50)
    __print_str_ln("")

    __print_str_ln("3. Sound: a prover that does not know x fails ...")
    mut r = rounds("   random answers: ", 1, x, xp, 256, 50)
    mut r = rounds("   guessed challenges: ", 2, x, xp, 256, 50)
    __print_str_ln("   ... unless the challenge is easy to guess: with challenges of 1 bit")
    __print_str_ln("   a cheat passes half of the rounds (so challenges are long).")
    mut r = rounds("   guessed challenges of 1 bit: ", 2, x, xp, 1, 200)
    __print_str_ln("")

    __print_str_ln("4. A proof of knowledge: answers to two challenges for one R give x.")
    let k: [i64] = sc_new()
    let c1: [i64] = sc_new()
    let c2: [i64] = sc_new()
    let s1: [i64] = sc_new()
    let s2: [i64] = sc_new()
    let found: [i64] = sc_new()
    mut r = sc_random(k)
    mut r = sc_random(c1)
    mut r = sc_random(c2)
    mut r = sc_mul(s1, c1, x)
    mut r = sc_add(s1, s1, k)
    mut r = sc_mul(s2, c2, x)
    mut r = sc_add(s2, s2, k)
    // x = (s1 - s2) / (c1 - c2)
    mut r = sc_sub(s1, s1, s2)
    mut r = sc_sub(c1, c1, c2)
    mut r = sc_inv(c1, c1)
    mut r = sc_mul(found, s1, c1)
    mut r = sc_bytes(msg, found)
    mut r = hex_line("   (s - s') / (c - c') = ", msg)
    mut r = sc_bytes(msg, x)
    mut r = hex_line("   the secret x        = ", msg)
    if sc_eq(found, x) == 1 {
        __print_str_ln("   x found: so the same k must never be used twice")
    } else {
        __print_str_ln("   x not found")
    }
    __print_str_ln("")

    __print_str_ln("5. Zero knowledge: the simulator makes transcripts without x")
    __print_str_ln("   (c and s first, then R = s B - c X); they pass as well:")
    let ok: i64 = 0
    let rp: [i64] = pt_new()
    let t: [i64] = pt_new()
    for i in 0..50 {
        mut r = sc_random(c1)
        mut r = sc_random(s1)
        mut r = pt_mul_base(rp, s1)
        mut r = pt_mul(t, xp, c1)
        mut r = pt_sub(rp, rp, t)
        mut ok = ok + schnorr_check(xp, rp, c1, s1)
    }
    let b: i64 = new_buf()
    mut r = buf_str(b, "   simulated transcripts: ")
    mut r = buf_num(b, ok)
    mut r = buf_str(b, " of 50 accepted")
    mut r = say(b)
    __print_str_ln("")

    __print_str_ln("6. Fiat-Shamir: c = H(X, R, message) makes one message, (R, s).")
    let proof: [u8] = make([u8], 64)
    let hello: [u8] = view([u8], "hello", 5)
    mut r = schnorr_prove(proof, public, x, hello)
    mut r = hex_line("   the proof for \"hello\": ", proof)
    mut r = verdict("   checked with \"hello\": ", schnorr_verify(public, proof, hello))
    mut r = verdict("   checked with \"hellO\": ", schnorr_verify(public, proof, view([u8], "hellO", 5)))
    mut proof[40] = proof[40] ^ 1
    mut r = verdict("   with a bit of s changed: ", schnorr_verify(public, proof, hello))
    mut proof[40] = proof[40] ^ 1
    mut r = pt_add(t, xp, xp)
    mut r = pt_bytes(msg, t)
    mut r = verdict("   for another public point: ", schnorr_verify(msg, proof, hello))
    mut r = 0
}

// === Commands ===

fn main(argc: i32, argv: i64) (r: i32) {
    let e: i64 = group_setup()
    let n: i64 = argc
    let x: [i64] = sc_new()
    let public: [u8] = make([u8], 32)
    let proof: [u8] = make([u8], 64)
    let b: i64 = new_buf()
    mut r = 2
    if n >= 2 {
        let what: [u8] = arg(argv, 1)
        if text_is(what, "demo") == 1 && n == 2 {
            mut e = demo()
            mut r = 0
        }
        if text_is(what, "keygen") == 1 && n == 2 {
            let xp: [i64] = pt_new()
            mut e = sc_random(x)
            mut e = pt_mul_base(xp, x)
            mut e = pt_bytes(public, xp)
            mut e = sc_bytes(proof[0..32], x)
            mut e = hex_add(b, proof[0..32])
            mut e = buf_byte(b, ' ')
            mut e = hex_add(b, public)
            mut e = say(b)
            mut r = 0
        }
        if text_is(what, "prove") == 1 && n == 4 {
            if hex_read(proof[0..32], arg(argv, 2)) == 1 {
                mut e = sc_from_bytes(x, proof[0..32])
                mut e = schnorr_prove(proof, public, x, arg(argv, 3))
                mut e = hex_add(b, public)
                mut e = buf_byte(b, ' ')
                mut e = hex_add(b, proof)
                mut e = say(b)
                mut r = 0
            }
        }
        if text_is(what, "verify") == 1 && n == 5 {
            let ok: i64 = hex_read(public, arg(argv, 2))
            mut ok = ok & hex_read(proof, arg(argv, 3))
            if ok == 1 {
                mut ok = schnorr_verify(public, proof, arg(argv, 4))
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
        __print_str_ln("usage: schnorr demo | keygen | prove SECRET MESSAGE | verify PUBLIC PROOF MESSAGE")
    }
}
