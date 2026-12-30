#!/bin/bash
# Runs the test suites of the repository, one after the other, and prints
# one line for each: whether it passed, its counts and the time it took.
#
# Usage:
#   selfhost/tests/run_all.sh              the suites that CI runs
#   selfhost/tests/run_all.sh --quick      the same without the slow ones
#                                          (dfvmd, about 13 minutes)
#   selfhost/tests/run_all.sh --all        also those that need more than
#                                          this repository: ios, gemma, llm,
#                                          qemu
#   selfhost/tests/run_all.sh NAME...      only the suites named
#   selfhost/tests/run_all.sh --list       the names, and what each runs
#
# Options:
#   --work DIR    where the tools and the logs go (default: a new
#                 directory under ${TMPDIR:-/tmp}, kept when a suite fails)
#   --keep        keep that directory also when all suites pass
#
# The compiler and the assembler under test are those of the fixed point
# (generation 1), which the script runs first.  With ALANG_COMPILER and
# DFVM_AS set, it takes those and runs the fixed point only when it is
# named.  A suite that cannot run here (no deno, no Z3, no simulator) says
# so itself and counts as skipped or passed, as it does in CI.
#
# The exit status is 0 when every suite passed, else 1.  The output of a
# suite is in WORK/NAME.log.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1

# name | what it checks | command (WORK is the work directory)
SUITES='
fixed-point|the compiler and the assembler build themselves, three generations|selfhost/tests/run_fixed_point.sh WORK/fp
language|the language: programs, errors and their messages|selfhost/tests/run_tests.sh
dfvm|DFVM assembly, bytecode, the interpreter, machine code, WebAssembly|selfhost/tests/run_dfvm_tests.sh
examples|every program of examples/lang (examples.expect)|selfhost/tests/run_examples.sh
cross|the examples built for the other systems|selfhost/tests/run_cross_compile.sh
kernels|kernel functions and register functions|selfhost/tests/run_kernel_tests.sh
vec|vector kernels|selfhost/tests/run_vec_tests.sh
web|pages: WebAssembly modules under deno|selfhost/tests/run_web_tests.sh
graph|the graph of a program, its viewer and editor|selfhost/tests/run_graph_tests.sh
verify|the proofs of contracts (needs Z3)|selfhost/tests/run_verify_tests.sh
lib|the libraries in lib/|lib/tests/run.sh
zkp|the zero-knowledge proofs of examples/zkp|examples/zkp/tests/run.sh
trie|Poptrie and Palmtrie of examples/trie, also against Python|examples/trie/tests/run.sh
totp|the one-time passwords of examples/totp, against Python|examples/totp/tests/run.sh
net|the servers and clients of examples/net|examples/net/tests/run.sh
fuse|file systems in user space: lib/fuse.al and examples/fuse, mounted where FUSE is there|examples/fuse/tests/run.sh
mail|the mail system of examples/mail: SMTP, IMAP and LDAP|examples/mail/tests/run.sh
agent|the agents and the bot of examples/agent, with a server that plays the model|examples/agent/tests/run.sh
mailagent|the mail agent of examples/mailagent, with the IMAP server of examples/mail and a server that plays the model|examples/mailagent/tests/run.sh
passkey|the passkey server of examples/passkey, and its page in Chrome with a virtual authenticator|examples/passkey/tests/run.sh
guide|every program of the developer guide|python3 docs/guide/check_samples.py
daemon|dfvmd, the daemon (slow)|dfvm/daemon/tests/run.sh
ios|iOS: the simulator (macOS, slow)|selfhost/tests/run_ios_tests.sh
gemma|the Gemma engines against their references|selfhost/tests/run_gemma_check.sh
mlx|lib/mlx.al and examples/mlx on the GPU of Apple silicon, against NumPy (macOS, needs MLX: tools/mlx/install.sh)|examples/mlx/tests/run.sh
cuda|lib/cuda.al, examples/cuda and the kernels of lib/llm on an NVIDIA GPU, against those of the CPU (Linux with the driver of NVIDIA)|examples/cuda/tests/run.sh
llm|the LLM library against transformers and tokenizers (needs torch)|lib/llm/tests/run.sh
qemu|machine code for other processors under QEMU|selfhost/tests/run_qemu_tests.sh
'
DEFAULT="fixed-point language dfvm examples cross kernels vec web graph verify lib zkp trie totp net fuse mail agent mailagent passkey guide daemon"
SLOW="daemon"
EXTRA="ios gemma mlx cuda llm qemu"

