#!/bin/bash
# The seed: the compiler and the DFVM assembler that build the compiler and
# the assembler of this checkout.
#
# The compiler (parser.al) and the assembler (dfvm_as.al) are written in
# alang, so a compiler and an assembler have to be there before them.
# Those are the seed: the programs of the commit that selfhost/SEED names,
# a tag.  The seed of that commit is named in its own selfhost/SEED, and so
# on back to the tag c-bootstrap, the last commit with the C bootstrap:
# there a C compiler, yacc and flex build the first compiler and assembler
# (macOS on arm64 only).  A commit is built by its own fixed point
# (selfhost/tests/run_fixed_point.sh), which also checks it, and the seed
# is the compiler and the assembler of its third generation.
#
# Usage:
#   selfhost/seed.sh                     the seed for this machine
#   selfhost/seed.sh --target=linux --x86-64
#                                        the seed for another system,
#                                        written by this machine's seed
#
# Prints the directory that holds the seed: parser and dfvm-as, and their
# DFVM assembly parser.dfasm and dfvm_as.dfasm.  The seed is built once and
# kept in $ALANG_SEED_DIR (default ~/.cache/alang/seed), in a directory
# for the tag and the system, such as c-bootstrap/Darwin-arm64.  Where the
# seed cannot be built (Linux, FreeBSD), copy the directory that
# seed.sh --target=... wrote on a Mac to the same place there:
#   c-bootstrap/Linux-x86_64     --target=linux --x86-64
#   c-bootstrap/Linux-aarch64    --target=linux --aarch64
#   c-bootstrap/FreeBSD-amd64    --target=freebsd --x86-64
#   c-bootstrap/FreeBSD-arm64    --target=freebsd --aarch64
#
# Environment:
#   ALANG_SEED_DIR   where seeds are kept
#   ALANG_SEED_GIT   the git repository that has the tags (default: the
#                    one of this checkout); set by this script for the
#                    commits it builds, which are not repositories

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SEED_DIR="${ALANG_SEED_DIR:-$HOME/.cache/alang/seed}"
GIT_DIR_OF_TAGS="${ALANG_SEED_GIT:-$ROOT}"

fail() {
    echo "seed.sh: $1" >&2
    exit 1
}

[ -f "$ROOT/selfhost/SEED" ] || fail "no selfhost/SEED in $ROOT"
REF="$(tr -d ' \n' < "$ROOT/selfhost/SEED")"
[ -n "$REF" ] || fail "selfhost/SEED is empty"

# system_name [OPTIONS]
# The name of this system, as uname gives it, or of the system that the
# assembler options name.
system_name() {
    if [ $# -eq 0 ]; then
        echo "$(uname -s)-$(uname -m)"
        return 0
    fi
    local os="" cpu="" arg
    for arg in "$@"; do
        case "$arg" in
            --target=macos) os=Darwin ;;
            --target=linux) os=Linux ;;
            --target=freebsd) os=FreeBSD ;;
            --aarch64) cpu=aarch64 ;;
            --x86-64) cpu=x86-64 ;;
            *) return 1 ;;
        esac
    done
    [ -n "$os" ] || return 1
    case "$os/$cpu" in
        Darwin/|Darwin/aarch64) echo "Darwin-arm64" ;;
        Linux/|Linux/x86-64) echo "Linux-x86_64" ;;
        Linux/aarch64) echo "Linux-aarch64" ;;
        FreeBSD/|FreeBSD/x86-64) echo "FreeBSD-amd64" ;;
        FreeBSD/aarch64) echo "FreeBSD-arm64" ;;
        *) return 1 ;;
    esac
}

# have_seed DIR
have_seed() {
    [ -x "$1/parser" ] && [ -x "$1/dfvm-as" ] \
        && [ -s "$1/parser.dfasm" ] && [ -s "$1/dfvm_as.dfasm" ]
}

