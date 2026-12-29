#!/bin/bash
# Tests of the daemon dfvmd (check.py; graph_check.py for graphs over
# several hosts, parts_check.py for the parts of lib/graph.al, a route,
# structs, coroutines that yield and spawn on hosts and groups,
# link_check.py for the encrypted connections
# between daemons, direct_check.py for edges that go directly from one
# daemon to another, store_check.py for the store of objects (its requests,
# and references between daemons: a blob of 272 MiB, parts of it read),
# needs_check.py for the hosts that fit the needs of nodes (what a daemon
# has, parts that are refused, a group without the hosts that do not fit),
# memo_check.py for the store in a graph (nodes that say memo, and the
# names of sinks, which move only when the graph has ended well),
# replica_check.py for the objects of a graph when hosts are lost (who
# has an object, copies of what a group makes, work near the data, memo
# on a group, and all of it with a standby),
# move_check.py for hosts that are lost while a graph runs,
# standby_check.py for graphs that outlive the daemon that started them,
# checkpoint_check.py for checkpoints of a graph over several daemons (a
# hub or another daemon killed, and the graph that goes on from its last
# checkpoint),
# overlay_check.py for daemons on an overlay network with its control
# plane, dfvm/control, and the store in that network: who may read
# objects, signed records of the memo table, the names of the network;
# daemons.py is what they share) and, with deno, of web/dfvm.js, which runs
# the same programs in this process as WebAssembly and on the daemon as
# machine code (hosts_test.js), and of web/graph.js (graph_test.js, and
# standby_test.js for graphs with a standby).
#
#   bash dfvm/daemon/tests/run.sh [PORT]        (PORT to PORT + 5: 18486)
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  Needs python3.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
PORT="${1:-18486}"
WORK="$(mktemp -d)"
DAEMONS=
trap '[ -z "$DAEMONS" ] || kill $DAEMONS; rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"
if ! use_compiler || ! use_dfvm_as "$WORK"; then
    echo "run.sh: could not build the tools (set ALANG_COMPILER and DFVM_AS)" >&2
    exit 1
fi
cd "$ROOT" || exit 1
export ALANG_COMPILER="$COMPILER" DFVM_AS
# the daemons of the tests keep their objects here, not in the store of
# the user
export ALANG_STORE="$WORK/store"

bash dfvm/daemon/build.sh "$WORK/bin" > "$WORK/log" 2>&1 \
    || { cat "$WORK/log"; echo "FAIL: dfvmd does not build"; exit 1; }
for t in dfvm/daemon/tests/prog dfvm/daemon/tests/graph dfvm/daemon/tests/direct dfvm/daemon/tests/store dfvm/daemon/tests/memo dfvm/daemon/tests/replicas dfvm/daemon/tests/names dfvm/daemon/tests/parts dfvm/daemon/tests/records dfvm/daemon/tests/yields dfvm/daemon/tests/spawns dfvm/daemon/tests/keep dfvm/daemon/tests/needs dfvm/daemon/tests/needs_main dfvm/daemon/tests/local dfvm/daemon/tests/checkpoint dfvm/daemon/tests/checkpoint_far lib/tests/group_test selfhost/parser selfhost/dfvm_as; do
    compile_asm "$t.al" "$WORK/$(basename "$t").dfasm" "$WORK/log" \
        || { cat "$WORK/log"; echo "FAIL: $t.al does not compile"; exit 1; }
done
# a page has no processes
for t in group:lib/tests/group_test.al keep:dfvm/daemon/tests/keep.al; do
    name="${t%%:*}"
    sed 's|^import "lib/proc.al"|import "lib/tests/group_web.al"|' "${t#*:}" > "$WORK/${name}_web.al"
    compile_asm "$WORK/${name}_web.al" "$WORK/${name}_web.dfasm" "$WORK/log" \
        || { cat "$WORK/log"; echo "FAIL: ${name}_web.al does not compile"; exit 1; }
