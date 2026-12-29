#!/bin/bash
# Tests of the web as a target (dfvm-as --exec --target=web): the
# WebAssembly modules that the DFVM assembler writes and web/alang.js.
#
# Usage:
#   ./selfhost/tests/run_web_tests.sh
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   see common.sh
#   WEB_FUZZ=N                random programs of 200 functions to compare
#                             with machine code (default 10)
#
# Needs deno, which runs the modules here, and Python 3.  The modules print
# what the same programs print as machine code of this machine:
#   - every example of examples.expect that needs no network
#   - random functions with every kind of branches (web_fuzz.py)
#   - the memory allocator and files (web_rt.al)
#   - the compiler and the assembler themselves: as modules they must write
#     the same files, byte for byte, as they do as machine code
# and the values between alang and JavaScript keep their types
# (web_host_test.js).  run_dfvm_tests.sh runs its programs as modules too.
# lib/tests/web_test.sh makes the test of lib/web.al for a browser by hand;
# lib/tests/web_chrome.sh runs the pages of lib/web.al and lib/web_worker.al
# in Chrome, at the end (WEB_CHROME=0 leaves it out).

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0

. "$ROOT/selfhost/tests/common.sh"

if ! command -v deno > /dev/null; then
    echo "run_web_tests.sh needs deno (https://deno.com)"
    exit 1
fi
if ! use_compiler || ! { cd "$ROOT" && use_dfvm_as "$TMPDIR"; }; then
    echo "FAIL: could not build the compiler and the assembler"
    exit 1
fi

pass() {
    echo "PASS: $1"
    PASS=$((PASS + 1))
}

fail() {
    echo "FAIL: $1"
    FAIL=$((FAIL + 1))
}

# web MODULE [ARG...]
web() {
    deno run -A "$ROOT/selfhost/tests/web_run.js" "$@"
}

# limit SECONDS COMMAND...
# Ends the command after that time.
limit() {
    perl -e 'alarm shift; exec @ARGV' "$@"
}

# make_module NAME DFASM
make_module() {
    "$DFVM_AS" "$2" "$TMPDIR/$1.wasm" --exec --target=web > "$TMPDIR/$1.weblog" 2>&1
}

# same_test NAME DFASM [ARG...]
# The program as machine code and as a module: the same output and status.
same_test() {
    local name="$1" asm="$2"
    shift 2
    if ! "$DFVM_AS" "$asm" "$TMPDIR/$name.exe" --exec $TARGET_FLAGS > "$TMPDIR/$name.log" 2>&1; then
        fail "$name - no executable file: $(head -2 "$TMPDIR/$name.log")"
        return
    fi
    if ! make_module "$name" "$asm"; then
        if grep -q "not available on the web" "$TMPDIR/$name.weblog"; then
            echo "(left out: $name - $(sed -e 's/.*error: //' -e q "$TMPDIR/$name.weblog"))"
        else
            fail "$name - no module: $(head -2 "$TMPDIR/$name.weblog")"
        fi
        return
    fi
    limit 60 "$TMPDIR/$name.exe" "$@" < /dev/null > "$TMPDIR/$name.out1" 2> /dev/null
    local s1=$?
    limit 60 deno run -A "$ROOT/selfhost/tests/web_run.js" "$TMPDIR/$name.wasm" "$@" \
        < /dev/null > "$TMPDIR/$name.out2" 2> "$TMPDIR/$name.err"
    local s2=$?
    if [ $s1 -ne $s2 ]; then
        fail "$name - exit status $s2, as machine code $s1 $(head -2 "$TMPDIR/$name.err")"
    elif ! cmp -s "$TMPDIR/$name.out1" "$TMPDIR/$name.out2"; then
        fail "$name - another output: $(diff "$TMPDIR/$name.out1" "$TMPDIR/$name.out2" | head -4)"
    else
        pass "$name"
    fi
}