# build_seed DIR
# Builds the commit of $REF in a new directory with its own fixed point
# and keeps the compiler and the assembler of its third generation in DIR.
build_seed() {
    local dir="$1" work
    git -C "$GIT_DIR_OF_TAGS" rev-parse -q --verify "$REF^{commit}" > /dev/null \
        || fail "the tag $REF is not in $GIT_DIR_OF_TAGS (git fetch --tags)"
    work="$(mktemp -d "${TMPDIR:-/tmp}/alang-seed.XXXXXX")" || fail "no directory for the build"
    echo "seed.sh: building the seed $REF in $work" >&2
    mkdir "$work/src"
    git -C "$GIT_DIR_OF_TAGS" archive "$REF" | tar -x -C "$work/src" \
        || fail "could not take $REF out of $GIT_DIR_OF_TAGS"
    # The commit's own scripts build it: from its seed, or from C.  They
    # must not take a compiler or an assembler of this checkout.
    ( unset ALANG_COMPILER DFVM_AS
      export ALANG_SEED_DIR="$SEED_DIR" ALANG_SEED_GIT="$GIT_DIR_OF_TAGS"
      bash "$work/src/selfhost/tests/run_fixed_point.sh" "$work/fp" ) > "$work/fp.log" 2>&1
    if ! grep -q '^PASS: fixed point' "$work/fp.log" || grep -q '^FAIL\|^SKIP' "$work/fp.log"; then
        fail "the fixed point of $REF did not pass (see $work/fp.log)"
    fi
    mkdir -p "$dir.new.$$" || fail "cannot write $dir"
    cp "$work/fp/g3/parser" "$work/fp/g3/dfvm-as" "$work/fp/g3/parser.dfasm" \
        "$work/fp/g3/dfvm_as.dfasm" "$dir.new.$$/" || fail "cannot write $dir"
    rm -rf "$dir"
    mv "$dir.new.$$" "$dir" || fail "cannot write $dir"
    rm -rf "$work"
}

HOST_DIR="$SEED_DIR/$REF/$(system_name)"
if ! have_seed "$HOST_DIR"; then
    case "$(system_name)" in
        Darwin-arm64) build_seed "$HOST_DIR" ;;
        Linux-x86_64) HINT="--target=linux --x86-64" ;;
        Linux-aarch64) HINT="--target=linux --aarch64" ;;
        FreeBSD-amd64) HINT="--target=freebsd --x86-64" ;;
        FreeBSD-arm64) HINT="--target=freebsd --aarch64" ;;
        *) HINT="--target=..." ;;
    esac
    have_seed "$HOST_DIR" \
        || fail "no seed in $HOST_DIR: write one on a Mac with selfhost/seed.sh $HINT and copy it there, or set ALANG_COMPILER and DFVM_AS"
fi

if [ $# -eq 0 ]; then
    echo "$HOST_DIR"
    exit 0
fi

NAME="$(system_name "$@")" || fail "unknown system: $*"
OUT="$SEED_DIR/$REF/$NAME"
if [ "$OUT" != "$HOST_DIR" ]; then
    mkdir -p "$OUT.new.$$" || fail "cannot write $OUT"
    "$HOST_DIR/dfvm-as" "$HOST_DIR/parser.dfasm" "$OUT.new.$$/parser" --exec "$@" > /dev/null 2>&1 \
        && "$HOST_DIR/dfvm-as" "$HOST_DIR/dfvm_as.dfasm" "$OUT.new.$$/dfvm-as" --exec "$@" > /dev/null 2>&1 \
        || fail "the seed's assembler could not write the seed for $NAME"
    cp "$HOST_DIR/parser.dfasm" "$HOST_DIR/dfvm_as.dfasm" "$OUT.new.$$/" || fail "cannot write $OUT"
    rm -rf "$OUT"
    mv "$OUT.new.$$" "$OUT" || fail "cannot write $OUT"
fi
echo "$OUT"
