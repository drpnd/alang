#!/bin/bash
# Tests of the proofs of contracts: the claims that the compiler writes
# (parser --emit-vc) and the answers of tools/verify/alang-verify.
#
# Usage:
#   ./selfhost/tests/run_verify_tests.sh
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   see common.sh
#   ALANG_SMT                 the solver, Z3 (z3 on the PATH without it)
#
# - claims that hold are proved: indexes, requires at calls, ensures at
#   every way out, invariants, old(X), calls of functions with contracts,
#   the butterfly of the NTT of ML-KEM;
# - claims that do not hold are never proved: a loop without an invariant,
#   a parameter that a function changes, two slices that may be one,
#   memory that a call changes, numbers that wrap, a kernel fn that
#   computes both sides of &&, a global, break and continue, a match
#   without an arm, a loop variable that the body sets, ...; where the
#   values of the counterexample are the only ones, they are checked;
# - the solver reads every claim that the compiler writes for the programs
#   of examples/ and for lib/mlkem.al, and a program with an error gives
#   no claims.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0

. "$ROOT/selfhost/tests/common.sh"

SMT="${ALANG_SMT:-z3}"
if ! command -v "$SMT" > /dev/null; then
    echo "run_verify_tests.sh needs Z3 (https://github.com/Z3Prover/z3): put z3 on the PATH or set ALANG_SMT"
    exit 1
fi
if ! use_compiler; then
    echo "FAIL: could not build the compiler"
    exit 1
fi
export ALANG_COMPILER="$COMPILER" ALANG_SMT="$SMT"
VERIFY="$ROOT/tools/verify/alang-verify"

pass() {
    echo "PASS: $1"
    PASS=$((PASS + 1))
}

fail() {
    echo "FAIL: $1"
    FAIL=$((FAIL + 1))
}

