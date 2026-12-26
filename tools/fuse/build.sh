#!/bin/bash
# Build alang-fuse-relay, by which a file system of alang (lib/fuse.al)
# mounts on macOS: with macFUSE (https://macfuse.github.io) or, when
# there is no macFUSE, with FUSE-T (https://www.fuse-t.org).
#
#   bash tools/fuse/build.sh [OUT]      (OUT: $ALANG_HOME/bin, else ~/.alang/bin)
#
# lib/fuse.al looks for the relay in ALANG_FUSE_RELAY, $ALANG_HOME/bin,
# ~/.alang/bin and /usr/local/bin.  FUSE_PREFIX names where the headers
# and the library are (default /usr/local, where both packages put them).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-${ALANG_HOME:-$HOME/.alang}/bin}"
PREFIX="${FUSE_PREFIX:-/usr/local}"

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

[ "$(uname -s)" = Darwin ] || fail "the relay is for macOS; on Linux and FreeBSD lib/fuse.al needs none"
[ -f "$PREFIX/include/fuse/fuse.h" ] || fail "no $PREFIX/include/fuse/fuse.h: install macFUSE or FUSE-T"
if [ -e "$PREFIX/lib/libfuse.dylib" ] && [ -d /Library/Filesystems/macfuse.fs ]; then
    LIB=(-lfuse)
    DEFS=(-DRELAY_MACFUSE)
    WHAT=macFUSE
elif [ -e "$PREFIX/lib/libfuse-t.dylib" ]; then
    LIB=(-lfuse-t)
    DEFS=()
    WHAT=FUSE-T
else
    fail "no libfuse of macFUSE or FUSE-T in $PREFIX/lib"
fi
mkdir -p "$OUT" || fail "cannot make $OUT"
SDK="$(xcrun --show-sdk-path)" || fail "no SDK (xcode-select --install)"
xcrun clang -O2 -Wall -Wextra -Wno-unused-parameter -isysroot "$SDK" \
    -I"$PREFIX/include/fuse" -D_FILE_OFFSET_BITS=64 "${DEFS[@]}" \
    "$HERE/alang-fuse-relay.c" -o "$OUT/alang-fuse-relay" \
    -L"$PREFIX/lib" "${LIB[@]}" -Wl,-rpath,"$PREFIX/lib" \
    || fail "alang-fuse-relay.c did not compile"
echo "== $OUT/alang-fuse-relay ($WHAT)"
