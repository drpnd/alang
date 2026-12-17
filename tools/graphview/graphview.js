'use strict';
// graphview.js: the viewer of the graph of an alang program, the JSON
// that `parser --emit-graph` writes (FORMAT.md). One page and no
// dependencies: graphview.sh puts this file, the graph, the sources and
// the layout into one HTML file. Everything above "The page" builds
// scenes without the DOM, so the tests run it in deno (test.js).
//
// A scene is what one view draws: cards (nodes) at x, y; boxes (groups)
// around cards and other boxes, which follow their members; and edges
// between cards and boxes. The views:
//   processes  the main thread, the coroutines and the threads, with the
//              functions on the way to their channels, spawns and waits
//   fn:NAME    the calls of one function, top to bottom, with the
//              variables that go from one call to the next
//   graph:NAME a graph block: its nodes on their hosts and its channels
//   route:NAME a route and its handlers

// === The model ===

// The steps of a function that make or use the topology of a program.
const GV_TOPO = new Set(['chan', 'send', 'recv', 'close', 'coro', 'spawn', 'run',
    'resume', 'yield', 'thread', 'par', 'wait', 'wake', 'await']);

function gvTopo(s) {
    return s.op != null && (GV_TOPO.has(s.op) || s.name === '__io_wait');
}

function gvClip(t, n) {
    t = String(t);
    return t.length > n ? t.slice(0, n - 1) + '…' : t;
}

// The model: the functions with their calls, steps and callers, the
// channels with their senders and receivers, and the processes.
function gvModel(G) {
    const M = {G, fn: new Map(), chan: new Map(), glob: new Map(), procs: [],
        procOf: new Map()};
    for (const c of G.channels || [])
        M.chan.set(c.id, Object.assign({}, c,
            {senders: [], receivers: [], closers: [], makers: []}));
    for (const g of G.globals || []) M.glob.set(g.name, g);
    for (const f of G.functions || [])
        M.fn.set(f.name, Object.assign({}, f, {body: f.body || [],
            params: f.params || [], results: f.results || [],
            reads: f.reads || [], writes: f.writes || [], calls: [], ops: [],
            spawns: [], refs: [], callers: []}));
    const role = {send: 'senders', recv: 'receivers', close: 'closers',
        chan: 'makers'};
    for (const F of M.fn.values()) {
        const walk = (steps, loop) => {
            for (const s of steps) {
                if (s.call != null) F.calls.push({to: s.call, s, loop});
                for (const r of s.refs || []) F.refs.push({to: r, s, loop});
                if (s.op != null) {
                    F.ops.push({s, loop});
                    for (const id of s.chan || []) {
                        const c = M.chan.get(id);
                        if (c && role[s.op]) c[role[s.op]].push({fn: F.name, s, loop});
                    }
                    if (s.fn != null)
                        F.spawns.push({to: s.fn, s, loop});
                }
                if (s.body) walk(s.body, loop || s.loop != null);
                for (const a of s.arms || []) walk(a, loop);
            }
        };
        walk(F.body, false);
        F.topo = F.ops.some(o => gvTopo(o.s));
    }
    for (const F of M.fn.values())
        for (const c of F.calls) {
            const T = M.fn.get(c.to);
            if (T && !T.callers.includes(F.name)) T.callers.push(F.name);
        }
    gvProcesses(M);
    return M;
}

// The functions that a function reaches by calls, itself included.
function gvReach(M, start) {
    const seen = new Set([start]), st = [start];
    while (st.length) {
        const F = M.fn.get(st.pop());
        for (const c of F.calls)
            if (!seen.has(c.to) && M.fn.has(c.to)) { seen.add(c.to); st.push(c.to); }
    }
    return seen;
}

// The functions of process P that the processes view shows: its start
// and every function on the way from it to a step of the topology.
function gvShown(M, P) {
    const lead = new Set(), st = [];
    for (const n of P.reach)
        if (M.fn.get(n).topo) { lead.add(n); st.push(n); }
    while (st.length) {
        const T = M.fn.get(st.pop());
        for (const c of T.callers)
            if (P.reach.has(c) && !lead.has(c)) { lead.add(c); st.push(c); }
    }
    lead.add(P.fn);
    return lead;
}

const GV_PKIND = {coro: 'coro', spawn: 'coro', thread: 'thread', par: 'par'};

// The processes: main, and every function that a coroutine, a thread or
// par_for starts, found from main by the calls of every process. A
// process started in a loop has many instances (many).
function gvProcesses(M) {
    const add = (name, kind) => {
        let P = M.procOf.get(name);
        if (!P) {
            P = {id: name, fn: name, kind, many: false, by: [], hot: false};
            M.procOf.set(name, P);
            M.procs.push(P);
        }
        return P;
    };
    if (M.fn.has('main')) add('main', 'main');
    else
        for (const F of M.fn.values())
            if (F.callers.length == 0 && F.kind != 'extern'
                && [...gvReach(M, F.name)].some(n => M.fn.get(n).topo))
                add(F.name, F.kind == 'coro' ? 'coro' : 'main');
    for (let i = 0; i < M.procs.length; i++) {
        const P = M.procs[i];
        P.reach = gvReach(M, P.fn);
        for (const name of P.reach)
            for (const sp of M.fn.get(name).spawns) {
                const kind = GV_PKIND[sp.s.op];
                if (!kind || !M.fn.has(sp.to)) continue;
                const Q = add(sp.to, kind);
                Q.by.push({proc: P.id, fn: name, s: sp.s, loop: sp.loop});
                if (sp.loop || kind == 'par') Q.many = true;
            }
    }
    for (const P of M.procs) P.shown = gvShown(M, P);
    // The order of the boxes: each process after the one that starts it,
    // coroutines before threads, so that channels stay short.
    const order = [], kids = new Map(M.procs.map(P => [P.id, []]));
    for (const P of M.procs)
        if (P.by.length && P.by[0].proc != P.id) kids.get(P.by[0].proc).push(P);
    const visit = P => {
        if (order.includes(P)) return;
        order.push(P);
        const l = kids.get(P.id);
        for (const Q of l) if (Q.kind == 'coro') visit(Q);
        for (const Q of l) if (Q.kind != 'coro') visit(Q);
    };
    for (const P of M.procs) if (!P.by.length || P.by[0].proc == P.id) visit(P);
    for (const P of M.procs) visit(P);
    M.procs = order;
    // The hot coroutine: one instance that receives what many send.
    for (const c of M.chan.values()) {
        const many = c.senders.some(e => M.procs.some(P => P.many && P.reach.has(e.fn)));
        if (!many) continue;
        for (const e of c.receivers)
            for (const P of M.procs)
                if (!P.many && P.kind == 'coro' && P.reach.has(e.fn)) P.hot = true;
    }
}

// === Cards and words ===

const GV_CW = 7.3, GV_TW = 6.2, GV_LW = 6.5, GV_HH = 30, GV_LH = 16;

function gvCard(id, k, title, tag, lines, extra) {
    title = gvClip(title, 44);
    lines = (lines || []).map(t => gvClip(t, 48));
    tag = tag ? gvClip(tag, 22) : '';
    let w = title.length * GV_CW + (tag ? tag.length * GV_TW + 18 : 0) + 26;
    for (const t of lines) w = Math.max(w, t.length * GV_LW + 26);
    w = Math.ceil(Math.max(w, 110));
    const h = GV_HH + (lines.length ? lines.length * GV_LH + 10 : 0);
    return Object.assign({id, k, t: title, tag, l: lines, w, h, x: 0, y: 0}, extra || {});
}

function gvFnK(F) {
    return F.kind == 'coro' ? 'coro' : F.kind == 'extern' ? 'extern'
        : F.kind == 'kernel' ? 'kernel' : 'fn';
}

function gvKindWord(F) {
    return {fn: 'fn', coro: 'coroutine', kernel: 'kernel fn', extern: 'extern'}[F.kind] || F.kind;
}

function gvChanName(M, id) {
    const c = M.chan.get(id);
    return c ? c.name : '?';
}

function gvChanLabel(M, id) {
    const c = M.chan.get(id);
    if (!c) return 'channel ' + id;
    return (c.cap != null ? 'chan(' + gvClip(c.cap, 16) + ') ' : 'chan ') + c.name;
}

const GV_OPTITLE = {chan: 'new channel', send: 'send', recv: 'receive',
    close: 'close channel', spawn: 'spawn', run: 'run the scheduler',
    resume: 'resume', yield: 'yield', thread: 'start threads', par: 'par_for',
    wait: 'wait', wake: 'wake', await: 'await'};

function gvOpTitle(s) {
    if (s.op == 'coro') return s.sched ? 'spawn coroutine' : 'new coroutine';
    if (s.op == 'thread') return 'start thread';
    if (s.op == 'io') return (s.name || 'io').replace(/^__/, '');
    return GV_OPTITLE[s.op] || s.op;
}

