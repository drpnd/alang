// lib/host.al: what this machine is and has, in the words of needs
// (SYNTAX.md, "The hosts that a node needs"), and whether the needs of a
// node hold here.
//
//   system      macos, linux, freebsd, web (a page)
//   processor   aarch64, x86_64, wasm
//   found       fuse   file systems in user space can be mounted here
//                      (lib/fuse.al): on Linux /dev/fuse and fusermount3,
//                      on FreeBSD /dev/fuse, on macOS the relay of
//                      tools/fuse (macFUSE or FUSE-T)
//               mlx    the program has the functions of MLX (lib/mlx.al):
//                      a Mac with Apple silicon, and a program built with
//                      them (tools/mlx/build.sh, or a dfvmd that has MLX),
//                      not with stubs (dfvm-as --host-stubs)
//               cuda   an NVIDIA GPU for lib/cuda.al: Linux, the driver's
//                      device (/dev/nvidiactl), and the relay of
//                      tools/cuda (alang-cuda-relay)
//   labels      the words of the variable ALANG_HAS, which a daemon gives
//               the programs that it runs (dfvmd --has ssd,a100)
//   here        the machine that starts the graph: files, sockets,
//               processes and the store stay there.  A program that its
//               user starts is here; one that a daemon runs is here when
//               that daemon runs the graph or the program for its client
//               (ALANG_HAS has the word), not when it runs a part of the
//               graph of another daemon
//
// Needs are a text of these words: a comma between two that must both
// hold, a bar between two of which one must: "linux|freebsd,fuse,ssd".
// The compiler writes them for each node of a graph; the daemon that
// runs a part compares them with what it has, and so does a graph that
// runs as one program.
//
//   import "lib/host.al"
//
//   if host_has("fuse") { ... }                 // can mount here
//   let has = make(Buf)
//   host_words(has)                             // "macos,aarch64,fuse"
//   let lack = make(Buf)
//   let n = host_lacks(view([u8], "linux|freebsd,fuse", 18), buf_view(has), lack)
//   // n is 1, and lack holds "linux|freebsd"

import "lib/target.al"
import "lib/buf.al"

// The kinds of words (host_kind).
const HOST_LABEL = 0            // a word of ALANG_HAS or --has
const HOST_SYSTEM = 1
const HOST_PROCESSOR = 2
const HOST_FOUND = 3            // fuse, mlx: what the host finds
const HOST_HERE = 4             // here: the machine that starts the graph
const HOST_NOWORD = -1          // no word: empty, too long, other bytes

// The longest word.
const HOST_WORD_MAX = 32

// The system as a word.
fn host_system() (r: string) {
    let os = __target_os()
    mut r = "macos"
    if os == TARGET_LINUX {
        mut r = "linux"
    } else if os == TARGET_FREEBSD {
        mut r = "freebsd"
    } else if os == TARGET_WEB {
        mut r = "web"
    }
}

// The processor as a word.
fn host_processor() (r: string) {
    let cpu = __target_cpu()
    mut r = "aarch64"
    if cpu == TARGET_X86_64 {
        mut r = "x86_64"
    } else if cpu == TARGET_WASM {
        mut r = "wasm"
    }
}

// The kind of the word w (HOST_SYSTEM, ...); HOST_LABEL for any other word
// of small letters, digits and . _ -, which begins with a letter or a
// digit; HOST_NOWORD for what is no word.
fn host_kind(w: [u8]) (kind: i64) {
    mut kind = HOST_LABEL
    if w.len == 0 || w.len > HOST_WORD_MAX {
        mut kind = HOST_NOWORD
        return
    }
    for i in 0..w.len {
        let c = w[i]
        let ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
        if i > 0 && (c == '.' || c == '_' || c == '-') { mut ok = true }
        if !ok { mut kind = HOST_NOWORD }
    }
    if kind == HOST_NOWORD { return }
    if host_is(w, "macos") || host_is(w, "linux") || host_is(w, "freebsd") || host_is(w, "web") {
        mut kind = HOST_SYSTEM
    } else if host_is(w, "aarch64") || host_is(w, "x86_64") || host_is(w, "wasm") {
        mut kind = HOST_PROCESSOR
    } else if host_is(w, "fuse") || host_is(w, "mlx") || host_is(w, "cuda") {
        mut kind = HOST_FOUND
    } else if host_is(w, "here") {
        mut kind = HOST_HERE
    }
}

// The variable name of the environment, or 0.
fn host_env(name: string) (value: string) {
    let args: [string] = os_args()
    let n = __str_len(name)
    let p = args.ptr + (args.len + 1) * 8
    mut value = 0
    while __mem_load(p) != 0 && value == 0 {
        let s: string = __mem_load(p)
        let same = true
        let i = 0
        while same && i < n {
            if __byte_load(s, i) != __byte_load(name, i) { mut same = false }
            mut i = i + 1
        }
        if same && __byte_load(s, n) == '=' { mut value = s + n + 1 }
        mut p = p + 8
    }
}

