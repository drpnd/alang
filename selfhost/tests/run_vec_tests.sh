#!/bin/bash
# The vector kernels (DFVM builtins 101 to 121) against their reference.
#
# selfhost/tests/vec_kernels.al runs every kernel on many lengths, on
# addresses that are not aligned and on data with infinities, NaN and
# zeros of both signs, and writes every result to a file.
# selfhost/tests/vec_check.py compares the file with
# selfhost/tests/vec_reference.py, which does the same arithmetic in
# Python in the order that dfvm/ASSEMBLY.md defines: every bit of every
# result must be equal (a result that is NaN may differ in its sign and
# payload).
#
# The program is built in every way the assembler offers:
#   - as an executable file (--exec), through an object file and the
#     system linker (--object), and run from memory (--run);
#   - on x86-64 with --simd=auto (the program picks SSE2 or AVX2 code by
#     the processor it runs on), --simd=sse2 and --simd=avx2.  The AVX2
#     program is left out on a processor without AVX2.
#
# The script also checks that the kernel code inside dfvm_as.al is what
# dfvm_vk_embed.sh makes from dfvm_vk_a64.s and dfvm_vk_x64.s (left out
# without the GNU assemblers for both processors).
#
# Needs python3; without it the comparison is skipped and the script
# exits 0, unless VEC_FILES is set.
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   see common.sh
#   DFVM_RUN=0      leave out the runs from memory (--run)
#   VEC_QEMU=1      on Linux x86-64 with qemu-aarch64 and qemu-x86_64:
#                   also run the aarch64 Linux program (NEON), and the
#                   --simd=auto program on a processor without AVX
#                   (Nehalem), where it must take its SSE2 code
#   VEC_FILES=DIR   for a machine without python3.  DIR holds the files of
#                   "vec_check.py write DIR" from another machine; the
#                   programs are run on them, and the results of program
#                   number K stay in DIR/results.K for
#                   "vec_check.py compare DIR/results.K" on that machine.
#                   Here the script fails only when a program fails.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0
SKIP=0
RESULTS=0

. "$ROOT/selfhost/tests/common.sh"

HAVE_PYTHON=1
command -v python3 > /dev/null 2>&1 || HAVE_PYTHON=0
if [ $HAVE_PYTHON -eq 0 ] && [ -z "${VEC_FILES:-}" ]; then
    echo "SKIP: python3 not found (the test data and the reference need it)"
    exit 0
fi

if ! use_compiler; then
    echo "FAIL: could not build the compiler (L1) with the seed"
    exit 1
fi
cd "$ROOT"

if ! use_dfvm_as "$TMPDIR"; then
    echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
    exit 1
fi

echo "============================================"
echo "  Vector kernels against their reference"
echo "============================================"
echo ""

# --- the kernel code inside dfvm_as.al ---
out=$(sh "$ROOT/selfhost/dfvm_vk_embed.sh" --check 2>&1)
rc=$?
case "$out" in
    SKIP*)
        echo "$out"
        SKIP=$((SKIP + 1))
        ;;
    *)
        if [ $rc -eq 0 ]; then
            echo "PASS: the kernel code in dfvm_as.al is what dfvm_vk_embed.sh writes"
            PASS=$((PASS + 1))
        else
            echo "FAIL: the kernel code in dfvm_as.al is not what dfvm_vk_embed.sh writes"
            echo "$out" | tail -3
            FAIL=$((FAIL + 1))
        fi
        ;;
esac

# --- the program ---
asm="$TMPDIR/vec_kernels.dfasm"
if ! compile_asm "$ROOT/selfhost/tests/vec_kernels.al" "$asm" "$TMPDIR/compile.log"; then
    echo "FAIL: vec_kernels.al was not compiled"
    tail -5 "$TMPDIR/compile.log"
    exit 1
fi

case "$(uname -m)" in
    x86_64 | amd64) HOST_X64=1 ;;
    *) HOST_X64=0 ;;
esac

# has_avx2: 0 when this processor has AVX2, 1 when it has not, 2 when the
# script cannot tell.
has_avx2() {
    if [ -r /proc/cpuinfo ]; then
        grep -q -w avx2 /proc/cpuinfo && return 0
        return 1
    fi
    # FreeBSD lists what the processor has when it starts; a processor
    # without AVX2 may have no line "Structured Extended Features" at all.
    if [ -r /var/run/dmesg.boot ] && grep -q "Features=" /var/run/dmesg.boot; then
        grep "Structured Extended Features" /var/run/dmesg.boot | grep -q "AVX2" && return 0
        return 1
    fi
    return 2
}

# check NAME COMMAND...
# Runs COMMAND DATA CASES OUT for every set of data and compares.
check() {
    local name="$1"
    shift
    local work="$TMPDIR/work.$PASS.$FAIL"
    local out rc
    if [ -n "${VEC_FILES:-}" ]; then
        local data number
        RESULTS=$((RESULTS + 1))
        local results="$VEC_FILES/results.$RESULTS"
        mkdir -p "$results"
        for data in "$VEC_FILES"/data.*.bin; do
            number="${data##*/data.}"
            number="${number%.bin}"
            rm -f "$results/out.$number.bin"
            "$@" "$data" "$VEC_FILES/cases.bin" "$results/out.$number.bin" < /dev/null > /dev/null 2>&1
            rc=$?
            if [ $rc -ne 0 ] || ! [ -s "$results/out.$number.bin" ]; then
                echo "FAIL: $name - the program ended with status $rc on data $number"
                FAIL=$((FAIL + 1))
                return
            fi
        done
        echo "PASS: $name - results in $results (not compared here)"
        PASS=$((PASS + 1))
        return
    fi
    mkdir -p "$work"
    out=$(python3 "$ROOT/selfhost/tests/vec_check.py" run "$work" "$@" 2>&1 < /dev/null)
    rc=$?
    if [ $rc -eq 0 ]; then
        echo "PASS: $name - $(echo "$out" | tail -1)"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name"
        echo "$out" | tail -6
        FAIL=$((FAIL + 1))
    fi
}

