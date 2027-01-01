#!/bin/bash
# The seed: the compiler and the DFVM assembler that build the compiler and
# the assembler of this checkout.
#
# The compiler (parser.al) and the assembler (dfvm_as.al) are written in
# alang, so a compiler and an assembler have to be there before them.
# Those are the seed: the programs of the commit that selfhost/SEED names,
# a tag.  The seed of that commit is named in its own selfhost/SEED, and so
# on back to the tag c-bootstrap, the last commit with the C bootstrap:
# there a C compiler, yacc and flex build the first compiler and assembler
# (macOS on arm64 only).  A commit is built by its own fixed point
# (selfhost/tests/run_fixed_point.sh), which also checks it, and the seed
# is the compiler and the assembler of its third generation.
#
# Usage:
#   selfhost/seed.sh                     the seed for this machine
#   selfhost/seed.sh --target=linux --x86-64
#                                        the seed for another system,
#                                        written by this machine's seed
#   selfhost/seed.sh --hashes            the lines of selfhost/SEED.sha256
#                                        for the tag in selfhost/SEED
#   selfhost/seed.sh --check             checks selfhost/SEED.sha256
#                                        against the seed of this machine
#                                        and those it writes for the others
#   selfhost/seed.sh --pack DIR          the files of the release of the
#                                        tag: DIR/alang-seed-SYSTEM.tar.gz
#                                        for Linux and FreeBSD
#
# Prints the directory that holds the seed: parser and dfvm-as, and their
# DFVM assembly parser.dfasm and dfvm_as.dfasm.  The seed is kept in
# $ALANG_SEED_DIR (default ~/.cache/alang/seed), in a directory for the tag
# and the system, such as seed-const/Darwin-arm64.
#
# On macOS (arm64) the seed is built once from the source of the tag.
# Elsewhere it cannot be built (the C bootstrap at the tag c-bootstrap
# writes programs for macOS only), so it is downloaded once from the
# release of the repository named after the tag, the file
# alang-seed-SYSTEM.tar.gz, and each of its four files is checked against
# selfhost/SEED.sha256 before it is kept.  Those hashes are what the seed
# of a Mac writes for that system (seed.sh --check, which CI runs on
# macOS), so a downloaded seed is byte for byte the one that a Mac builds
# from C.  A seed that a Mac wrote with seed.sh --target=... may also be
# copied to the same place by hand:
#   TAG/Linux-x86_64     --target=linux --x86-64
#   TAG/Linux-aarch64    --target=linux --aarch64
#   TAG/FreeBSD-amd64    --target=freebsd --x86-64
#   TAG/FreeBSD-arm64    --target=freebsd --aarch64
#
# A new seed: tag a commit whose fixed point passes, name the tag in
# selfhost/SEED, write selfhost/SEED.sha256 on a Mac with seed.sh --hashes,
# and make a release of the tag with the files of seed.sh --pack DIR
# (gh release create TAG DIR/*).
#
# Environment:
#   ALANG_SEED_DIR   where seeds are kept
#   ALANG_SEED_URL   where seeds are downloaded from, the release of TAG
#                    being ALANG_SEED_URL/TAG (default:
#                    https://github.com/drpnd/alang/releases/download);
#                    empty: never download
#   ALANG_SEED_GIT   the git repository that has the tags (default: the
#                    one of this checkout); set by this script for the
#                    commits it builds, which are not repositories

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SEED_DIR="${ALANG_SEED_DIR:-$HOME/.cache/alang/seed}"
GIT_DIR_OF_TAGS="${ALANG_SEED_GIT:-$ROOT}"
SEED_URL="${ALANG_SEED_URL-https://github.com/drpnd/alang/releases/download}"
HASHES="$ROOT/selfhost/SEED.sha256"
FILES="parser dfvm-as parser.dfasm dfvm_as.dfasm"
# The systems of a seed, and those of a release (a Mac builds its own).
SYSTEMS="Darwin-arm64 Linux-x86_64 Linux-aarch64 FreeBSD-amd64 FreeBSD-arm64"
RELEASED="Linux-x86_64 Linux-aarch64 FreeBSD-amd64 FreeBSD-arm64"