// One line that says what a step of the topology does, for the cards of
// the processes view.
function gvOpText(M, s, loop) {
    const ch = s.chan ? s.chan.map(id => gvChanName(M, id)).join(', ') : '?';
    const n = loop ? ' ×N' : '';
    switch (s.op) {
    case 'chan': return 'new chan(' + gvClip(s.cap != null ? s.cap : '', 16) + ') ' + ch;
    case 'send': return 'send → ' + ch;
    case 'recv': return 'receive ← ' + ch;
    case 'close': return 'close ' + ch;
    case 'coro': return (s.sched ? 'spawn ' : 'coroutine ') + (s.fn || '?') + n;
    case 'spawn': return 'spawn ' + (s.fn || 'a coroutine') + n;
    case 'run': return 'run the scheduler';
    case 'resume': return 'resume ' + (s.fn || '');
    case 'thread': return 'thread ' + (s.fn || '?') + n;
    case 'par': return 'par_for ' + (s.fn || '?');
    case 'wait': return 'wait on ' + (s.on || '?');
    case 'wake': return 'wake ' + (s.on || '?');
    case 'await': return 'await ' + (s.fn || '');
    case 'io': return (s.name || 'io').replace(/^__/, '') + (s.on ? ' ' + s.on : '');
    default: return s.op;
    }
}

// The lines of a card of the processes view: what the functions do to
// the topology, at most max lines.
function gvOpLines(M, fs, max) {
    const out = [], seen = new Set();
    max = max || 6;
    for (const F of fs)
        for (const o of F.ops) {
            if (!gvTopo(o.s)) continue;
            const t = gvOpText(M, o.s, o.loop);
            if (!seen.has(t)) { seen.add(t); out.push(t); }
        }
    return out.length > max ? out.slice(0, max - 1).concat(['… ' + (out.length - max + 1) + ' more']) : out;
}

function gvProcLabel(P) {
    const n = P.many ? ' ×N' : '';
    if (P.kind == 'main') return P.fn + ' · the main thread';
    if (P.kind == 'thread') return P.fn + ' · thread' + n;
    if (P.kind == 'par') return P.fn + ' · par_for workers ×N';
    return P.fn + ' · coroutine' + n + (P.hot ? ' · one, that many send to' : '');
}

function gvScene(id, name, dir) {
    return {id, name, dir, nodes: [], groups: [], edges: [], notes: []};
}

// === The processes view ===

function gvTree(M, P) {
    const kids = new Map([[P.fn, []]]), depth = new Map([[P.fn, 0]]), q = [P.fn];
    for (let i = 0; i < q.length; i++) {
        const F = M.fn.get(q[i]);
        for (const c of F.calls)
            if (P.shown.has(c.to) && !depth.has(c.to)) {
                depth.set(c.to, depth.get(q[i]) + 1);
                kids.set(c.to, []);
                kids.get(q[i]).push(c.to);
                q.push(c.to);
            }
    }
    return {kids, depth, order: q};
}

// The processes view. opt.calls: draw the functions inside each process,
// else one card a process (the view of a program with many functions on
// the way to its channels). opt.globals: draw the globals that one
// process writes and another uses.
function gvProcessScene(M, opt) {
    opt = opt || {};
    const S = gvScene(opt.calls ? 'processes:calls' : 'processes', 'Processes', 'h');
    // card(P, fn): the card that stands for function fn in process P.
    const card = new Map(), cid = (P, fn) => {
        if (!P || !P.shown.has(fn)) return null;
        const id = P.id + '/' + (opt.calls ? fn : P.fn);
        return card.has(id) ? id : null;
    };
    const box = (P, cards) => S.groups.push({id: 'p:' + P.id,
        k: P.kind == 'thread' || P.kind == 'par' ? 'thr' : 'proc', l: gvProcLabel(P),
        members: cards.map(c => c.id), many: P.many, hot: P.hot, proc: P.id,
        pad: {t: 36, r: 22, b: 20, l: 20}});
    let right = 0;
    if (opt.calls) {
        let y = 30;
        for (const P of M.procs) {
            const T = gvTree(M, P), colw = [], cards = new Map();
            for (const name of T.order) {
                const F = M.fn.get(name);
                const c = gvCard(P.id + '/' + name, gvFnK(F), name, gvKindWord(F),
                    gvOpLines(M, [F]), {fn: name, proc: P.id, go: name});
                cards.set(name, c);
                const d = T.depth.get(name);
                colw[d] = Math.max(colw[d] || 0, c.w);
            }
            const colx = [60];
            for (let d = 1; d < colw.length; d++) colx[d] = colx[d - 1] + colw[d - 1] + 64;
            const place = (name, y0) => {
                const c = cards.get(name);
                c.x = colx[T.depth.get(name)];
                c.y = y0;
                let cy = y0, bottom = y0 + c.h;
                for (const k of T.kids.get(name)) {
                    const b = place(k, cy);
                    bottom = Math.max(bottom, b);
                    cy = b + 20;
                }
                return bottom;
            };
            const bottom = place(P.fn, y + 36);
            for (const c of cards.values()) {
                S.nodes.push(c);
                card.set(c.id, c);
                right = Math.max(right, c.x + c.w);
            }
            box(P, [...cards.values()]);
            for (const name of T.order) {
                const done = new Set();
                for (const c of M.fn.get(name).calls)
                    if (cards.has(c.to) && c.to != name && !done.has(c.to)) {
                        done.add(c.to);
                        S.edges.push({f: P.id + '/' + name, t: P.id + '/' + c.to, k: 'call'});
                    }
            }
            y = bottom + 20 + (P.many ? 12 : 0) + 84;
        }
    } else {
        // One card a process, in rows by who starts whom.
        const level = new Map();
        for (const P of M.procs) {
            const b = P.by.find(x => level.has(x.proc));
            level.set(P.id, b ? level.get(b.proc) + 1 : 0);
        }
        const rows = [];
        for (const P of M.procs) {
            const fs = [...P.shown].map(n => M.fn.get(n));
            const F = M.fn.get(P.fn);
            const c = gvCard(P.id + '/' + P.fn, gvFnK(F), P.fn, P.shown.size > 1
                ? P.shown.size + ' functions' : gvKindWord(F), gvOpLines(M, fs, 8),
                {fn: P.fn, proc: P.id, go: P.fn});
            const l = level.get(P.id);
            (rows[l] || (rows[l] = [])).push({P, c});
        }
        // A row is at most about 1400 wide; a level with more goes on in
        // the rows below it.
        let y = 30;
        for (const row of rows) {
            if (!row) continue;
            let x = 60, h = 0;
            for (const {P, c} of row) {
                const w = Math.max(c.w, gvProcLabel(P).length * 7 + 36 - 42) + 42 + 70;
                if (x > 60 && x + w > 1460) {
                    x = 60;
                    y += h + 36 + 20 + 70;
                    h = 0;
                }
                c.x = x;
                c.y = y + 36;
                x += w;
                h = Math.max(h, c.h);
                S.nodes.push(c);
                card.set(c.id, c);
                right = Math.max(right, c.x + c.w);
                box(P, [c]);
            }
            y += h + 36 + 20 + 130;
        }
    }
    // Spawns: from the card of the step to the box it starts.
    const seen = new Set();
    for (const P of M.procs)
        for (const b of P.by) {
            const f = cid(M.procOf.get(b.proc), b.fn), key = f + '>' + P.id;
            if (!f || seen.has(key)) continue;
            seen.add(key);
            // A plain dotted arrow is a new coroutine; the label says the rest.
            const w = b.s.op == 'thread' ? 'thread' : b.s.op == 'par' ? 'par_for'
                : b.s.sched || b.s.op == 'spawn' ? 'spawn' : '';
            S.edges.push({f, t: 'p:' + P.id, k: 'spawn', lb: (w + (b.loop ? ' ×N' : '')).trim(),
                sel: {proc: P.id}});
        }
    // Resumes and wakes: from the card that resumes or wakes to the box or
    // the cards that wait.
    const on = new Map();
    for (const P of M.procs)
        for (const name of P.shown) {
            const id = cid(P, name);
            if (!id) continue;
            const F = M.fn.get(name);
            for (const sp of F.spawns)
                if (sp.s.op == 'resume' && M.procOf.has(sp.to) && !seen.has(id + '>r' + sp.to)) {
                    seen.add(id + '>r' + sp.to);
                    S.edges.push({f: id, t: 'p:' + sp.to, k: 'spawn', lb: 'resume',
                        sel: {proc: sp.to}});
                }
            for (const o of F.ops)
                if ((o.s.op == 'wake' || o.s.op == 'wait') && o.s.on) {
                    if (!on.has(o.s.on)) on.set(o.s.on, {wake: [], wait: []});
                    const l = on.get(o.s.on)[o.s.op];
                    if (!l.includes(id)) l.push(id);
                }
        }
    for (const [w, l] of on)
        for (const a of l.wake)
            for (const b of l.wait)
                if (a != b) S.edges.push({f: a, t: b, k: 'spawn', lb: 'wake ' + w});
    // Channels: a thick arrow from sender to receiver, or a card of the
    // channel when it has more ends than two.
    const ends = (c, role) => {
        const out = [];
        for (const e of c[role])
            for (const P of M.procs) {
                const id = cid(P, e.fn);
                if (id && !out.includes(id)) out.push(id);
            }
        return out;
    };
    const pills = [];
    for (const c of M.chan.values()) {
        const snd = ends(c, 'senders'), rcv = ends(c, 'receivers');
        if (!snd.length && !rcv.length) continue;
        const lb = gvChanLabel(M, c.id);
        if (snd.length == 1 && rcv.length == 1 && snd[0] != rcv[0]) {
            S.edges.push({f: snd[0], t: rcv[0], k: 'chan', lb, sel: {chan: c.id}});
            continue;
        }
        const n = gvCard('chan:' + c.id, 'chan', lb, 'channel', [], {chan: c.id});
        const all = snd.concat(rcv).map(id => card.get(id));
        n.y = Math.round(all.reduce((a, m) => a + m.y + m.h / 2, 0) / all.length - n.h / 2);
        pills.push(n);
        for (const s of snd) S.edges.push({f: s, t: n.id, k: 'chan', sel: {chan: c.id}});
        for (const r of rcv) S.edges.push({f: n.id, t: r, k: 'chan', sel: {chan: c.id}});
    }
    pills.sort((a, b) => a.y - b.y);
    let py = 0;
    for (const n of pills) {
        n.x = right + 110;
        n.y = Math.max(n.y, py);
        py = n.y + n.h + 24;
        S.nodes.push(n);
    }
    if (opt.globals) gvGlobals(M, S, right + (pills.length ? 420 : 110));
    if (M.procs.length == 1 && M.procs[0].shown.size == 1)
        S.notes.push({x: 40, y: 150, t: 'No channels, coroutines or threads: open a function on the left to see its calls.'});
    return S;
}

