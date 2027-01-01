#!/bin/bash
# Build the alang toolchain and install it into a folder of its own.
#
#   bash docs/guide/install.sh [PREFIX]                 (PREFIX: ~/.alang)
#   bash docs/guide/install.sh PREFIX --target=linux --x86-64
#
# PREFIX/bin gets the compiler (parser), the DFVM assembler (dfvm-as),
# the daemon (dfvmd), the control plane of an overlay network of daemons
# (dfvm-control), the tool of the store of objects (dfvm-store,
# lib/store.al) and the prover of contracts (alang-verify, a script
# that needs Z3), on a Mac with macFUSE or FUSE-T also the relay of
# lib/fuse.al (alang-fuse-relay), and PREFIX/env.sh the variables that the guide, the
# scripts of the repository and a new project use:
#
#   ALANG_HOME      this repository (the libraries are in ALANG_HOME/lib)
#   ALANG_COMPILER  PREFIX/bin/parser
#   DFVM_AS         PREFIX/bin/dfvm-as
#   PATH            PREFIX/bin first
#
# The first compiler and assembler come from the seed (selfhost/seed.sh),
# and selfhost/tests/run_fixed_point.sh checks the fixed point on the way.
# On macOS (arm64) the seed is built the first time from the C bootstrap at
# the tag c-bootstrap (it needs cc, yacc, flex and the system linker: the
# Command Line Tools).  On Linux and FreeBSD it is downloaded the first
# time from the release of the tag and checked against
# selfhost/SEED.sha256.  Without a network, copy a seed there that a Mac
# wrote, or give the script a compiler and an assembler that run here, in
# ALANG_COMPILER and DFVM_AS, for example ones that a Mac wrote with
#
#   bash docs/guide/install.sh OUT --target=linux --x86-64
#
# With --target=... (and --aarch64 or --x86-64) it writes the
# programs for that system instead, with the tools of this machine.  Copy
# OUT/bin to the other machine and run this script there with
# ALANG_COMPILER=OUT/bin/parser DFVM_AS=OUT/bin/dfvm-as.
#
# PREFIX/VERSION names the commit of the repository the tools come from,
# PREFIX/SOURCE the size of the compiler's source and a checksum of the
# sources of the tools: env.sh says when the sources in the repository are
# others now, and so does the compiler after a syntax error.  PREFIX/doc
# has the guide and the manual as HTML pages
# (docs/guide/make_html.py; it needs python3, and is left out without it).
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
# Compile parser.al, dfvm_as.al, dfvmd.al, control.al and store.al with
# COMPILER and assemble them with ASSEMBLER into DIR.
build_with() {
    local c="$1" a="$2" dir="$3"
    shift 3
    mkdir -p "$dir" || return 1
    for part in selfhost/parser.al:parser selfhost/dfvm_as.al:dfvm-as dfvm/daemon/dfvmd.al:dfvmd dfvm/control/control.al:dfvm-control dfvm/store/store.al:dfvm-store; do
        local src="${part%:*}" name="${part#*:}"
        "$c" "$src" "$dir/$name.dfasm" > "$dir/$name.log" 2>&1 \
            || { cat "$dir/$name.log" >&2; return 1; }
        rm -f "$dir/$name"
        "$a" "$dir/$name.dfasm" "$dir/$name" --exec "$@" >> "$dir/$name.log" 2>&1 \
            || { cat "$dir/$name.log" >&2; return 1; }
    done
}

# fixed_point
# The compiler and the assembler of this source, built by the seed, in
# $BUILD/fp/g1 (selfhost/tests/run_fixed_point.sh, which checks them).
fixed_point() {
    ./selfhost/tests/run_fixed_point.sh "$BUILD/fp" > "$BUILD/fp.log" 2>&1 \
        || fail "the fixed point failed (see $BUILD/fp.log)"
    if ! grep -q '^PASS: fixed point' "$BUILD/fp.log"; then
        # seed.sh's lines say why there is no seed (run_fixed_point.sh)
        grep '^seed.sh:' "$BUILD/fp.log" >&2
        fail "no seed for this machine (selfhost/seed.sh): copy one here or set ALANG_COMPILER and DFVM_AS"
    fi
}

