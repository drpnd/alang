// lib/sys.al: the system the program runs on, random bytes and the
// memory it holds, without calls of builtins.
//
//   import "lib/sys.al"
//
//   match sys_os() {
//       SysMacos => println("macOS"),
//       SysLinux => println("Linux"),
//       _ => println("another")
//   }
//   let key = make([u8], 32)
//   if !sys_random(key) { println("no random bytes") }
//   println(sys_cpus())

// The system: a value of the enum, whose number is that of __target_os
// (lib/target.al has the numbers by name, for the libraries).
enum SysOs { SysMacos, SysLinux, SysFreebsd, SysWeb }

// The processor, numbered as __target_cpu.
enum SysCpu { SysAarch64, SysX86_64, SysWasm }

fn sys_os() (os: SysOs) { mut os = __target_os() }
fn sys_cpu() (cpu: SysCpu) { mut cpu = __target_cpu() }

// The processors that the program may use.
fn sys_cpus() (n: i64) { mut n = __cpu_count() }

// The most memory the program has held at once, in bytes.
fn sys_mem_peak() (n: i64) { mut n = __mem_peak() }

// Fills buf with random bytes of the kernel, good for keys: true when it
// did.
fn sys_random(buf: [u8]) (ok: bool) { mut ok = __random(buf.ptr, buf.len) == 0 }

// A random whole number of 64 bits from the kernel (0 when there was
// none).
fn sys_random_u64() (n: u64) {
    let p = __malloc(16)
    mut n = 0
    if __random(p, 8) == 0 { mut n = __mem_load(p) }
    __release(p, 16)
}
