#!/bin/sh
# Writes the runtime of DFVM machine code into the DFVM assembler.
#
# selfhost/dfvm_rt.al holds the builtins that are written in alang.  This
# script compiles it to DFVM assembly and writes that
# text into the DFVM assembler (selfhost/dfvm_as/runtime_text.al) as the
# function rt_text, between the two marker lines there, one string per
# function.  Comments, blank lines
# and indentation are left out, and every name rt_NAME becomes rt.NAME, a
# name that no alang program can define.  The functions are marked with
# the part of the runtime they belong to, so that a program gets only the
# parts it uses: the coroutines and the scheduler (rt_coro_*, rt_sched_*),
# the region and slab allocators (rt_region_*, rt_slab_*), the heap
# and the arenas of region blocks (rt_alloc, rt_release, rt_heap_*,
# rt_arena_*, with the locks rt_par_lock and
# rt_par_unlock), the threads (rt_thread_*, rt_par_*, rt_alloc_record),
# the message for an index outside a slice (rt_bounds_*), what only a WebAssembly module has
# (rt_web_*), the text of numbers (rt_num_* and the builtins around it),
# the report of a crash (rt_crash, rt_crash_*), the report of a profile
# (rt_prof_*), and the rest.  The places
# in the source (.file and .line lines) are left out.
#
# The functions of the text of numbers are also copied, as they are, into
# the compiler (selfhost/parser/interp.al), whose interpreter prints
# numbers the same way.
#
# Usage:
#   selfhost/dfvm_rt_embed.sh           rewrite rt_text in the assembler
#   selfhost/dfvm_rt_embed.sh --check   change nothing; exit 1 when rt_text
#                                       is not what dfvm_rt.al compiles to
#
# Environment:
#   ALANG_COMPILER   the compiler to use.  Without it the script builds L1
#                    (/tmp/parser_test) with the seed (selfhost/seed.sh),
#                    as the test scripts do.
#
# Run it after every change to dfvm_rt.al.  run_dfvm_tests.sh runs the
# check.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -n "${ALANG_COMPILER:-}" ]; then
    COMPILER="$ALANG_COMPILER"
else
    . "$ROOT/selfhost/tests/common.sh"
    if ! ensure_l1 /tmp/parser_test; then
        echo "dfvm_rt_embed.sh: could not build L1 with the seed" >&2
        exit 1
    fi
    COMPILER=/tmp/parser_test
fi

SRC="$ROOT/selfhost/dfvm_rt.al"
AS="$ROOT/selfhost/dfvm_as/runtime_text.al"

if ! "$COMPILER" "$SRC" "$WORK/rt.dfasm" --no-div-check > "$WORK/compile.log" 2>&1 \
    || [ ! -s "$WORK/rt.dfasm" ]; then
    echo "dfvm_rt_embed.sh: could not compile $SRC" >&2
    cat "$WORK/compile.log" >&2
    exit 1
fi

sed -e 's/^[[:space:]]*//' -e '/^;/d' -e '/^$/d' -e 's/@rt_/@rt./g' \
    -e '/^\.line /d' -e '/^\.file /d' \
    "$WORK/rt.dfasm" > "$WORK/lines"

# The text becomes alang string literals and is added to programs
# without a pass over their globals.
if grep -q '["\\]' "$WORK/lines"; then
    echo "dfvm_rt_embed.sh: dfvm_rt.al must not use string literals" >&2
    exit 1
fi
if grep -q '^\.global' "$WORK/lines"; then
    echo "dfvm_rt_embed.sh: dfvm_rt.al must not have global variables" >&2
    exit 1
fi
if grep '^\.func' "$WORK/lines" | grep -v -q '^\.func @rt\.'; then
    echo "dfvm_rt_embed.sh: every function in dfvm_rt.al must be named rt_NAME" >&2
    exit 1
fi

# One string literal per function, its lines joined with "|" (alang has no
# escape for a line end in a literal; rt in the assembler turns "|" back).
if grep -q '|' "$WORK/lines"; then
    echo "dfvm_rt_embed.sh: the DFVM assembly of dfvm_rt.al contains a | character" >&2
    exit 1
