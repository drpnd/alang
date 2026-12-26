#!/bin/bash
# Build examples/gemma4_cpu/fast/gemma4_fast.al into an executable file.
#
#   bash examples/gemma4_cpu/fast/build.sh [OUT]          (OUT: /tmp/gemma4_fast)
#
# lib/llm/build.sh builds it: on macOS with MLX (the Python package mlx)
# with both engines, the CPU's and the GPU's (--backend mlx), linked with
# MLX; elsewhere, or with ALANG_MLX=0, by the DFVM assembler alone
# (--exec: no C compiler, no linker and no library), with the CPU engine.
# ALANG_COMPILER and DFVM_AS name the compiler and the assembler; without
# them the script builds them with the seed (selfhost/seed.sh,
# selfhost/tests/common.sh), as the test scripts do.  On Linux and
# FreeBSD give them (the tools of run_fixed_point.sh, for example), or a
# seed.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
exec bash "$ROOT/lib/llm/build.sh" "$ROOT/examples/gemma4_cpu/fast/gemma4_fast.al" "${1:-/tmp/gemma4_fast}"
