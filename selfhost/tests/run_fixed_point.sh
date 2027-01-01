#!/bin/bash
# Self-hosting fixed point: the compiler and the DFVM assembler build
# themselves, and what they build does not change from one generation to
# the next.
#
#   L1 = the seed builds parser.al     (selfhost/seed.sh: the compiler
#   A1 = the seed builds dfvm_as.al     and the assembler of the commit
#                                       that selfhost/SEED names)
#        (or ALANG_COMPILER and DFVM_AS: a compiler and an assembler of
#        this source to start from)
#
#   generation 1 is written by L1 and A1, generation 2 by the two programs
#   of generation 1, generation 3 by those of generation 2:
#       parser.dfasm, dfvm_as.dfasm   compiler: DFVM assembly
#       parser, dfvm-as               assembler --exec: the programs, with
#                                     no linker
#
# The checks:
#   1. The DFVM assembly and the programs of the three generations are
#      byte-identical.  Generation 1 comes from L1 and A1, whose machine
#      code the seed wrote, the others from programs that this source
#      wrote, so the seed-built programs and the self-built ones write the
#      same bytes.
#   2. Through object files: the assembler writes parser.o and dfvm_as.o
#      (--object), the system linker links them, and the linked compiler
#      and assembler write the same DFVM assembly and the same program as
#      before.  The object files of generations 1 and 2 are identical.
#   3. From memory: the assembler runs the compiler's DFVM assembly at once
#      (dfvm-as parser.dfasm --run ...), with no file and no linker, and
#      the compiler run that way writes the same DFVM assembly.
#   4. On macOS, codesign accepts the signatures of the programs.
# The script also prints sizes, hashes and the self-compile times.
#
# Usage:
#   ./selfhost/tests/run_fixed_point.sh [WORKDIR]     default: /tmp/alang-fixed-point
#
# On macOS (arm64) the seed is built when it is missing (from the C
# bootstrap at the tag c-bootstrap, once).  On Linux x86-64 and on FreeBSD
# (x86-64 and aarch64) it is downloaded once from the release of the tag
# and checked against selfhost/SEED.sha256 (selfhost/seed.sh); a seed that
# selfhost/seed.sh --target=... wrote on a Mac may be copied there instead,
# or ALANG_COMPILER and DFVM_AS set to programs that run there, such as a
# compiler and an assembler that dfvm-as wrote on another machine with
# --target.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$ROOT/selfhost/tests/common.sh"

WORK="${1:-/tmp/alang-fixed-point}"
HOST="$(uname -s)/$(uname -m)"

case "$HOST" in
    Darwin/arm64|Linux/x86_64|FreeBSD/amd64|FreeBSD/arm64) ;;
    *)
        echo "SKIP: this script knows macOS/arm64, Linux/x86_64, FreeBSD/amd64 and FreeBSD/arm64 (found $HOST)"
        exit 0
        ;;
esac

mkdir -p "$WORK"
rm -rf "$WORK/g1" "$WORK/g2" "$WORK/g3" "$WORK/ld" "$WORK/run"
mkdir "$WORK/g1" "$WORK/g2" "$WORK/g3" "$WORK/ld" "$WORK/run"

fail() {
    echo "FAIL: $1"
    if [ -n "${2:-}" ] && [ -f "$2" ]; then
        tail -c 600 "$2"
        echo ""
    fi
    exit 1
}

if [ -n "${ALANG_COMPILER:-}" ] && [ -n "${DFVM_AS:-}" ]; then
    C1="$ALANG_COMPILER"
    A1="$DFVM_AS"
elif [ "$HOST" = "Darwin/arm64" ] || bash "$ROOT/selfhost/seed.sh" > /dev/null 2> "$WORK/seed.log"; then
    # what seed.sh did, such as a download
    [ -s "$WORK/seed.log" ] && cat "$WORK/seed.log"
    rm -f "$WORK/L1" "$WORK/A1"
    ensure_l1 "$WORK/L1" || fail "could not build L1 with the seed" "$WORK/L1.log"
    ensure_a1 "$WORK/A1" || fail "could not build A1 with the seed" "$WORK/A1.log"
    echo "seed: $(tr -d ' \n' < "$ROOT/selfhost/SEED") ($(dirname "$SEED_C"))"
    C1="$WORK/L1"
    A1="$WORK/A1"
