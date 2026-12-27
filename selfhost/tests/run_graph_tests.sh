#!/bin/bash
# The graph of a program (parser --emit-graph, tools/graphview/FORMAT.md)
# and the viewer that draws it (tools/graphview):
#   - the graphs of some examples hold what their code does
#     (graph_check.py facts): channels with their capacity, where they are
#     made and who sends and receives; coroutines and threads with where
#     they start; waits and wakes; a graph block on hosts; parts of the
#     library, routes, graphs with parameters and graphs as nodes, spawn;
#   - the graph of every example of examples.expect that compiles, of
#     examples/graph, of the compiler, the assembler and dfvmd, and of
#     the tests of lib/graph.al and of the daemon, is well formed
#     (graph_check.py form);
#   - a program with an error gets no graph, and the compiler fails;
#   - the viewer builds and draws every view of those graphs, and draws
#     the server of Gemma 4 as docs/design/26-graph-editor.md does, long
#     chains in bands, spawn and what a line of the live view says
#     (tools/graphview/test.js, with deno; left out without it);
#   - graphview.sh writes one page with the graph, the sources and the
#     layout beside the source in it;
#   - the edits of the graph (tools/graphview/test_edit.js, with deno):
#     each one keeps the program compiling and makes the graph it says,
#     and the edited programs run as they should (with the assembler);
#   - graphedit.py writes an edit that compiles, refuses one that does
#     not, undoes and redoes, keeps the layout, runs the program with the
#     live view and stops it, sees a change on disk and answers only
#     requests with its key (tools/graphview/test_server.py).
#
# Environment:
#   ALANG_COMPILER   see common.sh
#   DFVM_AS          see common.sh (built when it is not given)
#
# Needs python3.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0
SKIP=0

. "$ROOT/selfhost/tests/common.sh"

if ! command -v python3 > /dev/null 2>&1; then
    echo "SKIP: python3 not found (graph_check.py checks the graphs)"
    exit 0
fi
if ! use_compiler; then
    echo "FAIL: could not build the compiler (L1) with the seed"
    exit 1
fi
cd "$ROOT"

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

echo "============================================"
echo "  The graph of a program (--emit-graph)"
echo "============================================"
echo ""

CHECK="python3 $ROOT/selfhost/tests/graph_check.py"
mkdir -p "$TMPDIR/facts" "$TMPDIR/all"

# The examples whose graphs graph_check.py and test.js know.
ok=1
for p in examples/lang/concurrency/channel_coro_pipeline.al \
         examples/llm/gemma4/cpu/gemma4_fast.al \
         examples/graph/mandel.al examples/lang/graphs/pipeline.al \
         examples/lang/routes/route_firewall.al examples/lang/graphs/graph_records.al \
         lib/tests/graph_nest_test.al examples/lang/graphs/graph_spawn.al \
         examples/lang/graphs/tcp_echo_spawn.al; do
    out="$TMPDIR/facts/$(basename "$p" .al).json"
    if ! "$COMPILER" --emit-graph "$p" "$out" > "$TMPDIR/log" 2>&1 \
        || [ ! -s "$out" ]; then
        fail "the graph of $p"
        sed 's/^/    /' "$TMPDIR/log" | tail -5
        ok=0
    fi
done
if [ $ok = 1 ]; then
    if $CHECK facts "$TMPDIR/facts" > "$TMPDIR/log" 2>&1; then
        pass "the graphs of 9 programs hold what their code does"
    else
        fail "the graphs of the examples"
        sed 's/^/    /' "$TMPDIR/log"
    fi
fi