suite_field() {    # suite_field NAME N
    printf '%s\n' "$SUITES" | awk -F'|' -v n="$1" -v k="$2" '$1 == n { print $k }'
}

WORK=""
KEEP=0
PICK=""
MODE=default
while [ $# -gt 0 ]; do
    case "$1" in
        --list)
            printf '%s\n' "$SUITES" | awk -F'|' 'NF == 3 { printf "  %-12s %s\n               %s\n", $1, $2, $3 }'
            exit 0 ;;
        --quick) MODE=quick ;;
        --all) MODE=all ;;
        --keep) KEEP=1 ;;
        --work) shift; WORK="$1" ;;
        -h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) echo "run_all.sh: unknown option $1 (see --help)" >&2; exit 1 ;;
        *)
            if [ -z "$(suite_field "$1" 1)" ]; then
                echo "run_all.sh: there is no suite $1 (see --list)" >&2
                exit 1
            fi
            PICK="$PICK $1" ;;
    esac
    shift
done

if [ -n "$PICK" ]; then
    LIST="$PICK"
else
    LIST="$DEFAULT"
    if [ "$MODE" = quick ]; then
        LIST=""
        for s in $DEFAULT; do
            case " $SLOW " in *" $s "*) ;; *) LIST="$LIST $s" ;; esac
        done
    fi
    [ "$MODE" = all ] && LIST="$DEFAULT $EXTRA"
fi

if [ -z "$WORK" ]; then
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/alang-tests.XXXXXX")" || exit 1
else
    mkdir -p "$WORK" || exit 1
    WORK="$(cd "$WORK" && pwd)"
fi

# run_suite NAME: runs it, prints its line, returns its status
run_suite() {
    local name="$1" cmd status start secs counts word
    cmd="$(suite_field "$name" 3)"
    cmd="${cmd//WORK/$WORK}"
    start=$(date +%s)
    # shellcheck disable=SC2086
    $cmd > "$WORK/$name.log" 2>&1
    status=$?
    secs=$(( $(date +%s) - start ))
    # the line with the counts of the suite: the last one that has a number
    counts="$(grep -E 'Results|passed|checks|samples|^PASS: fixed point' "$WORK/$name.log" | grep '[0-9]' | tail -1 | sed -e 's/^ *//' -e 's/^=* *//' | cut -c1-70)"
    word=PASS
    [ "$status" -ne 0 ] && word=FAIL
    printf '%-4s  %-12s %5ss  %s\n' "$word" "$name" "$secs" "$counts"
    if [ "$status" -ne 0 ]; then
        grep -E '^ *FAIL|\[FAIL' "$WORK/$name.log" | head -10 | sed 's/^/        /'
        echo "        (the whole output: $WORK/$name.log)"
    fi
    return "$status"
}

# Z3 for the proofs of contracts: where docs/guide/quickstart.md puts it,
# when it is not on the PATH
if [ -z "${ALANG_SMT:-}" ] && ! command -v z3 > /dev/null 2>&1; then
    for z in "$HOME"/.cache/alang/z3/*/bin/z3; do
        [ -x "$z" ] && export ALANG_SMT="$z"
    done
fi

FAILED=""
NEED_TOOLS=1
if [ -n "${ALANG_COMPILER:-}" ] && [ -n "${DFVM_AS:-}" ]; then
    NEED_TOOLS=0
fi

echo "alang: the test suites ($(git log -1 --format=%h 2> /dev/null || echo "no commit"); logs in $WORK)"
for name in $LIST; do
    if [ "$name" = fixed-point ] || [ "$NEED_TOOLS" = 1 ]; then
        if [ ! -x "$WORK/fp/g1/parser" ] || [ "$name" = fixed-point ]; then
            if ! run_suite fixed-point; then
                FAILED="$FAILED fixed-point"
                echo "run_all.sh: the compiler does not build itself; the other suites are not run" >&2
                break
            fi
        fi
        if [ "$NEED_TOOLS" = 1 ]; then
            export ALANG_COMPILER="$WORK/fp/g1/parser" DFVM_AS="$WORK/fp/g1/dfvm-as"
            NEED_TOOLS=0
        fi
        [ "$name" = fixed-point ] && continue
    fi
    run_suite "$name" || FAILED="$FAILED $name"
done

if [ -z "$FAILED" ]; then
    echo "All suites passed."
    [ "$KEEP" = 0 ] && rm -rf "$WORK"
    exit 0
fi
echo "Failed:$FAILED"
exit 1
