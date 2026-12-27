# Shared helpers for the self-host test scripts.  Source this file after
# setting ROOT to the repository root.
#
# A program is built by two programs that are written in alang.  The
# compiler (selfhost/parser.al) turns alang source into DFVM assembly, and
# the DFVM assembler (selfhost/dfvm_as.al) turns the assembly into an
# executable file (--exec, signed on macOS: no linker, SDK or chmod is
# involved) or into an object file for the system linker (--object).
#
# Only the first step needs a compiler and an assembler from outside this
# checkout: the seed (selfhost/seed.sh), the programs of the commit that
# selfhost/SEED names.  The seed turns parser.al and dfvm_as.al into the
# first compiler (L1) and the first assembler (A1) of this checkout, and
# L1 and A1 then build the assembler that the tests use.

ALANG_SDK="${ALANG_SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk}"

# No process of a test runs forever, not even one whose parent is gone: the
# system stops it after this many seconds of processor time.  A script that
# needs more sets ALANG_CPU_LIMIT before it sources this file.
ulimit -S -t "${ALANG_CPU_LIMIT:-600}" 2> /dev/null || true

# within SECONDS COMMAND...
# The command with a lower limit: it ends with a status above 128 when it
# takes more processor time.
within() {
    local seconds="$1"
    shift
    ( ulimit -S -t "$seconds"; exec "$@" )
}

# The options that make the assembler write for this machine.  An
# assembler built for this machine has them as its defaults; an assembler
# given in DFVM_AS may be another one (A1 under an emulator), so the
# scripts always pass them.  The compiler takes no such option: its DFVM
# assembly is the same for every system and processor.
case "$(uname -s)" in
    Darwin)
        TARGET_FLAGS=""
        ;;
    FreeBSD)
        # uname -p says amd64 or aarch64 there
        if [ "$(uname -p)" = "aarch64" ]; then
            TARGET_FLAGS="--target=freebsd --aarch64"
        else
            TARGET_FLAGS="--target=freebsd --x86-64"
        fi
        ;;
    *)
        TARGET_FLAGS="--target=linux --x86-64"
        ;;
esac

