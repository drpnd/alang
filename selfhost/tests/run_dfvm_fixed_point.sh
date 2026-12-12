#!/bin/bash
# Self-hosting through DFVM: the compiler and the DFVM assembler build
# themselves through DFVM assembly, object files and the system linker.
#
#   C0 = the compiler to start from: L1, which the C bootstrap builds from
#        parser.al (or ALANG_COMPILER)
#   D  = C0 compiles parser.al with --exec         the direct path, to compare
#   A0 = C0 compiles dfvm_as.al with --exec        the first assembler
#
#   generation 1, with C0 and A0, and generation 2, with the compiler and
#   the assembler that generation 1 made:
#       parser.dfasm, dfvm_as.dfasm   compiler --emit-dfvm-asm
#       parser.o, dfvm_as.o           assembler --object
#       parser, dfvm_as               system linker
#       parser.x, dfvm_as.x           assembler --exec (no linker)
#
# Generation 1 is written by programs whose code came from the direct code
# generator, generation 2 by programs whose code came through DFVM.  The
# checks:
#   1. the assembly text and the object files of the two generations are
#      byte-identical;
#   2. the compiler of generation 1 compiles parser.al with --exec to the
#      same bytes as D, so a compiler that came through DFVM behaves like
#      the direct one;
#   3. the assembler runs the compiler's DFVM assembly from memory
#      (dfvm-as parser.dfasm --run ...), with no object file and no linker,
#      and the compiler run that way writes the same bytes as D as well.
#   4. the assembler writes the compiler and itself as executable files
#      (dfvm-as --exec), with no linker.  Those files are byte-identical in
#      the two generations, the compiler from such a file writes the same
#      bytes as D, and the assembler from such a file writes the same
#      object file as before.
# The script also prints the sizes and the self-compile times of the
# compilers.
#
# Usage:
#   ./selfhost/tests/run_dfvm_fixed_point.sh [WORKDIR]   default: /tmp/alang-dfvm-fixed-point
#
# On macOS (arm64) L1 is built with the bootstrap.  On Linux x86-64 set
# ALANG_COMPILER to a compiler that runs there.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$ROOT/selfhost/tests/common.sh"

WORK="${1:-/tmp/alang-dfvm-fixed-point}"
HOST="$(uname -s)/$(uname -m)"

# The options that make the compiler write for this machine.
case "$HOST" in
    Darwin/arm64) TARGET_FLAGS="" ;;
    Linux/x86_64) TARGET_FLAGS="--target=linux --x86-64" ;;
    *)
        echo "SKIP: the compiler's own runtime exists for macOS/arm64 and Linux/x86_64 (found $HOST)"
        exit 0
        ;;
esac

mkdir -p "$WORK"
rm -rf "$WORK/g1" "$WORK/g2" "$WORK/D" "$WORK/D2" "$WORK/D3" "$WORK/D4" "$WORK/A0"
mkdir "$WORK/g1" "$WORK/g2"

if [ -n "${ALANG_COMPILER:-}" ]; then
    C0="$ALANG_COMPILER"
elif [ "$HOST" = "Darwin/arm64" ]; then
    if ! ensure_l1 "$WORK/L1"; then
        echo "FAIL: could not build L1 with the bootstrap compiler"
        exit 1
    fi
    C0="$WORK/L1"
else
    echo "SKIP: set ALANG_COMPILER to a compiler that runs on this machine (L1 is built for macOS only)"
    exit 0
fi

fail() {
    echo "FAIL: $1"
    if [ -n "${2:-}" ] && [ -f "$2" ]; then
        tail -c 600 "$2"
        echo ""
    fi
    exit 1
}

sha() {
    if command -v shasum > /dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        sha256sum "$1" | awk '{print $1}'
    fi
}

size_of() {
    wc -c < "$1" | tr -d ' '
}

# link EXE OBJECT
link() {
    if [ "$HOST" = "Darwin/arm64" ]; then
        ld -arch arm64 -platform_version macos 14.0 14.0 -o "$1" "$2" \
            -l System -syslibroot "$ALANG_SDK" -e _main
    else
        ld -o "$1" "$2"
    fi
}

