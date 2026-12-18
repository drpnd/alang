#!/bin/bash
# Compile a program of alang into an object file for an iOS app.
#
#   ios/alang-object.sh [--target=ios|ios-simulator] [--root DIR] SOURCE.al OUTPUT.o
#
# The object file goes into the app with the Swift package ios/AlangKit
# (dfvm/ASSEMBLY.md, "iOS").  In a Run Script phase of Xcode the target
# follows the platform being built (PLATFORM_NAME): an iPhone or iPad
# (--target=ios) or the simulator (--target=ios-simulator), as in the
# project of examples/ios:
#
#   "$SRCROOT/../../ios/alang-object.sh" --root "$SRCROOT/../.." \
#       "$SRCROOT/life.al" "$DERIVED_FILE_DIR/life.o"
#
# and the target links it with OTHER_LDFLAGS = $(DERIVED_FILE_DIR)/life.o.
# ios/alang-xcode.py writes such a project for any program.
#
# The compiler runs in DIR, where the imports of the program are found
# ("lib/ios.al"): the current directory unless given.  A project of its
# own has a link lib -> $ALANG_HOME/lib there (docs/guide).
#
# The tools: ALANG_COMPILER and DFVM_AS when set (Xcode passes the build
# settings of these names), else those of ~/.alang/env.sh
# (docs/guide/install.sh), else built from this repository with its seed
# and kept in ALANG_IOS_TOOLS (~/Library/Caches/alang-ios-tools) until its
# compiler or assembler changes.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TARGET=""
DIR="$PWD"
ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --target=ios|--target=ios-simulator) TARGET="${1#--target=}" ;;
        --root) DIR="$2"; shift ;;
        --root=*) DIR="${1#--root=}" ;;
        -*) echo "alang-object.sh: unknown option $1" >&2; exit 2 ;;
        *) ARGS+=("$1") ;;
    esac
    shift
done
if [ ${#ARGS[@]} -ne 2 ]; then
    echo "usage: alang-object.sh [--target=ios|ios-simulator] [--root DIR] SOURCE.al OUTPUT.o" >&2
    exit 2
fi
fail() {
    echo "alang-object.sh: $*" >&2
    exit 1
}
abs() {
    case "$1" in
        /*) echo "$1" ;;
        *) echo "$PWD/$1" ;;
    esac
}
SOURCE="$(abs "${ARGS[0]}")"
OUTPUT="$(abs "${ARGS[1]}")"
if [ -z "$TARGET" ]; then
    case "${PLATFORM_NAME:-iphonesimulator}" in
        iphoneos) TARGET=ios ;;
        iphonesimulator) TARGET=ios-simulator ;;
        *) fail "the platform $PLATFORM_NAME is no iOS" ;;
    esac
fi

# The tools of this repository, built with its seed once and kept.
repo_tools() {
    local cache="${ALANG_IOS_TOOLS:-$HOME/Library/Caches/alang-ios-tools}"
    mkdir -p "$cache" || return 1
    if [ -x "$cache/parser" ] && [ -x "$cache/dfvm-as" ] \
        && [ ! "$REPO/selfhost/parser.al" -nt "$cache/parser" ] \
        && [ ! "$REPO/selfhost/dfvm_as.al" -nt "$cache/dfvm-as" ]; then
        ALANG_COMPILER="$cache/parser"
        DFVM_AS="$cache/dfvm-as"
        return 0
    fi
    echo "alang-object.sh: building the compiler and the assembler into $cache"
    local work
    work="$(mktemp -d)" || return 1
    (
        ROOT="$REPO"
        unset ALANG_COMPILER DFVM_AS
        . "$REPO/selfhost/tests/common.sh"
        use_compiler && use_dfvm_as "$work" \
            && cp "$COMPILER" "$cache/parser.new" && cp "$DFVM_AS" "$cache/dfvm-as.new"
    ) || { rm -rf "$work"; return 1; }
    rm -rf "$work"
    mv "$cache/parser.new" "$cache/parser" && mv "$cache/dfvm-as.new" "$cache/dfvm-as" || return 1
    ALANG_COMPILER="$cache/parser"
    DFVM_AS="$cache/dfvm-as"
}

if [ -z "${ALANG_COMPILER:-}" ] || [ -z "${DFVM_AS:-}" ]; then
    if [ -f "$HOME/.alang/env.sh" ]; then
        . "$HOME/.alang/env.sh"
    else
        repo_tools || fail "could not build the compiler and the assembler with the seed"
    fi
fi

cd "$DIR" || fail "no folder $DIR"
mkdir -p "$(dirname "$OUTPUT")" || exit 1
"$ALANG_COMPILER" "$SOURCE" "$OUTPUT.dfasm" || fail "$SOURCE did not compile"
"$DFVM_AS" "$OUTPUT.dfasm" "$OUTPUT" --object --target=$TARGET || fail "the assembler failed"
rm -f "$OUTPUT.dfasm"
