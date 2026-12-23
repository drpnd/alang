# zkp: zero-knowledge proofs in alang

Four proofs that convince a verifier of a statement and tell it nothing
else, each a program with a demo, a prover and a verifier:

| Program | Proves | Proof |
|---|---|---|
| `schnorr.al` | knowledge of the secret x of a public point X = x B (Schnorr 1989), interactive and with Fiat-Shamir | 64 bytes |
| `range_proof.al` | that the number v in a Pedersen commitment C = v B + r H lies in 0 .. 2^n - 1, with an OR proof for each bit (Cramer, Damgård and Schoenmakers 1994) | 192 bytes a bit |
| `three_coloring.al` | that a graph has a 3-coloring, with hash commitments (Goldreich, Micali and Wigderson 1986); every statement of NP can be put this way | 32 n + 66 bytes a round, for n vertices |
| `bulletproofs.al` | the same as `range_proof.al` for n = 1, 2, 4 ... 64 bits, with the inner-product argument of Bulletproofs (Bünz and others 2018) | 32 (2 log2 n + 9) bytes: 672 for 64 bits |

These are examples to learn from, not reviewed cryptography: the time
that they take depends on the secrets, and nobody has checked them as one
checks a library of cryptography.

For programs, `lib/zkp.al` has Pedersen commitments, Schnorr proofs and
the range proofs of Bulletproofs as a library, in a time that does not
depend on the secrets, over ristretto255 (`lib/ristretto255.al`) or G1 of
BLS12-381 (`docs/guide/libraries.md`, "Zero-knowledge proofs").

| File | What |
|---|---|
| `group.al` | what the four share: the group of Ed25519 (points of edwards25519 and numbers modulo its order l), the challenges of the Fiat-Shamir transform, the second generator H, bytes, hex and arguments |
| `schnorr.al` | the sigma protocol of Schnorr: prover and verifier as two coroutines over channels, cheats, the extraction of x, the simulator, Fiat-Shamir |
| `range_proof.al` | Pedersen commitments, the proof of each bit, a prover that cheats |
| `three_coloring.al` | rounds of commitments, edges and openings; Fiat-Shamir over hundreds of rounds |
| `bulletproofs.al` | 2 n + 1 more generators, the polynomials l, r and t, the inner-product argument, provers that cheat |
| `tests/run.sh` | builds the four and runs `tests/zkp_check.py` |
| `tests/zkp_ref.py` | the same group, challenges, verifiers and two of the provers in Python, from the descriptions (it shares no code with the alang; its verifier of Bulletproofs is the fast one, one sum of points) |

The arithmetic modulo 2^255 - 19 is the one of X25519 in `lib/secure.al`,
the hash SHA-256 of `lib/sha256.al`, the random bytes come from
`__random`.

## Building and running

From the top of the repository, with the compiler and the assembler
(`parser`, `dfvm-as`):

```bash
parser examples/zkp/schnorr.al schnorr.dfasm
dfvm-as schnorr.dfasm schnorr --exec
./schnorr demo
```

and the same for `range_proof`, `three_coloring` and `bulletproofs`.
Each has a demo and three or four commands:

```
schnorr demo
schnorr keygen                               x and X, in hex
schnorr prove SECRET MESSAGE                 X and the proof
schnorr verify PUBLIC PROOF MESSAGE          valid (status 0) or invalid (1)

range_proof demo
range_proof prove VALUE BITS                 C, the blinding r, and the proof
range_proof forge VALUE BITS                 the same for a VALUE that does not fit
range_proof verify BITS C PROOF

three_coloring demo
three_coloring prove EDGES COLORS ROUNDS     EDGES such as 0-1,1-2,2-0, COLORS such as 012
three_coloring forge EDGES COLORS ROUNDS     the same with colors that are no 3-coloring
three_coloring verify EDGES ROUNDS < PROOF

bulletproofs demo
bulletproofs prove VALUE BITS                V, the blinding gamma, and the proof (BITS 1, 2, 4 ... 64)
bulletproofs forge VALUE BITS                the same for a VALUE that does not fit
bulletproofs verify BITS V PROOF
```

The tests:

```bash
bash examples/zkp/tests/run.sh
```

take the tools from `ALANG_COMPILER` and `DFVM_AS`, as the other tests
do. They check 349 things in about 22 seconds: the demos, proofs of
alang that Python accepts, proofs of Python that alang accepts, and
proofs that both refuse: forged by a prover that cheats, changed in one
place, written with a number of l or more, with a point outside the
group (a point of order 2 or 4 added) or off the curve, for another
message, public point, commitment, graph, number of rounds or of bits.

## The proofs

Each proof is a game of three messages, the prover commits, the
verifier challenges with something random, the prover responds
(Bulletproofs plays several such rounds). It has three properties,
which the demos show:

- **Complete**: an honest prover is always accepted.
- **Sound**: a prover without the secret (or with a false statement) is
  caught, except with a small chance: 1/l for one round of Schnorr, at
  least 1/m for each round of the 3-coloring of a graph with m edges.
  Schnorr's proof is even a proof of *knowledge*: two answers to two
  challenges for one commitment give x, which the demo computes (and so
  the prover must never use one k twice).