# seconds COMMAND...   the wall-clock time of the command, on stdout
seconds() {
    local TIMEFORMAT=%R
    { time "$@" > /dev/null 2>&1; } 2>&1
}

# The direct path.
"$C0" "$ROOT/selfhost/parser.al" "$WORK/D" --exec $TARGET_FLAGS > "$WORK/D.log" 2>&1
[ -x "$WORK/D" ] || fail "the starting compiler did not write the direct compiler" "$WORK/D.log"
"$C0" "$ROOT/selfhost/dfvm_as.al" "$WORK/A0" --exec $TARGET_FLAGS > "$WORK/A0.log" 2>&1
[ -x "$WORK/A0" ] || fail "the starting compiler did not write the first assembler" "$WORK/A0.log"

# generation N COMPILER ASSEMBLER
generation() {
    local dir="$WORK/g$1" compiler="$2" assembler="$3" prog
    for prog in parser dfvm_as; do
        "$compiler" "$ROOT/selfhost/$prog.al" "$dir/$prog.dfasm" --emit-dfvm-asm $TARGET_FLAGS \
            > "$dir/$prog.compile.log" 2>&1 \
            || fail "generation $1: no DFVM assembly for $prog.al" "$dir/$prog.compile.log"
        "$assembler" "$dir/$prog.dfasm" "$dir/$prog.o" --object > "$dir/$prog.as.log" 2>&1 \
            || fail "generation $1: the assembler rejected $prog.dfasm" "$dir/$prog.as.log"
        link "$dir/$prog" "$dir/$prog.o" > "$dir/$prog.ld.log" 2>&1 \
            || fail "generation $1: the linker rejected $prog.o" "$dir/$prog.ld.log"
        "$assembler" "$dir/$prog.dfasm" "$dir/$prog.x" --exec > "$dir/$prog.exec.log" 2>&1 \
            || fail "generation $1: the assembler wrote no executable file for $prog.dfasm" "$dir/$prog.exec.log"
    done
}

generation 1 "$C0" "$WORK/A0"
generation 2 "$WORK/g1/parser" "$WORK/g1/dfvm_as"

STATUS=0
for f in parser.dfasm dfvm_as.dfasm parser.o dfvm_as.o; do
    if ! cmp -s "$WORK/g1/$f" "$WORK/g2/$f"; then
        echo "FAIL: $f differs between generation 1 and generation 2"
        STATUS=1
    fi
done
if [ $STATUS -eq 0 ]; then
    echo "PASS: DFVM fixed point, assembly and objects of generations 1 and 2 are identical"
    echo "  parser.o   $(size_of "$WORK/g1/parser.o") bytes  sha256 $(sha "$WORK/g1/parser.o")"
    echo "  dfvm_as.o  $(size_of "$WORK/g1/dfvm_as.o") bytes  sha256 $(sha "$WORK/g1/dfvm_as.o")"
fi

# The compiler that came through DFVM against the direct one.  Each is
# run once before it is timed: the first start of a new program takes
# longer on macOS, which checks its signature then.
"$WORK/D" "$ROOT/selfhost/parser.al" "$WORK/D3" --exec $TARGET_FLAGS > /dev/null 2>&1
"$WORK/g1/parser" "$ROOT/selfhost/parser.al" "$WORK/D2" --exec $TARGET_FLAGS > /dev/null 2>&1
T_DIRECT=$(seconds "$WORK/D" "$ROOT/selfhost/parser.al" "$WORK/D3" --exec $TARGET_FLAGS)
T_DFVM=$(seconds "$WORK/g1/parser" "$ROOT/selfhost/parser.al" "$WORK/D2" --exec $TARGET_FLAGS)
if [ -f "$WORK/D2" ] && cmp -s "$WORK/D" "$WORK/D2"; then
    echo "PASS: the compiler built through DFVM writes the same compiler as the direct one ($(size_of "$WORK/D") bytes)"