# build_and_check TAG LABEL SIMD_OPTION
# The three ways to a running program, for the machine the script runs
# on.  The executable file is $TMPDIR/vk_TAG.
build_and_check() {
    local label="$2" opt="$3"
    local exe="$TMPDIR/vk_$1"
    rm -f "$exe" "$exe.o" "$exe.ld"
    if "$DFVM_AS" "$asm" "$exe" --exec $TARGET_FLAGS $opt > "$exe.log" 2>&1 && [ -x "$exe" ]; then
        check "$label, executable file (--exec)" "$exe"
    else
        echo "FAIL: $label - dfvm-as --exec did not write the program"
        tail -3 "$exe.log"
        FAIL=$((FAIL + 1))
    fi
    if "$DFVM_AS" "$asm" "$exe.o" --object $TARGET_FLAGS $opt > "$exe.log" 2>&1 \
        && link_object "$exe.ld" "$exe.o" >> "$exe.log" 2>&1; then
        check "$label, object file and linker (--object)" "$exe.ld"
    else
        echo "FAIL: $label - the object file was not written or not linked"
        tail -3 "$exe.log"
        FAIL=$((FAIL + 1))
    fi
    if [ "${DFVM_RUN:-1}" != "0" ]; then
        check "$label, run from memory (--run)" "$DFVM_AS" "$asm" $opt --run
    fi
}

if [ $HOST_X64 -eq 1 ]; then
    build_and_check auto "x86-64 --simd=auto" "--simd=auto"
    build_and_check sse2 "x86-64 --simd=sse2" "--simd=sse2"
    has_avx2
    avx2=$?
    if [ $avx2 -eq 1 ]; then
        echo "SKIP: x86-64 --simd=avx2 (this processor has no AVX2)"
        SKIP=$((SKIP + 1))
    elif [ $avx2 -eq 2 ] && [ -z "${VEC_AVX2:-}" ]; then
        echo "SKIP: x86-64 --simd=avx2 (cannot tell whether this processor has AVX2; set VEC_AVX2=1 to run it)"
        SKIP=$((SKIP + 1))
    else
        build_and_check avx2 "x86-64 --simd=avx2" "--simd=avx2"
    fi
else
    build_and_check neon "aarch64 NEON" ""
fi

# --- the option ---
if "$DFVM_AS" "$asm" "$TMPDIR/bad_option" --exec $TARGET_FLAGS --simd=avx512 > "$TMPDIR/bad_option.log" 2>&1; then
    echo "FAIL: --simd=avx512 was accepted"
    FAIL=$((FAIL + 1))
elif [ -e "$TMPDIR/bad_option" ]; then
    echo "FAIL: --simd=avx512 - a file was written despite the error"
    FAIL=$((FAIL + 1))
else
    echo "PASS: --simd=avx512 is refused"
    PASS=$((PASS + 1))
fi

# --- other processors under QEMU ---
if [ "${VEC_QEMU:-}" = "1" ] && [ "$(uname -s)" = "Linux" ] && [ $HOST_X64 -eq 1 ]; then
    if command -v qemu-aarch64 > /dev/null 2>&1; then
        exe="$TMPDIR/vk_a64"
        if "$DFVM_AS" "$asm" "$exe" --exec --target=linux --aarch64 > "$exe.log" 2>&1; then
            check "aarch64 NEON under qemu-aarch64 (--exec)" qemu-aarch64 "$exe"
        else
            echo "FAIL: aarch64 - dfvm-as --exec did not write the program"
            FAIL=$((FAIL + 1))
        fi
    else
        echo "SKIP: aarch64 NEON under QEMU (qemu-aarch64 not found)"
        SKIP=$((SKIP + 1))
    fi
    if command -v qemu-x86_64 > /dev/null 2>&1; then
        check "x86-64 --simd=auto on a processor without AVX (qemu-x86_64 -cpu Nehalem)" \
            qemu-x86_64 -cpu Nehalem "$TMPDIR/vk_auto"
        # The same processor must not be able to run the AVX2 program:
        # this shows that the program above did take its SSE2 code.
        exe="$TMPDIR/vk_avx2_only"
        "$DFVM_AS" "$asm" "$exe" --exec --target=linux --x86-64 --simd=avx2 > "$exe.log" 2>&1
        python3 "$ROOT/selfhost/tests/vec_check.py" write "$TMPDIR" > /dev/null 2>&1
        # (in a shell of its own, so that this shell does not report
        # the signal)
        rc=$(sh -c 'qemu-x86_64 -cpu Nehalem "$@" > /dev/null 2>&1 < /dev/null; echo $?' sh \
            "$exe" "$TMPDIR/data.0.bin" "$TMPDIR/cases.bin" "$TMPDIR/avx2_only.out" 2> /dev/null)
        if [ $rc -eq 132 ]; then
            echo "PASS: the --simd=avx2 program stops with an illegal instruction on that processor"
            PASS=$((PASS + 1))
        else
            echo "FAIL: the --simd=avx2 program ended with status $rc on a processor without AVX (132 expected)"
            FAIL=$((FAIL + 1))
        fi
    else
        echo "SKIP: x86-64 without AVX under QEMU (qemu-x86_64 not found)"
        SKIP=$((SKIP + 1))
    fi
fi

echo ""
echo "============================================"
echo "  Results: $PASS passed, $FAIL failed, $SKIP skipped"
echo "============================================"
[ $FAIL -eq 0 ]
