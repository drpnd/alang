#!/bin/bash
# Poptrie and Palmtrie in alang beside the reference implementations in C,
# on the same tables and the same packets.
#
#   bash examples/trie/compare/run.sh POPTRIE_DIR PALMTRIE_DIR
#
# POPTRIE_DIR and PALMTRIE_DIR are checkouts of the reference
# implementations (github.com/drpnd/poptrie and github.com/drpnd/palmtrie;
# the data sets of Palmtrie come apart from its repository, see its
# run_evaluation.sh).  Nothing is written there: the C sources are
# compiled into a temporary folder with poptrie_c.c and palmtrie_c.c of
# this folder, which time the lookups as the alang benchmarks time
# theirs.  A file that is not there is left out.
#
#   Poptrie    tests/linx-rib.20141217.0000-p46.txt of POPTRIE_DIR, and a
#              table of four million single addresses of 10.0.0.0/8 that
#              this script makes (larger than the caches)
#   Palmtrie   datasets/tcam/acl-D8.tcam, acl-D12.tcam and acl-D16.tcam of
#              PALMTRIE_DIR with the packets of tests/traffic.sfl2 and
#              tests/acl-1000.ross
#
# Every part has the lookups in millions a second and the sum of what
# they found, which must be the same for C and alang, and on macOS the
# instructions and the cycles of a lookup.  The alang programs
# are built twice: with their loops as written (--pipeline=0) and as the
# assembler builds them by default.  CC names the C compiler (cc);
# ALANG_COMPILER and DFVM_AS the two tools, as for the test scripts.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
POP="$1"
PALM="$2"
if [ ! -f "$POP/poptrie.h" ] || [ ! -f "$PALM/palmtrie.h" ]; then
    echo "usage: bash examples/trie/compare/run.sh POPTRIE_DIR PALMTRIE_DIR" >&2
    exit 2
fi
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"
if ! use_compiler || ! use_dfvm_as "$WORK"; then
    echo "run.sh: could not build the tools (set ALANG_COMPILER and DFVM_AS)" >&2
    exit 1
fi
case "$COMPILER" in
    /*) ;;
    *) COMPILER="$PWD/$COMPILER" ;;
esac

CC="${CC:-cc}"
CFLAGS="-O3"
case "$(uname -m)" in
    x86_64 | amd64) CFLAGS="-O3 -mpopcnt" ;;
esac
HERE="$ROOT/examples/trie/compare"
# shellcheck disable=SC2086
"$CC" $CFLAGS -I"$POP" -o "$WORK/poptrie_c" "$HERE/poptrie_c.c" "$POP/poptrie.c" "$POP/poptrie4.c" "$POP/poptrie6.c" "$POP/buddy.c" || exit 1
for k in 6 8; do
    # shellcheck disable=SC2086
    "$CC" $CFLAGS -DPALMTRIE_SHORT=1 -DPALMTRIE_MTPT_STRIDE=$k -I"$PALM" -o "$WORK/palmtrie_c$k" "$HERE/palmtrie_c.c" \
        "$PALM/palmtrie.c" "$PALM/sl.c" "$PALM/tpt.c" "$PALM/mtpt.c" "$PALM/popmtpt.c" || exit 1
done
for t in poptrie palmtrie; do
    (cd "$ROOT" && "$COMPILER" "examples/trie/${t}_bench.al" "$WORK/$t.dfasm") || exit 1
    # shellcheck disable=SC2086
    "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/${t}_written" --exec $TARGET_FLAGS --pipeline=0 || exit 1
    # shellcheck disable=SC2086
    "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/${t}_default" --exec $TARGET_FLAGS || exit 1
done

echo "C: $("$CC" --version | head -1), $CFLAGS"
echo "Poptrie $(git -C "$POP" rev-parse --short HEAD 2> /dev/null), Palmtrie $(git -C "$PALM" rev-parse --short HEAD 2> /dev/null), alang $(git -C "$ROOT" rev-parse --short HEAD 2> /dev/null)"

# show WHO COMMAND...: the lines of the command about its lookups (their
# speed, their sum, and on macOS the instructions and cycles of one)
show() {
    local who="$1"
    shift
    "$@" 2>&1 | grep -E 'million lookups a second|their sum|a lookup' | sed -e 's/^ */    /' -e "1s/^    /  $who: /"
}

# poptrie NAME FILE [PREFIX SZ1 SZ0 NODES LEAVES]
poptrie() {
    [ -f "$2" ] || return
    echo ""
    echo "Poptrie, $1"
    # shellcheck disable=SC2086
    show "C" "$WORK/poptrie_c" "$2" $3 $4 $5
    # shellcheck disable=SC2086
    show "alang, as written" "$WORK/poptrie_written" "$2" $3 $6 $7
    # shellcheck disable=SC2086
    show "alang, default" "$WORK/poptrie_default" "$2" $3 $6 $7
}
poptrie "the table of LINX" "$POP/tests/linx-rib.20141217.0000-p46.txt"
if command -v python3 > /dev/null 2>&1; then
    python3 - "$WORK/hosts.txt" << 'END'
import random, sys
rng = random.Random(5)
with open(sys.argv[1], "w") as f:
    f.write("10.0.0.0/8 1\n")
    for i in range(4000000):
        a = rng.getrandbits(24)
        f.write("10.%d.%d.%d/32 %d\n" % (a >> 16, (a >> 8) & 255, a & 255, 1 + rng.randrange(250)))
END
    poptrie "four million single addresses" "$WORK/hosts.txt" 10.0.0.0/8 23 24 23 24
fi

for d in 8 12 16; do
    for packets in traffic.sfl2 acl-1000.ross; do
        list="$PALM/datasets/tcam/acl-D$d.tcam"
        [ -f "$list" ] && [ -f "$PALM/tests/$packets" ] || continue
        echo ""
        echo "Palmtrie+, acl-D$d.tcam, $packets"
        show "C, stride 8" "$WORK/palmtrie_c8" "$list" "$PALM/tests/$packets"
        show "C, stride 6" "$WORK/palmtrie_c6" "$list" "$PALM/tests/$packets"
        show "alang, as written" "$WORK/palmtrie_written" "$list" "$PALM/tests/$packets"
        show "alang, default" "$WORK/palmtrie_default" "$list" "$PALM/tests/$packets"
    done
done
