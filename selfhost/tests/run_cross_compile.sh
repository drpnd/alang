#!/bin/bash
# Cross-compilation test: every example of examples.expect (example_programs
# in common.sh) is built for every target.
# The programs are not run, because they are for other systems.  The
# compiler writes the DFVM assembly of an example once: it is the same for
# every target.  For each target the test checks that
# 1. the DFVM assembler makes an object file and an executable file from it,
# 2. both files have the format of the target: Mach-O for macOS (aarch64),
#    ELF for Linux and for FreeBSD with the machine aarch64 or x86-64; a
#    file for FreeBSD says so in byte 7 (9, where a file for Linux has 0).
#
# Usage:
#   ./selfhost/tests/run_cross_compile.sh
#
# Environment: ALANG_COMPILER and DFVM_AS as in common.sh (PARSER is the
# older name of ALANG_COMPILER), EXAMPLES_DIR (a folder whose .al files are
# built instead of the examples of examples.expect).

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

ALANG_COMPILER="${ALANG_COMPILER:-${PARSER:-}}"
if ! use_compiler; then
    echo "FAIL: could not build the compiler (L1) with the seed"
    exit 1
fi
if ! use_dfvm_as "$WORK"; then
    echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
    exit 1
fi
cd "$ROOT"

PASS=0
FAIL=0
FAILED_LIST=""

# bytes FILE OFFSET COUNT   COUNT bytes of FILE from OFFSET, as hex digits
bytes() {
    od -An -tx1 -j "$2" -N "$3" "$1" 2>/dev/null | tr -d ' \n'
}

# format_ok FILE FORMAT   FORMAT is macho, elf-aarch64, elf-x86-64,
# freebsd-aarch64 or freebsd-x86-64
format_ok() {
    case "$2" in
        macho)           [ "$(bytes "$1" 0 4)" = "cffaedfe" ] ;;
        elf-aarch64)     [ "$(bytes "$1" 0 4)" = "7f454c46" ] && [ "$(bytes "$1" 18 2)" = "b700" ] && [ "$(bytes "$1" 7 1)" = "00" ] ;;
        elf-x86-64)      [ "$(bytes "$1" 0 4)" = "7f454c46" ] && [ "$(bytes "$1" 18 2)" = "3e00" ] && [ "$(bytes "$1" 7 1)" = "00" ] ;;
        freebsd-aarch64) [ "$(bytes "$1" 0 4)" = "7f454c46" ] && [ "$(bytes "$1" 18 2)" = "b700" ] && [ "$(bytes "$1" 7 1)" = "09" ] ;;
        freebsd-x86-64)  [ "$(bytes "$1" 0 4)" = "7f454c46" ] && [ "$(bytes "$1" 18 2)" = "3e00" ] && [ "$(bytes "$1" 7 1)" = "09" ] ;;
        *)               false ;;
    esac
}

# build_for KEY TAG FORMAT FLAGS...   0 when everything is written.  The
# DFVM assembly of the example is $WORK/KEY.dfasm.
build_for() {
    local name="$1" tag="$2" format="$3"
    shift 3
    local base="$WORK/${name}_$tag"
    rm -f "$base.o" "$base.x"
    [ -s "$WORK/$name.dfasm" ] || return 1
    "$DFVM_AS" "$WORK/$name.dfasm" "$base.o" --object "$@" > "$base.log" 2>&1 || return 1
    "$DFVM_AS" "$WORK/$name.dfasm" "$base.x" --exec "$@" >> "$base.log" 2>&1 || return 1
    format_ok "$base.o" "$format" && format_ok "$base.x" "$format"
}

if [ -n "${EXAMPLES_DIR:-}" ]; then
    programs=$(ls "$EXAMPLES_DIR"/*.al)
else
    programs=$(example_programs)
fi

for f in $programs; do
    name=$(example_name "$f")
    # the files of this example in $WORK: its name with _ for /
    key=$(echo "$name" | tr / _)

    # a library is built with an empty main (example_source in common.sh)
    src=$(example_source "$f" "$WORK")
    macos_ok=1
    linux_a64_ok=1
    linux_x64_ok=1
    freebsd_a64_ok=1
    freebsd_x64_ok=1
    rm -f "$WORK/$key.dfasm"
    "$COMPILER" "$src" "$WORK/$key.dfasm" > "$WORK/$key.log" 2>&1
    build_for "$key" macos macho --target=macos --aarch64 || macos_ok=0
    build_for "$key" linux_a64 elf-aarch64 --target=linux --aarch64 || linux_a64_ok=0
    build_for "$key" linux_x64 elf-x86-64 --target=linux --x86-64 || linux_x64_ok=0
    build_for "$key" freebsd_a64 freebsd-aarch64 --target=freebsd --aarch64 || freebsd_a64_ok=0
    build_for "$key" freebsd_x64 freebsd-x86-64 --target=freebsd --x86-64 || freebsd_x64_ok=0

    if [ $macos_ok -eq 1 ] && [ $linux_a64_ok -eq 1 ] && [ $linux_x64_ok -eq 1 ] \
        && [ $freebsd_a64_ok -eq 1 ] && [ $freebsd_x64_ok -eq 1 ]; then
        echo "PASS: $name (macOS✓ Linux aarch64✓ Linux x86-64✓ FreeBSD aarch64✓ FreeBSD x86-64✓)"
        PASS=$((PASS + 1))
    else
        status=""
        [ $macos_ok -eq 0 ] && status="$status macOS✗"
        [ $linux_a64_ok -eq 0 ] && status="$status Linux-aarch64✗"
        [ $linux_x64_ok -eq 0 ] && status="$status Linux-x86-64✗"
        [ $freebsd_a64_ok -eq 0 ] && status="$status FreeBSD-aarch64✗"
        [ $freebsd_x64_ok -eq 0 ] && status="$status FreeBSD-x86-64✗"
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