// The globals that a coroutine or a thread writes and another one reads
// or writes. main is left out: it sets up what the others read, and the
// code it shares with them often runs only when they do not (a program
// that serves or chats).
function gvSharedGlobals(M) {
    const use = new Map();
    for (const P of M.procs) {
        if (P.kind == 'main') continue;
        const rd = new Set(), wr = new Set();
        for (const n of P.reach) {
            const F = M.fn.get(n);
            for (const g of F.reads) rd.add(g);
            for (const g of F.writes) wr.add(g);
        }
        for (const g of new Set([...rd, ...wr])) {
            if (!use.has(g)) use.set(g, []);
            use.get(g).push({P, w: wr.has(g)});
        }
    }
    const out = [];
    for (const [g, l] of use)
        if (l.length >= 2 && l.some(u => u.w)) out.push({name: g, uses: l});
    return out;
}

function gvGlobals(M, S, x) {
    let y = 30;
    for (const g of gvSharedGlobals(M).slice(0, 60)) {
        const G = M.glob.get(g.name);
        const n = gvCard('glob:' + g.name, 'mem', g.name, 'global',
            G && G.type ? [G.type] : [], {glob: g.name});
        n.x = x;
        n.y = y;
        y += n.h + 18;
        S.nodes.push(n);
        for (const u of g.uses)
            S.edges.push(u.w ? {f: 'p:' + u.P.id, t: n.id, k: 'mem', sel: {glob: g.name}}
                : {f: n.id, t: 'p:' + u.P.id, k: 'mem', sel: {glob: g.name}});
    }
}

// === The function view ===

function gvLoopLabel(s) {
    const t = String(s.loop);
    return t.startsWith('in ') ? 'for each ' + gvClip(t, 60) : 'while ' + gvClip(t, 60);
}

// The arms of a branch, with the chain of an else that is one if made
// into arms of its own: "if a", "else if b", "else".
function gvArms(s) {
    if (s.branch != 'if') {
        const lab = s.labels || [];
        return s.arms.map((a, i) => ({steps: a, l: lab[i] != null ? 'case ' + lab[i] : 'case ' + (i + 1)}));
    }
    const out = [{steps: s.arms[0] || [], l: 'then'}];
    let e = s.arms[1] || [];
    while (e.length == 1 && e[0].branch == 'if') {
        out.push({steps: e[0].arms[0] || [], l: 'else if ' + gvClip(e[0].text, 40)});
        e = e[0].arms[1] || [];
    }
    out.push({steps: e, l: 'else'});
    return out;
}

function gvStepLines(M, s) {
    const out = [];
    for (const id of s.chan || []) out.push(gvChanLabel(M, id));
    if (s.op == 'chan' && s.cap != null && !(s.chan || []).length) out.push('capacity ' + s.cap);
    if (s.fn != null) out.push('runs ' + s.fn + (s.sched ? ' on the scheduler' : ''));
    if (s.on != null) out.push('on ' + s.on);
    if (s.port != null) out.push('port ' + s.port);
    if (s.use && s.use.length) out.push('in: ' + s.use.join(', '));
    if (s.set != null) out.push('out: ' + s.set);
    if (s.refs) out.push('passes ' + s.refs.join(', '));
    return out;
}

function gvOpK(s) {
    if (/^(chan|send|recv|close)$/.test(s.op)) return 'chan';
    if (s.op == 'io') return 'io';
    if (s.op == 'yield' || s.op == 'await') return 'op';
    return 'spawn';
}

function gvFunctionScene(M, name) {
    const F = M.fn.get(name);
    const S = gvScene('fn:' + name, name, 'v');
    S.fn = name;
    const cnt = {};
    const nid = t => { cnt[t] = (cnt[t] || 0) + 1; return name + '/' + t + '#' + cnt[t]; };
    // flat: the place of each card in the order of the steps. An edge
    // between neighbours is always drawn; the others only for the
    // chosen card, else every variable used ten times would cover the
    // view with arcs.
    const env = new Map(), dedge = new Map(), flat = new Map();
    const uses = (c, vars) => {
        for (const v of vars || []) {
            const src = env.get(v);
            if (!src || src == c.id) continue;
            const key = src + '>' + c.id, e = dedge.get(key);
            if (e) { if (!e.vars.includes(v)) e.vars.push(v); continue; }
            const ne = {f: src, t: c.id, k: 'data', vars: [v], near: flat.get(src) + 1 == flat.get(c.id)};
            dedge.set(key, ne);
            S.edges.push(ne);
        }
    };
    const head = gvCard(nid('in'), 'param', name, gvKindWord(F),
        F.params.map(p => p.name + ': ' + p.type), {fn: name, head: 1, line: F.line});
    head.x = 40;
    head.y = 30;
    S.nodes.push(head);
    flat.set(head.id, 0);
    for (const p of F.params) env.set(p.name, head.id);
    const GAP = 24;
    const card = s => {
        if (s.call != null) {
            const T = M.fn.get(s.call), l = [];
            if (s.use && s.use.length) l.push('in: ' + s.use.join(', '));
            if (s.set != null) l.push('out: ' + s.set);
            if (s.refs) l.push('passes ' + s.refs.join(', '));
            return gvCard(nid(s.call), T ? gvFnK(T) : 'fn', s.call, T ? gvKindWord(T) : s.route ? 'route' : 'call', l,
                {step: s, line: s.line, go: T && T.kind != 'extern' ? s.call : null,
                    goRoute: s.route && (M.G.routes || []).some(r => r.name == s.call) ? s.call : null});
        }
        return gvCard(nid(s.op), gvOpK(s), gvOpTitle(s), s.name || '', gvStepLines(M, s),
            {step: s, line: s.line, go: s.fn != null && M.fn.has(s.fn) ? s.fn : null});
    };
    const box = (k, l, s, pad) => {
        const g = {id: nid(k), k, l, members: [], pad, line: s.line, step: s, back: k == 'loop'};
        S.groups.push(g);
        return g;
    };
    const drop = g => S.groups.splice(S.groups.indexOf(g), 1);
    const block = (steps, x, y) => {
        const ids = [];
        let cy = y, w = 0;
        for (const s of steps) {
            const r = item(s, x, cy);
            if (!r) continue;
            ids.push(r.id);
            cy += r.h + GAP;
            w = Math.max(w, r.w);
        }
        return {ids, w, h: ids.length ? cy - GAP - y : 0};
    };
    const inside = (g, steps, x, y) => {
        const p = g.pad, r = block(steps, x + p.l, y + p.t);
        if (!r.ids.length) { drop(g); return null; }
        g.members = r.ids;
        return {id: g.id, w: Math.max(r.w + p.l + p.r, g.l.length * 7 + 40), h: r.h + p.t + p.b};
    };
    const item = (s, x, y) => {
        if (s.loop != null)
            return inside(box('loop', gvLoopLabel(s), s, {t: 34, r: 44, b: 16, l: 16}), s.body || [], x, y);
        if (s.closure != null)
            return inside(box('closure', 'closure', s, {t: 34, r: 16, b: 16, l: 16}), s.body || [], x, y);
        if (s.branch != null) return branch(s, x, y);
        const c = card(s);
        c.x = x;
        c.y = y;
        S.nodes.push(c);
        flat.set(c.id, flat.size);
        uses(c, s.use);
        if (s.set != null) env.set(s.set, c.id);
        return {id: c.id, w: c.w, h: c.h};
    };
    const branch = (s, x, y) => {
        const all = gvArms(s), full = all.filter(a => a.steps.length);
        const text = s.branch + ' ' + gvClip(s.text || '', 60);
        if (full.length == 1) {
            const a = full[0];
            return inside(box('branch', a.l == 'then' ? text : text + ' · ' + a.l, s,
                {t: 34, r: 16, b: 16, l: 16}), a.steps, x, y);
        }
        const g = box('branch', text, s, {t: 34, r: 14, b: 14, l: 14});
        const side = full.length <= 3;
        let ax = x + g.pad.l, ay = y + g.pad.t, w = 0, h = 0;
        for (const a of full) {
            const ag = box('arm', a.l, s, {t: 28, r: 10, b: 10, l: 10});
            const r = inside(ag, a.steps, ax, ay);
            g.members.push(ag.id);
            if (side) { ax += r.w + 18; w = ax - 18 - x - g.pad.l; h = Math.max(h, r.h); }
            else { ay += r.h + 14; h = ay - 14 - y - g.pad.t; w = Math.max(w, r.w); }
        }
        return {id: g.id, w: Math.max(w + g.pad.l + g.pad.r, g.l.length * 7 + 40), h: h + g.pad.t + g.pad.b};
    };
    const top = block(F.body, 40, head.y + head.h + 40);
    const rs = F.results.filter(r => env.has(r.name) && env.get(r.name) != head.id);
    if (rs.length) {
        const out = gvCard(nid('out'), 'param', 'results', '', rs.map(r => r.name + ': ' + r.type),
            {fn: name, foot: 1, line: F.end});
        out.x = 40;
        out.y = head.y + head.h + 40 + top.h + (top.ids.length ? 40 : 0);
        S.nodes.push(out);
        flat.set(out.id, flat.size);
        uses(out, rs.map(r => r.name));
    }
    for (const e of S.edges) e.lb = e.vars.join(', ');
    if (!top.ids.length)
        S.notes.push({x: 40, y: head.y + head.h + 40, t: F.kind == 'extern'
            ? 'An extern function: its body is not in alang.'
            : 'No calls: the body computes in place (see its source on the right).'});
    return S;
}

