#!/bin/sh
# Compile, link, and run each example, checking exit codes.

BOOTDIR="$(cd "$(dirname "$0")/.." && pwd)"
EXAMPLES_DIR="$BOOTDIR/../examples"
PASS=0
FAIL=0

# The runtime of the programs (bootstrap/runtime.c) as arm64 code, built
# here for this run, as run_examples_x86_64.sh builds its x86-64 one.
RTLIB="/tmp/test_rt_$$.o"
if ! cc -arch arm64 -c "$BOOTDIR/runtime.c" -o "$RTLIB" 2>/dev/null; then
    echo "  [FAIL] cannot compile bootstrap/runtime.c for arm64"
    exit 1
fi

run_test() {
    example="$1"
    expected="$2"
    src="$EXAMPLES_DIR/$example"
    # a program in a form that only the bootstrap compiles lies beside
    # this script (pipeline.al: a graph without lib/graph.al; the examples
    # with structs and conversions as they were before the compiler had
    # types)
    [ -f "$BOOTDIR/tests/$example" ] && src="$BOOTDIR/tests/$example"
    
    if [ ! -f "$src" ]; then
        echo "  [SKIP] $example (file not found)"
        return
    fi
    
    obj="/tmp/test_$$.o"
    exe="/tmp/test_$$.exe"
    
    # Compile to DFIR + assemble + export
    output=$("$BOOTDIR/minica_test_build" "$src" "$obj" --aarch64 --mach-o 2>&1)
    if [ $? -ne 0 ]; then
        echo "  [FAIL] $example -- compile error"
        FAIL=$((FAIL + 1))
        return
    fi
    
    # Link
    ld -arch arm64 -o "$exe" "$obj" "$RTLIB" -l System \
       -syslibroot /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk \
       -e _main 2>/dev/null
    if [ $? -ne 0 ]; then
        echo "  [FAIL] $example -- link error"
        FAIL=$((FAIL + 1))
        rm -f "$obj"
        return
    fi
    
    # Run (exit codes are 0-255, mod 256)
    "$exe"
    actual=$?
    expected_mod=$(($expected % 256))
    
    if [ "$actual" -eq "$expected_mod" ]; then
        echo "  [PASS] $example -> exit $actual (expected $expected_mod)"
        PASS=$((PASS + 1))
    else
        echo "  [FAIL] $example -> exit $actual (expected $expected_mod)"
        FAIL=$((FAIL + 1))
    fi
    
    rm -f "$obj" "$exe"
}

echo "=== Example Tests ==="
echo ""

run_test "zero.al" 0
run_test "simple1.al" 3
run_test "arith.al" 13
run_test "subtract.al" 7
run_test "multiply.al" 42
run_test "bitops.al" 8
run_test "comparison.al" 1
run_test "multi_var.al" 10
run_test "large_num.al" 3000
run_test "spill_test.al" 34
run_test "spill_call_test.al" 127
run_test "str_builtin_test.al" 6
run_test "if_test.al" 1
run_test "if_else.al" 2
run_test "while_test.al" 5
run_test "func_call.al" 7
run_test "func_call2.al" 14
run_test "func_if.al" 7
run_test "for_test.al" 10
run_test "for_nested.al" 6
run_test "break_test.al" 10
run_test "continue_test.al" 9
run_test "while_break.al" 5
run_test "div_mod.al" 5
run_test "struct_test.al" 42
run_test "struct_test2.al" 30
run_test "enum_test.al" 0
run_test "enum_match.al" 42
run_test "enum_match2.al" 1
run_test "enum_match3.al" 3
run_test "enum_tuple.al" 1
run_test "enum_extract.al" 42
run_test "factorial.al" 120
run_test "fibonacci.al" 0
run_test "primes.al" 0
run_test "negate.al" 214
run_test "print_test.al" 0
run_test "print_int.al" 0
run_test "print_expr.al" 0
run_test "print_combined.al" 0
run_test "print_mixed.al" 0
run_test "coro_main.al" 42
run_test "coro_ret.al" 7
run_test "coro_simple.al" 1
run_test "pipeline.al" 0
run_test "recursive_fib.al" 55
run_test "gcd.al" 6
run_test "power.al" 0
run_test "collatz.al" 111
run_test "sum_digits.al" 15
run_test "early_return.al" 5
run_test "recursive_fib_ret.al" 55
run_test "float_arith.al" 32
run_test "float_add.al" 6
run_test "float_compare.al" 1
run_test "float_compare.al" 1
run_test "array_test.al" 60
run_test "error_handling.al" 0
run_test "try_operator.al" 0
run_test "test_prefetch.al" 0
run_test "test_memory.al" 0
run_test "test_forward_ref.al" 63
run_test "test_float_arith.al" 10
run_test "test_builtin_alias.al" 42
run_test "test_const_fold.al" 14
run_test "test_expr_return.al" 21
run_test "demo_features.al" 90
run_test "test_integration.al" 65
run_test "demo_dataflow.al" 120
run_test "test_struct_literal.al" 42
run_test "test_struct_multi.al" 42
run_test "test_vec.al" 42
run_test "test_while_break.al" 45
run_test "test_continue.al" 100
run_test "test_bitwise.al" 28
run_test "test_builtin_aliases.al" 42
run_test "test_float_arith.al" 10
run_test "test_enum_match2.al" 3
run_test "test_const_fold2.al" 45
run_test "benchmark.al" 55
run_test "packet_parser.al" 61
run_test "test_edge_cases.al" 48
run_test "test_string_ops.al" 6
run_test "test_arith_ops.al" 86
run_test "http_server.al" 19
run_test "test_recursion.al" 126
run_test "test_enum_match.al" 10
run_test "test_control_flow.al" 73
run_test "test_globals.al" 39
run_test "test_shift_ops.al" 72
run_test "test_nested_loops.al" 36
run_test "test_early_return.al" 3
run_test "test_early_return2.al" 12
run_test "test_store8_fresh_page.al" 90
run_test "test_unary_not.al" 63
run_test "test_global_init.al" 42
run_test "test_float_convert.al" 42
run_test "test_inline_const.al" 42
run_test "test_bf16_load_loop.al" 42
run_test "test_shift_right_sign.al" 42
# A test of the bootstrap alone (the self-hosting compiler has no
# __store_bf16, and every file in examples/ is built with it too).
run_test "../bootstrap/tests/test_bf16_store.al" 42
run_test "../bootstrap/tests/test_bf16_step.al" 42
rm -f "$RTLIB"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
