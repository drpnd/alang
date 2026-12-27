// lib/graph/fail.al: a file of lib/graph.al, which imports it: what a
// node may ask and say (graph_arg, graph_copy, graph_fail), and what a
// failure in a node does: the graph stops, the value is skipped, the
// copy starts again, the text goes to an edge.

// --- for the program -------------------------------------------------------

// Stop the whole graph: the text goes to the error output, and the part
// ends with status 1.
fn graph_fail(text: string) (r: i64) {
    let b: *Buf = __malloc(24)
    let e: i64 = buf_init(b, 256)
    mut e = buf_str(b, "graph ")
    if g_gr_name != 0 { mut e = buf_str(b, g_gr_name) }
    mut e = buf_str(b, ": ")
    mut e = buf_str(b, text)
    mut e = buf_byte(b, '\n')
    // in a node of a graph whose failures may not stop it, the copy that
    // runs ends here (graph_failed)
    let g: i64 = graph_guard()
    if g != 0 {
        // the text without "graph NAME: ", which graph_failed puts in
        // front when it stops the graph (status 1)
        let t: i64 = __os_alloc(4096)
        let n: i64 = __str_len(text) + 1
        if n > 4096 { mut n = 4096 }
        mut e = msg_move(t, text + 0, n - 1)
        __byte_store(t, n - 1, '\n')
        mut e = buf_free(b)
        __mem_store(g + 176, t)
        __mem_store(g + 184, n)
        __mem_store(g + 192, 1)
        __catch_jump(g, 1)
    }
    mut e = __os_write(2, buf_ptr(b), buf_len(b))
    mut r = __os_exit(1)
}

// --- failures ----------------------------------------------------------------
//
// A node may say what a failure in it does (SYNTAX.md, "When a node
// fails"): a checked failure (an index, a division, make, a contract) or
// graph_fail.  Then the scheduler runs every coroutine under a guard
// (+2296 of the scheduler; rt_sched_guard in dfvm_rt.al): a failure ends
// that coroutine, with its text, instead of the program, and graph_ended
// sees it (graph_failed).  A part of the library and a function as a node
// call F for each value under a guard of their own (graph_try), so that a
// failure loses that value only.  A failure in a node that says nothing,
// or fail: stop, stops the graph as before.

let g_gr_guards: i64 = 0    // 1 when a node of the graph has a fail: option
let g_gr_texts: i64 = 0     // the texts of failures for edges (fail: EDGE)
let g_gr_texts_end: i64 = 0 //   that wait to be sent, 24 bytes each: the
                            //   edge, the string and the next; taken
                            //   under the lock g_gr_tlock
let g_gr_tlock: i64 = 0     // a word of the heap

// The texts of failures that wait, as a list for the caller, which sends
// them; 0 when there are none.
fn graph_texts() (r: i64) {
    mut r = 0
    if g_gr_texts != 0 {
        while __atomic_swap(g_gr_tlock, 1) != 0 { }
        mut r = g_gr_texts
        mut g_gr_texts = 0
        mut g_gr_texts_end = 0
        __atomic_store(g_gr_tlock, 0)
    }
}

// The guard that the running coroutine runs under, or 0 (rt_bounds_guard
// of dfvm_rt.al).
fn graph_guard() (r: i64) {
    let c: i64 = __coro_self()
    mut r = 0
    if c != 0 && g_gr_guards == 1 {
        let w: i64 = __mem_load(c + 56) - __mem_load(c + 48)
        if w >= 4096 && w < 12288 { mut r = __mem_load(__mem_load(c + 56) + 48) }
    }
}

// The node i says what a failure in it does: how (2 skip, 3 restart(K,
// MS), 4 to the edge e), K, MS.
fn graph_policy(i: i64, how: i64, k: i64, ms: i64, e: i64) (r: i64) {
    let n = graph_n(i)
    mut n.fail = how
    mut n.flimit = k
    mut n.fms = ms
    mut n.fedge = e
    if how > 1 { mut g_gr_guards = 1 }
    if how == 4 && g_gr_tlock == 0 {
        mut g_gr_tlock = __malloc(8)
        __mem_store(g_gr_tlock, 0)
    }
    mut r = 0
}

