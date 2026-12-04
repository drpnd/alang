#!/bin/bash
# Run Gemma inference using MLX backend (GPU-accelerated)
#
# Usage:
#   ./mlx_backend/run_gemma.sh /tmp/gemma_weights.bin "Your prompt"
#   ./mlx_backend/run_gemma.sh /tmp/gemma_weights.bin "Your prompt" --max-tokens 50

WEIGHTS="${1:?Usage: $0 <weights.bin> [prompt] [--max-tokens N]}"
PROMPT="${2:-}"
shift 2 2>/dev/null || shift 1

cd "$(dirname "$0")/.."
python3 mlx_backend/mlx_runtime.py --weights "$WEIGHTS" --prompt "$PROMPT" "$@"
