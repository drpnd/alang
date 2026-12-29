#!/bin/bash
# Writes lib/llm/cuda_kernels.al from lib/llm/cuda_kernels.cu: the kernels
# of the engine on NVIDIA's GPUs (cuda_engine.al) as the text of PTX, which
# the program gives the driver, so that it needs no file beside it and no
# CUDA toolkit.  Run it after every change to cuda_kernels.cu, where nvcc
# is (Linux; the CUDA toolkit, or pip's nvidia-cuda-nvcc with
# nvidia-cuda-runtime and nvidia-cuda-cccl).  --check writes nothing and
# fails when cuda_kernels.al is not what it would write (with the same
# nvcc).
#
#   bash lib/llm/cuda_embed.sh [--check]
#
# NVCC names nvcc (default: nvcc on PATH).  The PTX is for compute
# capability 8.0 (sm_80, Ampere) and later, and says PTX 7.0, which the
# drivers of CUDA 11 and later read: the driver compiles it for its GPU.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NVCC="${NVCC:-nvcc}"
command -v "$NVCC" > /dev/null || { echo "cuda_embed.sh: no nvcc (set NVCC)" >&2; exit 1; }
NVCC="$(command -v "$NVCC")"
INC=()
# pip's packages keep libcu++ (<nv/target>) in include/cccl
if [ -d "$(dirname "$NVCC")/../include/cccl" ]; then
    INC=(-I"$(dirname "$NVCC")/../include/cccl")
fi
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PATH="$(dirname "$NVCC"):$PATH" "$NVCC" "${INC[@]}" -ptx -arch=compute_80 -O3 \
    -o "$WORK/k.ptx" "$HERE/cuda_kernels.cu" || { echo "cuda_embed.sh: nvcc failed" >&2; exit 1; }
VERSION="$("$NVCC" --version | grep -o 'release [0-9.]*' | head -1)"
python3 - "$WORK/k.ptx" "$HERE/cuda_kernels.al" "$VERSION" "${1:-}" <<'PY'
import sys
src, dst, version, mode = sys.argv[1:5]
lines = []
for line in open(src, encoding='ascii').read().split('\n'):
    t = line.strip()
    if not t or t.startswith('//'):
        continue
    if t.startswith('.version '):
        t = '.version 7.0'
    lines.append(t.replace('\\', '\\\\').replace('"', '\\"'))
out = ['// lib/llm/cuda_kernels.al: the kernels of lib/llm/cuda_kernels.cu as the',
       '// text of PTX, for the engine on NVIDIA\'s GPUs (cuda_engine.al).',
       '// lib/llm/cuda_embed.sh wrote this file with nvcc (CUDA ' + version.split()[-1] + '):',
       '// change cuda_kernels.cu, and run the script.',
       '',
       'import "lib/buf.al"',
       '',
       '// The text of the module at the end of b.',
       'fn cuda_kernels_ptx(b: *Buf) (r: i64) {',
       '    mut r = 1']
for i in range(0, len(lines), 64):
    out.append('    mut r = buf_str(b, "' + '\n'.join(lines[i:i + 64]) + '\n")')
out += ['}', '']
text = '\n'.join(out)
if mode == '--check':
    try:
        same = open(dst).read() == text
    except OSError:
        same = False
    if not same:
        print('lib/llm/cuda_kernels.al is not what lib/llm/cuda_embed.sh writes from lib/llm/cuda_kernels.cu: run it')
        sys.exit(1)
else:
    open(dst, 'w').write(text)
    print('wrote', dst, '(%d lines of PTX)' % len(lines))
PY
