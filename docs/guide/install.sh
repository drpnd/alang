#!/bin/bash
# Build the alang toolchain and install it into a folder of its own.
#
#   bash docs/guide/install.sh [PREFIX]                 (PREFIX: ~/.alang)
#   bash docs/guide/install.sh PREFIX --target=linux --x86-64
#
# PREFIX/bin gets the compiler (parser), the DFVM assembler (dfvm-as) and
# the daemon (dfvmd), and PREFIX/env.sh the variables that the guide, the
# scripts of the repository and a new project use:
#
#   ALANG_HOME      this repository (the libraries are in ALANG_HOME/lib)
#   ALANG_COMPILER  PREFIX/bin/parser
#   DFVM_AS         PREFIX/bin/dfvm-as
#   PATH            PREFIX/bin first
#
# On macOS (arm64) the C bootstrap builds the first compiler and assembler
# (it needs cc, yacc, flex and the system linker: the Command Line Tools),
# and selfhost/tests/run_fixed_point.sh checks the fixed point on the way.
# Elsewhere give it a compiler and an assembler that run here, in
# ALANG_COMPILER and DFVM_AS, for example ones that a Mac wrote with
#
#   bash docs/guide/install.sh OUT --target=linux --x86-64
#
# With --target=... (and --aarch64 or --x86-64) it writes the three
# programs for that system instead, with the tools of this machine.  Copy
# OUT/bin to the other machine and run this script there with
# ALANG_COMPILER=OUT/bin/parser DFVM_AS=OUT/bin/dfvm-as.
#
# PREFIX/VERSION names the commit of the repository the tools come from.
# Run the script again after a pull: the tools do not follow the source by
# themselves.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PREFIX="$HOME/.alang"
TARGET=()
for arg in "$@"; do
    case "$arg" in
        --target=*|--aarch64|--x86-64) TARGET+=("$arg") ;;
        -*) echo "install.sh: unknown option $arg" >&2; exit 2 ;;
        *) PREFIX="$arg" ;;
    esac
done
mkdir -p "$PREFIX/bin" "$PREFIX/build" || exit 1
PREFIX="$(cd "$PREFIX" && pwd)"
BUILD="$PREFIX/build"

fail() {
    echo "install.sh: $*" >&2
    exit 1
}

cd "$ROOT" || exit 1

# build_with COMPILER ASSEMBLER DIR [TARGET...]
# Compile parser.al, dfvm_as.al and dfvmd.al with COMPILER and assemble
# them with ASSEMBLER into DIR.
build_with() {
    local c="$1" a="$2" dir="$3"
    shift 3
    mkdir -p "$dir" || return 1
    for part in selfhost/parser.al:parser selfhost/dfvm_as.al:dfvm-as dfvm/daemon/dfvmd.al:dfvmd; do
        local src="${part%:*}" name="${part#*:}"
        "$c" "$src" "$dir/$name.dfasm" > "$dir/$name.log" 2>&1 \
            || { cat "$dir/$name.log" >&2; return 1; }
        rm -f "$dir/$name"
        "$a" "$dir/$name.dfasm" "$dir/$name" --exec "$@" >> "$dir/$name.log" 2>&1 \
            || { cat "$dir/$name.log" >&2; return 1; }
    done
}

if [ ${#TARGET[@]} -gt 0 ]; then
    # tools for another system, written by the tools of this one
    C="${ALANG_COMPILER:-}"
    A="${DFVM_AS:-}"
    if [ -z "$C" ] || [ -z "$A" ]; then
        [ "$(uname -s)" = Darwin ] || fail "set ALANG_COMPILER and DFVM_AS to tools that run here"
        make -C bootstrap minica_test_build > "$BUILD/bootstrap.log" 2>&1 \
            || fail "the C bootstrap did not build (see $BUILD/bootstrap.log)"
        ./selfhost/tests/run_fixed_point.sh "$BUILD/fp" > "$BUILD/fp.log" 2>&1 \
            || fail "the fixed point failed (see $BUILD/fp.log)"
        C="$BUILD/fp/g1/parser"
        A="$BUILD/fp/g1/dfvm-as"
    fi
    build_with "$C" "$A" "$BUILD/cross" "${TARGET[@]}" || fail "the build failed"
    for p in parser dfvm-as dfvmd; do
        cp "$BUILD/cross/$p" "$PREFIX/bin/$p" || exit 1
    done
    echo "$PREFIX/bin: parser, dfvm-as and dfvmd for ${TARGET[*]}"
    exit 0
fi

if [ -n "${ALANG_COMPILER:-}" ] && [ -n "${DFVM_AS:-}" ]; then
    # two rounds: the second is built by the tools of this source
    build_with "$ALANG_COMPILER" "$DFVM_AS" "$BUILD/r1" || fail "round 1 failed"
    build_with "$BUILD/r1/parser" "$BUILD/r1/dfvm-as" "$BUILD/r2" || fail "round 2 failed"
    cmp -s "$BUILD/r1/parser.dfasm" "$BUILD/r2/parser.dfasm" \
        || fail "the compiler does not compile itself to the same text twice"
    OUT="$BUILD/r2"
else
    [ "$(uname -s)/$(uname -m)" = Darwin/arm64 ] \
        || fail "only macOS (arm64) builds from the C bootstrap: set ALANG_COMPILER and DFVM_AS"
    make -C bootstrap minica_test_build > "$BUILD/bootstrap.log" 2>&1 \
        || fail "the C bootstrap did not build (see $BUILD/bootstrap.log)"
    ./selfhost/tests/run_fixed_point.sh "$BUILD/fp" > "$BUILD/fp.log" 2>&1 \
        || fail "the fixed point failed (see $BUILD/fp.log)"
    build_with "$BUILD/fp/g1/parser" "$BUILD/fp/g1/dfvm-as" "$BUILD/r2" || fail "the build failed"
    OUT="$BUILD/r2"
fi

for p in parser dfvm-as dfvmd; do
    rm -f "$PREFIX/bin/$p"
    cp "$OUT/$p" "$PREFIX/bin/$p" || exit 1
done

cat > "$PREFIX/env.sh" <<EOF
# The alang toolchain (docs/guide/install.sh).  Source it:  . "$PREFIX/env.sh"
export ALANG_HOME="$ROOT"
export ALANG_COMPILER="$PREFIX/bin/parser"
export DFVM_AS="$PREFIX/bin/dfvm-as"
case ":\$PATH:" in
    *":$PREFIX/bin:"*) ;;
    *) export PATH="$PREFIX/bin:\$PATH" ;;
esac
EOF
git -C "$ROOT" log -1 --format='%h %cd %s' --date=short > "$PREFIX/VERSION" 2> /dev/null \
    || echo unknown > "$PREFIX/VERSION"

echo "installed into $PREFIX/bin: parser, dfvm-as, dfvmd ($(cat "$PREFIX/VERSION"))"
echo "use it with:  . \"$PREFIX/env.sh\""