fail() {
    echo "seed.sh: $1" >&2
    exit 1
}

[ -f "$ROOT/selfhost/SEED" ] || fail "no selfhost/SEED in $ROOT"
REF="$(tr -d ' \n' < "$ROOT/selfhost/SEED")"
[ -n "$REF" ] || fail "selfhost/SEED is empty"

# system_name [OPTIONS]
# The name of this system, as uname gives it, or of the system that the
# assembler options name.
system_name() {
    if [ $# -eq 0 ]; then
        echo "$(uname -s)-$(uname -m)"
        return 0
    fi
    local os="" cpu="" arg
    for arg in "$@"; do
        case "$arg" in
            --target=macos) os=Darwin ;;
            --target=linux) os=Linux ;;
            --target=freebsd) os=FreeBSD ;;
            --aarch64) cpu=aarch64 ;;
            --x86-64) cpu=x86-64 ;;
            *) return 1 ;;
        esac
    done
    [ -n "$os" ] || return 1
    case "$os/$cpu" in
        Darwin/|Darwin/aarch64) echo "Darwin-arm64" ;;
        Linux/|Linux/x86-64) echo "Linux-x86_64" ;;
        Linux/aarch64) echo "Linux-aarch64" ;;
        FreeBSD/|FreeBSD/x86-64) echo "FreeBSD-amd64" ;;
        FreeBSD/aarch64) echo "FreeBSD-arm64" ;;
        *) return 1 ;;
    esac
}

# have_seed DIR
have_seed() {
    [ -x "$1/parser" ] && [ -x "$1/dfvm-as" ] \
        && [ -s "$1/parser.dfasm" ] && [ -s "$1/dfvm_as.dfasm" ]
}

# build_seed DIR
# Builds the commit of $REF in a new directory with its own fixed point
# and keeps the compiler and the assembler of its third generation in DIR.
build_seed() {
    local dir="$1" work
    git -C "$GIT_DIR_OF_TAGS" rev-parse -q --verify "$REF^{commit}" > /dev/null \
        || fail "the tag $REF is not in $GIT_DIR_OF_TAGS (git fetch --tags)"
    work="$(mktemp -d "${TMPDIR:-/tmp}/alang-seed.XXXXXX")" || fail "no directory for the build"
    echo "seed.sh: building the seed $REF in $work" >&2
    mkdir "$work/src"
    git -C "$GIT_DIR_OF_TAGS" archive "$REF" | tar -x -C "$work/src" \
        || fail "could not take $REF out of $GIT_DIR_OF_TAGS"
    # The commit's own scripts build it: from its seed, or from C.  They
    # must not take a compiler or an assembler of this checkout.
    ( unset ALANG_COMPILER DFVM_AS
      export ALANG_SEED_DIR="$SEED_DIR" ALANG_SEED_GIT="$GIT_DIR_OF_TAGS"
      bash "$work/src/selfhost/tests/run_fixed_point.sh" "$work/fp" ) > "$work/fp.log" 2>&1
    if ! grep -q '^PASS: fixed point' "$work/fp.log" || grep -q '^FAIL\|^SKIP' "$work/fp.log"; then
        fail "the fixed point of $REF did not pass (see $work/fp.log)"
    fi
    mkdir -p "$dir.new.$$" || fail "cannot write $dir"
    cp "$work/fp/g3/parser" "$work/fp/g3/dfvm-as" "$work/fp/g3/parser.dfasm" \
        "$work/fp/g3/dfvm_as.dfasm" "$dir.new.$$/" || fail "cannot write $dir"
    rm -rf "$dir"
    mv "$dir.new.$$" "$dir" || fail "cannot write $dir"
    rm -rf "$work"
}

# system_flags NAME
# The assembler options that write programs for the system NAME.
system_flags() {
    case "$1" in
        Darwin-arm64) echo "--target=macos --aarch64" ;;
        Linux-x86_64) echo "--target=linux --x86-64" ;;
        Linux-aarch64) echo "--target=linux --aarch64" ;;
        FreeBSD-amd64) echo "--target=freebsd --x86-64" ;;
        FreeBSD-arm64) echo "--target=freebsd --aarch64" ;;
        *) return 1 ;;
    esac
}