- **Zero knowledge**: the verifier could have made what it sees by
  itself. The simulator of Schnorr picks c and s first and takes
  R = s B - c X; the 3-coloring shows two different colors that a shuffle
  has made random.

The **Fiat-Shamir transform** takes the challenge from a hash of what
the prover has sent, so that a proof is one message that anybody can
check later. `group.al` hashes a transcript that begins with the name of
the proof, as SHA-256(0, t) and SHA-256(1, t) modulo l; for several
challenges each one goes into the transcript before the next is drawn.

### Schnorr

```
prover: k at random, R = k B         ->  R
verifier: c at random                <-  c
prover: s = k + c x                  ->  s
verifier: s B = R + c X ?
```

With Fiat-Shamir c is the hash of X, R and a message, and (R, s) is the
proof: nearly a signature of Ed25519, which hashes with SHA-512 and makes
k from the secret and the message instead of drawing it.

### Range proof

`v = b_0 + 2 b_1 + ... + 2^(n-1) b_(n-1)`. The prover commits to each
bit, `C_i = b_i B + r_i H`, with blindings that add up to r, so that
`C_0 + 2 C_1 + ... + 2^(n-1) C_(n-1) = C`. For each bit it proves that
C_i or C_i - B is a multiple of H (b_i = 0 or 1) without telling which:
two Schnorr proofs to the base H whose challenges add up to c; the one
that is false is simulated before c is known, the true one answered with
the rest of c. A prover whose v does not fit has a digit 2 or more
somewhere and must simulate both halves, which fails unless c0 + c1 = c
by chance.

Nobody knows log_B H: `group.al` makes H from SHA-256 of a text, and a
prover that knew it could open C as another number.

### Bulletproofs

The same statement, with a proof whose size grows with log2 n. The bits
a_L of v satisfy `<a_L, 2^n> = v`, `a_L o a_R = 0` and `a_R = a_L - 1`.
The prover commits to a_L and a_R (A) and to two random vectors (S);
challenges y and z turn the three conditions into one inner product, and
a challenge x the vectors into `l = l(x)` and `r = r(x)`, polynomials of
which it has committed to the coefficients of `t(x) = <l(x), r(x)>`
(T1, T2). The verifier checks two things:

1. `t B + tau_x H = z^2 V + delta(y, z) B + x T1 + x^2 T2`: the claimed
   t fits V, which holds when the bits are bits;
2. `<l, G> + <r, H'> + t Q = P`, a point the verifier computes from A,
   S and the challenges: l and r are what A and S committed to.

Check 2 would need the 2 n numbers of l and r. The inner-product
argument proves it in log2 n rounds instead: each round sends two points
L and R, the cross terms, and a challenge u folds the vectors and the
generators to half their length (`a' = a_lo u + a_hi / u`,
`G' = G_lo / u + G_hi u`, ...), until a and b are single numbers. The
proof is A, S, T1, T2, tau_x, mu, t, the pairs L, R and a, b. A prover
with a digit 2 fails check 1, as the demo shows, and a changed L, R, a or
b fails check 2. The comment at the top of `bulletproofs.al` has the
formulas.

The generators G_i, H_i and U come from hashes, as H does; a relation
between any of them would let a prover cheat.

### 3-coloring

```
prover: shuffle the colors, commit to each vertex   ->  n commitments
verifier: an edge (u, v) at random                  <-  (u, v)
prover: open u and v                                ->  two nonces, two colors
verifier: the openings fit, the colors differ ?
```

A commitment is SHA-256(nonce, color) with 32 random bytes of nonce.
With Fiat-Shamir the prover runs t rounds at once and the edges come
from the hash of the graph and all commitments; a cheat then passes with
a chance of at most (1 - 1/m)^t, 2^-69 for the 700 rounds of the demo on
the Petersen graph (15 edges).

## Speed

On an Apple M5 Max, with each program's start (the group's setup):

| | Prove | Verify |
|---|---|---|
| Schnorr | 6 ms | 6 ms |
| range proof, 32 bits | 115 ms | 125 ms |
| 3-coloring, Petersen graph, 700 rounds (270 KB) | 135 ms | 49 ms |
| Bulletproofs, 32 bits | 0.44 s | 0.31 s |
| Bulletproofs, 64 bits | 0.78 s | 0.49 s |

A multiplication of a point by a scalar is double and add over the
extended coordinates of RFC 8032, without tables, and a multiplication
of scalars double and add as well; the verifier of Bulletproofs folds
the generators round by round. All three are the slow, plain way.

## Not here

- Groth16, a SNARK, needs a curve with a pairing (BN254, BLS12-381),
  whose arithmetic the repository does not have.
- Bulletproofs for several commitments at once (one proof of m ranges in
  2 log2(m n) + 9 numbers), or for any arithmetic circuit.
