#
# Copyright (c) 2019,2022-2023 Hirochika Asai
# All rights reserved.
#
# Authors:
#      Hirochika Asai  <asai@jar.jp>
#

bootstrap:
	$(MAKE) -C bootstrap all

all:
	$(MAKE) bootstrap

test: bootstrap
	$(MAKE) -C bootstrap test

clean:
	$(MAKE) -C bootstrap clean

x86-mac-test: bootstrap
	./bootstrap/minica_test_ld -fleading-underscore
	arch -x86_64 clang -o x86-test mach-o-test.o test_main.c
	arch -x86_64 ./x86-test

.PHONY: all test clean bootstrap x86-mac-test


# Pure alang tests
ALANG_TEST_BUILD = bootstrap/minica_test_build

test_alang: bootstrap
	@echo "=== Math unit tests ==="
	cat examples/gemma4_cpu/alang_math.al examples/gemma4_cpu/alang_math_test.al > /tmp/math_test_combined.al
	@if [ "$$(uname -s)" = "Darwin" ]; then \
		./$(ALANG_TEST_BUILD) /tmp/math_test_combined.al /tmp/math_test.o --aarch64 --mach-o 2>&1 | tail -1; \
		clang -O2 -o /tmp/math_test /tmp/math_test.o -isysroot "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk" -lm; \
	else \
		sed -i 's/let g_sys_write: i64 = 4/let g_sys_write: i64 = 1/' /tmp/math_test_combined.al; \
		./$(ALANG_TEST_BUILD) /tmp/math_test_combined.al /tmp/math_test.o --x86-64 --elf 2>&1 | tail -1; \
		cc -O2 -no-pie -o /tmp/math_test /tmp/math_test.o -lm; \
	fi
	ulimit -v 16777216 2>/dev/null || true
	/tmp/math_test
	@echo "=== Math tests done ==="

test_pure_alang: bootstrap
	@echo "=== Pure alang inference test ==="
	bash examples/gemma4_cpu/build_pure_alang.sh 2>&1 | tail -3
	@echo "=== Build done ==="

test_all: test test_alang test_forward
	@echo "=== All tests passed ==="

# End-to-end test: build and run pure alang inference
test_e2e: test_alang test_pure_alang
	@echo "=== End-to-end test ==="
	@if [ -z "$(MODEL_PATH)" ]; then \
		echo "SKIP: Set MODEL_PATH to run e2e test (e.g. make test_e2e MODEL_PATH=/path/to/model.safetensors)"; \
	else \
		echo "Running inference with model: $(MODEL_PATH)"; \
		ulimit -v 16777216 2>/dev/null || true; timeout 120 /tmp/gemma_pure_alang "$(MODEL_PATH)" 2>&1; \
		echo "=== E2E test done ==="; \
	fi

# Full test suite
test_full: test test_alang test_forward test_pure_alang
	@echo "=== Full test suite passed ==="

# Linux tests (requires QEMU and aarch64 cross-compiler)
test_linux: bootstrap
	@bash examples/gemma4_cpu/run_tests_linux.sh

# Forward pass unit tests
test_forward: bootstrap
	@echo "=== Forward pass unit tests ==="
	head -35 examples/gemma4_cpu/alang_main.al > /tmp/print_funcs.al
	cat examples/gemma4_cpu/alang_math.al /tmp/print_funcs.al examples/gemma4_cpu/alang_forward_test.al > /tmp/fwd_test_combined.al
	./$(ALANG_TEST_BUILD) /tmp/fwd_test_combined.al /tmp/fwd_test.o --aarch64 --mach-o 2>&1 | tail -1
	clang -O2 -o /tmp/fwd_test /tmp/fwd_test.o -isysroot "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk" -lm
	ulimit -v 16777216 2>/dev/null || true
	/tmp/fwd_test
	@echo "=== Forward pass tests done ==="

# Syscall tests (runs on macOS and Linux)
test_syscall: bootstrap
	@bash examples/gemma4_cpu/legacy/run_syscall_tests.sh

.PHONY: test_syscall

# Extended syscall tests (critical patterns for x86-64 crash debugging)
test_syscall_ext: bootstrap
	@bash examples/gemma4_cpu/legacy/run_syscall_tests_ext.sh

.PHONY: test_syscall_ext

# End-to-end test: build and run pure alang inference (E2B + E4B)
test_e2e: test_pure_alang
	@bash examples/gemma4_cpu/test_e2e.sh

# Run all tests: unit + e2e
test_all: test test_alang test_e2e
	@echo "=== All tests passed ==="