# sha_of FILE
sha_of() {
    if command -v sha256sum > /dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum > /dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        sha256 -q "$1"
    fi
}

# pinned NAME FILE
# The hash of FILE of the seed for the system NAME in selfhost/SEED.sha256.
pinned() {
    [ -f "$HASHES" ] || return 1
    awk -v p="$REF/$1/$2" '$1 !~ /^#/ && $2 == p { print $1; found = 1 } END { exit !found }' "$HASHES"
}

# fetch_url URL FILE
fetch_url() {
    if command -v curl > /dev/null 2>&1; then
        curl -fsSL -o "$2" "$1"
    elif command -v wget > /dev/null 2>&1; then
        wget -q -O "$2" "$1"
    elif command -v fetch > /dev/null 2>&1; then
        fetch -q -o "$2" "$1"
    else
        echo "seed.sh: no curl, wget or fetch to download with" >&2
        return 1
    fi
}

# download_seed DIR NAME
# Downloads the seed for the system NAME from the release of the tag,
# checks its files against selfhost/SEED.sha256 and keeps them in DIR.
download_seed() {
    local dir="$1" name="$2" url work f want got
    [ -n "$SEED_URL" ] || return 1
    pinned "$name" parser > /dev/null \
        || fail "selfhost/SEED.sha256 has no hashes for $REF/$name, so a seed for it cannot be downloaded"
    url="$SEED_URL/$REF/alang-seed-$name.tar.gz"
    work="$(mktemp -d "${TMPDIR:-/tmp}/alang-seed.XXXXXX")" || fail "no directory for the download"
    echo "seed.sh: downloading the seed $REF for $name from $url" >&2
    if ! fetch_url "$url" "$work/seed.tar.gz"; then
        rm -rf "$work"
        echo "seed.sh: could not download $url" >&2
        return 1
    fi
    mkdir "$work/x"
    # only the four files, whatever else the archive holds
    # shellcheck disable=SC2086
    tar -xzf "$work/seed.tar.gz" -C "$work/x" $FILES 2> /dev/null \
        || { rm -rf "$work"; fail "$url is not an archive of a seed"; }
    for f in $FILES; do
        want="$(pinned "$name" "$f")"
        got="$(sha_of "$work/x/$f")"
        if [ -z "$want" ] || [ "$got" != "$want" ]; then
            rm -rf "$work"
            fail "$f of $url is not the file that selfhost/SEED.sha256 names (sha256 $got, not $want): nothing was kept"
        fi
    done
    chmod 755 "$work/x/parser" "$work/x/dfvm-as"
    mkdir -p "$(dirname "$dir")" "$dir.new.$$" || fail "cannot write $dir"
    for f in $FILES; do
        cp "$work/x/$f" "$dir.new.$$/" || fail "cannot write $dir"
    done
    rm -rf "$dir" "$work"
    mv "$dir.new.$$" "$dir" || fail "cannot write $dir"
    echo "seed.sh: the seed is in $dir" >&2
}

HOST_NAME="$(system_name)"
HOST_DIR="$SEED_DIR/$REF/$HOST_NAME"
if ! have_seed "$HOST_DIR"; then
    if [ "$HOST_NAME" = "Darwin-arm64" ]; then
        build_seed "$HOST_DIR"
    else
        download_seed "$HOST_DIR" "$HOST_NAME"
    fi
    if ! have_seed "$HOST_DIR"; then
        HINT="$(system_flags "$HOST_NAME")" || HINT="--target=..."
        fail "no seed in $HOST_DIR: copy there the one that selfhost/seed.sh $HINT writes on a Mac, or set ALANG_COMPILER and DFVM_AS to a compiler and an assembler that run here"
    fi
fi