fi
{
    echo 'fn rt_text() (r: i64)'
    echo '{'
    awk '
        function out() {
            # The functions of coroutines are added only to a program that
            # uses coroutines (g_rtl_need 2 in dfvm_as.al), the allocators
            # only to one that uses them (g_rtl_mem), the heap to one that
            # uses memory or any other part (g_rtl_heap), the threads only to
            # one that starts threads (g_rtl_par), the bounds message to
            # one that checks indexes (g_rtl_bnd), the text of numbers to
            # one that prints a float or a u64 (g_rtl_num), those of the
            # web only to a WebAssembly module (g_rtl_web), the report of
            # a crash to a program with a line table (g_rtl_crash), the
            # report of a profile to a program built with --profile
            # (g_rtl_prof), and the rest to a program that calls one of
            # the rest or uses coroutines.
            if (text ~ /^\.func @rt\.coro_/)
                print "    if g_rtl_need >= 2 { mut r = rt(\"" text "\") }"
            else if (text ~ /^\.func @rt\.sched_/)
                print "    if g_rtl_sch >= 1 { mut r = rt(\"" text "\") }"
            else if (text ~ /^\.func @rt\.(region_|slab_)/)
                print "    if g_rtl_mem >= 1 { mut r = rt(\"" text "\") }"
            else if (text ~ /^\.func @rt\.(heap_|arena_|alloc\||release\||par_lock\||par_unlock\|)/)
                print "    if g_rtl_heap >= 1 { mut r = rt(\"" text "\") }"
            else if (text ~ /^\.func @rt\.(thread_|par_|alloc_record)/)
                print "    if g_rtl_par >= 1 { mut r = rt(\"" text "\") }"
            else if (text ~ /^\.func @rt\.bounds_/)
                print "    if g_rtl_bnd >= 1 { mut r = rt(\"" text "\") }"
            else if (text ~ /^\.func @rt\.(num_|print_num|str_fmt_u|str_fmt_f|u2f|f2u)/)
                print "    if g_rtl_num >= 1 { mut r = rt(\"" text "\") }"
            else if (text ~ /^\.func @rt\.web_/)
                print "    if g_rtl_web >= 1 { mut r = rt(\"" text "\") }"
            else if (text ~ /^\.func @rt\.crash(_|\|)/)
                print "    if g_rtl_crash >= 1 { mut r = rt(\"" text "\") }"
            else if (text ~ /^\.func @rt\.prof_/)
                print "    if g_rtl_prof >= 1 { mut r = rt(\"" text "\") }"
            else
                print "    if g_rtl_need >= 1 { mut r = rt(\"" text "\") }"
            text = ""
        }
        { text = (text == "" ? $0 : text "|" $0) }
        /^\.func/ { depth++ }
        /^\.endfunc/ {
            depth--
            if (depth == 0) out()
        }
        END { if (text != "") out() }
    ' "$WORK/lines"
    echo '    mut r = 0'
    echo '}'
} > "$WORK/block"

if [ "$(grep -c '^// >>> runtime text' "$AS")" != 1 ] \
    || [ "$(grep -c '^// <<< runtime text' "$AS")" != 1 ]; then
    echo "dfvm_rt_embed.sh: the marker lines are missing in $AS" >&2
    exit 1
fi

awk -v block="$WORK/block" '
    /^\/\/ >>> runtime text/ {
        print
        while ((getline line < block) > 0) print line
        skip = 1
        next
    }
    /^\/\/ <<< runtime text/ { skip = 0 }
    skip != 1 { print }
' "$AS" > "$WORK/runtime_text.al"

# The part of dfvm_rt.al that the interpreter of the compiler has as well,
# copied as it is.
PARSER="$ROOT/selfhost/parser/interp.al"
for f in "$SRC" "$PARSER"; do
    if [ "$(grep -c '^// >>> the text of numbers' "$f")" != 1 ] \
        || [ "$(grep -c '^// <<< the text of numbers' "$f")" != 1 ]; then
        echo "dfvm_rt_embed.sh: the marker lines of the text of numbers are missing in $f" >&2
        exit 1
    fi
done
awk -v src="$SRC" '
    /^\/\/ >>> the text of numbers/ {
        while ((getline line < src) > 0) {
            if (line ~ /^\/\/ >>> the text of numbers/) copy = 1
            if (line ~ /^\/\/ <<< the text of numbers/) copy = 0
            if (copy == 1) print line
        }
        skip = 1
        next
    }
    /^\/\/ <<< the text of numbers/ { skip = 0 }
    skip != 1 { print }
' "$PARSER" > "$WORK/interp.al"

if cmp -s "$WORK/runtime_text.al" "$AS" && cmp -s "$WORK/interp.al" "$PARSER"; then
    echo "rt_text in selfhost/dfvm_as/runtime_text.al is up to date"
    exit 0
fi
if [ "${1:-}" = "--check" ]; then
    echo "rt_text in selfhost/dfvm_as/runtime_text.al or the text of numbers in selfhost/parser/interp.al is not what selfhost/dfvm_rt.al has: run selfhost/dfvm_rt_embed.sh" >&2
    exit 1
fi
cp "$WORK/runtime_text.al" "$AS"
cp "$WORK/interp.al" "$PARSER"
echo "wrote rt_text in selfhost/dfvm_as/runtime_text.al ($(wc -l < "$WORK/lines" | tr -d ' ') lines)"