// === Graph blocks and routes ===

function gvGraphScene(M, g) {
    const S = gvScene('graph:' + g.name, g.name, 'h');
    if (g.kind == 'stream') {
        const ids = [];
        const add = c => { S.nodes.push(c); ids.push(c.id); };
        add(gvCard(g.name + '/source', 'io', g.source || 'source', 'source', [], {}));
        (g.stages || []).forEach((st, i) => {
            const T = st.fn != null ? M.fn.get(st.fn) : null;
            add(gvCard(g.name + '/' + (st.fn || 'closure') + '#' + i, T ? gvFnK(T) : 'fn',
                st.fn || 'closure', st.how, [], {go: T ? st.fn : null, line: T ? T.line : g.line}));
        });
        add(gvCard(g.name + '/sink', 'io', g.sink || 'sink', 'sink', [], {}));
        let x = 40;
        for (const id of ids) {
            const c = S.nodes.find(n => n.id == id);
            c.x = x;
            c.y = 60;
            x += c.w + 70;
        }
        for (let i = 1; i < ids.length; i++)
            S.edges.push({f: ids[i - 1], t: ids[i], k: 'call',
                lb: i < ids.length - 1 ? '|>' : ''});
        return S;
    }
    const nodes = g.nodes.map((n, i) => {
        const T = M.fn.get(n.fn), l = [];
        if (n.host != null) l.push('on ' + n.host + (n.group ? ', a group of hosts' : ''));
        if (n.copies != null) l.push('copies: ' + (n.copies == '0' ? 'one a host' : n.copies));
        if (n.args) l.push('args: ' + n.args);
        return gvCard(g.name + '/' + n.fn + '#' + i, T ? gvFnK(T) : 'coro', n.fn,
            n.host != null ? '@' + n.host : 'node', l,
            {go: T ? n.fn : null, many: !!(n.group || (n.copies != null && n.copies != '1')),
                gnode: i, graph: g.name, line: n.line});
    });
    const col = nodes.map(() => 0);
    for (let k = 0; k < nodes.length; k++)
        for (const e of g.edges)
            g.nodes.forEach((a, i) => {
                if (!(a.writes || []).includes(e)) return;
                g.nodes.forEach((b, j) => {
                    if (i != j && (b.reads || []).includes(e) && col[j] < col[i] + 1 && col[i] + 1 < nodes.length)
                        col[j] = col[i] + 1;
                });
            });
    const colx = [], rowy = [];
    let x = 40, gap = 110;
    for (const e of g.edges) {
        const c = M.chan.get(e);
        if (c) gap = Math.max(gap, (c.name.length + (c.type || '').length + String(c.cap || '').length + 6) * 7.2 + 80);
    }
    for (let c = 0; c <= Math.max(0, ...col); c++) {
        colx[c] = x;
        x += Math.max(0, ...nodes.filter((n, i) => col[i] == c).map(n => n.w)) + gap;
    }
    nodes.forEach((n, i) => {
        n.x = colx[col[i]];
        n.y = rowy[col[i]] || 60;
        rowy[col[i]] = n.y + n.h + 50;
        S.nodes.push(n);
    });
    for (const e of g.edges) {
        const c = M.chan.get(e);
        const lb = c ? c.name + (c.type ? ': ' + c.type : '') + (c.cap != null ? ' (' + gvClip(c.cap, 12) + ')' : '')
            : 'edge ' + e;
        g.nodes.forEach((a, i) => {
            if (!(a.writes || []).includes(e)) return;
            g.nodes.forEach((b, j) => {
                if ((b.reads || []).includes(e)) S.edges.push({f: nodes[i].id, t: nodes[j].id, k: 'chan', lb, sel: {chan: e}});
            });
        });
    }
    return S;
}

function gvRouteScene(M, r) {
    const S = gvScene('route:' + r.name, r.name, 'h');
    const src = gvCard(r.name + '/route', 'fn', r.name, 'route', [], {line: r.line, route: r.name});
    src.x = 40;
    src.y = 60;
    S.nodes.push(src);
    let y = 60;
    (r.arms || []).forEach((a, i) => {
        const T = M.fn.get(a.to);
        const c = gvCard(r.name + '/' + a.to + '#' + i, T ? gvFnK(T) : 'fn', a.to,
            T ? gvKindWord(T) : 'handler', [], {go: T ? a.to : null, line: T ? T.line : r.line});
        c.x = src.x + src.w + 220;
        c.y = y;
        y += c.h + 26;
        S.nodes.push(c);
        S.edges.push({f: src.id, t: c.id, k: 'call', lb: a.when != null ? gvClip(a.when, 40) : 'otherwise'});
    });
    return S;
}

// === Layout and drawing (no DOM) ===

// Puts the cards where the layout of the view says.
function gvApply(S, pos) {
    if (!pos) return;
    for (const n of S.nodes) {
        const p = pos[n.id];
        if (Array.isArray(p)) { n.x = p[0]; n.y = p[1]; }
    }
}

// The rectangle of every card and box; boxes follow their members.
function gvBounds(S) {
    const R = new Map();
    for (const n of S.nodes) R.set(n.id, {x: n.x, y: n.y, w: n.w, h: n.h});
    const G = new Map(S.groups.map(g => [g.id, g]));
    const box = id => {
        if (R.has(id)) return R.get(id);
        const g = G.get(id);
        if (!g) return null;
        R.set(id, null);
        let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
        for (const m of g.members) {
            const r = box(m);
            if (!r) continue;
            x0 = Math.min(x0, r.x); y0 = Math.min(y0, r.y);
            x1 = Math.max(x1, r.x + r.w); y1 = Math.max(y1, r.y + r.h);
        }
        if (x0 == Infinity) return null;
        const p = g.pad || {t: 30, r: 16, b: 16, l: 16};
        const r = {x: x0 - p.l, y: y0 - p.t, w: x1 - x0 + p.l + p.r, h: y1 - y0 + p.t + p.b};
        r.w = Math.max(r.w, g.l.length * 7 + 36);
        R.set(id, r);
        return r;
    };
    for (const g of S.groups) box(g.id);
    return R;
}

