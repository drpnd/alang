#!/bin/bash
# The tests of lib/fuse.al and examples/fuse:
#
# - lib/tests/fuse_test.al: requests as the kernel of Linux and the relay
#   of macOS send them, answered without a mount (everywhere);
# - where a file system can be mounted (Linux: /dev/fuse and fusermount3;
#   FreeBSD: /dev/fuse, mount_fusefs and vfs.usermount=1 or root; macOS:
#   macFUSE or FUSE-T, for which the relay is built here), memfs and
#   hellofs mounted for real: fs_check.py runs the same operations in
#   memfs and in a plain directory, and reads hellofs; a file system
#   whose program is killed goes away, also when the process of the
#   library that unmounts is killed with it; and a program whose mount
#   has ended leaves alone the next mount at the same place.
#
#   bash examples/fuse/tests/run.sh
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  FUSE_MOUNT=0 leaves the mounts out.
# Needs python3.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
WORK="$(mktemp -d)"
MNT="$WORK/mnt"
mkdir -p "$MNT" "$WORK/ref"

cleanup() {
    if [ -n "${PID:-}" ]; then kill -TERM "$PID" 2> /dev/null; fi
    unmount_it > /dev/null 2>&1
    rm -rf "$WORK"
}
trap cleanup EXIT

. "$ROOT/selfhost/tests/common.sh"
if ! use_compiler || ! use_dfvm_as "$WORK"; then
    echo "run.sh: could not build the tools (set ALANG_COMPILER and DFVM_AS)" >&2
    exit 1
