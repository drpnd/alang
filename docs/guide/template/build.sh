#!/bin/bash
# Build the program: build/wc from src/main.al.
#
#   bash build.sh                              for this machine
#   bash build.sh --target=linux --x86-64      for another system (any
#                                              options of dfvm-as)
#
# The tools come from ALANG_COMPILER and DFVM_AS (. ~/.alang/env.sh sets
# them), else parser and dfvm-as on the PATH.  The compiler runs in this
# folder, where `lib` is a link to the libraries of the alang repository.
set -euo pipefail
cd "$(dirname "$0")"
COMPILER="${ALANG_COMPILER:-parser}"
ASSEMBLER="${DFVM_AS:-dfvm-as}"
if [ ! -e lib ]; then
    [ -n "${ALANG_HOME:-}" ] || { echo "build.sh: set ALANG_HOME (. ~/.alang/env.sh)" >&2; exit 1; }
    ln -s "$ALANG_HOME/lib" lib
fi
mkdir -p build

# build SOURCE OUTPUT [OPTIONS...]
build() {
    local src="$1" out="$2"
    shift 2
    if ! "$COMPILER" "$src" "$out.dfasm" > "$out.log" 2>&1; then
        sed 's/PARSE DONE//; s/DFVM GEN DONE//' "$out.log" >&2
        echo "build.sh: $src did not compile" >&2
        return 1
    fi
    "$ASSEMBLER" "$out.dfasm" "$out" --exec "$@"
}

if [ "${1:-}" != "--source" ]; then
    build src/main.al build/wc "$@"
    echo build/wc
else
    # used by tests/run.sh: bash build.sh --source FILE OUTPUT
    build "$2" "$3"
fi
