#!/bin/bash
# Run the tests: every tests/NAME.al is built and run, and what it prints
# must be tests/NAME.out.  A test may give its standard input in
# tests/NAME.in.  Then the program itself is run on tests/main.in.
#
#   bash tests/run.sh
set -uo pipefail
cd "$(dirname "$0")/.."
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

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
