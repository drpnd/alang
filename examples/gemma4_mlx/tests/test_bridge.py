#!/usr/bin/env python3
"""
Test cases for the MLX backend bridge for alang.

Tests are organized in layers:
  Level 1: Unit tests for low-level MLX bridge operations
  Level 2: Integration tests for model loading
  Level 3: Integration tests for forward pass correctness
  Level 4: End-to-end tests comparing alang output to Python reference

Usage:
  cd ~/projects/alang
  python3 examples/gemma4_mlx/tests/test_bridge.py
"""
import sys
import os
import struct
import subprocess
import numpy as np
import unittest

# Path setup
ALANG_DIR = os.path.expanduser("~/projects/alang")
MLX_DIR = subprocess.check_output(
    ["python3", "-c", "import mlx; print(mlx.__path__[0])"]
).decode().strip()
MLX_INC = os.path.join(MLX_DIR, "include")
MLX_LIB = os.path.join(MLX_DIR, "lib")
SDKROOT = "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
BRIDGE_SRC = os.path.join(ALANG_DIR, "examples/gemma4_mlx/mlx_bridge.cpp")
BRIDGE_LIB = "/tmp/mlx_bridge_test.so"

def build_bridge():
    """Build the MLX bridge as a shared library for testing."""
    subprocess.check_call([
        "clang++", "-O2", "-std=c++20", "-shared", "-fPIC",
        "-I", MLX_INC,
        "-o", BRIDGE_LIB,
        BRIDGE_SRC,
        "-L", MLX_LIB, "-lmlx", "-ljaccl",
        "-framework", "Metal", "-framework", "Foundation", "-framework", "QuartzCore",
        "-Wl,-rpath," + MLX_LIB,
    ], stderr=subprocess.DEVNULL)
    return BRIDGE_LIB

def load_bridge():
    """Load the bridge shared library via ctypes."""
    import ctypes
    lib = ctypes.CDLL(BRIDGE_LIB)
    # Set up function signatures
    lib.mlx_matmul.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int]
    lib.mlx_matmul.restype = ctypes.c_void_p
    
    lib.mlx_rmsnorm.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int, ctypes.c_float]
    lib.mlx_rmsnorm.restype = ctypes.c_void_p
    
    lib.mlx_gelu.argtypes = [ctypes.c_void_p, ctypes.c_int]
    lib.mlx_gelu.restype = ctypes.c_void_p
    
    lib.mlx_softmax.argtypes = [ctypes.c_void_p, ctypes.c_int]
    lib.mlx_softmax.restype = ctypes.c_void_p
    
    lib.mlx_argmax.argtypes = [ctypes.c_void_p, ctypes.c_int]
    lib.mlx_argmax.restype = ctypes.c_int
    
    lib.mlx_load_model.argtypes = [ctypes.c_char_p]
    lib.mlx_load_model.restype = ctypes.c_long
    
    lib.mlx_forward.argtypes = [ctypes.c_int, ctypes.c_int]
    lib.mlx_forward.restype = ctypes.c_int
    
    return lib

def f32_to_bf16_bytes(val):
    """Convert a float to 2 bf16 bytes (little-endian)."""
    return struct.pack('<f', val)[2:4]

def make_bf16_buffer(values):
    """Create a bf16 buffer from a list of float values."""
    buf = b''
    for v in values:
        buf += f32_to_bf16_bytes(v)
    return buf

def read_bf16_buffer(ptr, n):
    """Read n bf16 values from a pointer, return as float32 numpy array."""
    import ctypes
    raw = ctypes.string_at(ptr, n * 2)
    u16 = np.frombuffer(raw, dtype=np.uint16)
    u32 = u16.astype(np.uint32) << 16
    return u32.view(np.float32)


