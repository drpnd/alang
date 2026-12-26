#!/bin/bash
# Build MLX, Apple's arrays on the GPU, from its source into a folder of
# its own, for lib/mlx.al and --backend mlx of lib/llm: its C++ headers,
# libmlx.dylib and mlx.metallib (the kernels of the GPU), with no Python.
#
#   bash tools/mlx/install.sh [PREFIX]          (PREFIX: ~/.alang/mlx)
#
# tools/mlx/build.sh finds MLX in ~/.alang/mlx by itself; for another
# PREFIX set MLX_PREFIX=PREFIX when building.  The programs it builds
# find libmlx.dylib in PREFIX/lib when they run (rpath), so keep the
# folder.
#
# It needs a Mac with Apple silicon, git, CMake (MacPorts: port install
# cmake; Homebrew: brew install cmake) and the compilers of Xcode or the
# Command Line Tools, with the compiler of Metal (xcrun metal; Xcode 26
# downloads it with xcodebuild -downloadComponent MetalToolchain).  The
# source comes from github.com/ml-explore/mlx at the tag MLX_VERSION
# (v0.33.0), and CMake fetches what MLX builds with (metal-cpp, fmt,
# nlohmann/json).  The build takes a few minutes (two on an M5 Max) and
# about 2 GB, removed after the install; PREFIX takes about 270 MB.  Run
# it again for another MLX_VERSION.
#
# MLX can also come from MacPorts (sudo port install mlx: /opt/local) or
# Homebrew (brew install mlx: /opt/homebrew), which tools/mlx/build.sh
# finds as well.
set -uo pipefail

VERSION="${MLX_VERSION:-v0.33.0}"
PREFIX="${1:-$HOME/.alang/mlx}"

fail() {
    echo "install.sh: $*" >&2
    exit 1
}

[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] \
    || fail "MLX on the GPU is for macOS on Apple silicon"
command -v git > /dev/null 2>&1 || fail "no git (xcode-select --install)"
command -v cmake > /dev/null 2>&1 \
    || fail "no cmake (MacPorts: sudo port install cmake; Homebrew: brew install cmake)"
xcrun -sdk macosx metal --version > /dev/null 2>&1 \
    || fail "no compiler of Metal (xcodebuild -downloadComponent MetalToolchain)"

mkdir -p "$PREFIX" || fail "cannot make $PREFIX"
PREFIX="$(cd "$PREFIX" && pwd)"
WORK="$PREFIX/build-$VERSION"
rm -rf "$WORK"
trap 'rm -rf "$WORK"' EXIT

echo "MLX $VERSION into $PREFIX"
git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$VERSION" https://github.com/ml-explore/mlx.git "$WORK/src" \
    || fail "could not fetch MLX $VERSION"
cmake -S "$WORK/src" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" -DBUILD_SHARED_LIBS=ON \
    -DMLX_BUILD_TESTS=OFF -DMLX_BUILD_EXAMPLES=OFF -DMLX_BUILD_BENCHMARKS=OFF \
    -DMLX_BUILD_PYTHON_BINDINGS=OFF -DMLX_BUILD_PYTHON_STUBS=OFF \
    -DMLX_BUILD_GGUF=OFF -DMLX_USE_CCACHE=OFF > "$WORK/configure.log" 2>&1 || {
    tail -30 "$WORK/configure.log" >&2
    fail "CMake could not configure MLX"
}
cmake --build "$WORK/build" -j "$(sysctl -n hw.ncpu)" > "$WORK/build.log" 2>&1 || {
    grep -E 'error|Error' "$WORK/build.log" | head -30 >&2
    fail "MLX did not build"
}
cmake --install "$WORK/build" > "$WORK/install.log" 2>&1 || {
    tail -30 "$WORK/install.log" >&2
    fail "MLX did not install"
}
[ -f "$PREFIX/include/mlx/mlx.h" ] && [ -f "$PREFIX/lib/libmlx.dylib" ] \
    && [ -f "$PREFIX/lib/mlx.metallib" ] || fail "$PREFIX has no MLX after the install"
echo "$VERSION" > "$PREFIX/VERSION"
echo "installed MLX $VERSION in $PREFIX"
