# Shared helpers for the self-host test scripts.  Source this file after
# setting ROOT to the repository root.
#
# A program is built by two programs that are written in alang.  The
# compiler (selfhost/parser.al) turns alang source into DFVM assembly, and
# the DFVM assembler (selfhost/dfvm_as.al) turns the assembly into an
# executable file (--exec, signed on macOS: no linker, SDK or chmod is
# involved) or into an object file for the system linker (--object).
#
# Only the bootstrap step needs tools from outside alang: the C compiler in
# bootstrap/ turns parser.al and dfvm_as.al into object files, and the
# system linker turns those into the first compiler (L1) and the first
# assembler (A1).  L1 and A1 then build the assembler that the tests use.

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

# ensure_l1 PATH
# Build the bootstrap-compiled compiler at PATH (macOS/arm64).  An existing
# one is kept only while it is newer than parser.al, bootstrap_os.al and
# the bootstrap compiler, so a stale L1 from an older checkout is never
# used by mistake.
#
# parser.al makes its system calls by name (__os_read, ...), which the C
# bootstrap does not know: the copy it compiles ends with
# selfhost/bootstrap_os.al, where the names are functions.
ensure_l1() {
    local out="$1"
    (cd "$ROOT/bootstrap" && make minica_test_build > /dev/null 2>&1) || return 1
    if [ -x "$out" ] && [ ! "$ROOT/selfhost/parser.al" -nt "$out" ] \
        && [ ! "$ROOT/selfhost/bootstrap_os.al" -nt "$out" ] \
        && [ ! "$ROOT/bootstrap/minica_test_build" -nt "$out" ]; then
        return 0
    fi
    echo "Building L1 ($out)..."
    cat "$ROOT/selfhost/parser.al" "$ROOT/selfhost/bootstrap_os.al" > "$out.al" || return 1
    "$ROOT/bootstrap/minica_test_build" "$out.al" "$out.o" \
        --aarch64 --mach-o > /dev/null 2>&1 || return 1
    rm -f "$out"
    ld -arch arm64 -platform_version macos 14.0 14.0 -o "$out" "$out.o" \
        -l System -syslibroot "$ALANG_SDK" -e _main 2>/dev/null
}

# ensure_a1 PATH
# Build the bootstrap-compiled DFVM assembler at PATH (macOS/arm64).  The
# copy that the bootstrap compiles ends with selfhost/bootstrap_os.al, as
# for L1.  The C bootstrap also has no call through a function address,
# which dfvm_as.al uses for --run alone (__call_fn), so the copy gets a
# function of that name that does nothing.  A1 is therefore only used to
# assemble the assembler once more, from the compiler's DFVM assembly.
ensure_a1() {
    local out="$1"
    (cd "$ROOT/bootstrap" && make minica_test_build > /dev/null 2>&1) || return 1
    cat "$ROOT/selfhost/dfvm_as.al" "$ROOT/selfhost/bootstrap_os.al" > "$out.al" || return 1
    printf '\nfn __call_fn(f: i64) (r: i64)\n{\n    mut r = 1\n}\n' >> "$out.al"
    "$ROOT/bootstrap/minica_test_build" "$out.al" "$out.o" \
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

# use_dfvm_as DIR
# Sets DFVM_AS, the DFVM assembler: the one given in the environment, else
# one built into DIR.  The bootstrap builds A1 there, $COMPILER writes the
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

# example_source FILE DIR
# Prints the path of the source to build for the example FILE.  A file
# with no main is a library that other examples import
# (examples/stdlib.al) and cannot be a program by itself: for it the path
# is a copy in DIR that ends with an empty main, so that the build still
# checks every function of the library.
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
