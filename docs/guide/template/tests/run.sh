#!/bin/bash
# Run the tests: every tests/NAME.al is built and run, and what it prints
# must be tests/NAME.out.  A test may give its standard input in
# tests/NAME.in.  Then the program itself is run on tests/main.in, and
# the test fns of each file of src/ run (parser --test src/NAME.al).
#
#   bash tests/run.sh
set -uo pipefail
cd "$(dirname "$0")/.."
COMPILER="${ALANG_COMPILER:-parser}"
mkdir -p build/tests
pass=0
fail=0

check() {   # check NAME EXPECTED-FILE COMMAND...
    local name="$1" want="$2"
    shift 2
    local got
    got="$("$@" 2>&1)"
    if [ "$got" == "$(cat "$want")" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL $name"
        diff <(echo "$got") "$want" | head -20
    fi
}

for src in tests/*.al; do
    [ -e "$src" ] || continue
    name="$(basename "$src" .al)"
    exe="build/tests/$name"
    if ! bash build.sh --source "$src" "$exe"; then
        fail=$((fail + 1))
        echo "FAIL $name (build)"
        continue
    fi
    input=/dev/null
    [ -f "tests/$name.in" ] && input="tests/$name.in"
    check "$name" "tests/$name.out" "$exe" < "$input"
done

if bash build.sh > /dev/null; then
    check main tests/main.out build/wc < tests/main.in
else
    fail=$((fail + 1))
    echo "FAIL main (build)"
fi

# The test fns of the files of src/: parser --test runs each in a process
# of its own with dfvm-as (DFVM_AS, else dfvm-as next to the compiler or
# on the PATH) and ends with 1 when one failed.
for src in src/*.al; do
    grep -q "^test fn" "$src" || continue
    name="$(basename "$src" .al)"
    if "$COMPILER" --test "$src" > "build/tests/$name.tests" 2>&1; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL $src (test fn)"
        cat "build/tests/$name.tests"
    fi
done

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
