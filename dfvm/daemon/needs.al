// dfvmd (dfvm/daemon/dfvmd.al): what this machine has, and the needs of
// the nodes that it is asked to run (SYNTAX.md, "The hosts that a node
// needs"; DAEMON.md, "Hosts that fit").
//
// The daemon knows its machine by the words of lib/host.al: its system
// and its processor, fuse when lib/fuse.al can mount here, mlx when it
// builds programs with the functions of MLX, cuda when lib/cuda.al finds
// an NVIDIA GPU and its relay here, and the labels of --has.  GET /v1
// shows them as "has", and the programs that it runs get them in
// ALANG_HAS (with ALANG_FUSE_RELAY, the relay of lib/fuse.al on macOS,
// and ALANG_CUDA_RELAY, the relay of lib/cuda.al, since their
// environment has no HOME).
//
// The hub of a graph sends the needs of the nodes of a part with its
// request (needs=...).  A daemon that lacks one refuses the part, 409
// {"error":...,"lacks":"..."}, before anything of it runs: the graph
// fails at its start, or, on a group, goes on without this host.  The hub
// does the same for its own parts and for pages (graph.al, hub_fit).
//
// Files, sockets, processes and the store stay on the machine that starts
// the graph: the word here, which the compiler gives a node whose code
// uses them (the call that does it is "local" in the description).  Only
// the parts of the hub's own daemon have it; the hub refuses such a node
// on another daemon or on a page before it asks for the part.  A program
// that a daemon runs for its own client, alone or as a part of a graph of
// this hub, has here in ALANG_HAS; a part for the graph of another daemon
// has not.  An edge whose values are references to objects of the store
// (Ref<T>, "refs" in the description) names objects of one machine, so
// it does not go from one daemon to another (hub_refs).

let g_has: *Buf = 0         // the words, "macos,aarch64,fuse,ssd"
let g_has_labels: i64 = 0   // --has, a string, or 0
let g_fuse_relay: i64 = 0   // the relay of lib/fuse.al on macOS, or 0
let g_cuda_relay: i64 = 0   // the relay of lib/cuda.al, or 0
let g_mlx_dir: i64 = 0      // --mlx DIR, or 0
let g_mlx_link: i64 = 0     // DIR/link (tools/mlx/build.sh --daemon), or 0