# verify NAME SOURCE WANT
# alang-verify on the program prints WANT, a line for every claim; the
# values of a counterexample are compared only where WANT has them.
verify() {
    local name="$1" src="$2" want="$3"
    printf '%s\n' "$src" > "$TMPDIR/$name.al"
    (cd "$TMPDIR" && "$VERIFY" --timeout=30 "$name.al") > "$TMPDIR/$name.out" 2> "$TMPDIR/$name.err"
    local got
    printf '%s\n' "$want" > "$TMPDIR/$name.want"
    got=$(awk '
        FNR == NR { keep[$0] = 1; next }
        / of [0-9]+ claims proved$/ { next }
        { line = $0; if (!(line in keep)) sub(/, for .*/, "", line); print line }' "$TMPDIR/$name.want" "$TMPDIR/$name.out")
    if [ "$got" = "$want" ] && [ ! -s "$TMPDIR/$name.err" ]; then
        pass "$name"
    else
        fail "$name"
        diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | head -20
        head -5 "$TMPDIR/$name.err"
    fi
}

echo "--- Claims that hold ---"

verify holds 'kernel fn butterflies(p: [i64], start: i64, len: i64, zeta: i64) (r: i64)
    requires p.len == 256 && 0 <= start && start <= 256 && 1 <= len && len <= 128 && start + 2 * len <= 256
{
    let j: i64 = start
    let end: i64 = start + len
    while j < end
        invariant start <= j && j <= end && end == start + len
    {
        let t: i64 = p[j + len] * zeta
        mut t = t - ((t * 5039) >> 24) * 3329
        mut t = t - 3329
        mut t = t + ((t >> 63) & 3329)
        let a: i64 = p[j]
        let d: i64 = a - t
        mut p[j + len] = d + ((d >> 63) & 3329)
        mut a = a + t - 3329
        mut p[j] = a + ((a >> 63) & 3329)
        mut j = j + 1
    }
}
fn guarded(xs: [i64], i: i64) (r: i64) requires xs.len == 4 {
    if i >= 0 && i < 4 && xs[i] > 0 { mut r = 1 }
}
fn count(n: i64) (r: i64) requires n >= 0 ensures r == n {
    let i: i64 = 0
    while i < n invariant 0 <= i && i <= n && r == i {
        mut r = r + 1
        mut i = i + 1
    }
}
fn max(a: i64, b: i64) (r: i64) ensures r >= a && r >= b && (r == a || r == b) {
    if a > b { mut r = a } else { mut r = b }
}
fn use_max(x: i64) (r: i64) ensures r >= 0 {
    mut r = max(x, 0)
}
fn clamp_index(xs: [i64], i: i64) (r: i64) requires xs.len > 0 {
    let k: i64 = i
    if k < 0 { mut k = 0 }
    if k >= xs.len { mut k = xs.len - 1 }
    mut r = xs[k]
}
fn store_then_load(a: [i64]) (r: i64) requires a.len > 2 ensures r == 7 {
    mut a[1] = 7
    mut a[2] = 9
    mut r = a[1]
}
fn bump(mut n: i64) (r: i64) requires n < 1000 ensures r == old(n) + 1 {
    mut n = n + 1
    return n
}
fn use_bump() (r: i64) ensures r == 6 {
    mut r = bump(5)
}
fn abs(x: i64) (r: i64) requires x > -1000 ensures r >= 0 {
    if x < 0 { return 0 - x }
    mut r = x
}
fn digits(c: i64) (r: i64) ensures r >= -1 && r <= 9 {
    match c {
        48 => { mut r = 0 }
        57 => { mut r = 9 }
        _ => { mut r = 0 - 1 }
    }
}
fn ranged(n: i64) (r: i64) requires n <= 100 {
    for i in 0..n {
        assert(i >= 0 && i < 100)
    }
}
fn each(xs: [u8]) (r: i64) {
    for x in xs {
        assert(x >= 0 && x < 256)
    }
}
fn lits() (r: i64) ensures r == 3 {
    let xs: [i64] = [5, 3, 1]
    mut r = xs.len
    assert(xs[1] == 3)
}
fn pair(a: i64) (q: i64, m: i64) requires a >= 0 && a < 1000 ensures q * 10 + m == a && 0 <= q && q < 100 && 0 <= m && m < 10 {
    mut q = a / 10
    mut m = a - q * 10
}
fn use_pair() (r: i64) ensures r == 7 {
    let (q, m) = pair(57)
    mut r = m
}
fn main() (r: i64) {
    println(use_max(-3) + use_bump() + abs(-4) + digits(57))
    mut r = 0
}' 'holds.al:7: invariant before the first turn: proved
holds.al:9: index inside the slice: proved
holds.al:13: index inside the slice: proved
holds.al:15: index inside the slice: proved
holds.al:17: index inside the slice: proved
holds.al:7: invariant after a turn: proved
holds.al:22: index inside the slice: proved
holds.al:26: invariant before the first turn: proved
holds.al:26: invariant after a turn: proved
holds.al:24: ensures (at the end): proved
holds.al:31: ensures (at the end): proved
holds.al:34: ensures (at the end): proved
holds.al:41: index inside the slice: proved
holds.al:44: index inside the slice: proved
holds.al:45: index inside the slice: proved
holds.al:46: index inside the slice: proved
holds.al:43: ensures (at the end): proved
holds.al:48: ensures (at the return of line 50): proved
holds.al:53: requires of bump (line 48): proved
holds.al:52: ensures (at the end): proved
holds.al:55: ensures (at the return of line 56): proved
holds.al:55: ensures (at the end): proved
holds.al:59: ensures (at the end): proved
holds.al:68: assert: proved
holds.al:73: assert: proved
holds.al:79: index inside the slice: proved
holds.al:79: assert: proved
holds.al:76: ensures (at the end): proved
holds.al:81: ensures (at the end): proved
holds.al:86: requires of pair (line 81): proved
holds.al:85: ensures (at the end): proved
holds.al:90: requires of abs (line 55): proved'

echo "--- Claims that do not hold ---"

verify wrong 'fn loop_no_inv(n: i64) (r: i64) requires n >= 0 ensures r == 0 {
    let i: i64 = 0
    while i < n { mut i = i + 1 }
    mut r = i
}
fn mut_param(mut x: i64) (r: i64) ensures x == old(x) {
    mut x = x + 1
}
fn g(mut x: i64) (r: i64) ensures r == x {
    mut x = x + 1
    mut r = x
}
fn call_mut(a: i64) (r: i64) ensures r == a {
    mut r = g(a)
}
fn alias(a: [i64], b: [i64]) (r: i64) requires a.len > 0 && b.len > 0 ensures r == 1 {
    mut a[0] = 1
    mut b[0] = 2
    mut r = a[0]
}
fn set(a: [i64]) requires a.len > 0 {
    mut a[0] = 5
}
fn after_call(a: [i64]) (r: i64) requires a.len > 0 ensures r == 0 {
    mut a[0] = 0
    set(a)
    mut r = a[0]
}
fn narrow(x: u8) (r: u8) ensures r > x {
    mut r = x + 1
}
kernel fn both_sides(xs: [i64], i: i64) (r: i64) requires xs.len == 4 {
    if i >= 0 && i < 4 && xs[i] > 0 { mut r = 1 }
}
fn divide(x: i64, y: i64) (r: i64) {
    assert(x == x)
    mut r = x / y
}
fn shift(x: i64) (r: i64) ensures r >= 0 {
    mut r = x >> 1
}
let G: i64 = 0
fn global() (r: i64) ensures r == 0 {
    mut r = G
}
fn breaks() (r: i64) ensures r < 5 {
    let i: i64 = 0
    while true invariant i >= 0 {
        if i > 7 { break }
        mut i = i + 1
    }
    mut r = i
}
fn continues() (r: i64) {
    let i: i64 = 0
    while i < 10 invariant i < 5 {
        mut i = i + 1
        if i > 3 { continue }
    }
}
fn arms(x: i64) (r: i64) ensures r == 5 {
    match x {
        1 => { mut r = 5 }
    }
}
fn part(xs: [i64]) (r: i64) requires xs.len >= 2 ensures r == xs.len {
    let p: [i64] = xs[1..]
    mut r = p.len
}
fn loop_var() (r: i64) {
    for i in 0..3 {
        assert(i >= 0)
        mut i = 0 - 10
    }
}
fn early(x: i64) (r: i64) ensures r > 0 {
    if x < 0 { return x }
    mut r = 1
}
fn reduce(x: i64) (r: i64)
    requires 0 <= x && x < 23419516
    ensures 0 <= r && r < 3329
{
    let t: i64 = x - ((x * 5039) >> 24) * 3329
    mut r = t - 3329
    mut r = r + ((r >> 63) & 3329)
}
fn overflow(start: i64, len: i64) (r: i64)
    requires 0 <= start && 1 <= len && len <= 128 && start + 2 * len <= 256
    ensures r <= 256
{
    mut r = start + len
}
fn main() (r: i64) {
    println(reduce(5))
    println(reduce(-1))
    mut r = 0
}' 'wrong.al:1: ensures (at the end): does not hold
wrong.al:6: ensures (at the end): does not hold
wrong.al:9: ensures (at the end): proved
wrong.al:13: ensures (at the end): does not hold
wrong.al:17: index inside the slice: proved
wrong.al:18: index inside the slice: proved
wrong.al:19: index inside the slice: proved
wrong.al:16: ensures (at the end): does not hold
wrong.al:22: index inside the slice: proved
wrong.al:25: index inside the slice: proved
wrong.al:26: requires of set (line 21): proved
wrong.al:27: index inside the slice: proved
wrong.al:24: ensures (at the end): does not hold
wrong.al:29: ensures (at the end): does not hold, for x = 255
wrong.al:33: index inside the slice: does not hold
wrong.al:36: assert: proved
wrong.al:37: divisor not 0: does not hold
wrong.al:39: ensures (at the end): does not hold
wrong.al:43: ensures (at the end): does not hold
wrong.al:48: invariant before the first turn: proved
wrong.al:48: invariant after a turn: proved
wrong.al:46: ensures (at the end): does not hold
wrong.al:56: invariant before the first turn: proved
wrong.al:56: invariant after a turn: proved
wrong.al:56: invariant after a turn: does not hold
wrong.al:61: ensures (at the end): does not hold
wrong.al:67: end of the part inside the slice: proved
wrong.al:67: part that starts before its end: proved
wrong.al:66: ensures (at the end): does not hold
wrong.al:72: assert: does not hold
wrong.al:76: ensures (at the return of line 77): does not hold
wrong.al:76: ensures (at the end): proved
wrong.al:82: ensures (at the end): does not hold, for x = 23419515
wrong.al:90: ensures (at the end): does not hold
wrong.al:95: requires of reduce (line 81): proved
wrong.al:96: requires of reduce (line 81): does not hold'

