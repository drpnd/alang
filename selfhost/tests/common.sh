# Shared helpers for the self-host test scripts.  Source this file after
# setting ROOT to the repository root.
#
# Only the bootstrap step needs tools from outside alang: the C compiler in
# bootstrap/ turns selfhost/parser.al into an object file, and the system
# linker turns that object into the first compiler (L1).  Everything after
# that is done by the self-hosted compiler alone: with --exec it writes
# signed executables itself, so no linker, SDK or chmod is involved.

ALANG_SDK="${ALANG_SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk}"

# ensure_l1 PATH
# Build the bootstrap-compiled compiler at PATH.  An existing one is kept
# only while it is newer than parser.al and the bootstrap compiler, so a
# stale L1 from an older checkout is never used by mistake.
ensure_l1() {
    local out="$1"
    (cd "$ROOT/bootstrap" && make minica_test_build > /dev/null 2>&1) || return 1
    if [ -x "$out" ] && [ ! "$ROOT/selfhost/parser.al" -nt "$out" ] \
        && [ ! "$ROOT/bootstrap/minica_test_build" -nt "$out" ]; then
        return 0
    fi
    echo "Building L1 ($out)..."
    "$ROOT/bootstrap/minica_test_build" "$ROOT/selfhost/parser.al" "$out.o" \
        --aarch64 --mach-o > /dev/null 2>&1 || return 1
    rm -f "$out"
    ld -arch arm64 -platform_version macos 14.0 14.0 -o "$out" "$out.o" \
        -l System -syslibroot "$ALANG_SDK" -e _main 2>/dev/null
}

# use_compiler
# Sets COMPILER: $ALANG_COMPILER when given, else L1 (/tmp/parser_test),
# built with the C bootstrap when it is missing or out of date.
use_compiler() {
    if [ -n "${ALANG_COMPILER:-}" ]; then
        COMPILER="$ALANG_COMPILER"
        return 0
    fi
    ensure_l1 /tmp/parser_test || return 1
    COMPILER=/tmp/parser_test
}

# link_object EXE OBJECT...
# Links object files written for this machine into EXE with the system
# linker.
link_object() {
    local exe="$1"
    shift
    if [ "$(uname -s)" = "Darwin" ]; then
        ld -arch arm64 -platform_version macos 14.0 14.0 -o "$exe" "$@" \
            -l System -syslibroot "$ALANG_SDK" -e _main
    else
        ld -o "$exe" "$@"
    fi
}

# use_dfvm_as DIR
# For ALANG_LINK=dfvm: sets DFVM_AS, the DFVM assembler.  Without one given
# in the environment it is built from selfhost/dfvm_as.al into DIR, by
# $COMPILER alone (--exec).
use_dfvm_as() {
    [ "${ALANG_LINK:-}" = "dfvm" ] || return 0
    [ -n "${DFVM_AS:-}" ] && return 0
    DFVM_AS="$1/dfvm-as"
    "$COMPILER" "$ROOT/selfhost/dfvm_as.al" "$DFVM_AS" --exec > "$1/dfvm-as.log" 2>&1 \
        && [ -x "$DFVM_AS" ]
}

# build_exe SRC EXE LOG
# Compile SRC to the executable EXE with $COMPILER; compiler output goes to
# LOG.  Returns 1 if compilation failed and 2 if linking failed.
#
# By default the compiler writes the executable itself (--exec).  Set
# ALANG_LINK=ld to use the older path instead, a Mach-O object linked by
# Apple's ld, which exercises the object writer.  Set ALANG_LINK=dfvm for
# the path through the DFVM: the compiler writes DFVM assembly
# (--emit-dfvm-asm), the DFVM assembler $DFVM_AS turns it into an object
# file, and the system linker makes the executable.  With DFVM_LINK=exec
# as well, the assembler writes the executable itself (--exec) and no
# linker runs.
build_exe() {
    local src="$1" exe="$2" log="$3"
    rm -f "$exe"
    if [ "${ALANG_LINK:-}" = "dfvm" ]; then
        local target=""
        if [ "$(uname -s)" != "Darwin" ]; then
            target="--target=linux --x86-64"
        fi
        rm -f "$exe.dfasm" "$exe.o"
        "$COMPILER" "$src" "$exe.dfasm" --emit-dfvm-asm $target > "$log" 2>&1 || return 1
        [ -s "$exe.dfasm" ] || return 1
        if [ "${DFVM_LINK:-}" = "exec" ]; then
            "$DFVM_AS" "$exe.dfasm" "$exe" --exec >> "$log" 2>&1 || return 1
            [ -x "$exe" ] || return 1
        else
            "$DFVM_AS" "$exe.dfasm" "$exe.o" --object >> "$log" 2>&1 || return 1
            link_object "$exe" "$exe.o" >> "$log" 2>&1 || return 2
        fi
    elif [ "${ALANG_LINK:-}" = "ld" ]; then
        "$COMPILER" "$src" "$exe.o" --aarch64 --mach-o > "$log" 2>&1 || return 1
        [ -f "$exe.o" ] || return 1
        ld -arch arm64 -platform_version macos 14.0 14.0 -o "$exe" "$exe.o" \
            -l System -syslibroot "$ALANG_SDK" -e _main 2>/dev/null || return 2
    else
        "$COMPILER" "$src" "$exe" --exec > "$log" 2>&1 || return 1
        [ -x "$exe" ] || return 1
    fi
    return 0
}