// --has WORD,...: labels of this machine.  Each is a word of lib/host.al
// that is no system, processor or what the daemon finds itself.
fn has_option(v: i64) (r: i64) {
    let s: [u8] = cs(v)
    let from: i64 = 0
    let i: i64 = 0
    mut r = 1
    while i <= s.len {
        if i == s.len || s[i] == ',' {
            let w: [u8] = s[from..i]
            let k: i64 = host_kind(w)
            if k == HOST_NOWORD {
                mut r = die("--has: no labels of small letters, digits and . _ - with commas between them: ", v, 0)
            }
            if k != HOST_LABEL {
                mut r = die("--has: the daemon finds its system, its processor, fuse, mlx, cuda and here itself: ", v, 0)
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
    mut g_has_labels = v
}

// MLX for programs whose extern fns need it: --mlx DIR, else the folder
// mlx next to the assembler, when DIR/link is there (tools/mlx/build.sh
// --daemon DIR made it), on a Mac with Apple silicon.
fn has_mlx_setup() (r: i64) {
    let dir: i64 = g_mlx_dir
    mut r = 0
    if dir == 0 {
        let n: i64 = buf_cstr_len(g_as)
        while n > 0 && __byte_load(g_as, n - 1) != '/' {
            mut n = n - 1
        }
        mut dir = __malloc(n + 4)
        mut r = buf_copy(dir, g_as, n)
        mut r = buf_copy(dir + n, "mlx", 4)
    }
    let link: i64 = cat(dir, "/link", 0)
    if file_there(link) == 1 && __target_os() == TARGET_MACOS && __target_cpu() == TARGET_AARCH64 {
        mut g_mlx_link = link
        // its translations are others than those of a daemon without
        // MLX: a folder of their own
        let old: i64 = g_progs
        mut g_progs = cat(old, "-mlx", 0)
        mut r = cat_free(old)
        mut r = proc_mkdir(g_progs)
    } else {
        if g_mlx_dir != 0 {
            mut r = die("--mlx: no MLX for the daemon in ", g_mlx_dir, " (bash tools/mlx/build.sh --daemon DIR makes it, on a Mac with Apple silicon)" + 0)
        }
        mut r = cat_free(link)
    }
    mut r = 0
}

// The words of this machine, once at the start.
fn has_setup() (r: i64) {
    let b: *Buf = __malloc(24)
    mut g_has = b
    mut r = has_mlx_setup()
    mut r = buf_init(b, 256)
    mut r = buf_str(b, host_system())
    mut r = buf_byte(b, ',')
    mut r = buf_str(b, host_processor())
    if g_mlx_link != 0 {
        mut r = buf_str(b, ",mlx")
    }
    if host_fuse() {
        mut r = buf_str(b, ",fuse")
        if __target_os() == TARGET_MACOS {
            mut g_fuse_relay = i64(host_fuse_relay())
        }
    }
    if host_cuda() {
        mut r = buf_str(b, ",cuda")
        mut g_cuda_relay = i64(host_cuda_relay())
    }
    if g_has_labels != 0 {
        mut r = buf_byte(b, ',')
        mut r = buf_str(b, g_has_labels)
    }
    mut r = 0
}

// 1 when the DFVM assembly s has an extern fn that needs mlx (a line
// ".needs @NAME ..." with the word mlx, of another name than main) and
// this daemon has MLX: it is translated with DIR/link of --mlx.
fn has_mlx_text(s: [u8]) (r: i64) {
    let i: i64 = 0
    let end: i64 = 0
    let k: i64 = 0
    mut r = 0
    while g_mlx_link != 0 && i < s.len && r == 0 {
        mut end = i
        while end < s.len && s[end] != '\n' {
            mut end = end + 1
        }
        if end - i > 8 && http_same(s.ptr + i, 8, ".needs @") == 1 && http_same(s.ptr + i, 13, ".needs @main ") == 0 {
            mut k = i + 8
            while k < end && s[k] != ' ' {
                mut k = k + 1
            }
            if k < end {
                let w: [u8] = s[k + 1..end]
                let from: i64 = 0
                let j: i64 = 0
                while j <= w.len {
                    if j == w.len || w[j] == ',' || w[j] == '|' {
                        if same(w[from..j], "mlx") == 1 {
                            mut r = 1
                        }
                        mut from = j + 1
                    }
                    mut j = j + 1
                }
            }
        }
        mut i = end + 1
    }
}

// "has":[...] behind a comma.
fn has_json(b: *Buf) (r: i64) {
    let s: [u8] = buf_view(g_has)
    let from: i64 = 0
    let i: i64 = 0
    mut r = buf_str(b, ",\"has\":[")
    while i <= s.len {
        if i == s.len || s[i] == ',' {
            if from > 0 {
                mut r = buf_byte(b, ',')
            }
            mut r = json_put_str(b, s[from..i])
            mut from = i + 1
        }
        mut i = i + 1
    }
    mut r = buf_byte(b, ']')
}

// The variables of the environment of a program that say what this
// machine has: their number (at most 3), each at env + 8 * i.  here is 1
// when the program runs for a client of this daemon (a run, or a part of
// a graph of which this daemon is the hub): ALANG_HAS has the word here.
fn has_env(env: i64, here: i64) (r: i64) {
    mut r = 0
    if here == 1 {
        __mem_store(env, cat("ALANG_HAS=", buf_ptr(g_has), ",here"))
    } else {
        __mem_store(env, cat("ALANG_HAS=", buf_ptr(g_has), 0))
    }
    mut r = 1
    if g_fuse_relay != 0 {
        __mem_store(env + 8 * r, cat("ALANG_FUSE_RELAY=", g_fuse_relay, 0))
        mut r = r + 1
    }
    if g_cuda_relay != 0 {
        __mem_store(env + 8 * r, cat("ALANG_CUDA_RELAY=", g_cuda_relay, 0))
        mut r = r + 1
    }
}

// The needs that this machine lacks, behind each other with commas in
// out: how many.  needs is the text of the request, as lib/host.al
// knows it; what is no such text lacks itself.
fn has_lacks(needs: [u8], out: *Buf) (r: i64) {
    if host_needs_ok(needs) {
        mut r = host_lacks(needs, buf_view(g_has), out)
    } else {
        mut r = buf_str(out, "needs that make no sense")
        mut r = 1
    }
}

// POST /v1/programs/ID/part?needs=...: 1 when this machine has what the
// nodes of the part need; else the answer is 409 {"error":...,
// "lacks":...,"has":...} and 0.
fn has_part(c: *Http, needs: i64) (r: i64) {
    let lack: *Buf = __alloca(24)
    let m: *Buf = __alloca(24)
    mut r = 1
    if needs != 0 {
        let e: i64 = buf_init(lack, 64)
        if has_lacks(cs(needs), lack) > 0 {
            let b = http_scratch(c)
            mut e = buf_clear(b)
            mut e = buf_str(b, "{\"error\":")
            mut e = buf_init(m, 128)
            mut e = buf_str(m, "this daemon lacks ")
            mut e = buf_add(m, buf_view(lack))
            mut e = buf_str(m, " (it has ")
            mut e = buf_add(m, buf_view(g_has))
            mut e = buf_byte(m, ')')
            mut e = json_put_str(b, buf_view(m))
            mut e = buf_str(b, ",\"lacks\":")
            mut e = json_put_str(b, buf_view(lack))
            mut e = buf_str(b, ",\"has\":")
            mut e = json_put_str(b, buf_view(g_has))
            mut e = buf_byte(b, '}')
            mut e = answer(c, 409, b)
            mut e = buf_free(m)
            mut r = 0
        }
        mut e = buf_free(lack)
    }
}

// POST /v1/programs/ID/run: 1 when this machine has what the program
// needs (its line ".needs @main NEEDS", which the compiler writes for a
// program without a graph); else the answer is 409 and 0.
fn has_program(c: *Http, id: i64) (r: i64) {
    let path: i64 = program_text(id)
    let text: [u8] = read_file(path)
    let i: i64 = 0
    let end: i64 = 0
    let needs: i64 = 0
    let size: i64 = 0
    let e: i64 = 0
    mut r = 1
    while i < text.len && needs == 0 {
        mut end = i
        while end < text.len && text[end] != '\n' {
            mut end = end + 1
        }
        if end - i > 13 && http_same(text.ptr + i, 13, ".needs @main ") == 1 {
            mut size = end - i - 12
            mut needs = __malloc(size)
            mut e = buf_copy(needs, text.ptr + i + 13, size - 1)
            __byte_store(needs, end - i - 13, 0)
        }
        mut i = end + 1
    }
    if needs != 0 {
        mut r = has_part(c, needs)
        mut e = __release(needs, size)
    }
    if text.len > 0 {
        mut e = __os_release(text.ptr, text.len)
    }
    mut e = cat_free(path)
}

// === The hub ===

// The needs of the nodes of each part of the graph g, from its
// description d (desc its tape): p.needs, the needs of the nodes whose
// host the part has, with commas between them, or 0 when they need
// nothing.  1, or 0 when the needs of a node are no text of words.
fn hub_part_needs(g: *Graph, d: [u8], desc: [i64]) (r: i64) {
    let nodes: i64 = json_member(d, desc, 0, "nodes")
    let b: *Buf = __alloca(24)
    let i: i64 = 0
    let k: i64 = 0
    let e: i64 = 0
    mut r = 1
    if nodes < 0 {
        mut r = 0
    }
    while i < g.nparts && r == 1 {
        let p: *Part = hub_part(g, i)
        mut e = buf_init(b, 64)
        mut k = 0
        while k < json_count(desc, nodes) && r == 1 {
            let nd: i64 = json_item(desc, nodes, k)
            let w: i64 = json_member(d, desc, nd, "needs")
            if w >= 0 {
                let host: i64 = hub_string(d, desc, json_member(d, desc, nd, "host"))
                if hub_part_has(p, cs(host)) == 1 {
                    let t: i64 = hub_string(d, desc, w)
                    if !host_needs_ok(cs(t)) {
                        mut r = 0
                    } else if buf_cstr_len(t) > 0 {
                        if buf_len(b) > 0 {
                            mut e = buf_byte(b, ',')
                        }
                        mut e = buf_str(b, t)
                    }
                    mut e = cat_free(t)
                }
                mut e = cat_free(host)
            }
            mut k = k + 1
        }
        if p.needs != 0 {
            mut e = cat_free(p.needs)
            mut p.needs = 0
        }
        if buf_len(b) > 0 {
            mut e = buf_byte(b, 0)
            mut p.needs = cat(buf_ptr(b), 0, 0)
        }
        mut e = buf_free(b)
        mut i = i + 1
    }
}

// The words of a page.
fn hub_page_has() (r: string) {
    mut r = "web,wasm"
}

// The part p of this daemon (kind 1) or a page (kind 3) has what its nodes
// need: 1.  Else it is lost for good (on a group the others go on), and
// 0.  Another daemon checks for itself (has_part), but a node that needs
// here the hub refuses there itself: only its own parts have here.
fn hub_fit(p: *Part) (r: i64) {
    let lack: *Buf = __alloca(24)
    let mine: *Buf = __alloca(24)
    let has: [u8] = buf_view(g_has)
    let place: string = "this daemon"
    mut r = 1
    if p.needs != 0 && (p.kind == 1 || p.kind == 2 || p.kind == 3) {
        let e: i64 = buf_init(mine, 64)
        if p.kind == 1 {
            mut e = buf_add(mine, has)
            mut e = buf_str(mine, ",here")
            mut has = buf_view(mine)
        }
        if p.kind == 2 {
            // what it has, it says itself: here it has not
            mut has = cs("")
            mut place = p.url
        }
        if p.kind == 3 {
            mut has = cs(hub_page_has())
            mut place = "a page"
        }
        mut e = buf_init(lack, 64)
        let n: i64 = 0
        if p.kind == 2 {
            if needs_any(cs(p.needs), cs("here")) == 1 {
                mut e = buf_str(lack, "here")
                mut n = 1
            }
        } else {
            mut n = host_lacks(cs(p.needs), has, lack)
        }
        if n > 0 {
            let why: i64 = hub_unfit_why(p, buf_view(lack), place, has)
            mut e = hub_fail(p, 1, why, 0, 0)
            mut e = cat_free(why)
            mut r = 0
        }
        mut e = buf_free(lack)
        mut e = buf_free(mine)
    }
}

// Why the part p does not fit its place: "infer needs mlx, which PLACE
// lacks (it has linux,x86_64)", with the nodes of p whose needs are among
// lacks.  When it lacks here: "load stays on the machine that starts the
// graph (__os_open in load_rows: files, sockets, processes and the store
// are used there only), and PLACE is another one".  A text of its own.
fn hub_unfit_why(p: *Part, lacks: [u8], place: string, has: [u8]) (r: i64) {
    let g: *Graph = p.gr
    let d: [u8] = buf_view(&g.desc)
    let desc: [i64] = make([i64], json_tape_words(d.len))
    let b: *Buf = __alloca(24)
    let k: i64 = 0
    let n: i64 = 0
    let e: i64 = buf_init(b, 256)
    let here: i64 = 0
    if host_in(cs("here"), lacks) {
        mut here = 1
        mut lacks = cs("here")
    }
    if json_parse(d, desc) > 0 {
        let nodes: i64 = json_member(d, desc, 0, "nodes")
        while nodes >= 0 && k < json_count(desc, nodes) {
            let nd: i64 = json_item(desc, nodes, k)
            let w: i64 = json_member(d, desc, nd, "needs")
            if w >= 0 {
                let host: i64 = hub_string(d, desc, json_member(d, desc, nd, "host"))
                let t: i64 = hub_string(d, desc, w)
                if hub_part_has(p, cs(host)) == 1 && needs_any(cs(t), lacks) == 1 {
                    if n > 0 {
                        mut e = buf_str(b, ", ")
                    }
                    let name: i64 = hub_string(d, desc, json_member(d, desc, nd, "name"))
                    mut e = buf_str(b, name)
                    mut e = cat_free(name)
                    let lw: i64 = json_member(d, desc, nd, "local")
                    if here == 1 && lw >= 0 {
                        let local: i64 = hub_string(d, desc, lw)
                        mut e = buf_str(b, " (")
                        mut e = buf_str(b, local)
                        mut e = buf_byte(b, ')')
                        mut e = cat_free(local)
                    }
                    mut n = n + 1
                }
                mut e = cat_free(t)
                mut e = cat_free(host)
            }
            mut k = k + 1
        }
    }
    if n == 0 {
        mut e = buf_str(b, "its nodes")
    }
    if here == 1 {
        if n == 1 {
            mut e = buf_str(b, " stays")
        } else {
            mut e = buf_str(b, " stay")
        }
        mut e = buf_str(b, " on the machine that starts the graph, where files, sockets, processes and the store are, and ")
        mut e = buf_str(b, place)
        mut e = buf_str(b, " is another one")
    } else {
        if n == 1 {
            mut e = buf_str(b, " needs ")
        } else {
            mut e = buf_str(b, " need ")
        }
        mut e = buf_add(b, lacks)
        mut e = buf_str(b, ", which ")
        mut e = buf_str(b, place)
        mut e = buf_str(b, " lacks (it has ")
        mut e = buf_add(b, has)
        mut e = buf_str(b, ")")
    }
    mut e = buf_byte(b, 0)
    mut r = cat(buf_ptr(b), 0, 0)
    mut e = buf_free(b)
    mut e = __release(desc.ptr, desc.len * 8)
}

// An edge of the graph g whose values are references to objects of the
// store ("refs" in its description d, the tape desc) between a part of
// another daemon or a page and another part: a text that says which and
// why, else 0.  A reference names an object of the store of one machine.
fn hub_refs(g: *Graph, d: [u8], desc: [i64]) (r: i64) {
    let edges: i64 = json_member(d, desc, 0, "edges")
    let nodes: i64 = json_member(d, desc, 0, "nodes")
    let x: i64 = 0
    mut r = 0
    while edges >= 0 && nodes >= 0 && x < json_count(desc, edges) && r == 0 {
        let ed: i64 = json_item(desc, edges, x)
        if json_member(d, desc, ed, "refs") >= 0 {
            // the parts of the nodes that write or read the edge
            let first: i64 = -1
            let other: i64 = -1
            let far: i64 = 0
            let k: i64 = 0
            while k < json_count(desc, nodes) {
                let nd: i64 = json_item(desc, nodes, k)
                if needs_port(d, desc, nd, "reads", x) == 1 || needs_port(d, desc, nd, "writes", x) == 1 {
                    let host: i64 = hub_string(d, desc, json_member(d, desc, nd, "host"))
                    let i: i64 = hub_find_host(g, cs(host))
                    if i >= 0 {
                        if hub_part(g, i).kind != 1 {
                            mut far = 1
                        }
                        if first < 0 {
                            mut first = i
                        } else if i != first {
                            mut other = i
                        }
                    }
                    let e: i64 = cat_free(host)
                }
                mut k = k + 1
            }
            if other >= 0 && far == 1 {
                let name: i64 = hub_string(d, desc, json_member(d, desc, ed, "name"))
                let s: [u8] = cs(name)
                let b = make(Buf)
                let e: i64 = buf_init(b, 256)
                mut e = buf_str(b, "the edge ")
                mut e = buf_add(b, s)
                mut e = buf_str(b, " goes between the hosts ")
                mut e = buf_str(b, hub_part(g, first).hosts)
                mut e = buf_str(b, " and ")
                mut e = buf_str(b, hub_part(g, other).hosts)
                mut e = buf_str(b, ", but its values are references to objects of the store, which are in the store of one machine: send the data itself")
                mut e = buf_byte(b, 0)
                mut r = cat(buf_ptr(b), 0, 0)
                mut e = buf_free(b)
                mut e = cat_free(name)
            }
        }
        mut x = x + 1
    }
}

// 1 when the list name ("reads", "writes") of the node nd of the
// description has the edge x.
fn needs_port(d: [u8], desc: [i64], nd: i64, name: string, x: i64) (r: i64) {
    let l: i64 = json_member(d, desc, nd, name)
    let k: i64 = 0
    mut r = 0
    while l >= 0 && k < json_count(desc, l) {
        if json_int(d, desc, json_item(desc, l, k)) == x {
            mut r = 1
        }
        mut k = k + 1
    }
}

// 1 when one of the needs of the text t (with commas between them) is one
// of those of lacks.
fn needs_any(t: [u8], lacks: [u8]) (r: i64) {
    let from: i64 = 0
    let i: i64 = 0
    mut r = 0
    while i <= t.len {
        if i == t.len || t[i] == ',' {
            if host_in(t[from..i], lacks) {
                mut r = 1
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
}