# Every program that compiles has a graph.
n=0
bad=""
for p in $(example_programs) examples/graph/*.al selfhost/parser.al \
         selfhost/dfvm_as.al dfvm/daemon/dfvmd.al lib/tests/graph*_test.al \
         dfvm/daemon/tests/*.al; do
    name=$(echo "$p" | tr '/' '_')
    if ! "$COMPILER" "$p" "$TMPDIR/a.dfasm" > /dev/null 2>&1; then
        continue
    fi
    n=$((n + 1))
    if ! "$COMPILER" --emit-graph "$p" "$TMPDIR/all/$name.json" \
        > /dev/null 2>&1 || [ ! -s "$TMPDIR/all/$name.json" ]; then
        bad="$bad $p"
    fi
done
if [ -z "$bad" ]; then
    pass "$n programs that compile have graphs"
else
    fail "no graph of:$bad"
fi
if $CHECK form "$TMPDIR"/all/*.json > "$TMPDIR/log" 2>&1; then
    pass "their graphs are well formed"
else
    fail "graphs that are not well formed"
    head -20 "$TMPDIR/log" | sed 's/^/    /'
fi
# A program with an error gets no graph.
printf 'fn main() (r: i32) {\n    mut r = nothing_here\n}\n' > "$TMPDIR/bad.al"
if "$COMPILER" --emit-graph "$TMPDIR/bad.al" "$TMPDIR/bad.json" \
    > "$TMPDIR/log" 2>&1; then
    fail "a program with an error: the compiler did not fail"
elif [ -e "$TMPDIR/bad.json" ]; then
    fail "a program with an error: a graph was written"
else
    pass "a program with an error gets no graph"
fi

# What the checks of the compiler found: the contracts of each function,
# the secrets, and who would wait for what in a graph that may wait for
# ever (the claims of the prover need --verify: run_verify_tests.sh)
cat > "$TMPDIR/checks.al" << 'EOF'
coro feed(left: chan<i64>, right: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(left, i) != 1 { break }
        if __chan_send_b(right, i) != 1 { break }
    }
}
coro pair(left: chan<i64>, right: chan<i64>, out: chan<i64>) {
    let s: i64 = 0
    for v in left { mut s = s + v }
    for w in right { mut s = s + w }
    let e: i64 = __chan_send_b(out, s)
}
fn half(x: i64) (r: i64) requires x >= 0 ensures r >= 0 { mut r = x / 2 }
fn same(p: [u8], key: [u8]) (r: i64) secret key {
    let d: i64 = 0
    let i: i64 = 0
    while i < p.len invariant i >= 0 decreases p.len - i {
        mut d = d | (p[i] ^ key[i])
        mut i = i + 1
    }
    mut r = 0
    if public(d == 0) { mut r = 1 }
}
graph main {
    left = chan<i64>(8)
    right = chan<i64>(8)
    feed(100) |> (left, right)
    (left, right) |> pair |> sink("stdout")
}
EOF
if "$COMPILER" --emit-graph "$TMPDIR/checks.al" "$TMPDIR/facts/checks.json" > "$TMPDIR/log" 2>&1 \
    && python3 - "$TMPDIR/facts/checks.json" << 'EOF'
import json, sys
c = json.load(open(sys.argv[1]))['checks']
got = [(x['function'], x['kind'], x['text']) for x in c['contracts']]
assert got == [('half', 'requires', 'x >= 0'), ('half', 'ensures', 'r >= 0'),
               ('same', 'secret', 'key'), ('same', 'invariant', 'i >= 0'),
               ('same', 'decreases', 'p.len - i')], got
assert c['claims'] == [], c['claims']
assert [(x['function'], x['params'], x.get('declared')) for x in c['secrets']] == [('same', ['key'], ['key'])], c['secrets']
got = [(x['graph'], x['node'], x['waits'], x.get('edge')) for x in c['waits']]
assert got == [('main', 'feed', 'room', 'right'), ('main', 'pair', 'value', 'left'),
               ('main', 'sink', 'value', None)], got
EOF
then
    if $CHECK form "$TMPDIR/facts/checks.json" > "$TMPDIR/log" 2>&1; then
        pass "the graph has the contracts, the secrets and who waits for what"
    else
        fail "the checks of a graph are not well formed"
        head -5 "$TMPDIR/log" | sed 's/^/    /'
    fi
else
    fail "the checks in the graph"
    tail -5 "$TMPDIR/log" | sed 's/^/    /'
fi

# Whether a graph gives the same output in every run: one that does, one
# whose node reads the clock (in a function it calls), one with merge, one
# whose edge has two writers, one with a graph in it that does not, one
# whose second node has copies that keep the order, and one whose node
# calls a function that says repeatable.  A node that says memo has "memo".
cat > "$TMPDIR/repeat.al" << 'EOF'
coro count(n: i64) (r: stream<i64>) { for i in 0..n { yield i } }
fn now() (r: i64) { mut r = __clock_ns() }
fn stamp(v: i64) (r: i64) { mut r = v + now() % 2 }
graph same(n: i64) { count(n) |> map(|v| v * 2) |> sink("stdout") }
graph clock(n: i64) { count(n) |> stamp |> sink("stdout") }
graph mix(n: i64) {
    a = chan<i64>(4)
    b = chan<i64>(4)
    count(n) |> a
    count(n) |> b
    (a, b) |> merge |> sink("stdout")
}
graph two(n: i64) {
    a = chan<i64>(4)
    count(n) |> a
    count(n) |> a
    a |> sink("stdout")
}
graph inner(from: stream<i64>) (to: stream<i64>) { from |> map[2](|v| v) |> to }
graph outer(n: i64) { count(n) |> inner |> sink("stdout") }
graph order(n: i64) { count(n) |> map[2, ordered](|v| v + 1) |> sink("stdout") }
fn frozen() (r: i64) repeatable { mut r = __clock_ns() * 0 }
fn calm(v: i64) (r: i64) { mut r = v + frozen() }
graph word(n: i64) { count(n) |> calm |> sink("stdout") }
graph kept(n: i64) { count(n) |> calm[memo] |> sink("stdout") }
fn main() { }
EOF
if "$COMPILER" --emit-graph "$TMPDIR/repeat.al" "$TMPDIR/repeat.json" > "$TMPDIR/log" 2>&1 \
    && python3 - "$TMPDIR/repeat.json" << 'EOF'
import json, sys
whole = json.load(open(sys.argv[1]))
g = {x['graph']: x for x in whole['checks']['repeat']}
got = {k: (v['repeatable'], v.get('why'), v.get('node')) for k, v in g.items()}
memo = {x['name']: [n.get('memo') for n in x['nodes']] for x in whole['graphs']}
assert memo['kept'] == [None, 1, None] and memo['word'] == [None, None, None], memo
want = {'same': (True, None, None),
        'clock': (False, 'stamp uses __clock_ns, whose value depends on time or chance', 1),
        'mix': (False, 'merge takes the values of its edges as they come', 2),
        'two': (False, 'the edge a has several nodes that write it, whose values mix in any order', 1),
        'inner': (False, 'map has copies, which take the values in any order', 0),
        'outer': (False, 'the graph inner in it does not: map has copies, which take the values in any order', 1),
        'order': (True, None, None), 'word': (True, None, None), 'kept': (True, None, None)}
assert got == want, got
EOF
then
    pass "the graph says whether it gives the same output in every run"
else
    fail "whether a graph repeats"
    tail -5 "$TMPDIR/log" | sed 's/^/    /'
fi

# The viewer.
if command -v deno > /dev/null 2>&1; then
    cp "$TMPDIR/all/dfvm_daemon_dfvmd.al.json" "$TMPDIR/all/selfhost_parser.al.json" \
        "$TMPDIR/facts/" 2> /dev/null
    cp "$TMPDIR/all/examples_lang_graphs_graph_yields.al.json" "$TMPDIR/facts/graph_yields.json" 2> /dev/null
    cp "$TMPDIR/all/examples_lang_graphs_graph_ports.al.json" "$TMPDIR/facts/graph_ports.json" 2> /dev/null
    cp "$TMPDIR/all/examples_lang_graphs_graph_loop.al.json" "$TMPDIR/facts/graph_loop.json" 2> /dev/null
    if deno run --allow-read "$ROOT/tools/graphview/test.js" "$TMPDIR/facts" \
        > "$TMPDIR/log" 2>&1; then
        pass "the viewer: $(tail -1 "$TMPDIR/log")"
    else
        fail "the viewer"
        sed 's/^/    /' "$TMPDIR/log" | tail -20
    fi
else
    SKIP=$((SKIP + 1))
    echo "  SKIP: the viewer (no deno)"
fi

# graphview.sh: one page with everything in it.
mkdir -p "$TMPDIR/src"
cp examples/lang/concurrency/channel_coro_pipeline.al "$TMPDIR/src/ccp.al"
printf '{"alang_layout":1,"views":{"processes:calls":{"main/main":[7,9]}}}\n' \
    > "$TMPDIR/src/ccp.layout.json"
if (cd "$TMPDIR/src" && ALANG_COMPILER="$COMPILER" \
        "$ROOT/tools/graphview/graphview.sh" ccp.al "$TMPDIR/ccp.html" \
        > "$TMPDIR/log" 2>&1) \
    && python3 - "$TMPDIR/ccp.html" << 'EOF'
import json, re, sys
page = open(sys.argv[1], encoding='utf-8').read()
m = re.search(r'<script id="gv-data" type="application/json">(.*?)</script>',
              page, re.S)
d = json.loads(m.group(1))
assert d['graph']['alang_graph'] == 2 and d['graph']['program'] == 'ccp.al'
assert 'coro generator(' in d['sources']['ccp.al']
assert d['layout']['views']['processes:calls']['main/main'] == [7, 9]
assert 'function gvStart()' in page and 'src="graphview.js"' not in page
EOF
then
    pass "graphview.sh writes a page with the graph, the source and the layout"
else
    fail "graphview.sh"
    sed 's/^/    /' "$TMPDIR/log" | tail -5
fi

# Editing.
if command -v deno > /dev/null 2>&1; then
    mkdir -p "$TMPDIR/edit"
    if use_dfvm_as "$TMPDIR"; then as="$DFVM_AS"; else as=""; fi
    if deno run --allow-read --allow-write --allow-run "$ROOT/tools/graphview/test_edit.js" \
        "$COMPILER" "$TMPDIR/edit" $as > "$TMPDIR/log" 2>&1; then
        pass "the edits of the graph: $(tail -1 "$TMPDIR/log")${as:+, and the programs run}"
    else
        fail "the edits of the graph"
        sed 's/^/    /' "$TMPDIR/log" | tail -30
    fi
else
    SKIP=$((SKIP + 1))
    echo "  SKIP: the edits of the graph (no deno)"
fi
mkdir -p "$TMPDIR/server"
# Run in the page needs the assembler as well
if use_dfvm_as "$TMPDIR"; then export DFVM_AS; fi
if python3 "$ROOT/tools/graphview/test_server.py" "$COMPILER" "$TMPDIR/server" \
    > "$TMPDIR/log" 2>&1; then
    pass "graphedit.py: $(tail -1 "$TMPDIR/log")"
else
    fail "graphedit.py"
    sed 's/^/    /' "$TMPDIR/log" | tail -20
fi

echo ""
echo "Graph: $PASS passed, $FAIL failed, $SKIP skipped"
[ $FAIL -eq 0 ]