else
    cat "$WORK/seed.log"
    echo "SKIP: no seed for this machine (selfhost/seed.sh, above); copy one here or set ALANG_COMPILER and DFVM_AS to a compiler and an assembler that run on this machine"
    exit 0
fi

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

# seconds COMMAND...   the wall-clock time of the command, on stdout
seconds() {
    local TIMEFORMAT=%R
    { time "$@" > /dev/null 2>&1; } 2>&1
}

# generation N COMPILER ASSEMBLER
generation() {
    local dir="$WORK/g$1" compiler="$2" assembler="$3" prog exe
    for prog in parser dfvm_as; do
        exe="$dir/parser"
        [ "$prog" = "dfvm_as" ] && exe="$dir/dfvm-as"
        "$compiler" "$ROOT/selfhost/$prog.al" "$dir/$prog.dfasm" \
            > "$dir/$prog.compile.log" 2>&1 \
            || fail "generation $1: no DFVM assembly for $prog.al" "$dir/$prog.compile.log"
        "$assembler" "$dir/$prog.dfasm" "$exe" --exec $TARGET_FLAGS > "$dir/$prog.as.log" 2>&1 \
            || fail "generation $1: the assembler wrote no program for $prog.dfasm" "$dir/$prog.as.log"
        [ -x "$exe" ] || fail "generation $1: $exe is not an executable file" "$dir/$prog.as.log"
    done
}

generation 1 "$C1" "$A1"
generation 2 "$WORK/g1/parser" "$WORK/g1/dfvm-as"
generation 3 "$WORK/g2/parser" "$WORK/g2/dfvm-as"

STATUS=0
for f in parser.dfasm dfvm_as.dfasm parser dfvm-as; do
    if ! cmp -s "$WORK/g1/$f" "$WORK/g2/$f" || ! cmp -s "$WORK/g2/$f" "$WORK/g3/$f"; then
        echo "FAIL: $f differs between the generations"
        STATUS=1
    fi
done
if [ $STATUS -eq 0 ]; then
    echo "PASS: fixed point, the compiler and the assembler of generations 1, 2 and 3 are identical"
    for f in parser.dfasm dfvm_as.dfasm parser dfvm-as; do
        printf '  %-14s %8s bytes  sha256 %s\n' "$f" "$(size_of "$WORK/g1/$f")" "$(sha "$WORK/g1/$f")"
    done
fi

# Through object files and the system linker.
LD_OK=1
for g in 1 2; do
    for prog in parser dfvm_as; do
        "$WORK/g$g/dfvm-as" "$WORK/g$g/$prog.dfasm" "$WORK/ld/$prog.g$g.o" --object $TARGET_FLAGS \
            > "$WORK/ld/$prog.g$g.as.log" 2>&1 \
            || fail "the assembler wrote no object file for $prog.dfasm" "$WORK/ld/$prog.g$g.as.log"
    done
done
for prog in parser dfvm_as; do
    if ! cmp -s "$WORK/ld/$prog.g1.o" "$WORK/ld/$prog.g2.o"; then
        echo "FAIL: $prog.o differs between generation 1 and generation 2"
        LD_OK=0
    fi
    link_object "$WORK/ld/$prog" "$WORK/ld/$prog.g1.o" > "$WORK/ld/$prog.ld.log" 2>&1 \
        || fail "the linker rejected $prog.o" "$WORK/ld/$prog.ld.log"
done
"$WORK/ld/parser" "$ROOT/selfhost/parser.al" "$WORK/ld/parser.dfasm" > "$WORK/ld/parser.compile.log" 2>&1
if ! cmp -s "$WORK/g1/parser.dfasm" "$WORK/ld/parser.dfasm"; then
    echo "FAIL: the linked compiler writes other DFVM assembly for parser.al"
    LD_OK=0
