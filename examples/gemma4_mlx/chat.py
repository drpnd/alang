#!/usr/bin/env python3
"""
Interactive chat with Gemma-4-E2B using alang + MLX backend.

Usage:
  python3 examples/gemma4_mlx/chat.py
  python3 examples/gemma4_mlx/chat.py --max-tokens 200
  python3 examples/gemma4_mlx/chat.py --system "You are a helpful assistant"
"""
import ctypes
import os
import sys
import time
import subprocess
import argparse

ALANG_DIR = os.path.expanduser("~/projects/alang")

def build_bridge():
    """Build the MLX bridge shared library."""
    mlx_dir = subprocess.check_output(
        ["python3", "-c", "import mlx; print(mlx.__path__[0])"]
    ).decode().strip()
    sdkroot = "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
    lib_path = "/tmp/mlx_bridge_chat.so"
    subprocess.check_call([
        "clang++", "-O2", "-std=c++20", "-shared", "-fPIC",
        "-I", os.path.join(mlx_dir, "include"),
        "-o", lib_path,
        os.path.join(ALANG_DIR, "examples/gemma4_mlx/mlx_bridge.cpp"),
        "-L", os.path.join(mlx_dir, "lib"), "-lmlx", "-ljaccl",
        "-framework", "Metal", "-framework", "Foundation", "-framework", "QuartzCore",
        "-isysroot", sdkroot,
        "-Wl,-rpath," + os.path.join(mlx_dir, "lib"),
    ], stderr=subprocess.DEVNULL)
    return lib_path

def load_bridge(lib_path):
    """Load the MLX bridge and set up function signatures."""
    lib = ctypes.CDLL(lib_path)
    lib.mlx_load_model.argtypes = [ctypes.c_char_p]
    lib.mlx_load_model.restype = ctypes.c_long
    lib.mlx_forward.argtypes = [ctypes.c_int, ctypes.c_int]
    lib.mlx_forward.restype = ctypes.c_int
    lib.mlx_tokenize.argtypes = [ctypes.c_char_p, ctypes.POINTER(ctypes.c_int)]
    lib.mlx_tokenize.restype = ctypes.POINTER(ctypes.c_long)
    lib.mlx_detokenize.argtypes = [ctypes.c_int]
    lib.mlx_detokenize.restype = ctypes.c_int
    return lib

def tokenize(lib, text):
    """Tokenize text, return list of token IDs."""
    n = ctypes.c_int(0)
    ptr = lib.mlx_tokenize(text.encode(), ctypes.byref(n))
    if not ptr:
        return []
    return [ptr[i] for i in range(n.value)]

def detokenize(lib, token_id):
    """Decode a single token to text (prints to stdout)."""
    lib.mlx_detokenize(token_id)

def main():
    parser = argparse.ArgumentParser(description="Interactive Gemma-4-E2B chat")
    parser.add_argument("--max-tokens", type=int, default=200,
                        help="Max tokens to generate per response")
    parser.add_argument("--system", type=str, default="",
                        help="System prompt")
    parser.add_argument("--model-path", type=str, default="",
                        help="Path to model.safetensors")
    args = parser.parse_args()

    # Build bridge
    print("Building MLX bridge...", file=sys.stderr, flush=True)
    lib_path = build_bridge()
    lib = load_bridge(lib_path)

    # Get model path
    if args.model_path:
        model_path = args.model_path
    else:
        from huggingface_hub import hf_hub_download
        model_path = hf_hub_download("google/gemma-4-E2B", "model.safetensors")

    # Load model
    print("Loading Gemma-4-E2B model...", file=sys.stderr, flush=True)
    t0 = time.time()
    handle = lib.mlx_load_model(model_path.encode())
    if handle == 0:
        print("Error: Failed to load model", file=sys.stderr)
        sys.exit(1)
    print(f"Model loaded in {time.time()-t0:.1f}s\n", file=sys.stderr, flush=True)

    # Chat loop
    pos = 0  # Global position counter (for RoPE/KV cache)
    bos_token = 2  # Gemma BOS token
    eos_token = 1  # Gemma EOS token

    # Feed BOS token
    lib.mlx_forward(bos_token, pos)
    pos = 1

    # System prompt
    if args.system:
        sys_tokens = tokenize(lib, args.system)
        for t in sys_tokens:
            lib.mlx_forward(t, pos)
            pos += 1

    print("=" * 60)
    print("  Gemma-4-E2B Interactive Chat (alang + MLX GPU backend)")
    print(f"  Speed: ~50 tok/s | Max tokens/response: {args.max_tokens}")
    print("  Type 'quit' or 'exit' to leave. 'clear' to reset context.")
    print("=" * 60)
    print()

    while True:
        try:
            user_input = input("You> ").strip()
        except (EOFError, KeyboardInterrupt):
            print("\nBye!")
            break

        if not user_input:
            continue
        if user_input.lower() in ("quit", "exit"):
            print("Bye!")
            break
        if user_input.lower() == "clear":
            # Reload model to reset KV cache
            print("Resetting context...", file=sys.stderr, flush=True)
            lib.mlx_load_model(model_path.encode())
            pos = 0
            lib.mlx_forward(bos_token, pos)
            pos = 1
            if args.system:
                for t in tokenize(lib, args.system):
                    lib.mlx_forward(t, pos)
                    pos += 1
            print("Context cleared.\n")
            continue

        # Tokenize user input
        input_tokens = tokenize(lib, user_input)
        if not input_tokens:
            print("(tokenization failed)\n")
            continue

        # Feed input tokens (prefill)
        for t in input_tokens:
            lib.mlx_forward(t, pos)
            pos += 1

        # Generate response
        print("Gemma> ", end="", flush=True)
        last_token = input_tokens[-1]
        gen_count = 0
        gen_times = []

        for i in range(args.max_tokens):
            t0 = time.time()
            last_token = lib.mlx_forward(last_token, pos)
            t1 = time.time()
            gen_times.append(t1 - t0)
            pos += 1

            # Decode and print token
            detokenize(lib, last_token)
            sys.stdout.flush()

            if last_token == eos_token:
                break
            gen_count += 1

        # Print stats
        if gen_times:
            avg = sum(gen_times) / len(gen_times)
            print(f"  [{gen_count} tokens, {1/avg:.1f} tok/s]")
        print()

if __name__ == "__main__":
    main()