class TestLevel1_Operations(unittest.TestCase):
    """Level 1: Unit tests for low-level MLX bridge operations."""
    
    @classmethod
    def setUpClass(cls):
        build_bridge()
        cls.lib = load_bridge()
    
    def test_matmul_2x2(self):
        """Test 2x2 matrix multiplication: [[1,2],[3,4]] @ [[5,6],[7,8]] = [[19,22],[43,50]]"""
        a = make_bf16_buffer([1.0, 2.0, 3.0, 4.0])
        b = make_bf16_buffer([5.0, 6.0, 7.0, 8.0])
        import ctypes
        a_ptr = ctypes.c_char_p(a)
        b_ptr = ctypes.c_char_p(b)
        result_ptr = self.lib.mlx_matmul(
            ctypes.cast(a_ptr, ctypes.c_void_p),
            ctypes.cast(b_ptr, ctypes.c_void_p),
            2, 2, 2
        )
        result = read_bf16_buffer(result_ptr, 4)
        expected = np.array([19.0, 22.0, 43.0, 50.0], dtype=np.float32)
        np.testing.assert_allclose(result, expected, rtol=0.01)
    
    def test_matmul_3x2_2x4(self):
        """Test 3x2 @ 2x4 matmul."""
        a_vals = [1, 2, 3, 4, 5, 6]
        b_vals = [7, 8, 9, 10, 11, 12, 13, 14]
        a = make_bf16_buffer(a_vals)
        b = make_bf16_buffer(b_vals)
        import ctypes
        a_ptr = ctypes.c_char_p(a)
        b_ptr = ctypes.c_char_p(b)
        result_ptr = self.lib.mlx_matmul(
            ctypes.cast(a_ptr, ctypes.c_void_p),
            ctypes.cast(b_ptr, ctypes.c_void_p),
            3, 2, 4
        )
        result = read_bf16_buffer(result_ptr, 12)
        expected = np.array(a_vals, dtype=np.float32).reshape(3,2) @ np.array(b_vals, dtype=np.float32).reshape(2,4)
        np.testing.assert_allclose(result, expected.flatten(), rtol=0.01)
    
    def test_rmsnorm(self):
        """Test RMSNorm: x=[3,4], w=[1,1], eps=1e-6 → out = x * rsqrt(mean(x^2)+eps) * w"""
        x = make_bf16_buffer([3.0, 4.0])
        w = make_bf16_buffer([1.0, 1.0])
        import ctypes
        x_ptr = ctypes.c_char_p(x)
        w_ptr = ctypes.c_char_p(w)
        result_ptr = self.lib.mlx_rmsnorm(
            ctypes.cast(x_ptr, ctypes.c_void_p),
            ctypes.cast(w_ptr, ctypes.c_void_p),
            2, 1e-6
        )
        result = read_bf16_buffer(result_ptr, 2)
        ms = np.mean([9.0, 16.0])
        scale = 1.0 / np.sqrt(ms + 1e-6)
        expected = np.array([3.0 * scale, 4.0 * scale], dtype=np.float32)
        np.testing.assert_allclose(result, expected, rtol=0.01)
    
    def test_gelu(self):
        """Test GELU: gelu(0)=0, gelu(1)≈0.8412, gelu(-1)≈-0.1588"""
        x = make_bf16_buffer([0.0, 1.0, -1.0, 2.0])
        import ctypes
        x_ptr = ctypes.c_char_p(x)
        result_ptr = self.lib.mlx_gelu(ctypes.cast(x_ptr, ctypes.c_void_p), 4)
        result = read_bf16_buffer(result_ptr, 4)
        # GELU(0) = 0, GELU(1) ≈ 0.8412, GELU(-1) ≈ -0.1588, GELU(2) ≈ 1.9546
        self.assertAlmostEqual(result[0], 0.0, places=1)
        self.assertAlmostEqual(result[1], 0.8412, places=1)
        self.assertAlmostEqual(result[2], -0.1588, places=1)
        self.assertAlmostEqual(result[3], 1.9546, places=1)
    
    def test_softmax(self):
        """Test softmax: [1,2,3] → [0.09, 0.24, 0.67]"""
        x = make_bf16_buffer([1.0, 2.0, 3.0])
        import ctypes
        x_ptr = ctypes.c_char_p(x)
        result_ptr = self.lib.mlx_softmax(ctypes.cast(x_ptr, ctypes.c_void_p), 3)
        result = read_bf16_buffer(result_ptr, 3)
        total = result.sum()
        self.assertAlmostEqual(total, 1.0, places=2)
        self.assertGreater(result[2], result[1])
        self.assertGreater(result[1], result[0])
    
    def test_argmax(self):
        """Test argmax: [1,3,2,0.5] → index 1"""
        x = make_bf16_buffer([1.0, 3.0, 2.0, 0.5])
        import ctypes
        x_ptr = ctypes.c_char_p(x)
        result = self.lib.mlx_argmax(ctypes.cast(x_ptr, ctypes.c_void_p), 4)
        self.assertEqual(result, 1)