else
    echo "FAIL: the compiler built through DFVM does not reproduce the direct compiler"
    STATUS=1
fi

# The compiler run from memory: the assembler translates parser.dfasm and
# runs it at once.  The time includes the translation.
rm -f "$WORK/D4"
"$WORK/g1/dfvm_as" "$WORK/g1/parser.dfasm" --run "$ROOT/selfhost/parser.al" "$WORK/D4" --exec $TARGET_FLAGS \
    > "$WORK/D4.log" 2>&1
T_MEMORY=$(seconds "$WORK/g1/dfvm_as" "$WORK/g1/parser.dfasm" --run "$ROOT/selfhost/parser.al" "$WORK/D4" --exec $TARGET_FLAGS)
if [ -f "$WORK/D4" ] && cmp -s "$WORK/D" "$WORK/D4"; then
    echo "PASS: the compiler run from memory (dfvm-as --run) writes the same compiler"
else
    echo "FAIL: the compiler run from memory does not reproduce the direct compiler"
    if [ -f "$WORK/D4.log" ]; then
        tail -c 600 "$WORK/D4.log"
        echo ""
    fi
    STATUS=1
fi
# The executable files that the assembler writes itself, with no linker.
rm -f "$WORK/D5" "$WORK/g1/parser.x.o"
EXEC_OK=1
for f in parser.x dfvm_as.x; do
    if ! cmp -s "$WORK/g1/$f" "$WORK/g2/$f"; then
        echo "FAIL: $f differs between generation 1 and generation 2"
        EXEC_OK=0
    fi
done
"$WORK/g1/parser.x" "$ROOT/selfhost/parser.al" "$WORK/D5" --exec $TARGET_FLAGS > "$WORK/D5.log" 2>&1
T_EXEC=$(seconds "$WORK/g1/parser.x" "$ROOT/selfhost/parser.al" "$WORK/D5" --exec $TARGET_FLAGS)
if ! [ -f "$WORK/D5" ] || ! cmp -s "$WORK/D" "$WORK/D5"; then
    echo "FAIL: the compiler from an executable file of the assembler does not reproduce the direct compiler"
    EXEC_OK=0
fi
"$WORK/g1/dfvm_as.x" "$WORK/g1/parser.dfasm" "$WORK/g1/parser.x.o" --object > "$WORK/g1/parser.x.as.log" 2>&1
if ! cmp -s "$WORK/g1/parser.o" "$WORK/g1/parser.x.o"; then
    echo "FAIL: the assembler from an executable file of the assembler writes another parser.o"
    EXEC_OK=0
fi
if [ "$HOST" = "Darwin/arm64" ] && command -v codesign > /dev/null 2>&1; then
    for f in parser.x dfvm_as.x; do
        if ! codesign --verify --strict "$WORK/g1/$f" > "$WORK/g1/$f.codesign.log" 2>&1; then
            echo "FAIL: codesign does not accept $f"
            EXEC_OK=0
        fi
    done
fi
if [ $EXEC_OK -eq 1 ]; then
    echo "PASS: executable files written by the assembler (--exec, no linker) are identical in both generations and work like the linked ones"
    echo "  parser.x   $(size_of "$WORK/g1/parser.x") bytes  sha256 $(sha "$WORK/g1/parser.x")"
    echo "  dfvm_as.x  $(size_of "$WORK/g1/dfvm_as.x") bytes  sha256 $(sha "$WORK/g1/dfvm_as.x")"
else
    STATUS=1
fi
echo "  compiler, direct code:      $(size_of "$WORK/D") bytes, compiles itself in ${T_DIRECT}s"
echo "  compiler, --exec of dfvm-as: $(size_of "$WORK/g1/parser.x") bytes, compiles itself in ${T_EXEC}s"
echo "  compiler, through DFVM:     $(size_of "$WORK/g1/parser") bytes, compiles itself in ${T_DFVM}s"
echo "  compiler, run from memory:  no file, translated and run in ${T_MEMORY}s"
exit $STATUS
