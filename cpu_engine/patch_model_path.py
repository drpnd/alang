#!/usr/bin/env python3
"""Patch model path into alang source code (workaround for argv corruption bug)."""
import sys

def main():
    if len(sys.argv) < 3:
        print("Usage: patch_model_path.py <model_path> <source_file> [--e4b]")
        sys.exit(1)
    
    path = sys.argv[1]
    source_file = sys.argv[2]
    e4b = len(sys.argv) > 3 and sys.argv[3] == '--e4b'
    
    # Pad to multiple of 8
    pad_len = len(path) + (8 - len(path) % 8) if len(path) % 8 != 0 else len(path) + 8
    path_padded = path.ljust(pad_len, '\0')
    
    # Generate alang code to store path into a heap buffer
    lines = []
    lines.append('    let mp: i64 = __malloc(256)')
    for i in range(0, len(path_padded), 8):
        chunk = path_padded[i:i+8]
        val = int.from_bytes(chunk.encode('latin-1'), 'little')
        lines.append(f'    __mem_store(mp + {i}, {val})')
    lines.append('    let mp_final: i64 = mp')
    
    with open(source_file, 'r') as f:
        content = f.read()
    
    old_main = '''fn main(argc: i32, argv: i64) (r: i32) {
    let b: i64 = __malloc(16)
    __byte_store(b, 0, 71)
    __byte_store(b, 1, 0)
    print_str(b)
    print_nl()
    if argc < 2 {
        mut r = 1
        return
    }
    // Parse arguments: look for --e4b flag and model path
    let ai: i64 = 1
    let mp: i64 = 0
    while ai < argc {
        let argp: i64 = __mem_load(argv + ai * 8)
        // Check if arg starts with "--e4b"
        if __byte_load(argp) == 45 {
            if __byte_load(argp + 1) == 45 {
                if __byte_load(argp + 2) == 101 {
                    if __byte_load(argp + 3) == 52 {
                        if __byte_load(argp + 4) == 98 {
                            mut g_model_type = 1
                        }
                    }
                }
            }
        }
        if __byte_load(argp) != 45 {
            mut mp = argp
        }
        mut ai = ai + 1
    }
    if mp == 0 {
        mut r = 1
        return
    }'''
    
    new_main = 'fn main(argc: i32, argv: i64) (r: i32) {\n'
    new_main += '    let b: i64 = __malloc(16)\n'
    new_main += '    __byte_store(b, 0, 71)\n'
    new_main += '    __byte_store(b, 1, 0)\n'
    new_main += '    print_str(b)\n'
    new_main += '    print_nl()\n'
    new_main += '    // Hardcoded model path (workaround for argv corruption bug)\n'
    new_main += '\n'.join(lines) + '\n'
    new_main += '    let mp: i64 = mp_final\n'
    if e4b:
        new_main += '    mut g_model_type = 1\n'
    
    content = content.replace(old_main, new_main)
    
    with open(source_file, 'w') as f:
        f.write(content)
    
    print(f"Patched model path into source ({len(path)} bytes)")

if __name__ == '__main__':
    main()