// The bytes of the string s.
fn host_bytes(s: string) (b: [u8]) {
    mut b = view([u8], s, __str_len(s))
}

// true when the bytes w are the word s.
fn host_is(w: [u8], s: string) (yes: bool) {
    mut yes = w.len == __str_len(s)
    let i = 0
    while yes && i < w.len {
        if w[i] != __byte_load(s, i) { mut yes = false }
        mut i = i + 1
    }
}

// Where the relay of macOS for lib/fuse.al is (tools/fuse/build.sh builds
// it): ALANG_FUSE_RELAY, else $ALANG_HOME/bin, ~/.alang/bin or
// /usr/local/bin; 0 when there is none.
fn host_fuse_relay() (path: string) {
    mut path = 0
    let named = host_env("ALANG_FUSE_RELAY")
    if named != 0 {
        if host_file(named) { mut path = named }
        return
    }
    let home = host_env("ALANG_HOME")
    if home != 0 {
        let p = __str_cat(home, "/bin/alang-fuse-relay")
        if host_file(p) {
            mut path = p
            return
        }
        __release(p, __str_len(p) + 1)
    }
    let me = host_env("HOME")
    if me != 0 {
        let p = __str_cat(me, "/.alang/bin/alang-fuse-relay")
        if host_file(p) {
            mut path = p
            return
        }
        __release(p, __str_len(p) + 1)
    }
    if host_file("/usr/local/bin/alang-fuse-relay") { mut path = "/usr/local/bin/alang-fuse-relay" }
}

// true when there is a file at path that this program may read.
fn host_file(path: string) (yes: bool) {
    let fd = __os_open(path, 0)
    mut yes = fd >= 0
    if yes { __os_close(fd) }
}

// The program that mounts and unmounts for a user on Linux (fusermount3 of
// the package fuse3, or fusermount), or 0.
fn host_fusermount() (path: string) {
    mut path = 0
    let all = ["/usr/bin/fusermount3", "/bin/fusermount3", "/usr/local/bin/fusermount3", "/usr/bin/fusermount", "/bin/fusermount"]
    for p in all {
        if path == 0 && host_file(p) { mut path = p }
    }
    free(all)
}

// true when lib/fuse.al can mount a file system here.
fn host_fuse() (yes: bool) {
    let os = __target_os()
    mut yes = false
    if os == TARGET_LINUX {
        // /dev/fuse that this user may open, and fusermount3
        let fd = __os_open("/dev/fuse", 2)
        if fd >= 0 {
            __os_close(fd)
            mut yes = host_fusermount() != 0
        }
    } else if os == TARGET_FREEBSD {
        let fd = __os_open("/dev/fuse", 2)
        if fd >= 0 {
            __os_close(fd)
            mut yes = true
        }
    } else if os == TARGET_MACOS {
        mut yes = host_fuse_relay() != 0
    }
}

// Where the relay of lib/cuda.al is (tools/cuda/build.sh builds it):
// ALANG_CUDA_RELAY, else $ALANG_HOME/bin, ~/.alang/bin or /usr/local/bin;
// 0 when there is none.
fn host_cuda_relay() (path: string) {
    mut path = 0
    let named = host_env("ALANG_CUDA_RELAY")
    if named != 0 {
        if host_file(named) { mut path = named }
        return
    }
    let home = host_env("ALANG_HOME")
    if home != 0 {
        let p = __str_cat(home, "/bin/alang-cuda-relay")
        if host_file(p) {
            mut path = p
            return
        }
        __release(p, __str_len(p) + 1)
    }
    let me = host_env("HOME")
    if me != 0 {
        let p = __str_cat(me, "/.alang/bin/alang-cuda-relay")
        if host_file(p) {
            mut path = p
            return
        }
        __release(p, __str_len(p) + 1)
    }
    if host_file("/usr/local/bin/alang-cuda-relay") { mut path = "/usr/local/bin/alang-cuda-relay" }
}

// true when lib/cuda.al can use an NVIDIA GPU here: Linux, the device of
// the driver, and the relay.
fn host_cuda() (yes: bool) {
    mut yes = false
    if __target_os() == TARGET_LINUX && host_file("/dev/nvidiactl") {
        let p = host_cuda_relay()
        mut yes = p != 0
    }
}

// true when the program has the functions of MLX: on a Mac with Apple
// silicon, the extern fns of lib/mlx.al, which say needs(mlx), are linked
// (no stubs of --host-stubs); __target_has() is what the assembler found.
fn host_mlx() (yes: bool) {
    mut yes = __target_os() == TARGET_MACOS && __target_cpu() == TARGET_AARCH64 && host_in(host_bytes("mlx"), host_bytes(__target_has()))
}