function gvSides(a, b, dir) {
    if (dir == 'v') {
        const over = b.x < a.x + a.w && a.x < b.x + b.w;
        if (b.y >= a.y + a.h - 2) return over && b.y - (a.y + a.h) > 60 ? ['r', 'r'] : ['b', 't'];
        if (b.y + b.h <= a.y + 2) return over ? ['r', 'r'] : ['t', 'b'];
        return b.x >= a.x ? ['r', 'l'] : ['l', 'r'];
    }
    if (b.x >= a.x + a.w - 2) return ['r', 'l'];
    const apart = b.y >= a.y + a.h || b.y + b.h <= a.y;
    if (b.x + b.w <= a.x + 2 && !apart) return ['l', 'r'];
    return b.y > a.y ? ['b', 't'] : ['t', 'b'];
}

function gvAt(r, s, f) {
    if (s == 'l' || s == 'r') return {x: s == 'l' ? r.x : r.x + r.w, y: r.y + r.h * f};
    return {x: r.x + r.w * f, y: s == 't' ? r.y : r.y + r.h};
}

// The ends of every edge, spread along the side of each card.
function gvGeometry(S, R, keep) {
    const ends = new Map(), out = [];
    const put = (key, v) => { if (!ends.has(key)) ends.set(key, []); ends.get(key).push(v); };
    S.edges.forEach((e, i) => {
        if (keep && !keep(e, i)) return;
        const a = R.get(e.f), b = R.get(e.t);
        if (!a || !b) return;
        const [sa, sb] = gvSides(a, b, S.dir);
        const g = {e, i, a, b, sa, sb};
        out.push(g);
        put(e.f + '\n' + sa, {g, end: 'p', o: {x: b.x + b.w / 2, y: b.y + b.h / 2}});
        put(e.t + '\n' + sb, {g, end: 'q', o: {x: a.x + a.w / 2, y: a.y + a.h / 2}});
    });
    for (const [key, l] of ends) {
        const side = key.slice(key.lastIndexOf('\n') + 1), across = side == 't' || side == 'b';
        l.sort((u, v) => across ? u.o.x - v.o.x : u.o.y - v.o.y);
        const box = !across && l.length && l[0].g[l[0].end == 'p' ? 'a' : 'b'];
        l.forEach((u, k) => {
            const r = u.end == 'p' ? u.g.a : u.g.b;
            // On the left and right of a card the ends stay below its title.
            let f = (k + 1) / (l.length + 1);
            if (!across && r.h > GV_HH + 8 && box) f = (GV_HH * 0.5 + (r.h - GV_HH * 0.5) * f) / r.h;
            u.g[u.end] = gvAt(r, side, f);
        });
    }
    for (const g of out) {
        const v = {l: [-1, 0], r: [1, 0], t: [0, -1], b: [0, 1]};
        const p = g.p, q = g.q, [dx1, dy1] = v[g.sa], [dx2, dy2] = v[g.sb];
        let c1, c2;
        if (g.sa == g.sb) {
            const bulge = Math.min(240, 40 + Math.abs(q.y - p.y) * 0.12);
            const x = Math.max(p.x, q.x) + bulge;
            c1 = {x, y: p.y};
            c2 = {x, y: q.y};
        } else {
            const c = Math.max(30, Math.min(140, Math.hypot(q.x - p.x, q.y - p.y) / 2.2));
            c1 = {x: p.x + dx1 * c, y: p.y + dy1 * c};
            c2 = {x: q.x + dx2 * c, y: q.y + dy2 * c};
        }
        g.d = `M${p.x},${p.y} C${c1.x},${c1.y} ${c2.x},${c2.y} ${q.x},${q.y}`;
        g.mx = (p.x + 3 * c1.x + 3 * c2.x + q.x) / 8;
        g.my = (p.y + 3 * c1.y + 3 * c2.y + q.y) / 8;
    }
    return out;
}

const gvEsc = s => String(s).replace(/[&<>"']/g,
    c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));

const GV_DEFS = '<defs>' +
    '<marker id="ai" viewBox="0 0 10 10" refX="10" refY="5" markerUnits="userSpaceOnUse" markerWidth="10" markerHeight="10" orient="auto"><path class="mi" d="M0,0 L10,5 L0,10 z"/></marker>' +
    '<marker id="as" viewBox="0 0 10 10" refX="10" refY="5" markerUnits="userSpaceOnUse" markerWidth="9" markerHeight="9" orient="auto"><path class="ms" d="M0,0 L10,5 L0,10 z"/></marker>' +
    '<marker id="ac" viewBox="0 0 10 10" refX="9" refY="5" markerUnits="userSpaceOnUse" markerWidth="14" markerHeight="14" orient="auto"><path class="mi" d="M0,0 L10,5 L0,10 z"/></marker>' +
    '<marker id="ah" viewBox="0 0 10 10" refX="10" refY="5" markerUnits="userSpaceOnUse" markerWidth="10" markerHeight="10" orient="auto"><path class="mh" d="M0,0 L10,5 L0,10 z"/></marker>' +
    '</defs>';

// The SVG of a scene: boxes, edges, cards, then the labels of the edges.
// sel is the id of the selected card or box, or 'e' and the index of an
// edge.
function gvRender(S, R, sel) {
    const parent = new Map();
    for (const g of S.groups) for (const m of g.members) parent.set(m, g.id);
    const depth = id => { let d = 0; for (let p = parent.get(id); p; p = parent.get(p)) d++; return d; };
    const groups = S.groups.map(g => ({g, d: depth(g.id)})).sort((a, b) => a.d - b.d).map(a => a.g);
    let gs = '', es = '', ns = '', ls = '', W = 0, H = 0;
    const grow = r => { W = Math.max(W, r.x + r.w + 14); H = Math.max(H, r.y + r.h + 14); };
    for (const g of groups) {
        const r = R.get(g.id);
        if (!r) continue;
        grow(r);
        const s = sel == g.id ? ' sel' : '';
        gs += `<g class="gr k-${g.k}${g.hot ? ' hot' : ''}${s}" data-g="${gvEsc(g.id)}">`;
        if (g.many)
            gs += `<rect class="gs" x="${r.x + 12}" y="${r.y - 12}" width="${r.w}" height="${r.h}" rx="14"/>` +
                `<rect class="gs" x="${r.x + 6}" y="${r.y - 6}" width="${r.w}" height="${r.h}" rx="14"/>`;
        gs += `<rect class="gb" x="${r.x}" y="${r.y}" width="${r.w}" height="${r.h}" rx="${g.k == 'arm' ? 8 : 14}"/>`;
        gs += `<rect class="gh" x="${r.x}" y="${r.y}" width="${r.w}" height="${Math.min(26, r.h)}" rx="8"/>`;
        gs += `<text class="gl" x="${r.x + 14}" y="${r.y + (g.k == 'arm' ? 17 : 21)}">${gvEsc(g.l)}</text>`;
        if (g.back) {
            const x = r.x + r.w - 16, y0 = r.y + r.h - 12, y1 = r.y + 34;
            gs += `<path class="e back" d="M${x - 20},${y0} H${x - 6} Q${x},${y0} ${x},${y0 - 6} V${y1 + 6} Q${x},${y1} ${x - 6},${y1} H${x - 20}" marker-end="url(#as)"/>`;
        }
        gs += '</g>';
    }
    const hiNode = sel && sel[0] != 'e' ? sel : null, labs = [];
    const isHi = (e, i) => sel == 'e' + i || (hiNode && (e.f == hiNode || e.t == hiNode));
    for (const g of gvGeometry(S, R, (e, i) => e.k != 'data' || e.near || isHi(e, i))) {
        const e = g.e, hi = isHi(e, g.i);
        const mk = hi ? 'ah' : e.k == 'chan' ? 'ac' : e.k == 'call' ? 'ai' : 'as';
        es += `<path class="e ${e.k}${hi ? ' hi' : ''}" d="${g.d}" marker-end="url(#${mk})"/>`;
        es += `<circle class="pt${hi ? ' hi' : ''}" cx="${g.p.x}" cy="${g.p.y}" r="3.5"/>`;
        if (e.lb)
            labs.push({e, i: g.i, hi, x: g.mx, y: g.my, w: e.lb.length * (e.k == 'chan' ? 7.2 : 6.4) + 12});
    }
    // Labels that would cover one another move down, the chosen ones last
    // so that they stay where their edge is.
    labs.sort((a, b) => (a.hi - b.hi) || (b.e.k == 'chan') - (a.e.k == 'chan') || a.y - b.y);
    const put = [];
    for (const l of labs) {
        for (let k = 0; k < 8; k++) {
            const o = put.find(m => Math.abs(m.x - l.x) < (m.w + l.w) / 2 && Math.abs(m.y - l.y) < 21);
            if (!o) break;
            l.y = o.y + 21;
        }
        put.push(l);
        ls += `<g class="lb ${l.e.k}${l.hi ? ' hi' : ''}" data-e="${l.i}"><rect x="${l.x - l.w / 2}" y="${l.y - 10}" width="${l.w}" height="20" rx="4"/>` +
            `<text x="${l.x}" y="${l.y + 4}" text-anchor="middle">${gvEsc(l.e.lb)}</text></g>`;
    }
    for (const n of S.nodes) {
        grow({x: n.x, y: n.y - (n.many ? 9 : 0), w: n.w + (n.many ? 9 : 0), h: n.h + 9});
        let s = `<g class="nd k-${n.k}${sel == n.id ? ' sel' : ''}${n.go || n.goRoute ? ' go' : ''}" data-id="${gvEsc(n.id)}" transform="translate(${n.x},${n.y})" tabindex="0" role="button" aria-label="${gvEsc(n.t)}">`;
        if (n.many)
            s += `<rect class="stk" x="9" y="-9" width="${n.w}" height="${n.h}" rx="9"/><rect class="stk" x="4.5" y="-4.5" width="${n.w}" height="${n.h}" rx="9"/>`;
        s += `<rect class="bx" width="${n.w}" height="${n.h}" rx="9"/>`;
        if (n.l.length) s += `<path class="hd" d="M0,${GV_HH} H${n.w}"/>`;
        s += `<text class="tt" x="12" y="20">${gvEsc(n.t)}</text>`;
        if (n.tag) s += `<text class="kd2" x="${n.w - 11}" y="19" text-anchor="end">${gvEsc(n.tag)}</text>`;
        n.l.forEach((t, k) => { s += `<text class="bl" x="12" y="${GV_HH + 16 + k * GV_LH}">${gvEsc(t)}</text>`; });
        ns += s + '</g>';
    }
    for (const t of S.notes) {
        ns += `<text class="nt" x="${t.x}" y="${t.y}">${gvEsc(t.t)}</text>`;
        grow({x: t.x, y: t.y, w: t.t.length * 7, h: 10});
    }
    W = Math.max(W + 30, 200);
    H = Math.max(H + 30, 120);
    return {svg: GV_DEFS + gs + es + ns + ls, w: Math.ceil(W), h: Math.ceil(H)};
}

