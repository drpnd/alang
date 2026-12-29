#!/bin/bash
# Build a program that imports lib/mlx.al: arrays of MLX on Apple's GPU.
#
#   bash tools/mlx/build.sh PROGRAM.al OUT
#   bash tools/mlx/build.sh --find        (the folder of MLX, or status 1)
#   bash tools/mlx/build.sh --daemon DIR  (MLX for dfvmd --mlx DIR)
#
# The program is compiled with the self-hosting compiler from the top of
# the repository (where its imports are; ALANG_HOME when it is set),
# assembled as an object file that calls the C library (--libc: the extern
# fn of lib/mlx.al are functions of C), and linked by clang++ with
# tools/mlx/alang_mlx.cpp and MLX's libmlx.dylib, whose folder the program
# finds again when it runs (rpath).  The object of alang_mlx.cpp is kept
# next to OUT (OUT.mlx.o) and made again when the source or libmlx.dylib
# is newer.
#
# MLX is a folder with include/mlx/mlx.h and lib/libmlx.dylib (and
# mlx.metallib next to it): MLX_PREFIX when it is set, else the first of
# ~/.alang/mlx (where tools/mlx/install.sh builds MLX from its source),
# /opt/homebrew (brew install mlx), /opt/local (sudo port install mlx)
# and /usr/local that has them.  No Python is needed, to build or to run.
# ALANG_COMPILER and DFVM_AS name the two tools of alang; without them
# the script builds them with the seed (selfhost/seed.sh).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${ALANG_HOME:-$(cd "$HERE/../.." && pwd)}"

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

# MLX: its headers and its library
find_mlx() {
    [ "$(uname -s)" = Darwin ] || return 1
    MLX="${MLX_PREFIX:-}"
    if [ -z "$MLX" ]; then
        for p in "$HOME/.alang/mlx" /opt/homebrew /opt/local /usr/local; do
            if [ -f "$p/include/mlx/mlx.h" ] && [ -f "$p/lib/libmlx.dylib" ]; then
                MLX="$p"
                break
            fi
        done
    fi
    [ -n "$MLX" ] && [ -f "$MLX/include/mlx/mlx.h" ] && [ -f "$MLX/lib/libmlx.dylib" ]
}

if [ "${1:-}" = "--find" ]; then
    find_mlx || exit 1
    echo "$MLX"
    exit 0
fi

# --daemon DIR: the folder that dfvmd --mlx DIR translates programs with
# whose extern fns need MLX (dfvm/daemon/DAEMON.md, "Hosts that fit"):
# the object of the bridge, and DIR/link DFASM OUT DFVM_AS, which
# assembles the DFVM assembly as an object file for the C library and
# links it as this script does.  The daemon then has the word mlx.
if [ "${1:-}" = "--daemon" ]; then
    [ $# -eq 2 ] || fail "usage: tools/mlx/build.sh --daemon DIR"
    [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || fail "MLX on the GPU is for macOS on Apple silicon"
    find_mlx || fail "no MLX (bash tools/mlx/install.sh builds it into ~/.alang/mlx; or MLX_PREFIX)"
    # the daemon runs link with an empty environment: whole paths
    CXX="${CXX:-$(xcrun -f clang++)}" || fail "no clang++ (xcode-select --install)"
    SDK="$(xcrun --show-sdk-path)" || fail "no SDK (xcode-select --install)"
    mkdir -p "$2" || fail "cannot make $2"
    DIR="$(cd "$2" && pwd)"
    $CXX -O2 -std=c++20 -isysroot "$SDK" -I"$MLX/include" -c "$HERE/alang_mlx.cpp" -o "$DIR/alang_mlx.o" \
        || fail "alang_mlx.cpp did not compile"
    {
        echo '#!/bin/bash'
        echo '# made by tools/mlx/build.sh --daemon: link DFASM OUT DFVM_AS'
        echo 'set -uo pipefail'
        printf 'MLX=%q\nCXX=%q\nSDK=%q\n' "$MLX" "$CXX" "$SDK"
        echo 'HERE="$(cd "$(dirname "$0")" && pwd)"'
        echo '"$3" "$1" "$2.o" --object --libc || exit 1'
        echo '"$CXX" -isysroot "$SDK" -o "$2" "$2.o" "$HERE/alang_mlx.o" -L"$MLX/lib" -lmlx -Wl,-rpath,"$MLX/lib" 2>&1 | { /usr/bin/grep -v "no platform load command" || true; }'
        echo '/bin/rm -f "$2.o"'
        echo '[ -x "$2" ]'
    } > "$DIR/link" || fail "cannot write $DIR/link"
    chmod 755 "$DIR/link"
    echo "$DIR"
    exit 0
fi
[ $# -eq 2 ] || fail "usage: tools/mlx/build.sh PROGRAM.al OUT"
[ "$(uname -s)" = Darwin ] || fail "MLX on the GPU is for macOS (Apple silicon)"
PROG="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
[ -f "$PROG" ] || fail "no $1"
OUT="$2"
mkdir -p "$(dirname "$OUT")" || fail "cannot make the folder of $OUT"
OUT="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"

find_mlx || fail "no MLX (bash tools/mlx/install.sh builds it into ~/.alang/mlx; or MLX_PREFIX)"

CXX="${CXX:-xcrun clang++}"
SDK="$(xcrun --show-sdk-path)" || fail "no SDK (xcode-select --install)"

# the bridge, once
BRIDGE="$OUT.mlx.o"
if [ ! -f "$BRIDGE" ] || [ "$HERE/alang_mlx.cpp" -nt "$BRIDGE" ] \
    || [ "$MLX/lib/libmlx.dylib" -nt "$BRIDGE" ]; then
    $CXX -O2 -std=c++20 -isysroot "$SDK" -I"$MLX/include" -c "$HERE/alang_mlx.cpp" -o "$BRIDGE" \
        || fail "alang_mlx.cpp did not compile"
fi

# the program
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
if [ -z "${ALANG_COMPILER:-}" ] || [ -z "${DFVM_AS:-}" ]; then
    . "$ROOT/selfhost/tests/common.sh"
    use_compiler || fail "could not build the compiler (set ALANG_COMPILER)"
    use_dfvm_as "$WORK" || fail "could not build the DFVM assembler (set DFVM_AS)"
    case "$COMPILER" in
        /*) ;;
        *) COMPILER="$PWD/$COMPILER" ;;
    esac
else
    COMPILER="$ALANG_COMPILER"
    DFVM_AS="$DFVM_AS"
fi
if ! (cd "$ROOT" && "$COMPILER" "$PROG" "$WORK/prog.dfasm") > "$WORK/log" 2>&1 \
    || [ ! -s "$WORK/prog.dfasm" ]; then
    cat "$WORK/log" >&2
    fail "the compiler failed"
fi
cat "$WORK/log" >&2
"$DFVM_AS" "$WORK/prog.dfasm" "$WORK/prog.o" --object --libc > "$WORK/log" 2>&1 || {
    cat "$WORK/log" >&2
    fail "the DFVM assembler failed"
}
rm -f "$OUT"
# the assembler's objects name no platform; the linker says so and goes on
$CXX -isysroot "$SDK" -o "$OUT" "$WORK/prog.o" "$BRIDGE" -L"$MLX/lib" -lmlx -Wl,-rpath,"$MLX/lib" 2>&1 \
    | { grep -v "no platform load command" || true; }
[ -x "$OUT" ] || fail "$OUT did not link"