// true when the word w is one of the comma-separated list of words.
fn host_in(w: [u8], list: [u8]) (yes: bool) {
    mut yes = false
    let from = 0
    for i in 0..list.len + 1 {
        if i == list.len || list[i] == ',' {
            if !yes && host_same(w, list[from..i]) { mut yes = true }
            mut from = i + 1
        }
    }
}

fn host_same(a: [u8], b: [u8]) (yes: bool) {
    mut yes = a.len == b.len
    let i = 0
    while yes && i < a.len {
        if a[i] != b[i] { mut yes = false }
        mut i = i + 1
    }
}

// true when the label w is one of the words of ALANG_HAS.
fn host_label(w: [u8]) (yes: bool) {
    let has = host_env("ALANG_HAS")
    mut yes = false
    if has != 0 { mut yes = host_in(w, host_bytes(has)) }
}

// true when the word holds for this program here.
fn host_has(word: string) (yes: bool) {
    let w = host_bytes(word)
    let kind = host_kind(w)
    mut yes = false
    if kind == HOST_SYSTEM {
        mut yes = __str_eq(word, host_system()) != 0
    } else if kind == HOST_PROCESSOR {
        mut yes = __str_eq(word, host_processor()) != 0
    } else if kind == HOST_FOUND {
        if host_is(w, "fuse") {
            mut yes = host_fuse()
        } else if host_is(w, "cuda") {
            mut yes = host_cuda()
        } else {
            mut yes = host_mlx()
        }
    } else if kind == HOST_LABEL {
        mut yes = host_label(w)
    } else if kind == HOST_HERE {
        mut yes = host_here()
    }
}

// true when this program runs on the machine that starts its graph: it was
// started by its user (no ALANG_HAS), or ALANG_HAS has the word here.
fn host_here() (yes: bool) {
    let has = host_env("ALANG_HAS")
    mut yes = true
    if has != 0 { mut yes = host_in(host_bytes("here"), host_bytes(has)) }
}

// What holds here for this program, as words with commas in b: the
// system, the processor, fuse, mlx and here when they hold, and the labels
// of ALANG_HAS.
fn host_words(b: *Buf) {
    buf_str(b, host_system())
    buf_byte(b, ',')
    buf_str(b, host_processor())
    if host_fuse() { buf_str(b, ",fuse") }
    if host_mlx() { buf_str(b, ",mlx") }
    if host_cuda() { buf_str(b, ",cuda") }
    if host_here() { buf_str(b, ",here") }
    let has = host_env("ALANG_HAS")
    if has != 0 {
        // the labels alone: a word of the system or what is found here
        // stays as this host knows it
        let s = host_bytes(has)
        let from = 0
        for i in 0..s.len + 1 {
            if i == s.len || s[i] == ',' {
                let w = s[from..i]
                if host_kind(w) == HOST_LABEL && !host_in(w, buf_view(b)) {
                    buf_byte(b, ',')
                    buf_add(b, w)
                }
                mut from = i + 1
            }
        }
    }
}

// The needs that the words of has do not hold: each such one, as it
// stands in needs, behind a comma in out (none in front of the first).
// How many there are; 0 when all hold.
fn host_lacks(needs: [u8], has: [u8], out: *Buf) (n: i64) {
    mut n = 0
    let from = 0
    for i in 0..needs.len + 1 {
        if i == needs.len || needs[i] == ',' {
            let one = needs[from..i]
            if one.len > 0 && !host_holds(one, has) {
                if n > 0 { buf_byte(out, ',') }
                buf_add(out, one)
                mut n = n + 1
            }
            mut from = i + 1
        }
    }
}

// true when one of the words of the need one (with bars between them) is
// in has.
fn host_holds(one: [u8], has: [u8]) (yes: bool) {
    mut yes = false
    let from = 0
    for i in 0..one.len + 1 {
        if i == one.len || one[i] == '|' {
            if !yes && host_in(one[from..i], has) { mut yes = true }
            mut from = i + 1
        }
    }
}

// true when needs is a text of words with commas and bars, as the
// compiler writes it: at most 64 needs, each of words that host_kind
// knows.
fn host_needs_ok(needs: [u8]) (yes: bool) {
    mut yes = needs.len <= 4096
    let from = 0
    let count = 0
    for i in 0..needs.len + 1 {
        if yes && (i == needs.len || needs[i] == ',' || needs[i] == '|') {
            if host_kind(needs[from..i]) == HOST_NOWORD { mut yes = false }
            if i == needs.len || needs[i] == ',' { mut count = count + 1 }
            mut from = i + 1
        }
    }
    if count > 64 { mut yes = false }
    if needs.len == 0 { mut yes = true }
}