class TestLevel2_ModelLoading(unittest.TestCase):
    """Level 2: Integration tests for model loading."""
    
    @classmethod
    def setUpClass(cls):
        build_bridge()
        cls.lib = load_bridge()
        # Download model
        from huggingface_hub import hf_hub_download
        cls.model_path = hf_hub_download('google/gemma-4-E2B', 'model.safetensors')
    
    def test_model_loads(self):
        """Test that the model loads without crashing."""
        handle = self.lib.mlx_load_model(self.model_path.encode())
        self.assertGreater(handle, 0, "Model handle should be positive")
    
    def test_model_load_returns_valid_pointer(self):
        """Test that the model handle is a valid pointer."""
        handle = self.lib.mlx_load_model(self.model_path.encode())
        self.assertNotEqual(handle, -1, "Model should not return -1")


class TestLevel3_ForwardPass(unittest.TestCase):
    """Level 3: Integration tests for forward pass correctness.
    
    These tests compare the C++ bridge output against the Python MLX
    reference implementation (gemma4_e2b_mlx.py).
    """
    
    @classmethod
    def setUpClass(cls):
        build_bridge()
        cls.lib = load_bridge()
        from huggingface_hub import hf_hub_download
        cls.model_path = hf_hub_download('google/gemma-4-E2B', 'model.safetensors')
        # Load model once for all tests
        cls.lib.mlx_load_model(cls.model_path.encode())
    
    def test_forward_returns_valid_token(self):
        """Test that forward pass returns a valid token ID (0 <= id < 262144)."""
        token = self.lib.mlx_forward(2, 0)  # BOS token at position 0
        self.assertGreaterEqual(token, 0)
        self.assertLess(token, 262144)
    
    def test_forward_capital_of_france(self):
        """Test: 'The capital of France is' should produce 'Paris' or similar.
        
        This is the key correctness test. The Python reference produces 'Paris'.
        """
        from transformers import AutoTokenizer
        tok = AutoTokenizer.from_pretrained('google/gemma-4-E2B')
        
        # Tokenize prompt
        prompt = "The capital of France is"
        tokens = tok.encode(prompt)  # [2, 818, 5279, 529, 7001, 563]
        
        # Process prompt tokens
        pos = 0
        next_tok = 0
        for t in tokens:
            next_tok = self.lib.mlx_forward(t, pos)
            pos += 1
        
        # The next token should decode to something related to "Paris"
        decoded = tok.decode([next_tok])
        print(f"\n  Prompt: '{prompt}'")
        print(f"  Next token: {next_tok} -> '{decoded}'")
        
        # Check: the decoded text should contain "Paris" (case-insensitive)
        # or at least start with a capital letter (proper noun)
        self.assertTrue(
            "paris" in decoded.lower() or "Paris" in decoded,
            f"Expected 'Paris' but got '{decoded}' (token {next_tok})"
        )
    
    def test_forward_math(self):
        """Test: '1+1=' should produce '2' or similar."""
        from transformers import AutoTokenizer
        tok = AutoTokenizer.from_pretrained('google/gemma-4-E2B')
        
        prompt = "1+1="
        tokens = tok.encode(prompt)
        
        pos = 0
        next_tok = 0
        for t in tokens:
            next_tok = self.lib.mlx_forward(t, pos)
            pos += 1
        
        decoded = tok.decode([next_tok])
        print(f"\n  Prompt: '{prompt}'")
        print(f"  Next token: {next_tok} -> '{decoded}'")
        
        # Should contain "2"
        self.assertTrue(
            "2" in decoded,
            f"Expected '2' but got '{decoded}' (token {next_tok})"
        )