fi
"$WORK/ld/dfvm_as" "$WORK/g1/parser.dfasm" "$WORK/ld/parser.x" --exec $TARGET_FLAGS > "$WORK/ld/parser.x.log" 2>&1
if ! cmp -s "$WORK/g1/parser" "$WORK/ld/parser.x"; then
    echo "FAIL: the linked assembler writes another compiler"
    LD_OK=0
fi
if [ $LD_OK -eq 1 ]; then
    echo "PASS: through object files and the system linker, the compiler and the assembler write the same files"
    printf '  %-14s %8s bytes  sha256 %s\n' "parser.o" "$(size_of "$WORK/ld/parser.g1.o")" "$(sha "$WORK/ld/parser.g1.o")"
    printf '  %-14s %8s bytes  sha256 %s\n' "dfvm_as.o" "$(size_of "$WORK/ld/dfvm_as.g1.o")" "$(sha "$WORK/ld/dfvm_as.g1.o")"
else
    STATUS=1
fi

# The compiler run from memory: the assembler translates parser.dfasm and
# runs it at once.
"$WORK/g1/dfvm-as" "$WORK/g1/parser.dfasm" --run "$ROOT/selfhost/parser.al" "$WORK/run/parser.dfasm" \
    > "$WORK/run/parser.log" 2>&1
if [ -f "$WORK/run/parser.dfasm" ] && cmp -s "$WORK/g1/parser.dfasm" "$WORK/run/parser.dfasm"; then
    echo "PASS: the compiler run from memory (dfvm-as --run) writes the same DFVM assembly"
else
    echo "FAIL: the compiler run from memory does not write the same DFVM assembly"
    tail -c 600 "$WORK/run/parser.log"
    echo ""
    STATUS=1
fi

if [ "$HOST" = "Darwin/arm64" ] && command -v codesign > /dev/null 2>&1; then
    SIGN_OK=1
    for f in parser dfvm-as; do
        if ! codesign --verify --strict "$WORK/g1/$f" > "$WORK/g1/$f.codesign.log" 2>&1; then
            echo "FAIL: codesign does not accept $f"
            SIGN_OK=0
        fi
    done
    if [ $SIGN_OK -eq 1 ]; then
        echo "PASS: codesign accepts the signatures of the compiler and the assembler"
    else
        STATUS=1
    fi
fi

# Times.  Each program has run before it is timed: the first start of a
# new program takes longer on macOS, which checks its signature then.
# "Builds itself" is the compiler writing its DFVM assembly and the
# assembler writing the compiler from it.
T_COMPILE=$(seconds "$WORK/g1/parser" "$ROOT/selfhost/parser.al" "$WORK/run/t.dfasm")
T_ASSEMBLE=$(seconds "$WORK/g1/dfvm-as" "$WORK/g1/parser.dfasm" "$WORK/run/t.x" --exec $TARGET_FLAGS)
T_LINKED=$(seconds "$WORK/ld/parser" "$ROOT/selfhost/parser.al" "$WORK/run/t.dfasm")
T_MEMORY=$(seconds "$WORK/g1/dfvm-as" "$WORK/g1/parser.dfasm" --run "$ROOT/selfhost/parser.al" "$WORK/run/t.dfasm")
echo "  compiler:   $(size_of "$WORK/g1/parser") bytes (linked from parser.o: $(size_of "$WORK/ld/parser") bytes)"
echo "  assembler:  $(size_of "$WORK/g1/dfvm-as") bytes (linked from dfvm_as.o: $(size_of "$WORK/ld/dfvm_as") bytes)"
echo "  the compiler writes its own DFVM assembly in ${T_COMPILE}s (the linked one in ${T_LINKED}s, run from memory in ${T_MEMORY}s)"
echo "  the assembler writes the compiler from it in ${T_ASSEMBLE}s"
exit $STATUS
