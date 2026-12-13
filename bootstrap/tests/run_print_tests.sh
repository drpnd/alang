#!/bin/sh
# What print and println write.  The bootstrap compiles
# examples/test_print_output.al, the C compiler links the object file with
# the C library, and the program must print the text below.  (The other
# bootstrap tests look at the exit status only.)
#
#   bootstrap/tests/run_print_tests.sh
#
# The target is the system this runs on.  For another one, set FLAGS (the
# bootstrap's options), CC, LINK_FLAGS and RUN, for example
#
#   FLAGS="--aarch64 --elf" CC=aarch64-linux-gnu-gcc LINK_FLAGS=-static \
#       RUN=qemu-aarch64 bootstrap/tests/run_print_tests.sh

BOOTDIR="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$BOOTDIR/../examples/test_print_output.al"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -z "${FLAGS:-}" ]; then
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64)  FLAGS="--aarch64 --mach-o" ;;
        Darwin-x86_64) FLAGS="--x86-64 --mach-o" ;;
        Linux-x86_64)  FLAGS="--x86-64 --elf"; : "${LINK_FLAGS:=-no-pie}" ;;
        Linux-aarch64) FLAGS="--aarch64 --elf"; : "${LINK_FLAGS:=-no-pie}" ;;
        *) echo "SKIP: no target known for $(uname -s) $(uname -m); set FLAGS"
           exit 0 ;;
    esac
fi

cat > "$WORK/expected" <<'TEXT'
hello
ab
42
789
-3
0123
1000000000000000
-1000000000000000
1000000000000000 end
3.750000
1.500000
TEXT

# shellcheck disable=SC2086
if ! "$BOOTDIR/minica_test_build" "$SRC" "$WORK/print.o" $FLAGS \
        > "$WORK/compile.log" 2>&1; then
    echo "FAIL: print_output -- the bootstrap did not compile it"
    grep -i "error" "$WORK/compile.log" | head -5
    exit 1
fi
# shellcheck disable=SC2086
if ! ${CC:-cc} ${LINK_FLAGS:-} -o "$WORK/print" "$WORK/print.o" \
        > "$WORK/link.log" 2>&1; then
    echo "FAIL: print_output -- the object file did not link"
    head -5 "$WORK/link.log"
    exit 1
fi
# shellcheck disable=SC2086
${RUN:-} "$WORK/print" < /dev/null > "$WORK/actual" 2> "$WORK/stderr"
status=$?
if [ $status -ne 0 ]; then
    echo "FAIL: print_output -- exit status $status"
    exit 1
fi
if ! cmp -s "$WORK/expected" "$WORK/actual"; then
    echo "FAIL: print_output -- the output is not the expected text"
    diff "$WORK/expected" "$WORK/actual" | head -20
    exit 1
fi
echo "PASS: print_output ($FLAGS)"