if [ ${#TARGET[@]} -gt 0 ]; then
    # tools for another system, written by the tools of this one
    C="${ALANG_COMPILER:-}"
    A="${DFVM_AS:-}"
    if [ -z "$C" ] || [ -z "$A" ]; then
        fixed_point
        C="$BUILD/fp/g1/parser"
        A="$BUILD/fp/g1/dfvm-as"
    fi
    build_with "$C" "$A" "$BUILD/cross" "${TARGET[@]}" || fail "the build failed"
    for p in parser dfvm-as dfvmd dfvm-control dfvm-store; do
        cp "$BUILD/cross/$p" "$PREFIX/bin/$p" || exit 1
    done
    echo "$PREFIX/bin: parser, dfvm-as, dfvmd, dfvm-control and dfvm-store for ${TARGET[*]}"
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
    fixed_point
    build_with "$BUILD/fp/g1/parser" "$BUILD/fp/g1/dfvm-as" "$BUILD/r2" || fail "the build failed"
    OUT="$BUILD/r2"
fi

for p in parser dfvm-as dfvmd dfvm-control dfvm-store; do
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
# the tools are those of the sources in ALANG_HOME, or say so (the files
# in the order of LC_ALL=C, whatever the language of the shell)
if [ -r "$PREFIX/SOURCE" ] && [ "\$(LC_ALL=C sh -c 'cat "\$1/selfhost/parser.al" "\$1"/selfhost/parser/*.al "\$1/selfhost/dfvm_as.al" "\$1"/selfhost/dfvm_as/*.al "\$1"/dfvm/daemon/*.al 2> /dev/null | cksum' sh "$ROOT")" != "\$(sed -n 2p "$PREFIX/SOURCE")" ]; then
    echo "alang: the tools in $PREFIX/bin are older than the sources in $ROOT (\$(cat "$PREFIX/VERSION" 2> /dev/null)): run $ROOT/docs/guide/install.sh again" >&2
fi
EOF
git -C "$ROOT" log -1 --format='%h %cd %s' --date=short > "$PREFIX/VERSION" 2> /dev/null \
    || echo unknown > "$PREFIX/VERSION"
# what the tools were built from: the size of the compiler's source (the
# compiler compares it after a syntax error) and the checksums of the
# sources of the three tools (env.sh compares them), of the files in the
# order of LC_ALL=C: the order of the names of a pattern follows the
# language of the shell, and so would the sum
{
    cat "$ROOT/selfhost/parser.al" "$ROOT"/selfhost/parser/*.al | wc -c | tr -d ' '
    LC_ALL=C sh -c 'cat "$1/selfhost/parser.al" "$1"/selfhost/parser/*.al "$1/selfhost/dfvm_as.al" "$1"/selfhost/dfvm_as/*.al "$1"/dfvm/daemon/*.al | cksum' sh "$ROOT"
} > "$PREFIX/SOURCE"

# the guide and the manual as HTML pages
if command -v python3 > /dev/null 2>&1 \
    && python3 "$ROOT/docs/guide/make_html.py" "$PREFIX/doc" > "$BUILD/doc.log" 2>&1; then
    echo "the guide: $PREFIX/doc/index.html"
else
    echo "install.sh: the HTML pages of the guide were not written (python3; see $BUILD/doc.log)" >&2
fi

cp "$ROOT/tools/verify/alang-verify" "$PREFIX/bin/alang-verify" || exit 1
# on a Mac with macFUSE or FUSE-T: the relay by which file systems of
# lib/fuse.al mount (tools/fuse/build.sh)
if [ "$(uname -s)" = Darwin ] && [ -f /usr/local/include/fuse/fuse.h ]; then
    if bash "$ROOT/tools/fuse/build.sh" "$PREFIX/bin" > "$BUILD/fuse.log" 2>&1; then
        echo "file systems in user space: $PREFIX/bin/alang-fuse-relay"
    else
        echo "install.sh: alang-fuse-relay was not built (see $BUILD/fuse.log)" >&2
    fi
fi
echo "installed into $PREFIX/bin: parser, dfvm-as, dfvmd, dfvm-control, dfvm-store, alang-verify ($(cat "$PREFIX/VERSION"))"
echo "use it with:  . \"$PREFIX/env.sh\""