// F(v), or F(v, w) with two 1, under a guard of its own for the part p: a
// failure in it is the failure of this value, which graph_failed counts;
// then 0, with p.failed 1.
fn graph_try(p: *GraphPart, f: i64, v: i64, w: i64, two: i64) (r: i64) {
    let c: i64 = __coro_self()
    let rec: i64 = __mem_load(c + 56)
    let g: i64 = __alloca(208)
    mut r = 0
    mut p.failed = 0
    __mem_store(g + 200, __mem_load(rec + 48))
    if __catch_set(g) == 0 {
        __mem_store(rec + 48, g)
        if two == 1 { mut r = __call_fn(f, v, w) } else { mut r = __call_fn(f, v) }
        __mem_store(rec + 48, __mem_load(g + 200))
    } else {
        __mem_store(rec + 48, __mem_load(g + 200))
        mut p.failed = 1
        let n = graph_n(p.node)
        let s: i64 = graph_failed(n, __mem_load(g + 176), __mem_load(g + 184), __mem_load(g + 192), 0)
        mut r = 0
    }
}

// A failure of a copy of node n, with its text (t, len bytes, which
// __os_release(t, 4096) gives back) and the status it would stop with:
// counted, and what the node says is done.  1 when the copy is to start
// again (copy is 1: a coroutine ended; 0: one value of a part failed).
fn graph_failed(n: *GraphNode, t: i64, len: i64, status: i64, copy: i64) (r: i64) {
    let now: i64 = __clock_ns()
    let stop: i64 = 0
    let e: i64 = 0
    mut r = 0
    mut n.fails = n.fails + 1
    if n.fail <= GRAPH_FAIL_STOP { mut stop = 1 }
    if n.fail == GRAPH_FAIL_RESTART {
        // at most K in MS ms
        if n.fsince == 0 || now - n.fsince > n.fms * 1000000 {
            mut n.fsince = now
            mut n.fails = 1
        }
        if n.fails > n.flimit { mut stop = 2 }
    }
    if stop >= 1 {
        mut e = graph_fail_text(t, len, status)
        if stop == 2 {
            let b: *Buf = __malloc(24)
            mut e = buf_init(b, 256)
            mut e = buf_str(b, "graph ")
            mut e = buf_str(b, g_gr_name)
            mut e = buf_str(b, ": ")
            mut e = buf_str(b, n.name)
            mut e = buf_str(b, " failed more than ")
            mut e = buf_num(b, n.flimit)
            mut e = buf_str(b, " times in ")
            mut e = buf_num(b, n.fms)
            mut e = buf_str(b, " ms\n")
            mut e = __os_write(2, buf_ptr(b), buf_len(b))
        }
        mut e = __os_exit(status)
    }
    if n.fail == GRAPH_FAIL_EDGE {
        // the text, without its line end, as a string for the edge
        let k: i64 = len
        if k > 0 && __byte_load(t, k - 1) == '\n' { mut k = k - 1 }
        let name: string = n.short
        if i64(name) == 0 { mut name = n.name }
        let m: i64 = __str_len(name)
        let s: i64 = __malloc(m + 2 + k + 1)
        mut e = msg_move(s, name + 0, m)
        __byte_store(s, m, ':')
        __byte_store(s, m + 1, ' ')
        mut e = msg_move(s + m + 2, t, k)
        __byte_store(s, m + 2 + k, 0)
        // the coroutine of the part, or graph_ends, sends it when it may
        // wait (graph_texts)
        let q: i64 = __malloc(24)
        __mem_store(q, n.fedge)
        __mem_store(q + 8, s)
        __mem_store(q + 16, 0)
        while __atomic_swap(g_gr_tlock, 1) != 0 { }
        if g_gr_texts == 0 {
            mut g_gr_texts = q
        } else {
            __mem_store(g_gr_texts_end + 16, q)
        }
        mut g_gr_texts_end = q
        __atomic_store(g_gr_tlock, 0)
    }
    mut e = __os_release(t, 4096)
    if copy == 1 { mut r = 1 }
}