# error_test NAME DFASM_TEXT MESSAGE [OPTION...]
# The assembler refuses the text with the message and writes no file.
error_test() {
    local name="$1" message="$3"
    printf '%s\n' "$2" > "$TMPDIR/$name.dfasm"
    shift 3
    [ $# -eq 0 ] && set -- --exec --target=web
    "$DFVM_AS" "$TMPDIR/$name.dfasm" "$TMPDIR/$name.wasm" "$@" > "$TMPDIR/$name.log" 2>&1
    local rc=$?
    if [ $rc -eq 0 ] || [ -e "$TMPDIR/$name.wasm" ]; then
        fail "$name - the assembler accepted it"
    elif ! grep -qF -- "$message" "$TMPDIR/$name.log"; then
        fail "$name - expected '$message', got: $(head -3 "$TMPDIR/$name.log")"
    else
        pass "$name"
    fi
}

echo "--- Values between alang and JavaScript ---"

if compile_asm selfhost/tests/web_host.al "$TMPDIR/web_host.dfasm" "$TMPDIR/web_host.log" \
    && make_module web_host "$TMPDIR/web_host.dfasm" \
    && deno run -A selfhost/tests/web_host_test.js "$TMPDIR/web_host.wasm" > "$TMPDIR/web_host.out" 2>&1; then
    pass "web_host ($(tail -1 "$TMPDIR/web_host.out"))"
else
    fail "web_host"
    cat "$TMPDIR/web_host.log" "$TMPDIR/web_host.weblog" "$TMPDIR/web_host.out" 2> /dev/null
fi

echo "--- The runtime ---"

if compile_asm selfhost/tests/web_rt.al "$TMPDIR/web_rt.dfasm" "$TMPDIR/web_rt.log"; then
    same_test web_rt "$TMPDIR/web_rt.dfasm" "$TMPDIR/web_rt.file"
else
    fail "web_rt - $(cat "$TMPDIR/web_rt.log")"
fi

echo "--- Contracts ---"

# A contract that does not hold ends a module as it ends machine code: in
# a function and in a kernel fn, the same output, status 101 and message.
cat > "$TMPDIR/contracts.al" <<'EOF'
kernel fn k(xs: [i64], n: i64) (r: i64)
    requires n <= xs.len
    ensures r < 100
{
    let i: i64 = 0
    while i < n invariant i <= n {
        assert(xs[i] >= 0)
        mut r = r + xs[i]
        mut i = i + 1
    }
}
fn f(x: i64) (r: i64) requires x != 3 { mut r = x }
fn main() (r: i64) {
    let xs: [i64] = make([i64], 4)
    mut xs[0] = 60
    mut xs[1] = 30
    mut xs[2] = 20
    println(k(xs, 2))
    println(f(2))
    println(k(xs, 3))
    println(f(3))
    mut r = 0
}
EOF
if compile_asm "$TMPDIR/contracts.al" "$TMPDIR/contracts.dfasm" "$TMPDIR/contracts.log"; then
    same_test contracts "$TMPDIR/contracts.dfasm"
    if [ "$(cat "$TMPDIR/contracts.err")" = "$TMPDIR/contracts.al:3: ensures does not hold" ]; then
        pass "contracts_message"
    else
        fail "contracts_message - $(cat "$TMPDIR/contracts.err")"
    fi
else
    fail "contracts - $(cat "$TMPDIR/contracts.log")"
fi

echo "--- Processes ---"

# The web has no processes: os_fork, os_exec, os_wait and os_dup2 fail
# as a call that the system does not have, with -38.
cat > "$TMPDIR/processes.al" <<'EOF'
fn main() (r: i64) {
    let a: i64 = __malloc(16)
    __mem_store(a, 0)
    println(__os_fork())
    println(__os_exec("/bin/sh", a, a))
    println(__os_wait(1, a))
    println(__os_dup2(1, 2))
    mut r = 0
}
EOF
if compile_asm "$TMPDIR/processes.al" "$TMPDIR/processes.dfasm" "$TMPDIR/processes.log" \
    && make_module processes "$TMPDIR/processes.dfasm"; then
    got=$(limit 60 deno run -A "$ROOT/selfhost/tests/web_run.js" "$TMPDIR/processes.wasm" \
        < /dev/null 2>&1 | tr '\n' ' ')
    if [ "$got" = "-38 -38 -38 -38 " ]; then
        pass "processes"
    else
        fail "processes - $got"
    fi
else
    fail "processes - $(cat "$TMPDIR/processes.log" "$TMPDIR/processes.weblog" 2> /dev/null)"
fi

echo "--- Directories ---"

# Directories, renames, new files and locks: the same as machine code, in
# a folder of the machine (web_run.js), and in memory (web_host_test.js).
cat > "$TMPDIR/directories.al" <<'EOF'
import "lib/os.al"
import "lib/str.al"

fn main(args: [string]) (r: i64) {
    let top = args[1]
    let d = format("{top}/d")
    let f = format("{d}/f")
    let g = format("{d}/g")
    println(os_mkdir(top))
    println(os_mkdir(d))
    println(os_mkdir(d))
    let fd = os_create_new(f)
    println(fd >= 0)
    println(os_write(fd, str_bytes("one")))
    println(os_lock(fd, OS_LOCK_ALONE))
    println(os_lock(fd, OS_UNLOCK))
    println(os_close(fd))
    println(os_create_new(f))
    let e = os_write_file(g, str_bytes("two"))
    println(os_rename(g, f))
    println(os_open(g))
    let back = os_read_file(f)
    println(str_from(back))
    let dir = os_dir_open(d)
    while os_dir_next(dir) {
        print(str_from(dir.name))
        println(dir.kind)
    }
    os_dir_close(dir)
    println(os_rmdir(d) < 0)
    println(os_remove(f))
    println(os_rmdir(d))
    println(os_rmdir(top))
    mut r = 0
}
EOF
if compile_asm "$TMPDIR/directories.al" "$TMPDIR/directories.dfasm" "$TMPDIR/directories.log"; then
    same_test directories "$TMPDIR/directories.dfasm" "$TMPDIR/dirs"
else
    fail "directories - $(cat "$TMPDIR/directories.log")"
fi

echo "--- Errors ---"

MAIN='.func @main
    push_i64 0
    ret
.endfunc'

error_test object_file "$MAIN" "for the web there is --exec only" --object --target=web
error_test no_main '.func @f
    push_i64 0
    ret
.endfunc' "no function named main and no exported function"
error_test no_extern '.func @main
    push_i64 1
    call @alert 1
    ret
.endfunc' ":3: error: unknown function (one of the host needs an .extern line): alert"
error_test extern_count '.func @main
    push_i64 1
    call @alert 1
    ret
.endfunc
.extern @alert [f32]' ":3: error: the argument count is not that of the .extern line"
error_test extern_type "$MAIN
.extern @alert text" ":5: error: unknown type of a function of the host: text"
error_test extern_twice "$MAIN
.extern @alert i32
.extern @alert i32" ":6: error: defined twice: alert"
error_test extern_value '.func @main
    push_fn @alert
    ret
.endfunc
.extern @alert i32' ":2: error: a function of the host has no function value"
error_test export_unknown "$MAIN
.export @f i32" ":5: error: unknown function: f"
error_test export_count '.func @f
    param a: i64
    push_local a
    ret
.endfunc
.export @f string string' ":6: error: the types are not those of the parameters of the function: f"
error_test export_coroutine '.coro @f
    push_i64 0
    ret
.endfunc
.export @f' ":5: error: a coroutine cannot be exported: f"
error_test stack_low '.func @main
    push_i64 1
    i64.add
    ret
.endfunc' ":3: error: the operand stack holds fewer values than this instruction takes"
error_test stack_branch '.func @main
L:
    push_i64 1
    push_i64 1
    br_if L
    ret
.endfunc' ":5: error: the operand stack has another depth here than at the label"
error_test stack_label '.func @main
    push_i64 1
    br_if L
    push_i64 1
L:
    push_i64 1
    ret
.endfunc' ":4: error: the operand stack has another depth here than at a branch to the next label"
error_test system_call '.func @main
    push_i64 20
    syscall 0
    ret
.endfunc' ":3: error: syscall is not available on the web"
error_test vector_kernel '.func @main
    push_i64 0
    push_i64 0
    push_i64 0
    call_builtin vec_dot_f32 3
    ret
.endfunc' ":5: error: this builtin is not available on the web"
error_test processor "$MAIN" "usage: dfvm-as" --exec --target=web --aarch64
# --strip is for machine code and the web, not for bytecode
error_test strip_bytecode "$MAIN" "usage: dfvm-as" --bytecode --strip

# What the web does not have is no error in a function that the program
# does not use, and that function is not in the module.
printf '%s\n' "$MAIN" '.func @unused
    push_i64 20
    syscall 0
    ret
.endfunc' > "$TMPDIR/unused.dfasm"
if make_module unused "$TMPDIR/unused.dfasm" && web "$TMPDIR/unused.wasm" < /dev/null \
    && ! grep -q unused "$TMPDIR/unused.wasm"; then
    pass "unused"
else
    fail "unused - $(cat "$TMPDIR/unused.weblog")"
fi

# --strip leaves out the names of the functions
if grep -q "web_os_alloc" "$TMPDIR/web_rt.wasm" \
    && "$DFVM_AS" "$TMPDIR/web_rt.dfasm" "$TMPDIR/stripped.wasm" --exec --target=web --strip \
    && ! grep -q "web_os_alloc" "$TMPDIR/stripped.wasm" \
    && web "$TMPDIR/stripped.wasm" "$TMPDIR/web_rt.file" < /dev/null | cmp -s - "$TMPDIR/web_rt.out1"; then
    pass "strip"
else
    fail "strip"
fi

echo "--- Random functions ---"

for seed in $(seq 1 "${WEB_FUZZ:-10}"); do
    python3 selfhost/tests/web_fuzz.py "$seed" 200 > "$TMPDIR/fuzz_$seed.dfasm"
    same_test "fuzz_$seed" "$TMPDIR/fuzz_$seed.dfasm"
done

echo "--- Examples ---"

for al_file in $(example_programs) examples/web/*.al; do
    # the name of its files: its path under examples/, _ for /
    name=$(example_name "$al_file" | tr / _)
    case "$name" in
        # the network
        lang_sockets_* | lang_graphs_tcp_*) continue ;;
        # run in a page only
        web_life | web_notes) continue ;;
    esac
    if compile_asm "$(example_source "$al_file" "$TMPDIR")" "$TMPDIR/$name.dfasm" "$TMPDIR/$name.log"; then
        same_test "$name" "$TMPDIR/$name.dfasm"
    else
        fail "$name - did not compile"
    fi
done

echo "--- The compiler and the assembler as modules ---"

# self_test NAME MODULE WANT ARG...
# The module, run with the ARGs, writes a file like WANT.  The word OUT in
# the ARGs stands for the name of that file.
self_test() {
    local name="$1" module="$2" want="$3" out="$TMPDIR/$1.self"
    shift 3
    rm -f "$out"
    web "$TMPDIR/$module.wasm" "${@/#OUT/$out}" < /dev/null > "$TMPDIR/$name.log" 2>&1
    if cmp -s "$out" "$want"; then
        pass "$name ($(wc -c < "$want" | tr -d ' ') bytes)"
    else
        fail "$name - $(tail -3 "$TMPDIR/$name.log")"
    fi
}

"$COMPILER" selfhost/parser.al "$TMPDIR/compiler.dfasm" > /dev/null 2>&1
"$COMPILER" selfhost/dfvm_as.al "$TMPDIR/assembler.dfasm" > /dev/null 2>&1
if make_module compiler "$TMPDIR/compiler.dfasm" && make_module assembler "$TMPDIR/assembler.dfasm" \
    && "$DFVM_AS" "$TMPDIR/compiler.dfasm" "$TMPDIR/compiler.linux" --exec --target=linux --x86-64; then
    self_test compiler_compiles_itself compiler "$TMPDIR/compiler.dfasm" selfhost/parser.al OUT
    self_test compiler_compiles_assembler compiler "$TMPDIR/assembler.dfasm" selfhost/dfvm_as.al OUT
    self_test assembler_makes_itself assembler "$TMPDIR/assembler.wasm" \
        "$TMPDIR/assembler.dfasm" OUT --exec --target=web
    self_test assembler_makes_compiler assembler "$TMPDIR/compiler.wasm" \
        "$TMPDIR/compiler.dfasm" OUT --exec
    self_test assembler_for_linux assembler "$TMPDIR/compiler.linux" \
        "$TMPDIR/compiler.dfasm" OUT --exec --target=linux --x86-64
else
    fail "modules of the compiler and the assembler - $(cat "$TMPDIR/compiler.weblog" "$TMPDIR/assembler.weblog")"
fi

echo "--- Pages and workers in Chrome ---"

# lib/web.al on a page, a program in a worker of a page and a page without
# a script of its own, in Chrome under a strict policy (lib/tests/
# web_chrome.sh; without Chrome they say so and pass).  WEB_CHROME=0 leaves
# them out.
if [ "${WEB_CHROME:-1}" != "0" ]; then
    ALANG_COMPILER="$COMPILER" DFVM_AS="$DFVM_AS" bash lib/tests/web_chrome.sh > "$TMPDIR/chrome.log" 2>&1
    rc=$?
    summary="$(grep -E "checks passed|no Chrome" "$TMPDIR/chrome.log" | tr '\n' ';' | sed 's/;$//')"
    if [ $rc -eq 0 ]; then
        pass "pages in Chrome ($summary)"
    else
        # each FAIL with the lines after it (the stack of an exception)
        fail "pages in Chrome - $(grep -A6 FAIL "$TMPDIR/chrome.log" | head -24)"
    fi
fi

echo ""
echo "============================================"
echo "  Results: $PASS passed, $FAIL failed"
echo "============================================"
[ $FAIL -eq 0 ]
