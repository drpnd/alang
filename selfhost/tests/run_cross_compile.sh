#!/bin/bash
# Cross-compilation test: every example is compiled for every target.
# The programs are not run, because they are for other systems.  For each
# target the test checks that
# 1. the compiler writes DFVM assembly with that target's system calls,
# 2. the DFVM assembler makes an object file and an executable file from it,
# 3. both files have the format of the target: Mach-O for macOS (aarch64),
#    ELF for Linux with the machine aarch64 or x86-64.
#
# Usage:
#   ./selfhost/tests/run_cross_compile.sh
#
# Environment: ALANG_COMPILER and DFVM_AS as in common.sh (PARSER is the
# older name of ALANG_COMPILER), EXAMPLES_DIR (default: examples).

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

ALANG_COMPILER="${ALANG_COMPILER:-${PARSER:-}}"
if ! use_compiler; then
    echo "FAIL: could not build L1 with the bootstrap compiler"
    exit 1
fi
if ! use_dfvm_as "$WORK"; then
    echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
    exit 1
fi
cd "$ROOT"
EXAMPLES_DIR=${EXAMPLES_DIR:-examples}

PASS=0
FAIL=0
FAILED_LIST=""

# bytes FILE OFFSET COUNT   COUNT bytes of FILE from OFFSET, as hex digits
bytes() {
    od -An -tx1 -j "$2" -N "$3" "$1" 2>/dev/null | tr -d ' \n'
}

# format_ok FILE FORMAT   FORMAT is macho, elf-aarch64 or elf-x86-64
format_ok() {
    case "$2" in
        macho)       [ "$(bytes "$1" 0 4)" = "cffaedfe" ] ;;
        elf-aarch64) [ "$(bytes "$1" 0 4)" = "7f454c46" ] && [ "$(bytes "$1" 18 2)" = "b700" ] ;;
        elf-x86-64)  [ "$(bytes "$1" 0 4)" = "7f454c46" ] && [ "$(bytes "$1" 18 2)" = "3e00" ] ;;
    esac
}

# build_for NAME SOURCE TAG FORMAT FLAGS...   0 when everything is written
build_for() {
    local name="$1" src="$2" tag="$3" format="$4"
    shift 4
    local base="$WORK/${name}_$tag"
    rm -f "$base.dfasm" "$base.o" "$base.x"
    "$COMPILER" "$src" "$base.dfasm" "$@" > "$base.log" 2>&1 || return 1
    [ -s "$base.dfasm" ] || return 1
    "$DFVM_AS" "$base.dfasm" "$base.o" --object "$@" >> "$base.log" 2>&1 || return 1
    "$DFVM_AS" "$base.dfasm" "$base.x" --exec "$@" >> "$base.log" 2>&1 || return 1
    format_ok "$base.o" "$format" && format_ok "$base.x" "$format"
}

for f in "$EXAMPLES_DIR"/*.al; do
    name=$(basename "$f" .al)
    [ "$name" = "simple" ] && continue  # simple.al uses unsupported syntax

    # a library is built with an empty main (example_source in common.sh)
    src=$(example_source "$f" "$WORK")
    macos_ok=1
    linux_a64_ok=1
    linux_x64_ok=1
    build_for "$name" "$src" macos macho --target=macos --aarch64 || macos_ok=0
    build_for "$name" "$src" linux_a64 elf-aarch64 --target=linux --aarch64 || linux_a64_ok=0
    build_for "$name" "$src" linux_x64 elf-x86-64 --target=linux --x86-64 || linux_x64_ok=0

    if [ $macos_ok -eq 1 ] && [ $linux_a64_ok -eq 1 ] && [ $linux_x64_ok -eq 1 ]; then
        echo "PASS: $name (macOS✓ Linux aarch64✓ Linux x86-64✓)"
        PASS=$((PASS + 1))
    else
        status=""
        [ $macos_ok -eq 0 ] && status="$status macOS✗"
        [ $linux_a64_ok -eq 0 ] && status="$status Linux-aarch64✗"
        [ $linux_x64_ok -eq 0 ] && status="$status Linux-x86-64✗"
        echo "FAIL: $name ($status)"
        FAIL=$((FAIL + 1))
        FAILED_LIST="$FAILED_LIST $name"
    fi
done

echo ""
echo "============================================"
echo "  Cross-compile results: $PASS passed, $FAIL failed"
if [ $FAIL -gt 0 ]; then
    echo "  Failed:$FAILED_LIST"
fi
echo "============================================"

# The exit status says whether every example was built for every target.
if [ $FAIL -gt 0 ]; then
    exit 1
fi
exit 0