fi
case "$COMPILER" in
    /*) ;;
    *) COMPILER="$PWD/$COMPILER" ;;
esac

fails=0
fail() {
    echo "FAIL: $*"
    fails=$((fails + 1))
}

# build SOURCE OUT: from the top of the repository, where the imports are
build() {
    if ! (cd "$ROOT" && "$COMPILER" "$1" "$2.dfasm") > "$2.log" 2>&1 \
        || ! "$DFVM_AS" "$2.dfasm" "$2" --exec $TARGET_FLAGS >> "$2.log" 2>&1; then
        cat "$2.log"
        fail "$1 does not build"
        return 1
    fi
    if [ -s "$2.log" ]; then
        cat "$2.log"
        fail "$1 builds with warnings"
    fi
}
build lib/tests/fuse_test.al "$WORK/fuse_test"
build examples/fuse/hellofs.al "$WORK/hellofs"
build examples/fuse/memfs.al "$WORK/memfs"

if [ -x "$WORK/fuse_test" ]; then
    "$WORK/fuse_test" || fail "lib/tests/fuse_test.al"
fi

# Can this machine mount?
OS="$(uname -s)"
why=""
case "$OS" in
    Linux)
        if [ ! -r /dev/fuse ] || [ ! -w /dev/fuse ]; then
            why="no /dev/fuse"
        elif ! command -v fusermount3 > /dev/null && ! command -v fusermount > /dev/null; then
            why="no fusermount3 (the package fuse3)"
        fi ;;
    FreeBSD)
        if [ ! -c /dev/fuse ]; then
            why="no /dev/fuse (kldload fusefs)"
        elif [ "$(id -u)" != 0 ] && [ "$(sysctl -n vfs.usermount 2> /dev/null)" != 1 ]; then
            why="neither root nor vfs.usermount=1"
        fi ;;
    Darwin)
        if bash "$ROOT/tools/fuse/build.sh" "$WORK/bin" > "$WORK/relay.log" 2>&1; then
            export ALANG_FUSE_RELAY="$WORK/bin/alang-fuse-relay"
        else
            why="no relay: $(tail -1 "$WORK/relay.log")"
        fi ;;
    *) why="not a system of lib/fuse.al" ;;
esac
if [ "${FUSE_MOUNT:-1}" = 0 ]; then
    why="FUSE_MOUNT=0"
fi

unmount_it() {
    if [ "$OS" = Linux ]; then
        fusermount3 -u "$MNT" 2> /dev/null || fusermount -u "$MNT"
    else
        umount "$MNT"
    fi
}

# is_mounted SECONDS WANT: within SECONDS the mount is there (WANT 1) or
# gone (WANT 0).  A mount whose program has ended and that nothing
# unmounted is there too: the mount point gives an error (ENOTCONN on
# Linux, ENXIO on FreeBSD), which os.path.ismount takes for no mount.
is_mounted() {
    python3 - "$MNT" "$1" "$2" << 'EOF'
import os, sys, time
end = time.time() + float(sys.argv[2])
want = sys.argv[3] == "1"
while True:
    try:
        os.lstat(sys.argv[1])
        got = os.path.ismount(sys.argv[1])
    except OSError:
        got = True
    if got == want:
        sys.exit(0)
    if time.time() > end:
        sys.exit(1)
    time.sleep(0.05)
EOF
}

# serve NAME: the file system in the background, mounted at MNT
serve() {
    "$WORK/$1" "$MNT" > "$WORK/$1.out" 2>&1 &
    PID=$!
    if ! is_mounted 10 1; then
        cat "$WORK/$1.out"
        fail "$1 did not mount"
        kill -TERM "$PID" 2> /dev/null
        PID=""
        return 1
    fi
}

# finish NAME: unmount, and the program ends by itself with status 0
finish() {
    unmount_it || fail "$1: no unmount"
    local status=0
    wait "$PID" || status=$?
    PID=""
    [ "$status" = 0 ] || fail "$1 ended with status $status"
    if [ -s "$WORK/$1.out" ]; then
        cat "$WORK/$1.out"
        fail "$1 wrote messages"
    fi
}

if [ -n "$why" ]; then
    echo "mounts: left out ($why)"
elif [ "$fails" = 0 ]; then
    if serve memfs; then
        python3 "$ROOT/examples/fuse/tests/fs_check.py" memfs "$MNT" "$WORK/ref" || fail "memfs"
        finish memfs
    fi
    if serve hellofs; then
        python3 "$ROOT/examples/fuse/tests/fs_check.py" hellofs "$MNT" || fail "hellofs"
        finish hellofs
    fi
    # the program is killed: the file system goes away
    if serve memfs; then
        echo x > "$MNT/x"
        kill -TERM "$PID"
        wait "$PID" 2> /dev/null
        PID=""
        if is_mounted 10 0; then
            echo "killed: unmounted"
        else
            fail "memfs was killed and its file system stayed"
            unmount_it
        fi
    fi
    if [ "$OS" != Darwin ]; then
        # the program and the process of the library that unmounts are
        # killed together (pkill NAME, which on FreeBSD names both,
        # timeout(1), a service manager): the file system goes away
        if serve memfs; then
            kill -TERM "$PID" $(pgrep -P "$PID")
            wait "$PID" 2> /dev/null
            PID=""
            if is_mounted 10 0; then
                echo "killed with its guard: unmounted"
            else
                fail "memfs and its guard were killed and the file system stayed"
                unmount_it
            fi
        fi
        # a program whose mount has ended leaves alone the file system
        # that is at its mount point now (it ends after its unmount)
        if [ "$OS" = Linux ] && serve memfs; then
            # Linux unmounts without asking the program, which is
            # stopped meanwhile; hellofs is mounted at the same place
            OLD=$PID
            kill -STOP "$OLD"
            unmount_it
            if serve hellofs; then
                kill -CONT "$OLD"
                wait "$OLD" || fail "memfs ended with status $?"
                if [ -e "$MNT/hello" ]; then
                    echo "mounted again before the old program ended: the new mount stays"
                else
                    fail "memfs ended after its unmount and unmounted hellofs, mounted after it"
                fi
                finish hellofs
            else
                kill -CONT "$OLD"
                wait "$OLD"
            fi
        elif [ "$OS" = FreeBSD ] && serve memfs; then
            # FreeBSD asks the program (DESTROY) before an unmount ends,
            # and mounts over a mount: hellofs over memfs, unmounted
            BELOW=$PID
            echo below > "$MNT/below"
            "$WORK/hellofs" "$MNT" > "$WORK/hellofs.out" 2>&1 &
            PID=$!
            for _ in $(seq 100); do
                [ -e "$MNT/hello" ] && break
                sleep 0.1
            done
            if [ -e "$MNT/hello" ]; then
                finish hellofs
            else
                cat "$WORK/hellofs.out"
                fail "hellofs did not mount over memfs"
                kill -TERM "$PID" 2> /dev/null
                wait "$PID" 2> /dev/null
            fi
            PID=$BELOW
            if [ "$(cat "$MNT/below" 2> /dev/null)" = below ]; then
                echo "mounted over and unmounted: the mount below stays"
            else
                fail "hellofs was mounted over memfs and unmounted, and memfs went too"
            fi
            finish memfs
        fi
    fi
fi

if [ "$fails" = 0 ]; then
    echo "All tests of lib/fuse.al and examples/fuse passed"
else
    echo "$fails tests of lib/fuse.al and examples/fuse failed"
    exit 1
fi