done

fails=0
python3 dfvm/daemon/tests/check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/prog.dfasm" "$WORK/parser.dfasm" "$PORT" || fails=1
python3 dfvm/daemon/tests/graph_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/graph.dfasm" "$WORK/prog.dfasm" "$PORT" || fails=1
python3 dfvm/daemon/tests/parts_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/parts.dfasm" "$WORK/prog.dfasm" "$PORT" "$WORK/records.dfasm" "$WORK/yields.dfasm" "$WORK/spawns.dfasm" || fails=1
python3 dfvm/daemon/tests/link_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/graph.dfasm" "$WORK/prog.dfasm" "$PORT" || fails=1
python3 dfvm/daemon/tests/direct_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/direct.dfasm" "$WORK/prog.dfasm" "$PORT" || fails=1
python3 dfvm/daemon/tests/store_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/store.dfasm" "$WORK/prog.dfasm" "$PORT" || fails=1
python3 dfvm/daemon/tests/memo_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/memo.dfasm" "$WORK/prog.dfasm" "$PORT" || fails=1
python3 dfvm/daemon/tests/replica_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/replicas.dfasm" "$WORK/prog.dfasm" "$PORT" || fails=1
python3 dfvm/daemon/tests/move_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/group_test.dfasm" "$WORK/prog.dfasm" "$PORT" "$WORK/spawns.dfasm" || fails=1
python3 dfvm/daemon/tests/standby_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/keep.dfasm" "$WORK/group_test.dfasm" "$PORT" "$WORK/spawns.dfasm" || fails=1
python3 dfvm/daemon/tests/overlay_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/graph.dfasm" "$WORK/group_test.dfasm" "$PORT" "$WORK/bin/dfvm-control" "$WORK/replicas.dfasm" "$WORK/names.dfasm" || fails=1
python3 dfvm/daemon/tests/needs_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/needs.dfasm" "$WORK/needs_main.dfasm" "$PORT" "$WORK/local.dfasm" || fails=1
python3 dfvm/daemon/tests/checkpoint_check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/checkpoint.dfasm" "$WORK/checkpoint_far.dfasm" "$PORT" || fails=1

if command -v deno > /dev/null; then
    mkdir "$WORK/web"
    cp web/*.js "$WORK/web/"
    for part in parser:parser dfvm_as:dfvm-as; do
        "$DFVM_AS" "$WORK/${part%:*}.dfasm" "$WORK/web/${part#*:}.wasm" --exec --target=web --strip || fails=1
    done
    deno run --no-config -A dfvm/daemon/tests/standby_test.js "$WORK/web" "$WORK/keep_web.dfasm" "$WORK/group_web.dfasm" \
        "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" "$PORT" || fails=1
    for d in 0 1; do
        "$WORK/bin/dfvmd" --dir "$WORK/home$d" --port "$((PORT + d))" 2> "$WORK/daemon$d.log" &
        DAEMONS="$DAEMONS $!"
        for _ in 1 2 3 4 5 6 7 8 9 10; do
            grep -q "token is in" "$WORK/daemon$d.log" && break
            sleep 0.2
        done
    done
    one=("http://127.0.0.1:$PORT" "$(cat "$WORK/home0/token")")
    two=("http://127.0.0.1:$((PORT + 1))" "$(cat "$WORK/home1/token")")
    deno run --no-config -A dfvm/daemon/tests/hosts_test.js "$WORK/web" "${one[@]}" || fails=1
    deno run --no-config -A dfvm/daemon/tests/graph_test.js "$WORK/web" "$WORK/graph.dfasm" "$WORK/group_web.dfasm" "${one[@]}" "${two[@]}" "$WORK/spawns.dfasm" || fails=1
else
    echo "SKIP: hosts_test.js, graph_test.js, standby_test.js (no deno)"
fi
[ "$fails" = 0 ] && echo "All tests of dfvmd passed"
exit "$fails"