// === The page ===

function gvStart() {
    const $ = id => document.getElementById(id);
    const svg = $('g'), canvas = $('canvas'), info = $('info'), list = $('list');
    let D = null, M = null, S = null, R = null, sel = null, zoom = 1, layout = {}, key = '';
    const lines = new Map();

    const fileOf = i => (M.G.files || [])[i];
    const src = (file, from, to, at) => {
        const path = fileOf(file);
        if (!D.sources || D.sources[path] == null) return '';
        if (!lines.has(path)) lines.set(path, D.sources[path].split('\n'));
        const L = lines.get(path);
        from = Math.max(1, from);
        to = Math.min(L.length, Math.max(from, to), from + 60);
        let s = '';
        for (let k = from; k <= to; k++)
            s += `<span class="${k == at ? 'at' : ''}"><i>${k}</i>${gvEsc(L[k - 1])}</span>\n`;
        return `<pre class="src">${s}</pre>`;
    };
    const where = (file, line) => file != null && fileOf(file) != null
        ? `<p class="where"><code>${gvEsc(fileOf(file))}:${line}</code></p>` : '';
    const fnLink = n => M.fn.has(n) ? `<a href="#fn/${encodeURIComponent(n)}">${gvEsc(n)}</a>` : gvEsc(n);
    const links = (l, f) => l.length ? l.map(f).join(', ') : '<span class="none">none</span>';
    const row = (k, v) => `<dt>${k}</dt><dd>${v}</dd>`;
    const chanLink = id => `<a href="#" data-chan="${id}">${gvEsc(gvChanLabel(M, id))}</a>`;

    function showFn(name, step) {
        const F = M.fn.get(name);
        if (!F) return '';
        const ch = new Map();
        for (const o of F.ops) for (const id of o.s.chan || []) {
            if (!ch.has(id)) ch.set(id, new Set());
            ch.get(id).add(o.s.op);
        }
        const callees = [...new Set(F.calls.map(c => c.to))];
        let s = `<p class="kd">${gvEsc(gvKindWord(F))}${F.export ? ' · export' : ''}</p><h3>${gvEsc(name)}</h3>` +
            where(F.file, F.line) + '<dl>' +
            row('params', F.params.length ? gvEsc(F.params.map(p => p.name + ': ' + p.type).join(', ')) : '<span class="none">none</span>') +
            row('results', F.results.length ? gvEsc(F.results.map(p => p.name + ': ' + p.type).join(', ')) : '<span class="none">none</span>') +
            row('called by', links(F.callers, fnLink)) +
            row('calls', links(callees, fnLink));
        if (ch.size) s += row('channels', [...ch].map(([id, ops]) => chanLink(id) + ' <span class="none">(' + [...ops].join(', ') + ')</span>').join('<br>'));
        const st = F.spawns.filter(sp => sp.s.op != 'resume' && sp.s.op != 'await');
        if (st.length) s += row('starts', [...new Set(st.map(sp => sp.to))].map(fnLink).join(', '));
        if (F.reads.length) s += row('reads', gvEsc(F.reads.join(', ')));
        if (F.writes.length) s += row('writes', gvEsc(F.writes.join(', ')));
        s += '</dl>';
        if (!S || S.fn != name) s += `<p><a class="btn" href="#fn/${encodeURIComponent(name)}">Open the calls of ${gvEsc(name)}</a></p>`;
        if (!step) s += src(F.file, F.line, F.end, F.line);
        return s;
    }
    function showStep(n) {
        const s = n.step, F = M.fn.get(S.fn);
        let h = `<p class="kd">${s.call != null ? 'call' : 'step: ' + gvEsc(s.op)}</p><h3>${gvEsc(n.t)}</h3>` +
            where(F.file, s.line) + src(F.file, s.line - 2, s.line + 2, s.line) + '<dl>';
        if (s.use && s.use.length) h += row('uses', gvEsc(s.use.join(', ')));
        if (s.set != null) h += row('sets', gvEsc(s.set));
        for (const id of s.chan || []) h += row('channel', chanLink(id));
        if (s.fn != null) h += row('runs', fnLink(s.fn));
        if (s.on != null) h += row('on', gvEsc(s.on));
        if (s.refs) h += row('passes', s.refs.map(fnLink).join(', '));
        h += '</dl>';
        if (n.goRoute) h += `<p><a class="btn" href="#route/${encodeURIComponent(n.goRoute)}">Open the route ${gvEsc(n.goRoute)}</a></p>`;
        const T = s.call != null ? s.call : s.fn;
        if (T != null && M.fn.has(T)) h += '<hr>' + showFn(T, true);
        return h;
    }
    function showChan(id) {
        const c = M.chan.get(id);
        if (!c) return '';
        const ends = l => links([...new Set(l.map(e => e.fn))], fnLink);
        let h = `<p class="kd">channel · ${gvEsc(c.via)}</p><h3>${gvEsc(c.name)}</h3>` +
            where(c.file, c.line) + '<dl>' +
            row('capacity', c.cap != null ? `<code>${gvEsc(c.cap)}</code>` : '<span class="none">not known</span>');
        if (c.type) h += row('type', gvEsc(c.type));
        if (c.fn) h += row('made in', fnLink(c.fn));
        if (c.graph) h += row('graph', `<a href="#graph/${encodeURIComponent(c.graph)}">${gvEsc(c.graph)}</a>`);
        h += row('sent by', ends(c.senders)) + row('received by', ends(c.receivers));
        if (c.closers.length) h += row('closed by', ends(c.closers));
        h += '</dl>';
        if (c.file != null && c.line) h += src(c.file, c.line - 2, c.line + 2, c.line);
        return h;
    }
    function showProc(id) {
        const P = M.procOf.get(id);
        const kind = {main: 'the main thread', coro: 'coroutine', thread: 'thread', par: 'par_for workers'}[P.kind];
        let h = `<p class="kd">${kind}${P.many ? ' · many instances (×N)' : ''}${P.hot ? ' · the one every request waits for' : ''}</p><h3>${gvEsc(P.fn)}</h3><dl>` +
            row('started by', P.by.length ? P.by.map(b => fnLink(b.fn) + (b.loop ? ' (in a loop)' : '') + ' <span class="none">with ' + gvEsc(b.s.name || b.s.op) + '</span>').join('<br>') : '<span class="none">the program</span>') +
            row('functions', P.reach.size + ', ' + P.shown.size + ' drawn');
        const sh = gvSharedGlobals(M).filter(g => g.uses.some(u => u.P == P));
        if (sh.length) h += row('shared globals', gvEsc(sh.map(g => g.name).join(', ')));
        h += '</dl>' + showFn(P.fn);
        return h;
    }
    function showGlob(name) {
        const g = M.glob.get(name), u = gvSharedGlobals(M).find(x => x.name == name);
        let h = `<p class="kd">global</p><h3>${gvEsc(name)}</h3>` + (g ? where(g.file, g.line) : '') + '<dl>';
        if (g && g.type) h += row('type', gvEsc(g.type));
        if (u) {
            h += row('written by', links(u.uses.filter(x => x.w).map(x => x.P.fn), fnLink));
            h += row('read by', links(u.uses.filter(x => !x.w).map(x => x.P.fn), fnLink));
        }
        const fw = [...M.fn.values()].filter(F => F.writes.includes(name)).map(F => F.name);
        h += row('functions that write it', links(fw, fnLink)) + '</dl>';
        if (g) h += src(g.file, g.line, g.line, g.line);
        return h;
    }
    function overview() {
        const G = M.G, nchan = M.chan.size, coros = M.procs.filter(P => P.kind == 'coro').length;
        const thr = M.procs.filter(P => P.kind == 'thread' || P.kind == 'par').length;
        const cap = {
            processes: 'Each box is a process: the main thread, a coroutine or a thread, with the functions on the way from its start to a channel, a spawn, a wait or an I/O wait. Thick arrows are channels with their capacity; dotted arrows start or wake a process (×N: started in a loop, one each time).',
            fn: 'The calls of the function from top to bottom. Loops are boxes with an arrow back, branches have a box for each arm. Grey arrows carry a variable from the call that sets it to the calls that use it. Click a call to see it; double-click to open it.',
            graph: 'A graph block: its nodes, the coroutines on their hosts, and the channels between them with their type and capacity.',
            route: 'A route: the handler that each condition sends to.'
        }[S.id.split(':')[0]];
        return `<p class="kd">program</p><h3>${gvEsc(G.program || '')}</h3><p>${cap}</p><dl>` +
            row('functions', M.fn.size) + row('files', (G.files || []).length) +
            row('coroutines started', coros) + row('threads started', thr) +
            row('channels', nchan) + row('graph blocks', (G.graphs || []).length) +
            row('routes', (G.routes || []).length) + '</dl>' + $('key-t').innerHTML;
    }
    function show() {
        let h = '';
        if (sel == null) h = overview();
        else if (sel[0] == 'e') {
            const e = S.edges[+sel.slice(1)];
            if (e && e.sel && e.sel.chan != null) h = showChan(e.sel.chan);
            else if (e && e.sel && e.sel.proc != null) h = showProc(e.sel.proc);
            else if (e && e.sel && e.sel.glob != null) h = showGlob(e.sel.glob);
            else if (e && e.k == 'data') h = `<p class="kd">variable</p><h3>${gvEsc(e.lb)}</h3><p>Set by <b>${gvEsc(S.nodes.find(n => n.id == e.f).t)}</b>, used by <b>${gvEsc(S.nodes.find(n => n.id == e.t).t)}</b>.</p>`;
            else h = overview();
        } else {
            const n = S.nodes.find(x => x.id == sel), g = S.groups.find(x => x.id == sel);
            if (n && n.chan != null) h = showChan(n.chan);
            else if (n && n.glob != null) h = showGlob(n.glob);
            else if (n && n.step) h = showStep(n);
            else if (n && n.fn && n.head) h = showFn(n.fn);
            else if (n && n.fn && n.foot) h = showFn(n.fn);
            else if (n && n.route) {
                const r = M.G.routes.find(x => x.name == n.route);
                h = `<p class="kd">route</p><h3>${gvEsc(r.name)}</h3>` + where(r.file, r.line) + src(r.file, r.line, r.line + 12, r.line);
            } else if (n && n.gnode != null) {
                const gr = M.G.graphs.find(x => x.name == n.graph), gn = gr.nodes[n.gnode];
                h = `<p class="kd">node of graph ${gvEsc(gr.name)}</p><h3>${gvEsc(gn.fn)}</h3>` +
                    where(gr.file, gn.line) + src(gr.file, gn.line, gn.line, gn.line) + '<dl>' +
                    row('host', gn.host != null ? gvEsc(gn.host) + (gn.group ? ' (a group of hosts)' : '') : '<span class="none">here</span>') +
                    (gn.copies != null ? row('copies', gvEsc(gn.copies)) : '') +
                    (gn.args ? row('args', `<code>${gvEsc(gn.args)}</code>`) : '') +
                    row('reads', links(gn.reads || [], chanLink)) + row('writes', links(gn.writes || [], chanLink)) + '</dl>' +
                    (M.fn.has(gn.fn) ? '<hr>' + showFn(gn.fn) : '');
            } else if (n && n.fn) h = showFn(n.fn);
            else if (n && n.go) h = showFn(n.go);
            else if (n) h = `<h3>${gvEsc(n.t)}</h3>`;
            else if (g && g.proc) h = showProc(g.proc);
            else if (g && g.step && S.fn) {
                const F = M.fn.get(S.fn);
                h = `<p class="kd">${gvEsc(g.k)}</p><h3>${gvEsc(g.l)}</h3>` + where(F.file, g.line) +
                    src(F.file, g.line - 1, g.line + 1, g.line);
            } else h = overview();
        }
        info.innerHTML = h;
        info.scrollTop = 0;
    }

    function draw() {
        R = gvBounds(S);
        const r = gvRender(S, R, sel);
        svg.innerHTML = r.svg;
        svg.setAttribute('viewBox', `0 0 ${r.w} ${r.h}`);
        svg.setAttribute('width', Math.round(r.w * zoom));
        svg.setAttribute('height', Math.round(r.h * zoom));
        svg.dataset.w = r.w;
        svg.dataset.h = r.h;
    }
    let pending = false;
    const redraw = () => {
        if (pending) return;
        pending = true;
        requestAnimationFrame(() => { pending = false; draw(); });
    };
    function save() {
        try { localStorage.setItem(key, JSON.stringify(layout)); } catch (e) { /* no storage */ }
    }
    function scene() {
        const h = decodeURIComponent(location.hash.slice(1));
        const [kind, ...rest] = h.split('/'), name = rest.join('/');
        let s = null;
        if (kind == 'fn' && M.fn.has(name)) s = gvFunctionScene(M, name);
        else if (kind == 'graph') {
            const g = (M.G.graphs || []).find(x => x.name == name);
            if (g) s = gvGraphScene(M, g);
        } else if (kind == 'route') {
            const r = (M.G.routes || []).find(x => x.name == name);
            if (r) s = gvRouteScene(M, r);
        }
        if (!s) s = gvProcessScene(M, {globals: $('globals').checked, calls: $('calls').checked});
        gvApply(s, layout[s.id]);
        return s;
    }
    function route() {
        if (!M) return;
        const old = S && S.id;
        S = scene();
        sel = null;
        const procs = S.id.startsWith('processes');
        $('view').textContent = procs ? 'Processes' : S.id.replace(/^(\w+):/, '$1 ');
        for (const a of list.querySelectorAll('a'))
            a.classList.toggle('cur', a.getAttribute('href') == '#' + location.hash.slice(1)
                || (procs && a.dataset.v == 'processes'));
        const cur = list.querySelector('a.cur');
        if (cur) cur.scrollIntoView({block: 'nearest'});
        $('globals').disabled = !procs;
        $('calls').disabled = !procs;
        draw();
        show();
        if (old != S.id) { canvas.scrollLeft = 0; canvas.scrollTop = 0; }
    }

    function fill() {
        let h = '<p class="sh">Views</p><a href="#processes" data-v="processes">Processes</a>';
        for (const g of M.G.graphs || [])
            h += `<a href="#graph/${encodeURIComponent(g.name)}">graph ${gvEsc(g.name)}<small>${g.kind == 'stream' ? 'stream' : g.nodes.length + ' nodes'}</small></a>`;
        for (const r of M.G.routes || [])
            h += `<a href="#route/${encodeURIComponent(r.name)}">route ${gvEsc(r.name)}<small>${(r.arms || []).length} arms</small></a>`;
        let file = -1;
        for (const f of M.G.functions || []) {
            if (f.file != file) {
                file = f.file;
                h += `<p class="sh fh">${gvEsc((M.G.files || [])[file] || 'externs')}</p>`;
            }
            h += `<a class="fi" href="#fn/${encodeURIComponent(f.name)}" data-n="${gvEsc(f.name.toLowerCase())}">${gvEsc(f.name)}<small>${gvEsc(f.kind == 'fn' ? '' : f.kind)}</small></a>`;
        }
        list.innerHTML = h;
    }
    function load(data) {
        D = data && data.alang_graph ? {graph: data, sources: {}, layout: null} : data;
        if (!D || !D.graph || !D.graph.alang_graph) throw new Error('not a graph of --emit-graph');
        M = gvModel(D.graph);
        lines.clear();
        key = 'alang-graphview:' + (D.graph.program || '');
        layout = D.layout && D.layout.views ? JSON.parse(JSON.stringify(D.layout.views)) : {};
        try {
            const l = JSON.parse(localStorage.getItem(key) || 'null');
            if (l) layout = l;
        } catch (e) { /* no storage */ }
        $('globals').checked = gvSharedGlobals(M).length <= 8;
        $('calls').checked = M.procs.reduce((a, P) => a + P.shown.size, 0) <= 40;
        $('prog').textContent = D.graph.program || '';
        document.title = (D.graph.program || 'alang') + ' · graph';
        $('welcome').hidden = true;
        fill();
        S = null;
        route();
    }

    // Moving cards and boxes, panning, selecting.
    const pt = ev => new DOMPoint(ev.clientX, ev.clientY).matrixTransform(svg.getScreenCTM().inverse());
    let drag = null;
    // Where a card opens: the calls of its function, or its route.
    const target = n => n.goRoute ? '#route/' + encodeURIComponent(n.goRoute)
        : n.go && !(S.fn == n.go && n.head) ? '#fn/' + encodeURIComponent(n.go) : null;
    const members = id => {
        const g = S.groups.find(x => x.id == id), out = [];
        if (!g) return out;
        for (const m of g.members) {
            const n = S.nodes.find(x => x.id == m);
            if (n) out.push(n); else out.push(...members(m));
        }
        return out;
    };
    svg.addEventListener('pointerdown', ev => {
        if (!S || ev.button != 0) return;
        const nd = ev.target.closest('.nd'), gh = ev.target.closest('.gh'), lb = ev.target.closest('.lb');
        const p = pt(ev);
        if (lb) { sel = 'e' + lb.dataset.e; draw(); show(); return; }
        let ns = null, id = null;
        if (nd) { id = nd.dataset.id; ns = [S.nodes.find(n => n.id == id)]; }
        else if (gh) { id = gh.parentNode.dataset.g; ns = members(id); }
        if (ns) drag = {id, ns: ns.map(n => ({n, x: n.x, y: n.y})), x: p.x, y: p.y, moved: false};
        else drag = {pan: true, x: ev.clientX, y: ev.clientY, sx: canvas.scrollLeft, sy: canvas.scrollTop, moved: false};
        svg.setPointerCapture(ev.pointerId);
        ev.preventDefault();
    });
    svg.addEventListener('pointermove', ev => {
        if (!drag) return;
        if (drag.pan) {
            const dx = ev.clientX - drag.x, dy = ev.clientY - drag.y;
            if (!drag.moved && Math.hypot(dx, dy) < 4) return;
            drag.moved = true;
            canvas.scrollLeft = drag.sx - dx;
            canvas.scrollTop = drag.sy - dy;
            return;
        }
        const p = pt(ev), dx = p.x - drag.x, dy = p.y - drag.y;
        if (!drag.moved && Math.hypot(dx, dy) < 4) return;
        drag.moved = true;
        const mx = Math.min(...drag.ns.map(m => m.x)), my = Math.min(...drag.ns.map(m => m.y));
        const ddx = Math.max(-mx, dx), ddy = Math.max(-my + 12, dy);
        for (const m of drag.ns) { m.n.x = Math.round(m.x + ddx); m.n.y = Math.round(m.y + ddy); }
        redraw();
    });
    const end = () => {
        if (!drag) return;
        const d = drag;
        drag = null;
        if (d.pan) {
            if (!d.moved && sel != null) { sel = null; draw(); show(); }
            return;
        }
        if (d.moved) {
            const v = layout[S.id] || (layout[S.id] = {});
            for (const m of d.ns) v[m.n.id] = [m.n.x, m.n.y];
            save();
            draw();
            return;
        }
        // A second click on the same card soon after opens it. (The
        // cards are drawn again after each click, so the browser's
        // dblclick does not come.)
        const now = Date.now(), n = d.ns.length == 1 && sel == d.id ? d.ns[0].n : null;
        if (n && now - last < 450 && target(n)) {
            location.hash = target(n);
            return;
        }
        last = now;
        sel = d.id;
        draw();
        show();
    };
    let last = 0;
    svg.addEventListener('pointerup', end);
    svg.addEventListener('pointercancel', () => { drag = null; });
    svg.addEventListener('keydown', ev => {
        const nd = ev.target.closest && ev.target.closest('.nd');
        if (!nd) return;
        if (ev.key == 'Enter' || ev.key == ' ') {
            ev.preventDefault();
            const n = S.nodes.find(x => x.id == nd.dataset.id);
            if (sel == n.id && target(n)) location.hash = target(n);
            else { sel = n.id; draw(); show(); svg.querySelector(`[data-id="${CSS.escape(n.id)}"]`).focus(); }
        }
    });
    info.addEventListener('click', ev => {
        const a = ev.target.closest('a[data-chan]');
        if (!a) return;
        ev.preventDefault();
        info.innerHTML = showChan(+a.dataset.chan);
    });

    const setZoom = z => {
        const cx = (canvas.scrollLeft + canvas.clientWidth / 2) / zoom, cy = (canvas.scrollTop + canvas.clientHeight / 2) / zoom;
        zoom = Math.min(2.5, Math.max(0.1, z));
        svg.setAttribute('width', Math.round(svg.dataset.w * zoom));
        svg.setAttribute('height', Math.round(svg.dataset.h * zoom));
        canvas.scrollLeft = cx * zoom - canvas.clientWidth / 2;
        canvas.scrollTop = cy * zoom - canvas.clientHeight / 2;
        $('zl').textContent = Math.round(zoom * 100) + '%';
    };
    $('zin').onclick = () => setZoom(zoom * 1.25);
    $('zout').onclick = () => setZoom(zoom / 1.25);
    $('zfit').onclick = () => setZoom(Math.min(1, (canvas.clientWidth - 8) / svg.dataset.w, (canvas.clientHeight - 8) / svg.dataset.h));
    canvas.addEventListener('wheel', ev => {
        if (!ev.ctrlKey && !ev.metaKey) return;
        ev.preventDefault();
        setZoom(zoom * (ev.deltaY < 0 ? 1.1 : 1 / 1.1));
    }, {passive: false});
    $('reset').onclick = () => {
        if (!S) return;
        if (D.layout && D.layout.views && D.layout.views[S.id])
            layout[S.id] = JSON.parse(JSON.stringify(D.layout.views[S.id]));
        else delete layout[S.id];
        save();
        const id = S.id;
        S = scene();
        if (S.id == id) { draw(); show(); }
    };
    $('export').onclick = () => {
        if (!M) return;
        const out = {alang_layout: 1, program: M.G.program, views: layout};
        const a = document.createElement('a');
        a.href = URL.createObjectURL(new Blob([JSON.stringify(out, null, 1) + '\n'], {type: 'application/json'}));
        a.download = (M.G.program || 'program').replace(/^.*\//, '').replace(/\.al$/, '') + '.layout.json';
        a.click();
        setTimeout(() => URL.revokeObjectURL(a.href), 1000);
    };
    $('globals').onchange = $('calls').onchange = () => { if (S && S.id.startsWith('processes')) route(); };
    $('q').oninput = () => {
        const q = $('q').value.trim().toLowerCase();
        for (const a of list.querySelectorAll('a.fi')) a.hidden = q != '' && !a.dataset.n.includes(q);
    };
    const open = file => {
        const r = new FileReader();
        r.onload = () => {
            try { load(JSON.parse(r.result)); location.hash = '#processes'; }
            catch (e) { $('welcome').hidden = false; $('err').textContent = file.name + ': ' + e.message; }
        };
        r.readAsText(file);
    };
    $('open').onchange = ev => { if (ev.target.files[0]) open(ev.target.files[0]); };
    document.addEventListener('dragover', ev => ev.preventDefault());
    document.addEventListener('drop', ev => {
        ev.preventDefault();
        if (ev.dataTransfer.files[0]) open(ev.dataTransfer.files[0]);
    });
    window.addEventListener('hashchange', route);

    const t = ($('gv-data').textContent || '').trim();
    if (t && t != 'null') {
        try { load(JSON.parse(t)); }
        catch (e) { $('err').textContent = e.message; }
    }
}

if (typeof document !== 'undefined' && document.getElementById('gv-data')) gvStart();