# write_seed NAME DIR
# The seed for the system NAME in the new directory DIR: this machine's,
# or written by its assembler.
write_seed() {
    local name="$1" dir="$2" flags
    mkdir -p "$dir" || return 1
    if [ "$name" = "$HOST_NAME" ]; then
        # shellcheck disable=SC2086
        ( cd "$HOST_DIR" && cp $FILES "$dir/" )
        return
    fi
    flags="$(system_flags "$name")" || return 1
    # shellcheck disable=SC2086
    "$HOST_DIR/dfvm-as" "$HOST_DIR/parser.dfasm" "$dir/parser" --exec $flags > /dev/null 2>&1 \
        && "$HOST_DIR/dfvm-as" "$HOST_DIR/dfvm_as.dfasm" "$dir/dfvm-as" --exec $flags > /dev/null 2>&1 \
        && cp "$HOST_DIR/parser.dfasm" "$HOST_DIR/dfvm_as.dfasm" "$dir/"
}

# hashes WORK
# The lines of selfhost/SEED.sha256 for every system; WORK is scratch.
hashes() {
    local name f
    for name in $SYSTEMS; do
        write_seed "$name" "$1/$name" || fail "the seed's assembler could not write the seed for $name"
        for f in $FILES; do
            echo "$(sha_of "$1/$name/$f")  $REF/$name/$f"
        done
    done
}

case "${1:-}" in
    --hashes)
        WORK="$(mktemp -d "${TMPDIR:-/tmp}/alang-seed.XXXXXX")" || fail "no scratch directory"
        echo "# The seed of selfhost/SEED for each system, file by file (sha256)."
        echo "# seed.sh checks a seed that it downloads against these lines;"
        echo "# seed.sh --hashes writes them, and seed.sh --check checks them."
        hashes "$WORK"
        rm -rf "$WORK"
        exit 0
        ;;
    --check)
        WORK="$(mktemp -d "${TMPDIR:-/tmp}/alang-seed.XXXXXX")" || fail "no scratch directory"
        hashes "$WORK" > "$WORK/now"
        grep -v '^#' "$HASHES" 2> /dev/null | grep -F " $REF/" > "$WORK/pinned"
        if ! diff "$WORK/pinned" "$WORK/now" > "$WORK/diff"; then
            cat "$WORK/diff" >&2
            rm -rf "$WORK"
            fail "selfhost/SEED.sha256 is not the seed $REF of this machine ($HOST_DIR): write it with selfhost/seed.sh --hashes"
        fi
        rm -rf "$WORK"
        echo "seed.sh: selfhost/SEED.sha256 is the seed $REF of this machine and what it writes for $SYSTEMS"
        exit 0
        ;;
    --pack)
        [ -n "${2:-}" ] || fail "--pack needs a directory"
        mkdir -p "$2" || fail "cannot write $2"
        OUTDIR="$(cd "$2" && pwd)"
        WORK="$(mktemp -d "${TMPDIR:-/tmp}/alang-seed.XXXXXX")" || fail "no scratch directory"
        for NAME in $RELEASED; do
            write_seed "$NAME" "$WORK/$NAME" || fail "the seed's assembler could not write the seed for $NAME"
            for F in $FILES; do
                [ "$(sha_of "$WORK/$NAME/$F")" = "$(pinned "$NAME" "$F")" ] \
                    || fail "$NAME/$F is not what selfhost/SEED.sha256 names: write it with selfhost/seed.sh --hashes first"
            done
            # shellcheck disable=SC2086
            tar -czf "$OUTDIR/alang-seed-$NAME.tar.gz" -C "$WORK/$NAME" $FILES \
                || fail "cannot write $OUTDIR/alang-seed-$NAME.tar.gz"
            echo "$OUTDIR/alang-seed-$NAME.tar.gz"
        done
        rm -rf "$WORK"
        exit 0
        ;;
esac

if [ $# -eq 0 ]; then
    echo "$HOST_DIR"
    exit 0
fi

NAME="$(system_name "$@")" || fail "unknown system: $*"
OUT="$SEED_DIR/$REF/$NAME"
if [ "$OUT" != "$HOST_DIR" ]; then
    rm -rf "$OUT.new.$$"
    write_seed "$NAME" "$OUT.new.$$" \
        || fail "the seed's assembler could not write the seed for $NAME"
    rm -rf "$OUT"
    mv "$OUT.new.$$" "$OUT" || fail "cannot write $OUT"
fi
echo "$OUT"
