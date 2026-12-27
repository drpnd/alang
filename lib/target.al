// lib/target.al: the names of the numbers that the builtins __target_os()
// and __target_cpu() give, for the libraries that do one thing on one
// system and another thing on another:
//
//   import "lib/target.al"
//
//   if __target_os() == TARGET_LINUX { ... }
//
// A program asks lib/sys.al instead (sys_os() and sys_cpu(), which give
// the values of an enum for a match).

// __target_os(): the system the program was made for.
const TARGET_MACOS = 0          // also iOS
const TARGET_LINUX = 1
const TARGET_FREEBSD = 2
const TARGET_WEB = 3            // a WebAssembly module in a page or under deno

// __target_cpu(): its processor.
const TARGET_AARCH64 = 0
const TARGET_X86_64 = 1
const TARGET_WASM = 2