echo "--- What the solver reads ---"

# Every claim of every example, and of lib/mlkem.al, is an answer of the
# solver: no claim that it cannot read.
bad=""
n=0
for f in "$ROOT"/examples/*.al lib/mlkem.al; do
    case "$f" in lib/*) f="$ROOT/$f" ;; esac
    rm -f "$TMPDIR/ex.smt2"
    if (cd "$ROOT" && within 60 "$COMPILER" --emit-vc "$f" "$TMPDIR/ex.smt2") > "$TMPDIR/ex.log" 2>&1; then
        n=$((n + 1))
        if "$SMT" -t:2000 "$TMPDIR/ex.smt2" 2>&1 | grep -v "model is not available" | grep -q "^(error"; then
            bad="$bad $(basename "$f")"
        fi
    fi
done
if [ -z "$bad" ] && [ $n -gt 100 ]; then
    pass "claims_read ($n programs)"
else
    fail "claims_read - the solver cannot read the claims of:$bad ($n programs)"
fi

# A program with an error gives no claims, and the status 1.
printf 'fn f(x: i64) (r: i64) requires x { mut r = x }\nfn main() (r: i64) { mut r = 0 }\n' > "$TMPDIR/err.al"
rc=0
"$COMPILER" --emit-vc "$TMPDIR/err.al" "$TMPDIR/err.smt2" > "$TMPDIR/err.log" 2>&1 || rc=$?
if [ $rc -eq 1 ] && [ ! -e "$TMPDIR/err.smt2" ] && grep -q "expected bool" "$TMPDIR/err.log"; then
    pass "claims_of_an_error"
else
    fail "claims_of_an_error - status $rc"
fi

echo ""
echo "============================================"
echo "  Results: $PASS passed, $FAIL failed"
echo "============================================"
[ $FAIL -eq 0 ]
