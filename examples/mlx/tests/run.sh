#!/bin/bash
# The tests of lib/mlx.al and examples/mlx on Apple's GPU (macOS on Apple
# silicon, with the Python package mlx, which has MLX's headers and
# library, and NumPy):
#
# - lib/tests/mlx_test.al: handles and marks, failures and their reasons,
#   kernels of Metal, the CPU against the GPU; and every operation written
#   as files of NumPy that lib/tests/mlx_check.py computes again;
# - the examples: matmul (rows against alang on the CPU), mandelbrot (a
#   kernel of Metal against alang on the CPU), attention (the operations
#   of a transformer's attention against alang on the CPU).
#
#   bash examples/mlx/tests/run.sh
#
# ALANG_COMPILER and DFVM_AS name the two tools (selfhost/tests/common.sh);
# PYTHON or MLX_PREFIX where MLX is (tools/mlx/build.sh).  Elsewhere than
# on such a Mac it says so and passes.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
    echo "MLX: left out (not a Mac with Apple silicon)"
    exit 0
fi
# a Python with mlx (with its headers) and NumPy, for the build and the check
PY=""
for py in ${PYTHON:-} python3 /opt/local/bin/python3 /opt/homebrew/bin/python3 /usr/local/bin/python3; do
    command -v "$py" > /dev/null 2>&1 || continue
    if "$py" -E -c 'import mlx, numpy, os; p = list(mlx.__path__)[0]; assert os.path.exists(p + "/include/mlx/mlx.h")' 2> /dev/null; then
        PY="$py"
        break
    fi
done
if [ -z "$PY" ] && [ -z "${MLX_PREFIX:-}" ]; then
    echo "MLX: left out (no python3 with mlx and numpy: pip install mlx numpy)"
    exit 0
fi
export PYTHON="${PY:-${PYTHON:-python3}}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
. "$ROOT/selfhost/tests/common.sh"
if ! use_compiler || ! use_dfvm_as "$WORK"; then
    echo "run.sh: could not build the tools (set ALANG_COMPILER and DFVM_AS)" >&2
    exit 1
fi
case "$COMPILER" in
    /*) ;;
    *) COMPILER="$PWD/$COMPILER" ;;
esac
export ALANG_COMPILER="$COMPILER" DFVM_AS

fails=0
fail() {
    echo "FAIL: $*"
    fails=$((fails + 1))
}

build() {
    bash "$ROOT/tools/mlx/build.sh" "$ROOT/$1" "$WORK/$2" > "$WORK/$2.log" 2>&1 || {
        cat "$WORK/$2.log"
        fail "$1 does not build"
        return 1
    }
    if [ -s "$WORK/$2.log" ]; then
        cat "$WORK/$2.log"
        fail "$1 builds with messages"
    fi
}

if build lib/tests/mlx_test.al mlx_test; then
    "$PYTHON" -E "$ROOT/lib/tests/mlx_check.py" "$WORK/mlx_test" || fail "lib/tests/mlx_test.al"
fi
for ex in matmul mandelbrot attention; do
    if build "examples/mlx/$ex.al" "$ex"; then
        if (cd "$WORK" && "./$ex") > "$WORK/$ex.out" 2>&1 && tail -1 "$WORK/$ex.out" | grep -qx ok; then
            sed 's/^/  /' "$WORK/$ex.out"
            echo "$ex: ok"
        else
            cat "$WORK/$ex.out"
            fail "examples/mlx/$ex.al"
        fi
    fi
done

if [ "$fails" = 0 ]; then
    echo "All tests of lib/mlx.al and examples/mlx passed"
else
    echo "$fails tests of lib/mlx.al and examples/mlx failed"
    exit 1
fi