# hex_bytes FILE [OFFSET COUNT]
# The bytes of FILE, or COUNT bytes from OFFSET, as hexadecimal digits
# with no spaces or line ends ("7f454c46").  od is on every system; xxd is
# not (FreeBSD has none).
hex_bytes() {
    if [ $# -ge 3 ]; then
        od -An -tx1 -v -j "$2" -N "$3" "$1" 2> /dev/null | tr -d ' \n'
    else
        od -An -tx1 -v "$1" 2> /dev/null | tr -d ' \n'
    fi
}

# use_seed
# Sets SEED_C and SEED_AS, the compiler and the assembler of the seed for
# this machine (selfhost/seed.sh, which builds it the first time).
use_seed() {
    local dir
    dir="$(bash "$ROOT/selfhost/seed.sh")" || return 1
    SEED_C="$dir/parser"
    SEED_AS="$dir/dfvm-as"
}

# from_seed SRC OUT
# SRC compiled by the seed's compiler (OUT.dfasm) and assembled by its
# assembler into the program OUT; their output goes to OUT.log.
from_seed() {
    local src="$1" out="$2"
    "$SEED_C" "$src" "$out.dfasm" > "$out.log" 2>&1 || return 1
    rm -f "$out"
    "$SEED_AS" "$out.dfasm" "$out" --exec $TARGET_FLAGS >> "$out.log" 2>&1 && [ -x "$out" ]
}

# ensure_l1 PATH
# Build L1, the compiler of this checkout built by the seed, at PATH.  An
# existing one is kept only while it is newer than the source of the
# compiler (parser.al and the files of parser/ that it imports) and the
# seed, so a stale L1 from an older checkout is never used by mistake.
ensure_l1() {
    local out="$1" f
    use_seed || return 1
    if [ -x "$out" ] && [ ! "$SEED_C" -nt "$out" ]; then
        for f in "$ROOT/selfhost/parser.al" "$ROOT"/selfhost/parser/*.al; do
            [ "$f" -nt "$out" ] && break
            f=""
        done
        [ -z "$f" ] && return 0
    fi
    echo "Building L1 ($out)..."
    from_seed "$ROOT/selfhost/parser.al" "$out"
}

# ensure_a1 PATH
# Build A1, the DFVM assembler of this checkout built by the seed, at PATH.
ensure_a1() {
    use_seed || return 1
    from_seed "$ROOT/selfhost/dfvm_as.al" "$1"
}

# use_compiler
# Sets COMPILER: $ALANG_COMPILER when given, else L1 (/tmp/parser_test),
# built by the seed when it is missing or out of date.
use_compiler() {
    if [ -n "${ALANG_COMPILER:-}" ]; then
        COMPILER="$ALANG_COMPILER"
        return 0
    fi
    ensure_l1 /tmp/parser_test || return 1
    COMPILER=/tmp/parser_test
}

# use_dfvm_as DIR
# Sets DFVM_AS, the DFVM assembler: the one given in the environment, else
# one built into DIR.  The seed builds A1 there, $COMPILER writes the
# assembler's DFVM assembly, and A1 makes the assembler from it (--exec).
# Call use_compiler first.
use_dfvm_as() {
    [ -n "${DFVM_AS:-}" ] && return 0
    ensure_a1 "$1/dfvm-as-a1" || return 1
    "$COMPILER" "$ROOT/selfhost/dfvm_as.al" "$1/dfvm-as.dfasm" \
        > "$1/dfvm-as.log" 2>&1 || return 1
    DFVM_AS="$1/dfvm-as"
    "$1/dfvm-as-a1" "$1/dfvm-as.dfasm" "$DFVM_AS" --exec $TARGET_FLAGS \
        >> "$1/dfvm-as.log" 2>&1 && [ -x "$DFVM_AS" ]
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

# compile_asm SRC ASM LOG
# The compiler alone: SRC to the DFVM assembly ASM; its output goes to LOG.
compile_asm() {
    rm -f "$2"
    within 60 "$COMPILER" "$1" "$2" > "$3" 2>&1 || return 1
    [ -s "$2" ]
}

# example_programs
# The programs of the examples that run_examples.sh runs and the other
# suites build: the names of selfhost/tests/examples.expect, each the path
# of a program under examples/ without .al.  Prints their paths from the
# top of the repository, one a line (examples/lang/basics/arith.al).
example_programs() {
    awk '$1 == "==" { print "examples/" $2 ".al" }' "$ROOT/selfhost/tests/examples.expect"
}

# example_name FILE
# The name of the example FILE in examples.expect: its path under
# examples/ without .al (lang/basics/arith).
example_name() {
    local p="${1#"$ROOT"/}"
    p="${p#examples/}"
    echo "${p%.al}"
}

# example_source FILE DIR
# Prints the path of the source to build for the example FILE.  A file
# with no main is a library that other examples import
# (examples/lang/modules/stdlib.al) and cannot be a program by itself: for
# it the path is a copy in DIR that ends with an empty main, so that the
# build still checks every function of the library.
example_source() {
    if grep -q -E '^[[:space:]]*(fn|coro)[[:space:]]+main[[:space:]]*[(<]|^[[:space:]]*graph[[:space:]]+main' "$1"; then
        echo "$1"
    else
        local copy="$2/$(basename "$1" .al)_with_main.al"
        { cat "$1"; printf '\nfn main() (r: i64)\n{\n    mut r = 0\n}\n'; } > "$copy"
        echo "$copy"
    fi
}

# build_exe SRC EXE LOG
# Build SRC into the executable EXE; the output of the compiler and of the
# assembler goes to LOG.  Returns 1 if the compiler or the assembler
# failed and 2 if linking failed.
#
# The compiler writes DFVM assembly (EXE.dfasm) and the assembler $DFVM_AS
# writes the executable itself (--exec).  Set ALANG_LINK=ld for the other
# output of the assembler: an object file (EXE.o) that the system linker
# makes into the executable.
build_exe() {
    local src="$1" exe="$2" log="$3"
    rm -f "$exe" "$exe.o"
    compile_asm "$src" "$exe.dfasm" "$log" || return 1
    if [ "${ALANG_LINK:-}" = "ld" ]; then
        "$DFVM_AS" "$exe.dfasm" "$exe.o" --object $TARGET_FLAGS >> "$log" 2>&1 || return 1
        link_object "$exe" "$exe.o" >> "$log" 2>&1 || return 2
    else
        "$DFVM_AS" "$exe.dfasm" "$exe" --exec $TARGET_FLAGS >> "$log" 2>&1 || return 1
        [ -x "$exe" ] || return 1
    fi
    return 0
}
