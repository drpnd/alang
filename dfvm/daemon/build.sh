#!/bin/bash
# Build the daemon dfvmd, the DFVM assembler that it needs, the control
# plane of an overlay network, dfvm-control (dfvm/control), and the tool of
# the store, dfvm-store (dfvm/store).
#
#   bash dfvm/daemon/build.sh [OUT] [TARGET...]   (OUT: /tmp/alang_dfvmd)
#
# OUT gets the four programs dfvmd, dfvm-as, dfvm-control and dfvm-store,
# for this machine or for the one that TARGET names with the options of
# dfvm-as, such as
#
#   bash dfvm/daemon/build.sh out --target=linux --x86-64
#
# They need nothing else: copy dfvmd and dfvm-as into one folder and start
# dfvmd; dfvm-control runs on the machine of the control plane, and
# dfvm-store wherever a store is (lib/store.al).
#
# ALANG_COMPILER and DFVM_AS name the self-hosting tools of this machine;
# without them the script builds them with the seed
# (selfhost/seed.sh, selfhost/tests/common.sh).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:-/tmp/alang_dfvmd}"
[ $# -gt 0 ] && shift
mkdir -p "$OUT" || exit 1
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

use_compiler || fail "could not build the compiler with the seed"
cd "$ROOT" || exit 1
use_dfvm_as "$WORK" || fail "could not build the DFVM assembler"
[ $# -gt 0 ] || set -- $TARGET_FLAGS

for part in dfvm/daemon/dfvmd.al:dfvmd selfhost/dfvm_as.al:dfvm-as dfvm/control/control.al:dfvm-control dfvm/store/store.al:dfvm-store; do
    compile_asm "${part%:*}" "$WORK/part.dfasm" "$WORK/part.log" \
        || { cat "$WORK/part.log" >&2; fail "${part%:*} did not compile"; }
    # not over a program that runs
    rm -f "$OUT/${part#*:}"
    "$DFVM_AS" "$WORK/part.dfasm" "$OUT/${part#*:}" --exec ${1+"$@"} \
        || fail "the assembler failed"
done
echo "$OUT/dfvmd"