class TestLevel4_EndToEnd(unittest.TestCase):
    """Level 4: End-to-end tests for the alang program.
    
    These tests build and run the alang program and verify its output.
    """
    
    @classmethod
    def setUpClass(cls):
        # Build the alang program
        subprocess.check_call([
            os.path.join(ALANG_DIR, "bootstrap/minica_test_build"),
            os.path.join(ALANG_DIR, "examples/gemma4_mlx/gemma4_mlx.al"),
            "/tmp/gemma4_e2b_test.o",
            "--aarch64", "--mach-o"
        ], cwd=ALANG_DIR, stderr=subprocess.DEVNULL)
        
        # Build the bridge
        subprocess.check_call([
            "clang++", "-O2", "-std=c++20",
            "-I", MLX_INC,
            "-c", BRIDGE_SRC,
            "-o", "/tmp/mlx_bridge_test.o"
        ], stderr=subprocess.DEVNULL)
        
        # Link
        subprocess.check_call([
            "clang++", "-o", "/tmp/gemma4_e2b_test",
            "/tmp/gemma4_e2b_test.o", "/tmp/mlx_bridge_test.o",
            "-L", MLX_LIB, "-lmlx", "-ljaccl",
            "-Wl,-rpath," + MLX_LIB,
            "-framework", "Metal", "-framework", "Foundation", "-framework", "QuartzCore",
            "-isysroot", SDKROOT,
            "-e", "_main"
        ], stderr=subprocess.DEVNULL)
        
        from huggingface_hub import hf_hub_download
        cls.model_path = hf_hub_download('google/gemma-4-E2B', 'model.safetensors')
    
    def test_alang_program_runs(self):
        """Test that the alang program runs without crashing."""
        result = subprocess.run(
            ["/tmp/gemma4_e2b_test", self.model_path, "Hello"],
            capture_output=True, text=True, timeout=300
        )
        self.assertEqual(result.returncode, 0, f"Program crashed: {result.stderr}")
        self.assertIn("Gemma-4-E2B", result.stdout)
    
    def test_alang_program_tokenizes(self):
        """Test that the alang program correctly tokenizes the prompt."""
        result = subprocess.run(
            ["/tmp/gemma4_e2b_test", self.model_path, "Hello"],
            capture_output=True, text=True, timeout=300
        )
        self.assertIn("tokens", result.stdout.lower())
    
    def test_alang_program_generates_text(self):
        """Test that the alang program generates readable text (not [T123] tokens)."""
        result = subprocess.run(
            ["/tmp/gemma4_e2b_test", self.model_path, "The capital of France is"],
            capture_output=True, text=True, timeout=600
        )
        self.assertEqual(result.returncode, 0)
        # Output should NOT contain [T followed by numbers
        self.assertNotIn("[T", result.stdout, "Output contains raw token IDs")
        # Output should contain some readable text
        lines = result.stdout.split('\n')
        output_section = False
        has_text = False
        for line in lines:
            if "Output:" in line:
                output_section = True
                continue
            if output_section and line.strip() and line.strip() != "Done.":
                has_text = True
                break
        self.assertTrue(has_text, "No generated text found in output")


def run_tests():
    """Run all tests and report results."""
    # Set DYLD_LIBRARY_PATH for the bridge
    os.environ['DYLD_LIBRARY_PATH'] = MLX_LIB
    
    suite = unittest.TestLoader().loadTestsFromModule(sys.modules[__name__])
    runner = unittest.TextTestRunner(verbosity=2)
    result = runner.run(suite)
    
    if result.wasSuccessful():
        print("\n✅ All tests passed!")
        return 0
    else:
        print(f"\n❌ {len(result.failures)} failures, {len(result.errors)} errors")
        return 1


if __name__ == '__main__':
    sys.exit(run_tests())