// A copy of node n has ended: one writer less of its edge of fail: EDGE.
fn graph_fail_edge_end(n: *GraphNode) (r: i64) {
    let e = graph_e(n.fedge)
    mut e.writers = e.writers - 1
    mut r = 0
    if e.writers == 0 { mut r = graph_no_writer(e, 0) }
}

// The text of a failure (graph_failed) to the error output: that of
// graph_fail (status 1) behind "graph NAME: ", as graph_fail writes it.
fn graph_fail_text(t: i64, len: i64, status: i64) (r: i64) {
    mut r = 0
    if status == 1 {
        let b: *Buf = __malloc(24)
        mut r = buf_init(b, 256)
        mut r = buf_str(b, "graph ")
        if g_gr_name != 0 { mut r = buf_str(b, g_gr_name) }
        mut r = buf_str(b, ": ")
        mut r = __os_write(2, buf_ptr(b), buf_len(b))
        mut r = buf_free(b)
    }
    mut r = __os_write(2, t, len)
}

// The copy k of a node of the graph, whose coroutine has failed and is to
// start again: a new coroutine in its place.
fn graph_restart(k: *GraphCopy) (r: i64) {
    let n = graph_n(k.node)
    mut g_gr_copy = 0
    mut g_gr_made = 0
    let c: i64 = __call_fn(n.made)
    if c == 0 { mut r = graph_fail("a node cannot start again: not enough memory") }
    mut k.co = c
    mut k.part = g_gr_made
    mut g_gr_made = 0
    mut g_gr_left = g_gr_left + 1
    __sched_spawn(g_gr_q, c)
    mut r = 0
}

// Argument i of the graph, counted from 0, or 0 when there is none.
fn graph_arg(i: i64) (r: i64) {
    mut r = 0
    if i >= 0 && i + 1 < g_gr_argc { mut r = __mem_load(g_gr_argv + (i + 1) * 8) }
}

// Argument i as a whole number, or d when there is none.
fn graph_num(i: i64, d: i64) (r: i64) {
    let p: i64 = graph_arg(i)
    mut r = d
    if p != 0 {
        let k: i64 = 0
        let c: i64 = __byte_load(p, 0)
        mut r = 0
        if c == '-' { mut k = 1 }
        mut c = __byte_load(p, k)
        if c == 0 { let e: i64 = graph_fail("an argument is no number") }
        while c != 0 {
            if c < '0' || c > '9' { let e: i64 = graph_fail("an argument is no number") }
            mut r = r * 10 + c - '0'
            mut k = k + 1
            mut c = __byte_load(p, k)
        }
        if __byte_load(p, 0) == '-' { mut r = 0 - r }
    }
}

// In the arguments of a node: the number of the copy that starts, from 0
// on each host.  In a let of a graph that stands in another one: the
// number of the copy of that graph.
let g_gr_copy: i64 = 0
fn graph_copy() (r: i64) {
    mut r = g_gr_copy
}

// Use n threads in this part.  Without it there are as many as there are
// nodes, but not more than processors.  In the block graph: let w: i64 =
// graph_threads(1).
fn graph_threads(n: i64) (r: i64) {
    mut g_gr_workers = n
    mut r = n
}

// The nodes may wait for values that come from outside of them: from
// functions that a page calls later (see graph_go), or from threads that
// a node has started.  Without it a graph in which every node waits is an
// error (graph_stuck).  In the block graph: let k: i64 = graph_keep().
fn graph_keep() (r: i64) {
    mut g_gr_keep = 1
    mut r = 1
}

// On a page: let the nodes run until every one waits or has finished.  A
// function that the page calls uses it after it has sent a value.  Gives
// how many coroutines have not finished.
fn graph_go() (r: i64) {
    mut r = 0
    if __target_os() == TARGET_WEB && g_gr_q != 0 {
        mut r = __mem_load(g_gr_q)
        if g_gr_busy == 0 && (g_gr_part == 0 || g_gr_run == 1) {
            mut g_gr_busy = 1
            mut r = __sched_run(g_gr_q)
            mut g_gr_busy = 0
        }
    }
}
