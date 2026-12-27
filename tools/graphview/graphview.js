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
//   graph:NAME a graph block: its nodes on their hosts and its channels,
//              and the edges that are its parameters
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
        procOf: new Map(), graph: new Map(), route: new Map()};
    for (const g of G.graphs || []) M.graph.set(g.name, g);
    for (const r of G.routes || []) M.route.set(r.name, r);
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
    // what the checks of the compiler found ("checks", FORMAT.md)
    const C = G.checks || {};
    M.checks = {contracts: C.contracts || [], claims: C.claims || [],
        secrets: C.secrets || [], waits: C.waits || [], repeat: C.repeat || []};
    for (const F of M.fn.values()) {
        F.contracts = M.checks.contracts.filter(c => c.function == F.name);
        F.claims = M.checks.claims.filter(c => c.function == F.name);
        F.secret = M.checks.secrets.find(c => c.function == F.name) || null;
    }
    // whether a graph gives the same output in every run
    M.repeat = new Map(M.checks.repeat.map(x => [x.graph, x]));
    M.waits = new Map();
    for (const w of M.checks.waits) {
        if (!M.waits.has(w.graph)) M.waits.set(w.graph, []);
        M.waits.get(w.graph).push(w);
    }
    gvProcesses(M);
    return M;
}

// === What the checks of the compiler found ===
//
// The claims of the prover (parser --emit-graph --verify), the contracts
// they come from, the secrets, and the graphs that may wait for ever.

// ok, bad (one does not hold), open (one is not proved), or null for no
// claim.
function gvProof(claims) {
    if (!claims.length) return null;
    if (claims.some(c => c.answer == 'does not hold')) return 'bad';
    if (claims.some(c => c.answer != 'proved')) return 'open';
    return 'ok';
}
const GV_MARK = {ok: '✓', bad: '✗', open: '?'};

// The claims of the contract c of function F: a requires at the calls of
// F (in any function), the others where they stand.
function gvClaimsOf(M, F, c) {
    if (c.kind == 'requires')
        return M.checks.claims.filter(k => k.what.startsWith('requires of ' + F.name + ' (line ' + c.line + ')'));
    if (c.kind == 'decreases' && !F.contracts.some(d => d != c && d.kind == 'decreases' && d.line == c.line)
        && M.checks.claims.some(k => k.what.startsWith('decreases of ' + F.name + ' (line ' + c.line + ')')))
        return M.checks.claims.filter(k => k.what.startsWith('decreases of ' + F.name + ' (line ' + c.line + ')'));
    if (c.kind == 'secret') return [];
    return F.claims.filter(k => k.line == c.line && k.what.startsWith(c.kind));
}

// One line for a contract: its word, its text, and what the prover says.
function gvContractLine(M, F, c) {
    const st = gvProof(gvClaimsOf(M, F, c));
    return (st ? GV_MARK[st] + ' ' : '') + c.kind + ' ' + c.text;
}

// The claims of F that no contract of F is (an index, a divisor, the
// requires of a function it calls).
function gvOtherClaims(M, F) {
    const mine = new Set();
    for (const c of F.contracts) for (const k of gvClaimsOf(M, F, c)) mine.add(k);
    return F.claims.filter(k => !mine.has(k));
}

// The card of the contracts and secrets of F, beside its head; null when
// there is nothing to say.
function gvCheckCard(M, F, id) {
    const l = F.contracts.map(c => gvContractLine(M, F, c));
    for (const k of gvOtherClaims(M, F))
        if (k.answer != 'proved') l.push(GV_MARK[gvProof([k])] + ' line ' + k.line + ': ' + k.what);
    if (F.secret && F.secret.params.length) l.push('secrets in: ' + F.secret.params.join(', '));
    if (!l.length) return null;
    const st = gvProof(F.claims);
    const tag = st == 'ok' ? 'proved' : st == 'bad' ? 'does not hold' : st == 'open' ? 'not all proved' : '';
    return gvCard(id, 'check', 'contracts', tag, l, {fn: F.name, line: F.line, proof: st});
}

// Marks the cards and edges of the scene S of graph g that may wait for
// ever, as the live view marks those that wait (gvLiveApply).
function gvWaitApply(S, g, M) {
    const W = g && M.waits.get(g.name);
    if (!W) return;
    for (const n of S.nodes) {
        if (n.gnode == null) continue;
        const name = g.nodes[n.gnode].fn, w = W.filter(x => x.node == name);
        if (!w.length) continue;
        n.lv = {cls: w.some(x => x.waits == 'room') ? 'room' : 'value', text: w.map(x =>
            'may wait for ' + (x.waits == 'room' ? 'room in ' : 'a value of ') + (x.edge || 'the edge from ' + x.from + ' to ' + x.to)).join(' · ')};
    }
    for (const e of S.edges) {
        const c = e.sel && e.sel.chan != null ? M.chan.get(e.sel.chan) : null;
        const f = S.nodes.find(n => n.id == e.f), t = S.nodes.find(n => n.id == e.t);
        const fn = n => n && n.gnode != null ? g.nodes[n.gnode].fn : null;
        if (W.some(x => (x.edge && c && x.edge == c.name) || (!x.edge && x.from == fn(f) && x.to == fn(t))))
            e.lv = {cls: 'wait', text: 'may wait'};
    }
}

// Marks the node of the scene S of graph g that makes the graph give
// another output in another run (the compiler's "repeatable" and "bad").
function gvRepeatApply(S, g, M) {
    const x = g && M.repeat.get(g.name);
    if (!x || x.repeatable !== false || x.node == null) return;
    for (const n of S.nodes)
        if (n.gnode == x.node && !n.lv) n.lv = {cls: 'repeat', text: 'not repeatable: ' + (x.why || '')};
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
// process started in a loop has many instances (many), and so has the
// coroutine of a node of a graph block with copies or with spawn. The
// coroutines of lib/graph.al that run the parts of graphs are no
// processes of their own.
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
                if (!kind || !M.fn.has(sp.to) || gvInLibGraph(M, M.fn.get(sp.to))) continue;
                const Q = add(sp.to, kind);
                Q.by.push({proc: P.id, fn: name, s: sp.s, loop: sp.loop});
                if (sp.loop || kind == 'par') Q.many = true;
            }
    }
    const each = (g, d) => {
        for (const n of (g && g.nodes) || []) {
            const P = M.procOf.get(n.fn);
            if (P && (d || n.spawn || (n.copies != null && n.copies != '1'))) P.many = true;
            if (n.spawn && d < 4) each(M.graph.get(n.fn), d + 1);
        }
    };
    for (const g of M.G.graphs || []) each(g, 0);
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
            // a node of a graph block: as a node, ×N with copies or spawn
            const node = /\.graph$/.test(b.fn);
            S.edges.push({f, t: 'p:' + P.id, k: 'spawn', lb: node ? (P.many ? 'node ×N' : 'node')
                : (w + (b.loop ? ' ×N' : '')).trim(), sel: {proc: P.id}});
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
        // the channels that lib/graph.al makes for itself
        const mk = c.fn != null && M.fn.get(c.fn);
        if (mk && gvInLibGraph(M, mk)) continue;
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
    const chk = gvCheckCard(M, F, nid('check'));
    if (chk) {
        chk.x = head.x + head.w + 40;
        chk.y = head.y;
        S.nodes.push(chk);
    }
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
    const top = block(F.body, 40, head.y + Math.max(head.h, chk ? chk.h : 0) + 40);
    const rs = F.results.filter(r => env.has(r.name) && env.get(r.name) != head.id);
    if (rs.length) {
        const out = gvCard(nid('out'), 'param', 'results', '', rs.map(r => r.name + ': ' + r.type),
            {fn: name, foot: 1, line: F.end});
        out.x = 40;
        out.y = head.y + Math.max(head.h, chk ? chk.h : 0) + 40 + top.h + (top.ids.length ? 40 : 0);
        S.nodes.push(out);
        flat.set(out.id, flat.size);
        uses(out, rs.map(r => r.name));
    }
    for (const e of S.edges) e.lb = e.vars.join(', ');
    if (!top.ids.length)
        S.notes.push({x: 40, y: head.y + Math.max(head.h, chk ? chk.h : 0) + 40, t: F.kind == 'extern'
            ? 'An extern function: its body is not in alang.'
            : 'No calls: the body computes in place (see its source on the right).'});
    return S;
}

// === Graph blocks and routes ===

// The parts of lib/graph.al: how many edges each reads and writes ('n':
// one or more), whether all its edges carry one type (same), what stands
// in its parentheses, and what it does.
const GV_PARTS = {
    source: {ins: 0, outs: 1, args: 'PLACE', says: 'gives the values of a file, of a connection or of the standard input'},
    sink: {ins: 1, outs: 0, args: 'PLACE', says: 'prints the values, or writes them to a file or a connection'},
    map: {ins: 1, outs: 1, args: 'F', says: 'F(v) for every value v'},
    filter: {ins: 1, outs: 1, same: true, args: 'F', says: 'the values for which F(v) is true'},
    reduce: {ins: 1, outs: 1, args: 'F, FIRST', says: 'one value when its edge has ended: r = F(v, r) for every value, from r = FIRST'},
    broadcast: {ins: 1, outs: 'n', same: true, says: 'every value to each of its edges'},
    merge: {ins: 'n', outs: 1, same: true, says: 'the values of all its edges, as they come'},
    concat: {ins: 'n', outs: 1, same: true, says: 'all values of its first edge, then all of the second, and so on'},
    split: {ins: 1, outs: 2, same: true, args: 'F', says: 'the values for which F(v) is true to the first edge, the others to the second'},
    route: {ins: 1, outs: 'n', same: true, args: 'F', says: 'every value to the edge with the number F(v), counted from 0'},
    delay: {ins: 1, outs: 1, same: true, args: 'VALUE', says: 'VALUE first, then the values of its edge: its edge holds VALUE when the graph starts'},
    scan: {ins: 1, outs: 1, args: 'F, FIRST', says: 'every step: r = F(v, r) for every value, from r = FIRST, and r goes on each time'},
    zip: {ins: 2, outs: 1, args: 'F', says: 'F(a, b) of one value of each edge, as long as the shorter edge'},
    combine_latest: {ins: 2, outs: 1, args: 'F', says: 'F(a, b) of the newest value of each edge, whenever one comes, once both have'},
    join: {ins: 2, outs: 1, args: 'KA, KB, N, F', says: 'F(a, b) for values with the same key KA(a) == KB(b), among the last N of each edge'},
    ticks: {ins: 0, outs: 1, args: 'MS', says: '0, 1, 2, ... every MS ms'},
    window: {ins: 1, outs: 1, args: 'N', says: 'the values in slices [T] of N, the last one shorter'},
    window_ms: {ins: 1, outs: 1, args: 'MS', says: 'a slice [T] of the values of every MS ms'},
    timeout: {ins: 1, outs: 1, same: true, args: 'MS, VALUE', says: 'the values, and VALUE when MS ms pass without one'},
    debounce: {ins: 1, outs: 1, same: true, args: 'MS', says: 'a value when MS ms pass without a newer one: the last of a burst'}
};

// A graph block that can be drawn and edited (the graphs of version 1
// say that they are of coroutines).
const gvIsBlock = g => !!g && (g.kind == null || g.kind == 'coro');

// What a node of a graph is: coro, fn, part, route or graph. A name is
// looked up in this order: a function or a coroutine of the program, a
// graph, a route, a part of the library.
function gvNodeKind(M, n) {
    if (n.kind) return n.kind;
    const F = M.graph.has(n.fn) ? null : M.fn.get(n.fn);
    if (F) return F.kind == 'coro' ? 'coro' : 'fn';
    const g = M.graph.get(n.fn);
    if (g && (g.params || []).length) return 'graph';
    if (M.route.has(n.fn)) return 'route';
    return GV_PARTS[n.fn] ? 'part' : 'coro';
}

// The function of the program that the arguments of a part name first:
// map(square), reduce(add, 0).
function gvPartFn(M, args) {
    const m = /^\s*([A-Za-z_]\w*)\s*(,|$)/.exec(args || '');
    return m && M.fn.has(m[1]) ? m[1] : null;
}

// A coroutine that yields: its results are all stream<TYPE>, and a node
// of it writes them as edges.
const gvYields = F => !!F && F.kind == 'coro' && F.results.length > 0
    && F.results.every(r => gvStreamType(r.type) != null);

// The arguments of node n of graph g as the source has them, when the
// model has the sources (M.D, the bundle of the page); else as the
// compiler wrote them, which puts |...| ... for a closure.
function gvArgs(M, g, n) {
    if (!n.args || !M.D || !n.at || !n.at.args) return n.args;
    try {
        const t = gvCut(gvBytes(M.D, M.G.files[g.file]), n.at.args[0], n.at.args[1]);
        return t.replace(/^\(/, '').replace(/\)$/, '').replace(/\s+/g, ' ').trim() || n.args;
    } catch (e) {
        return n.args;
    }
}

// A function of lib/graph.al or of a file of lib/graph/: the coroutines
// that run the parts of a graph (graph_worker, graph_flow, ...) are no
// nodes of their own.
const gvInLibGraph = (M, F) => /(^|\/)lib\/graph(\/\w+)?\.al$/.test((M.G.files || [])[F.file] || '');

// The edges that are parameters of the graph g: {name, type, edge, way}.
const gvGraphPorts = g => (g.params || []).filter(p => p.edge != null);
// The function that runs the graph g, when its parameters are all values
// (the compiler writes one of its name), or null.
const gvGraphFn = (M, g) => (g.params || []).length && !(g.params || []).some(p => p.edge != null) ? M.fn.get(g.name) || null : null;

// The graphs that have the graph named name as a node (or start it with
// spawn).
const gvGraphUsers = (M, name) => (M.G.graphs || []).filter(g => g.nodes.some(n => n.fn == name && gvNodeKind(M, n) == 'graph'));

// Cards in columns from left to right, {card, col} each, gap apart. A
// long chain does not make one wide row: when the columns are wider than
// GV_BAND together, they wrap like the words of a text, into bands of
// about the same width, one below the other (left to right in each).
const GV_BAND = 1000;
function gvColumns(list, gap) {
    const ncol = Math.max(0, ...list.map(it => it.col)) + 1;
    const colw = [], colh = [];
    for (let c = 0; c < ncol; c++) {
        const cards = list.filter(it => it.col == c).map(it => it.card);
        colw[c] = Math.max(0, ...cards.map(n => n.w));
        colh[c] = cards.reduce((h, n) => h + n.h + 50, 0);
    }
    const total = colw.reduce((s, w) => s + w, 0) + gap * (ncol - 1);
    const bands = total > GV_BAND * 1.15 ? Math.ceil(total / GV_BAND) : 1;
    const want = total / bands;
    const colx = [], coly = [];
    let x = 40, y = 60, bh = 0, b = 0;
    for (let c = 0; c < ncol; c++) {
        // a column that would go past the width of its band opens the next
        // band, unless it is the first of its band
        if (x > 40 && b < bands - 1 && x - 40 + colw[c] / 2 > want) {
            y += bh + 70;
            x = 40;
            bh = 0;
            b++;
        }
        colx[c] = x;
        coly[c] = y;
        bh = Math.max(bh, colh[c]);
        x += colw[c] + gap;
    }
    const rowy = [];
    for (const it of list) {
        const n = it.card;
        n.x = colx[it.col];
        n.y = rowy[it.col] != null ? rowy[it.col] : coly[it.col];
        rowy[it.col] = n.y + n.h + 50;
    }
    return bands;
}

function gvGraphScene(M, g) {
    const S = gvScene('graph:' + g.name, g.name, 'h');
    // a node is GRAPH/FN#K, the K-th node of function FN
    const nth = new Map();
    const nodes = g.nodes.map((n, i) => {
        const T = M.fn.get(n.fn), l = [], kind = gvNodeKind(M, n);
        nth.set(n.fn, (nth.get(n.fn) || 0) + 1);
        // spawn NAME: a new NAME for every value, at most [N] at once
        if (n.spawn) l.push('a new one for every value' + (n.copies != null ? ', ' + n.copies + ' at once' : ''));
        if (n.host != null) l.push('on ' + n.host + (n.group ? ', a group of hosts' : ''));
        if (n.copies != null && !n.spawn) l.push('copies: ' + (n.copies == '0' ? 'one a host' : n.copies));
        // NAME[memo]: a call that was done before is not done again
        if (n.memo) l.push('memo: calls are remembered');
        if (n.args) l.push((kind == 'part' ? '' : 'args: ') + gvArgs(M, g, n));
        const extra = {many: !!(n.spawn || n.group || (n.copies != null && n.copies != '1')),
            gnode: i, graph: g.name, line: n.line, spawn: !!n.spawn};
        const id = g.name + '/' + n.fn + '#' + nth.get(n.fn), tag = n.spawn ? 'spawn' : n.host != null ? '@' + n.host : null;
        if (kind == 'part')
            return gvCard(id, 'part', n.fn, tag || 'part', l, Object.assign(extra, {go: gvPartFn(M, n.args)}));
        if (kind == 'route')
            return gvCard(id, 'route', n.fn, tag || 'route', l, Object.assign(extra, {goRoute: n.fn}));
        const title = n.spawn ? 'spawn ' + n.fn : n.fn;
        if (kind == 'graph')
            return gvCard(id, 'graphn', title, tag || 'graph', l, Object.assign(extra, {goGraph: n.fn}));
        return gvCard(id, T ? gvFnK(T) : 'coro', title, tag || (gvYields(T) ? 'yields' : 'node'), l, Object.assign(extra, {go: T ? n.fn : null}));
    });
    // the edges that are parameters stand at the two ends: one that the
    // graph reads is written from outside, one that it writes is read there
    const items = g.nodes.map((n, i) => ({card: nodes[i], reads: n.reads || [], writes: n.writes || []}));
    for (const p of gvGraphPorts(g)) {
        const c = gvCard(g.name + '/:' + p.name, 'port', p.name, p.way == 'out' ? 'out' : 'in',
            [(p.type || '').replace(/^(chan|stream)<(.*)>$/, '$2')], {chan: p.edge, port: p.name, graph: g.name, line: g.line});
        items.push(p.way == 'out' ? {card: c, reads: [p.edge], writes: [], port: 1} : {card: c, reads: [], writes: [p.edge], port: 1});
    }
    const col = items.map(() => 0);
    for (let k = 0; k < items.length; k++)
        for (const e of g.edges)
            items.forEach((a, i) => {
                if (!a.writes.includes(e)) return;
                items.forEach((b, j) => {
                    if (i != j && b.reads.includes(e) && col[j] < col[i] + 1 && col[i] + 1 < items.length)
                        col[j] = col[i] + 1;
                });
            });
    // what the graph writes stands after all its nodes
    const lastc = Math.max(0, ...col.filter((c, i) => !items[i].port));
    items.forEach((it, i) => { if (it.port && it.reads.length) col[i] = Math.max(col[i], lastc + 1); });
    let gap = 110;
    for (const e of g.edges) {
        const c = M.chan.get(e);
        if (c) gap = Math.max(gap, (c.name.length + (c.type || '').length + String(c.cap || '').length + gvFirstText(c).length + 6) * 7.2 + 80);
    }
    gvColumns(items.map((it, i) => ({card: it.card, col: col[i]})), gap);
    for (const it of items) S.nodes.push(it.card);
    for (const e of g.edges) {
        const c = M.chan.get(e);
        const lb = c ? c.name + (c.type ? ': ' + c.type : '') + (c.cap != null ? ' (' + gvClip(c.cap, 12) + ')' : '')
            + gvFirstText(c) : 'edge ' + e;
        items.forEach(a => {
            if (!a.writes.includes(e)) return;
            items.forEach(b => {
                if (b.reads.includes(e)) S.edges.push({f: a.card.id, t: b.card.id, k: 'chan', lb, sel: {chan: e}});
            });
        });
    }
    return S;
}

// The values that an edge holds when the graph starts (first: [...] of
// its declaration, delay(V) that writes it), as its label says them.
const gvFirstText = c => c && c.first && c.first.length ? ' first: [' + c.first.map(v => gvClip(v, 16)).join(', ') + ']' : '';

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

// === The live view ===
//
// A program that runs with --graph-live writes lines of JSON about what its
// graph does (FORMAT.md, "The live view"); graphedit.py runs it and gives
// the page the last line. gvLiveOf sums what a line says about the nodes
// and edges of one graph block: a node of the block also stands for the
// nodes of a graph that it is or that it starts with spawn.

const gvLiveSum = () => ({n: 0, copies: 0, run: 0, value: 0, room: 0, io: 0, done: 0, live: 0, made: 0, spawn: false, waits: null, time: null, slow: false, hits: null, misses: null});

function gvLiveOf(g, L) {
    const nodes = new Map(), edges = new Map();
    if (!g || !L) return {nodes, edges};
    // the place of what stands in the block of g, the last one down the
    // uses (a graph that spawn starts may start itself)
    const at = inn => { let k = null; for (const [b, i] of inn || []) if (b == g.name) k = i; return k; };
    for (const n of L.nodes || []) {
        const k = at(n.in);
        if (k == null || k >= g.nodes.length) continue;
        if (!nodes.has(k)) nodes.set(k, gvLiveSum());
        const a = nodes.get(k);
        a.n++;
        for (const f of ['copies', 'run', 'value', 'room', 'io', 'done']) a[f] += n[f] || 0;
        if (n.spawn) { a.spawn = true; a.live += n.spawn.live || 0; a.made += n.spawn.made || 0; }
        // a node that says memo: the calls that the memo table had, and
        // those that ran
        if (n.memo) { a.hits = (a.hits || 0) + (n.memo.hits || 0); a.misses = (a.misses || 0) + (n.memo.misses || 0); }
        if (!a.waits && n.waits) a.waits = n.waits;
        // the shares of the time since the line before, and the node that
        // limits the graph (only the nodes of the graph have them)
        if (n.time && !a.time) a.time = n.time;
        if (n.slow) a.slow = true;
    }
    for (const e of L.edges || []) {
        const last = (e.in || [])[(e.in || []).length - 1];
        if (!last || last[0] != g.name || !(last[1] < g.edges.length)) continue;
        const id = g.edges[last[1]];
        if (!edges.has(id)) edges.set(id, {n: 0, len: 0, size: 0, writers: 0, readers: 0, of: 0, sent: null, rate: null, full: null, dropped: null, last: null});
        const a = edges.get(id);
        a.n++;
        for (const f of ['len', 'size', 'writers', 'readers']) a[f] += e[f] || 0;
        a.of = Math.max(a.of, e.of || 0);
        for (const f of ['sent', 'rate', 'full', 'dropped']) if (e[f] != null) a[f] = (a[f] || 0) + e[f];
        // the last values that went in (--graph-tap)
        if (e.last && !a.last) a.last = e.last;
    }
    return {nodes, edges};
}

// What the copies of a node do, in words, and the class of the card:
// room when one waits for room in an edge (what comes after it is slow),
// then run, io, value, done.
function gvLiveText(a) {
    const w = [], one = (k, s, p) => { if (a[k]) w.push(a[k] + ' ' + (a[k] == 1 ? s : p)); };
    if (a.spawn) w.push(a.live + ' running of ' + a.made + ' started');
    one('run', 'runs', 'run');
    one('room', 'waits for room', 'wait for room');
    one('io', 'waits for I/O', 'wait for I/O');
    one('value', 'waits for a value', 'wait for a value');
    if (a.done && a.done == a.copies && !a.spawn) w.push('ended');
    else one('done', 'ended', 'ended');
    // how it spent the time since the line before
    if (a.time) w.push('busy ' + a.time.run + '%' + (a.time.room ? ', room ' + a.time.room + '%' : '') + (a.time.value ? ', value ' + a.time.value + '%' : ''));
    if (a.hits != null)
        w.push(a.hits && !a.misses ? 'did not run: ' + a.hits + ' calls from the memo table'
            : 'memo: ' + a.hits + ' hits, ' + a.misses + ' ran');
    if (a.slow) w.unshift('limits the graph');
    const cls = a.slow ? 'slow' : a.room ? 'room' : a.run ? 'run' : a.io ? 'io' : a.value ? 'value' : a.live ? 'run' : 'done';
    return {text: w.join(' · '), cls, waits: a.waits};
}

// Values a second, in few digits: 950/s, 12k/s, 3.4M/s.
const gvRate = v => v >= 1e6 ? (v / 1e6).toFixed(v >= 1e7 ? 0 : 1) + 'M/s' : v >= 1e3 ? (v / 1e3).toFixed(v >= 1e4 ? 0 : 1) + 'k/s' : v + '/s';

// Marks the cards and edges of the scene S of the graph g with what the
// line L says: n.lv and e.lv, which gvRender draws.
function gvLiveApply(S, g, L) {
    for (const n of S.nodes) n.lv = null;
    for (const e of S.edges) e.lv = null;
    if (!L || !g) return;
    const V = gvLiveOf(g, L);
    for (const n of S.nodes) {
        const a = n.gnode != null ? V.nodes.get(n.gnode) : null;
        if (a) n.lv = gvLiveText(a);
    }
    for (const e of S.edges) {
        const a = e.sel && e.sel.chan != null ? V.edges.get(e.sel.chan) : null;
        if (!a) continue;
        const cls = a.writers == 0 && a.len == 0 ? 'ended' : a.size && a.len >= a.size ? 'full' : a.len ? 'some' : 'empty';
        e.lv = {text: a.len + '/' + a.size + (a.rate != null ? ' · ' + gvRate(a.rate) : '') + (a.of ? ', ' + a.of + (a.of == 1 ? ' copy' : ' copies') : '')
            + (a.dropped ? ' · ' + a.dropped + ' dropped' : '') + (a.last && a.last.length ? ' · last ' + a.last.join(', ') : ''), cls};
    }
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
// sel is the id of the selected card or box, or '#' and the index of an
// edge; picked is a set of cards chosen besides (the nodes of a graph
// that an edit takes together).
function gvRender(S, R, sel, picked) {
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
    const hiNode = sel && sel[0] != '#' ? sel : null, labs = [];
    const isHi = (e, i) => sel == '#' + i || (hiNode && (e.f == hiNode || e.t == hiNode));
    for (const g of gvGeometry(S, R, (e, i) => e.k != 'data' || e.near || isHi(e, i))) {
        const e = g.e, hi = isHi(e, g.i), lv = e.lv ? ' lv-' + e.lv.cls : '';
        const mk = hi ? 'ah' : e.k == 'chan' ? 'ac' : e.k == 'call' ? 'ai' : 'as';
        es += `<path class="e ${e.k}${hi ? ' hi' : ''}${lv}" d="${g.d}" marker-end="url(#${mk})"/>`;
        es += `<circle class="pt${hi ? ' hi' : ''}" cx="${g.p.x}" cy="${g.p.y}" r="3.5"/>`;
        const lb = e.lb && e.lv ? e.lb + ' · ' + e.lv.text : e.lb;
        if (lb)
            labs.push({e, lb, lv, i: g.i, hi, x: g.mx, y: g.my, w: lb.length * (e.k == 'chan' ? 7.2 : 6.4) + 12});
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
        ls += `<g class="lb ${l.e.k}${l.hi ? ' hi' : ''}${l.lv}" data-e="${l.i}"><rect x="${l.x - l.w / 2}" y="${l.y - 10}" width="${l.w}" height="20" rx="4"/>` +
            `<text x="${l.x}" y="${l.y + 4}" text-anchor="middle">${gvEsc(l.lb)}</text></g>`;
    }
    for (const n of S.nodes) {
        grow({x: n.x, y: n.y - (n.many ? 9 : 0), w: n.w + (n.many ? 9 : 0), h: n.h + 9});
        let s = `<g class="nd k-${n.k}${n.proof ? ' pf-' + n.proof : ''}${sel == n.id ? ' sel' : ''}${picked && picked.has(n.id) ? ' pk' : ''}${n.go || n.goRoute || n.goGraph ? ' go' : ''}${n.lv ? ' lv lv-' + n.lv.cls : ''}" data-id="${gvEsc(n.id)}" transform="translate(${n.x},${n.y})" tabindex="0" role="button" aria-label="${gvEsc(n.t)}">`;
        if (n.many)
            s += `<rect class="stk" x="9" y="-9" width="${n.w}" height="${n.h}" rx="9"/><rect class="stk" x="4.5" y="-4.5" width="${n.w}" height="${n.h}" rx="9"/>`;
        s += `<rect class="bx" width="${n.w}" height="${n.h}" rx="9"/>`;
        if (n.l.length) s += `<path class="hd" d="M0,${GV_HH} H${n.w}"/>`;
        s += `<text class="tt" x="12" y="20">${gvEsc(n.t)}</text>`;
        if (n.tag) s += `<text class="kd2" x="${n.w - 11}" y="19" text-anchor="end">${gvEsc(n.tag)}</text>`;
        n.l.forEach((t, k) => { s += `<text class="bl" x="12" y="${GV_HH + 16 + k * GV_LH}">${gvEsc(t)}</text>`; });
        // what its copies do while the program runs
        if (n.lv && n.lv.text) {
            s += `<text class="lvt lv-${n.lv.cls}" x="2" y="${n.h + 16}">${gvEsc(n.lv.text)}</text>`;
            grow({x: n.x, y: n.y + n.h, w: n.lv.text.length * 6.6 + 4, h: 22});
        }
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

// === Editing ===
//
// An edit of the graph is a list of changes of the text, each one
// {file, start, end, old, text}: the bytes start to end of the file, which
// hold old, become text (the places are those of --emit-graph, in bytes of
// the file). The server applies them, compiles the program and keeps the
// change only when it compiles (graphedit.py). Every edit here keeps the
// graph whole: each edge has a node that writes it and one that reads it,
// and each node has as many edges as its coroutine has channels.
//
// A statement of a graph block whose nodes change is written again with
// one statement a node, `(ins) |> NODE |> (outs)`, with named edges: an
// edge without a name in it gets one and a declaration.

const GV_ENC = new TextEncoder(), GV_DEC = new TextDecoder();
const GV_WORDS = new Set(['fn', 'let', 'mut', 'if', 'else', 'while', 'for', 'match',
    'return', 'break', 'continue', 'struct', 'enum', 'extern', 'graph', 'coro',
    'yield', 'await', 'import', 'pub', 'use', 'mod', 'package', 'route', 'extend',
    'pipeline', 'in', 'loop', 'true', 'false', 'here', 'chan', 'stream', 'kernel',
    'export']);
const GV_TYPES = ['i64', 'i32', 'i16', 'i8', 'u64', 'u32', 'u16', 'u8', 'f64', 'f32', 'bool', 'msg', 'string'];
// What may stand in chan<...>: one of those, a struct or an enum by its
// name, a slice [T] or an address *T. The compiler says whether it is one.
const gvIsType = t => /^(\[\s*)*(\*\s*)*[A-Za-z_]\w*(\s*\])*$/.test(String(t).trim());

// The bytes of a source file of the bundle D; the prelude's are in the
// graph (FORMAT.md, "texts").
function gvBytes(D, path) {
    D.bytes = D.bytes || {};
    if (!D.bytes[path]) {
        const t = D.sources && D.sources[path] != null ? D.sources[path] : ((D.graph || {}).texts || {})[path];
        if (t == null) throw new Error('no source of ' + path);
        D.bytes[path] = GV_ENC.encode(t);
    }
    return D.bytes[path];
}
const gvCut = (b, s, e) => GV_DEC.decode(b.subarray(s, e));
const gvLineStart = (b, p) => { while (p > 0 && b[p - 1] != 10) p--; return p; };
const gvLineEnd = (b, p) => { while (p < b.length && b[p] != 10) p++; return p; };
// The end of the line of p, a place in the code (not in a comment or a
// string), where text can go on a line of its own: behind a block comment
// or a string that begins on the line and ends on a later one. Block
// comments nest, as in the compiler.
function gvLineEndAfter(b, p) {
    while (p < b.length && b[p] != 10) {
        if (b[p] == 47 && b[p + 1] == 47) return gvLineEnd(b, p);
        if (b[p] == 47 && b[p + 1] == 42) {
            let depth = 1;
            for (p += 2; p < b.length && depth > 0; p++) {
                if (b[p] == 42 && b[p + 1] == 47) { depth--; p++; }
                else if (b[p] == 47 && b[p + 1] == 42) { depth++; p++; }
            }
            continue;
        }
        if (b[p] == 34 || b[p] == 39) {
            const q = b[p];
            for (p++; p < b.length && b[p] != q; p++) if (b[p] == 92) p++;
        }
        p++;
    }
    return p;
}
const gvBlank = (b, s, e) => { for (let p = s; p < e; p++) if (b[p] != 32 && b[p] != 9 && b[p] != 13) return false; return true; };
const gvIdent = s => /^[A-Za-z_][A-Za-z0-9_]*$/.test(s) && !GV_WORDS.has(s);

// The type T of chan<T>, or null.
const gvChanType = t => { const m = /^chan<\s*(.+?)\s*>$/.exec(t || ''); return m ? m[1] : null; };
const gvStreamType = t => { const m = /^stream<\s*(.+?)\s*>$/.exec(t || ''); return m ? m[1] : null; };

// The channels a function takes as a node of a graph: the types of those
// it reads and of those it writes (a node gets the channels it reads, then
// those it writes, then its arguments), and its other parameters. A
// function that is no coroutine is a node of one value: it reads its
// parameter and writes its result, if it has one. g: a graph where the
// function is a node already, whose counts win.
function gvPorts(M, name, g) {
    const F = M.graph.has(name) ? null : M.fn.get(name);
    if (!F) return gvOtherPorts(M, name);
    if (F.kind != 'coro') {
        if (F.params.length != 1) return null;
        return {ins: [F.params[0].type], outs: F.results.length ? [F.results[0].type] : [], args: [], fn: false};
    }
    // a coroutine with ports: its parameters stream<TYPE> are the edges it
    // reads, its results stream<TYPE> those it writes, and its other
    // parameters its arguments, wherever they stand
    if (F.params.some(p => gvStreamType(p.type) != null)) {
        const ins = F.params.filter(p => gvStreamType(p.type) != null);
        return {ins: ins.map(p => gvStreamType(p.type)), outs: F.results.map(r => gvStreamType(r.type)),
            inNames: ins.map(p => p.name), outNames: F.results.map(r => r.name),
            args: F.params.filter(p => gvStreamType(p.type) == null), fn: true, yields: F.results.length > 0, ports: true};
    }
    const ch = [], args = [];
    for (const p of F.params) {
        const t = gvChanType(p.type);
        if (t != null && !args.length) ch.push({name: p.name, type: t}); else args.push(p);
    }
    // a coroutine that yields: its results stream<TYPE> are the edges it
    // writes, its channels those it reads. Without a channel it may also
    // read one edge (each: for each value, the next value it yields).
    const st = F.results.map(r => gvStreamType(r.type));
    if (st.length && st.every(t => t != null)) {
        const node = g && g.nodes.find(x => x.fn == name && !x.spawn);
        const each = !ch.length && node && (node.reads || []).length == 1;
        return {ins: each ? [null] : ch.map(c => c.type), outs: st, inNames: each ? ['each value'] : ch.map(c => c.name),
            outNames: F.results.map(r => r.name), args, fn: true, yields: true, each: !ch.length};
    }
    // what the body does with each channel
    const rd = new Set(), wr = new Set();
    const walk = steps => {
        for (const s of steps) {
            const u = (s.use || [])[0];
            if (s.op == 'recv' && u) rd.add(u);
            if ((s.op == 'send' || s.op == 'close') && u) wr.add(u);
            if (s.loop && /^in \w+$/.test(s.loop)) rd.add(s.loop.slice(3));
            if (s.body) walk(s.body);
            for (const a of s.arms || []) walk(a);
        }
    };
    walk(F.body);
    let n = ch.length;
    const node = g && g.nodes.find(x => x.fn == name && !x.spawn);
    if (node) n = (node.reads || []).length;
    else {
        // the reads come first: up to the first channel that is only written
        n = ch.findIndex(c => wr.has(c.name) && !rd.has(c.name));
        if (n < 0) n = ch.length && !ch.some(c => rd.has(c.name)) ? ch.length - 1 : ch.length;
    }
    return {ins: ch.slice(0, n).map(c => c.type), outs: ch.slice(n).map(c => c.type),
        inNames: ch.slice(0, n).map(c => c.name), outNames: ch.slice(n).map(c => c.name), args, fn: true};
}

// The same for a node that is no function of the program: a graph with
// parameters, a route, or a part of the library. A type that the node
// does not fix is null. manyIn, manyOut: one edge or more on that side;
// one: it may also write one edge (a route: what its handlers give);
// same: all its edges carry one type; needs: what its arguments are.
function gvOtherPorts(M, name) {
    const G = M.graph.get(name);
    if (G && (G.params || []).length) {
        const e = gvGraphPorts(G), t = p => gvChanType(p.type);
        const i = e.filter(p => p.way != 'out'), o = e.filter(p => p.way == 'out');
        return {kind: 'graph', ins: i.map(t), outs: o.map(t), inNames: i.map(p => p.name), outNames: o.map(p => p.name),
            args: G.params.filter(p => p.edge == null), fn: true};
    }
    const R = M.route.get(name);
    if (R) {
        const hs = (R.arms || []).map(a => M.fn.get(a.to));
        const tin = hs[0] && hs[0].params.length ? hs[0].params[0].type : null;
        return {kind: 'route', ins: [tin], outs: hs.map(h => h && h.results.length ? h.results[0].type : null),
            inNames: ['its value'], outNames: (R.arms || []).map(a => a.to), args: [], fn: true, one: true};
    }
    const P = GV_PARTS[name];
    if (!P) return null;
    const side = n => n == 'n' ? [null] : Array(n).fill(null);
    return {kind: 'part', ins: side(P.ins), outs: side(P.outs), manyIn: P.ins == 'n', manyOut: P.outs == 'n',
        same: !!P.same, needs: P.args || '', args: [], fn: true};
}

// The ports of spawn NAME: it reads one edge, whose values are the last
// parameter of NAME, a coroutine of channels or a graph with parameters,
// and writes the channels of NAME; null when NAME cannot be started so.
function gvSpawnPorts(M, name) {
    let ch, vals;
    const G = M.graph.get(name), F = G ? null : M.fn.get(name);
    if (F) {
        if (F.kind != 'coro' || F.results.length || !F.params.length) return null;
        ch = [];
        vals = [];
        for (const p of F.params) {
            if (gvChanType(p.type) != null && !vals.length) ch.push(p); else vals.push(p);
        }
        // it writes its channels: one that it reads is no edge of spawn
        const rd = new Set();
        const walk = steps => {
            for (const s of steps) {
                const u = (s.use || [])[0];
                if (s.op == 'recv' && u) rd.add(u);
                if (s.loop && /^in \w+$/.test(s.loop)) rd.add(s.loop.slice(3));
                if (s.body) walk(s.body);
                for (const a of s.arms || []) walk(a);
            }
        };
        walk(F.body || []);
        if (ch.some(p => rd.has(p.name))) return null;
    } else if (G && (G.params || []).length) {
        const e = gvGraphPorts(G);
        if (e.some(p => p.way != 'out')) return null;
        ch = e;
        vals = G.params.filter(p => p.edge == null);
    } else return null;
    if (!vals.length || vals.some(p => gvChanType(p.type) != null)) return null;
    const v = vals[vals.length - 1];
    return {kind: 'spawn', ins: [v.type || 'i64'], outs: ch.map(p => gvChanType(p.type)),
        inNames: ['each value (' + v.name + ')'], outNames: ch.map(p => p.name), args: vals.slice(0, -1), fn: true, spawn: true};
}

// Whether a node with the ports P can read edges of the types ins and
// write edges of the types outs: throws what is in the way.
function gvFits(P, name, ins, outs) {
    const n = (want, many, got) => many ? got.length >= 1 : want.length == got.length;
    // a coroutine that yields without a channel: a source, or a node that
    // yields one value for each value of the one edge it reads
    if (P.each && ins.length == 1) P = Object.assign({}, P, {ins: [null], inNames: ['each value']});
    if (!n(P.ins, P.manyIn, ins) || !(n(P.outs, P.manyOut, outs) || (P.one && outs.length == 1)))
        throw new Error(name + ' reads ' + (P.manyIn ? 'one edge or more' : P.ins.length) + ' and writes ' +
            (P.manyOut ? 'one edge or more' : P.outs.length + (P.one && P.outs.length != 1 ? ' (or one)' : '')) + ' channels');
    if (!P.manyIn) P.ins.forEach((t, k) => { if (t != null && t != ins[k]) throw new Error(name + ' reads ' + t + ', the edge carries ' + ins[k]); });
    if (P.same) {
        const all = [...new Set(ins.concat(outs))];
        if (all.length > 1) throw new Error(name + ' passes values on, so its edges carry one type, not ' + all.join(' and '));
    }
}

// The type of the edge that a node with one edge in and one out writes
// when it reads an edge of tin. p: the node as asked for (fn, args).
function gvOutType(M, P, p, tin) {
    if (P.kind == 'route') return P.outs.find(t => t != null) || tin;
    if (P.kind != 'part') return P.outs[0] != null ? P.outs[0] : tin;
    if (P.same) return tin;
    // map(F), reduce(F, FIRST): what F gives; a closure says it as
    // |v| (r: TYPE) { ... }, else it keeps the type
    const f = gvPartFn(M, p.args);
    if (f) return M.fn.get(f).results.length ? M.fn.get(f).results[0].type : tin;
    const m = /^\s*\|[^|]*\|\s*\(\s*\w+\s*:\s*([^)]+?)\s*\)/.exec(p.args || '');
    return m ? m[1] : tin;
}

// The parts of a node as written: host, group, spawn, name, copies,
// arguments. spawn stands between the host and the name.
function gvNodeParts(b, n) {
    const a = n.at, cut = p => p ? gvCut(b, p[0], p[1]) : '';
    const h = cut(a.host), c = cut(a.copies), x = cut(a.args);
    const before = a.name ? gvCut(b, a.host ? a.host[1] : a.span[0], a.name[0]) : '';
    return {host: h ? h.replace(/^@\s*/, '').replace(/\s*(\[\s*\])?\s*\/$/, '') : '',
        group: /\[\s*\]\s*\/$/.test(h), spawn: /^\s*spawn\s+$/.test(before), name: cut(a.name),
        copies: c ? c.replace(/^\[/, '').replace(/\]$/, '') : '',
        args: x ? x.replace(/^\(/, '').replace(/\)$/, '') : ''};
}
// A host as it may be typed: left, @left, @left/ or @left[]/.
const gvHost = h => String(h || '').trim().replace(/^@/, '').replace(/\s*(\[\s*\])?\s*\/?$/, '');
function gvNodeText(p) {
    return (p.host ? '@' + p.host + (p.group ? '[]' : '') + '/' : '') + (p.spawn ? 'spawn ' : '') + p.name +
        (p.copies !== '' && p.copies != null ? '[' + p.copies + ']' : '') +
        (p.args !== '' && p.args != null ? '(' + p.args + ')' : '');
}

// What an edit of graph block g needs to know: its file, statements,
// nodes and edges, and the names taken.
function gvEditDoc(D, M, g) {
    if (!g.at) throw new Error('the graph has no places: write it again with a newer compiler');
    const file = M.G.files[g.file], b = gvBytes(D, file);
    const GD = {D, M, g, file, b, stmts: g.at.stmts.map(([k, s, e], i) => ({i, k, s, e})),
        nodes: [], edges: new Map(), names: new Set([...M.fn.keys(), ...M.graph.keys(), ...M.route.keys()])};
    // the edges that are parameters of the graph: it reads them (in) or
    // writes them (out), and their other end is outside
    const ports = new Map(gvGraphPorts(g).map(p => [p.edge, p]));
    for (const p of g.params || []) GD.names.add(p.name);
    g.nodes.forEach((n, i) => GD.nodes.push({i, fn: n.fn, at: n.at, stmt: n.at.stmt, spawn: !!n.spawn,
        reads: (n.reads || []).slice(), writes: (n.writes || []).slice(),
        text: gvCut(b, n.at.span[0], n.at.span[1])}));
    for (const id of g.edges) {
        const c = M.chan.get(id);
        const P = ports.get(id);
        GD.edges.set(id, {id, name: c.name, type: c.type || 'i64', cap: c.cap, at: c.at || {uses: []},
            anon: !c.name, writers: [], readers: [], param: !!P, way: P ? P.way || 'in' : null, pat: P ? P.at : null});
        if (c.name) GD.names.add(c.name);
    }
    for (const n of GD.nodes) {
        for (const e of n.reads) GD.edges.get(e).readers.push(n.i);
        for (const e of n.writes) GD.edges.get(e).writers.push(n.i);
    }
    for (const s of GD.stmts) {
        const m = s.k == 'let' && /^let\s+([A-Za-z_]\w*)/.exec(gvCut(b, s.s, s.e));
        if (m) GD.names.add(m[1]);
    }
    const first = GD.stmts[0];
    GD.indent = first ? gvCut(b, gvLineStart(b, first.s), first.s) : '    ';
    if (!/^[ \t]*$/.test(GD.indent)) GD.indent = '    ';
    return GD;
}

// A name for a new edge, from base.
function gvFresh(GD, base) {
    base = String(base || 'edge').replace(/[^A-Za-z0-9_]/g, '_').replace(/^([0-9])/, '_$1') || 'edge';
    let n = base, k = 2;
    while (GV_WORDS.has(n) || GD.names.has(n) || GV_PARTS[n]) n = base + k++;
    GD.names.add(n);
    return n;
}

const gvEdit = (GD, file, s, e, text) => ({file: file || GD.file, start: s, end: e,
    old: gvCut(GD.file == (file || GD.file) ? GD.b : gvBytes(GD.D, file), s, e), text});

// The changes of the text, sorted, with insertions at one place joined.
function gvEdits(list) {
    list = list.filter(x => x.text != x.old);
    const out = [];
    for (const x of list.sort((a, b) => a.file < b.file ? -1 : a.file > b.file ? 1 : a.start - b.start || a.end - b.end)) {
        const p = out[out.length - 1];
        if (p && p.file == x.file && p.start == p.end && x.start == x.end && p.start == x.start) { p.text += x.text; continue; }
        if (p && p.file == x.file && x.start < p.end) throw new Error('two changes of the text overlap');
        out.push(Object.assign({}, x));
    }
    return out;
}

// Removes the statement s: its line when nothing else is on it.
function gvDropStmt(GD, s) {
    const b = GD.b, ls = gvLineStart(b, s.s), le = gvLineEnd(b, s.e);
    if (gvBlank(b, ls, s.s) && gvBlank(b, s.e, le)) return gvEdit(GD, null, ls, Math.min(b.length, le + 1), '');
    return gvEdit(GD, null, s.s, s.e, '');
}

// Writes the graph again after a plan:
//   nodes  Map: node -> {reads, writes, text} or {gone: true}
//   add    [{reads, writes, text, stmt, key}]: new nodes, in statement
//          stmt before the nodes whose number is above key, or on a line
//          of their own at the end of the block
//   fresh  Map: key -> {name, type, cap, anon}: new edges, named by the
//          key in reads and writes; one with anon gets a name only when
//          it cannot stand between two nodes of a chain
//   drop   Set of edges that go
//   names  [[edge, name]]: an edge without a name that gets one; decl
//          [[edge, {type, cap}]]: its declaration
//   touch  statements written again even when no node of them changes
//   stub   the text of a new coroutine, before the block
// Checks that every edge keeps a writer and a reader. The statements
// written again are chains again where an edge goes from one node to the
// next and no other node uses it.
function gvApplyPlan(GD, plan) {
    const nodes = plan.nodes || new Map(), add = plan.add || [], fresh = plan.fresh || new Map();
    const drop = plan.drop || new Set(), nameOf = new Map(plan.names || []), decl = new Map(plan.decl || []);
    const fin = GD.nodes.map(n => Object.assign({}, n, nodes.get(n.i) || {}, {key: n.i}));
    const added = add.map((x, k) => Object.assign({key: 1e9 + k, stmt: null, added: true}, x));
    const all = fin.concat(added).filter(n => !n.gone);
    if (!all.length) throw new Error('a graph needs a node');
    // every edge keeps its ends
    const W = new Map(), R = new Map();
    const put = (m, e, n) => { if (!m.has(e)) m.set(e, []); m.get(e).push(n); };
    for (const n of all) {
        for (const e of n.reads) put(R, e, n);
        for (const e of n.writes) put(W, e, n);
    }
    const label = e => fresh.has(e) ? fresh.get(e).name || 'the new edge' : GD.edges.get(e).name || 'the edge from ' +
        GD.edges.get(e).writers.map(i => GD.nodes[i].fn).join(', ') + ' to ' + GD.edges.get(e).readers.map(i => GD.nodes[i].fn).join(', ');
    for (const e of [...GD.edges.keys(), ...fresh.keys()]) {
        const w = (W.get(e) || []).length, r = (R.get(e) || []).length;
        if (GD.edges.has(e) && GD.edges.get(e).param) {
            // its other end is outside of the graph
            const E = GD.edges.get(e);
            if (drop.has(e) || (!w && !r)) throw new Error('the graph would not use its parameter ' + E.name + ' any more');
            if (E.way == 'out' ? r : w) throw new Error('the graph ' + (E.way == 'out' ? 'writes' : 'reads') + ' its parameter ' + E.name + ': no node of it can ' + (E.way == 'out' ? 'read' : 'write') + ' it');
            continue;
        }
        if (drop.has(e)) {
            if (w || r) throw new Error('the edge ' + label(e) + ' is still in use');
            continue;
        }
        if (!w && !r) throw new Error('nothing would use ' + label(e) + ' any more');
        if (!w) throw new Error('no node would write ' + label(e));
        if (!r) throw new Error('no node would read ' + label(e));
    }
    // the statements written again: those of nodes that change or come
    // in, and those of the ends of an edge without a name that they use
    const touched = new Set(plan.touch || []);
    for (const i of nodes.keys()) touched.add(GD.nodes[i].stmt);
    for (const n of added) if (n.stmt != null) touched.add(n.stmt);
    let grew = true;
    while (grew) {
        grew = false;
        for (const n of all.filter(x => x.added || touched.has(x.stmt)))
            for (const e of n.reads.concat(n.writes)) {
                const E = GD.edges.get(e);
                if (!E || !E.anon) continue;
                for (const k of E.writers.concat(E.readers))
                    if (!touched.has(GD.nodes[k].stmt)) { touched.add(GD.nodes[k].stmt); grew = true; }
            }
    }
    for (const i of nodes.keys()) if (nodes.get(i).gone) touched.add(GD.nodes[i].stmt);
    // chains: X |> Y when X writes only e, Y reads only e, and no other
    // node uses e, which has no name
    const anonish = e => GD.edges.has(e) ? GD.edges.get(e).anon && !nameOf.has(e) : fresh.has(e) && !!fresh.get(e).anon;
    const next = new Map(), linked = new Set(), into = new Set();
    for (const s of touched) {
        const L = all.filter(n => n.stmt == s);
        for (const X of L) {
            if (X.writes.length != 1) continue;
            const e = X.writes[0], ws = W.get(e) || [], rs = R.get(e) || [];
            if (!anonish(e) || ws.length != 1 || rs.length != 1) continue;
            const Y = rs[0];
            if (Y == X || Y.stmt != s || Y.reads.length != 1 || into.has(Y)) continue;
            next.set(X, Y);
            into.add(Y);
            linked.add(e);
        }
    }
    // names and declarations of the edges that need them
    const emitted = all.filter(n => touched.has(n.stmt) || (n.added && n.stmt == null));
    const decls = [], named = new Set();
    const need = e => {
        if (linked.has(e) || named.has(e) || drop.has(e)) return;
        named.add(e);
        if (GD.edges.has(e)) {
            const E = GD.edges.get(e);
            if (!E.anon) return;
            if (!nameOf.has(e)) {
                const w = (W.get(e) || [])[0], r = (R.get(e) || [])[0];
                nameOf.set(e, gvFresh(GD, (w ? w.fn || 'from' : 'from') + '_' + (r ? r.fn || 'to' : 'to')));
            }
            const d = decl.get(e) || {};
            decls.push({name: nameOf.get(e), type: d.type || E.type, cap: d.cap != null ? d.cap : null});
        } else {
            const f = fresh.get(e);
            if (!f.name) f.name = gvFresh(GD, f.base || 'edge');
            decls.push(f);
        }
    };
    for (const n of emitted) for (const e of n.reads.concat(n.writes)) need(e);
    // a named edge declared after a statement that now uses it is
    // declared with the new ones
    const hoist = new Set();
    for (const n of emitted)
        for (const e of n.reads.concat(n.writes)) {
            const E = GD.edges.get(e);
            if (!E || E.anon || drop.has(e) || hoist.has(e) || E.at.stmt == null || E.at.stmt < 0) continue;
            if (n.stmt == null || E.at.stmt > n.stmt) {
                if (n.stmt == null) continue;   // at the end of the block
                hoist.add(e);
                decls.push({text: gvCut(GD.b, GD.stmts[E.at.stmt].s, GD.stmts[E.at.stmt].e)});
            }
        }
    const name = e => fresh.has(e) ? fresh.get(e).name : nameOf.has(e) ? nameOf.get(e) : GD.edges.get(e).name;
    const side = l => l.length == 1 ? name(l[0]) : '(' + l.map(name).join(', ') + ')';
    const chain = X => {
        let t = (X.reads.length ? side(X.reads) + ' |> ' : '') + X.text;
        const seen = new Set([X]);
        while (next.has(X) && !seen.has(next.get(X))) { X = next.get(X); seen.add(X); t += ' |> ' + X.text; }
        return t + (X.writes.length ? ' |> ' + side(X.writes) : '');
    };
    const out = [];
    const edgeOf = s => [...GD.edges.values()].find(E => E.at.stmt == s.i);
    for (const s of GD.stmts) {
        if (s.k == 'edge') {
            const e = edgeOf(s);
            if (e && (drop.has(e.id) || hoist.has(e.id))) out.push(gvDropStmt(GD, s));
            continue;
        }
        if (!touched.has(s.i) || s.k != 'chain') continue;
        const ls = all.filter(n => n.stmt == s.i && !into.has(n)).sort((a, b) => a.key - b.key).map(chain);
        out.push(ls.length ? gvEdit(GD, null, s.s, s.e, ls.join('\n' + GD.indent)) : gvDropStmt(GD, s));
    }
    const b = GD.b, at = GD.g.at;
    if (decls.length) {
        const text = d => d.text || d.name + ' = chan<' + d.type + '>' + (d.cap != null && d.cap !== '' ? '(' + d.cap + ')' : '');
        const first = Math.min(Infinity, ...[...touched].filter(i => GD.stmts[i] && GD.stmts[i].k == 'chain'));
        const last = GD.stmts.filter(s => s.k == 'edge' && s.i < first && !(edgeOf(s) && (drop.has(edgeOf(s).id) || hoist.has(edgeOf(s).id)))).pop();
        if (last) {
            const p = gvLineEndAfter(b, last.e);
            out.push(gvEdit(GD, null, p, p, decls.map(d => '\n' + GD.indent + text(d)).join('')));
        } else {
            // before the line of the first statement, or right before it
            // when its line begins in a block comment
            const s = GD.stmts[first], q = s ? s.s : at.close, p = gvLineStart(b, q);
            if (gvBlank(b, p, q)) out.push(gvEdit(GD, null, p, p, decls.map(d => GD.indent + text(d) + '\n').join('')));
            else out.push(gvEdit(GD, null, q, q, decls.map(d => text(d) + '\n' + GD.indent).join('')));
        }
    }
    const tail = added.filter(n => n.stmt == null && !into.has(n));
    if (tail.length) {
        const ls = gvLineStart(b, at.close);
        if (gvBlank(b, ls, at.close)) out.push(gvEdit(GD, null, ls, ls, tail.map(n => GD.indent + chain(n) + '\n').join('')));
        else out.push(gvEdit(GD, null, at.close, at.close, tail.map(n => '\n' + GD.indent + chain(n)).join('') + '\n'));
    }
    if (plan.stub) {
        const ls = gvLineStart(b, at.span[0]), p = gvBlank(b, ls, at.span[0]) ? ls : at.span[0];
        out.push(gvEdit(GD, null, p, p, plan.stub + '\n'));
    }
    return gvEdits(out);
}

// The text of a new coroutine with channels of these types: it hands the
// values of its first input to its first output of the same type.
function gvStub(name, ins, outs) {
    const nm = (l, w) => l.map((t, k) => l.length == 1 ? w : w + (k + 1));
    const iN = nm(ins, 'from'), oN = nm(outs, 'to');
    const ps = ins.map((t, k) => iN[k] + ': chan<' + t + '>').concat(outs.map((t, k) => oN[k] + ': chan<' + t + '>'));
    let s = 'coro ' + name + '(' + ps.join(', ') + ') {\n';
    if (ins.length) {
        const o = outs.findIndex(t => t == ins[0]);
        s += '    for v in ' + iN[0] + ' {\n';
        if (o >= 0) s += '        let e: i64 = __chan_send_b(' + oN[o] + ', v)\n';
        else s += '        // a value of ' + iN[0] + ' (' + ins[0] + ')\n';
        s += '    }\n';
        for (let k = 1; k < ins.length; k++) s += '    for v in ' + iN[k] + ' {\n    }\n';
    } else if (outs.length) s += '    // send values: __chan_send_b(' + oN[0] + ', v)\n';
    return s + '}\n';
}

// --- the edits ---

// The node i with other parts or other edges: p has fn, host, group,
// copies, args (as written), reads and writes (edges).
function gvEdNode(GD, i, p) {
    const n = GD.nodes[i], old = gvNodeParts(GD.b, n);
    const parts = Object.assign({}, old, {name: p.fn != null ? p.fn : old.name});
    for (const k of ['host', 'group', 'copies', 'args', 'spawn']) if (p[k] != null) parts[k] = p[k];
    if (/\[\s*\]/.test(p.host || '')) parts.group = true;
    parts.host = gvHost(parts.host);
    if (parts.host && !gvIdent(parts.host)) throw new Error('a host is a name: ' + parts.host);
    if (!gvIdent(parts.name)) throw new Error('not a name: ' + parts.name);
    const text = gvNodeText(parts);
    const reads = p.reads || n.reads, writes = p.writes || n.writes;
    const same = (a, b) => a.length == b.length && a.every((x, k) => x == b[k]);
    if (same(reads, n.reads) && same(writes, n.writes)) {
        if (text == n.text) return [];
        return gvEdits([gvEdit(GD, null, n.at.span[0], n.at.span[1], text)]);
    }
    return gvApplyPlan(GD, {nodes: new Map([[i, {reads, writes, text}]])});
}

// Removes node i. A node with one edge in and one out of the same type
// leaves its place to the edge in: the readers of its output read its
// input. Else the nodes and edges that only lived through it go too
// (more lists them).
function gvEdRemove(GD, i) {
    const n = GD.nodes[i];
    if (n.reads.length == 1 && n.writes.length == 1) {
        const a = GD.edges.get(n.reads[0]), b = GD.edges.get(n.writes[0]);
        if (a.id != b.id && a.type == b.type && b.writers.length == 1) {
            const nodes = new Map([[i, {gone: true}]]);
            if (!a.param && ((a.anon && !b.anon) || (b.param && a.readers.length == 1))) {
                // the writer of a writes b, which keeps its name (b may be
                // a parameter of the graph, which stays)
                for (const k of a.writers)
                    nodes.set(k, {reads: GD.nodes[k].reads, writes: GD.nodes[k].writes.map(e => e == a.id ? b.id : e)});
                return {edits: gvApplyPlan(GD, {nodes, drop: new Set([a.id])}), more: [], edges: a.anon ? [] : [a.name]};
            }
            if (!b.param) {
                for (const k of b.readers)
                    nodes.set(k, {reads: GD.nodes[k].reads.map(e => e == b.id ? a.id : e), writes: GD.nodes[k].writes});
                return {edits: gvApplyPlan(GD, {nodes, drop: new Set([b.id])}), more: [], edges: b.anon ? [] : [b.name]};
            }
        }
    }
    const gone = new Set([i]), dead = new Set();
    let grew = true;
    while (grew) {
        grew = false;
        for (const E of GD.edges.values()) {
            // a parameter stays: the plan says so when nothing uses it
            if (dead.has(E.id) || E.param) continue;
            const ends = E.writers.concat(E.readers);
            if (!ends.some(k => gone.has(k))) continue;
            if (E.writers.every(k => gone.has(k)) || E.readers.every(k => gone.has(k))) {
                dead.add(E.id);
                grew = true;
                for (const k of ends) gone.add(k);
            }
        }
    }
    const nodes = new Map();
    for (const k of gone) nodes.set(k, {gone: true});
    return {edits: gvApplyPlan(GD, {nodes, drop: dead}),
        more: [...gone].filter(k => k != i).map(k => GD.nodes[k].fn),
        edges: [...dead].filter(e => !GD.edges.get(e).anon).map(e => GD.edges.get(e).name)};
}

// The edge id with another name, type or capacity (p.name, p.type, p.cap).
function gvEdEdge(GD, id, p) {
    const E = GD.edges.get(id);
    if (p.type != null && !gvIsType(p.type)) throw new Error('not a type: ' + p.type);
    if (p.name != null && p.name !== E.name) {
        if (!gvIdent(p.name)) throw new Error('not a name: ' + p.name);
        if (GD.names.has(p.name) || GV_PARTS[p.name]) throw new Error('the name ' + p.name + ' is taken');
    }
    if (E.param) {
        // a parameter of the graph: its name, here and where the graph
        // uses it; its type is that of the edges it is given
        if ((p.type != null && p.type != E.type) || (p.cap != null && p.cap !== '' && p.cap != (E.cap || '8')))
            throw new Error(E.name + ' is a parameter of the graph: it has the type and the capacity of the edge that the graph is given');
        if (p.name == null || p.name === E.name) return [];
        if (!E.pat) throw new Error('the place of the parameter ' + E.name + ' is not known');
        return gvEdits([gvEdit(GD, null, E.pat[0], E.pat[1], p.name)].concat(E.at.uses.map(u => gvEdit(GD, null, u[0], u[1], p.name))));
    }
    if (E.anon) {
        // nothing to change: it keeps having no name
        if (!p.name && (p.type == null || p.type == E.type) && (p.cap == null || p.cap === '' || p.cap == (E.cap || '8'))) return [];
        const name = p.name || gvFresh(GD, GD.nodes[E.writers[0]].fn + '_' + GD.nodes[E.readers[0]].fn);
        return gvApplyPlan(GD, {names: [[id, name]], decl: [[id, {type: p.type || E.type, cap: p.cap != null && p.cap !== '8' ? p.cap : null}]],
            touch: [GD.nodes[E.writers[0]].stmt]});
    }
    const out = [], a = E.at;
    if (p.name != null && p.name !== E.name) {
        out.push(gvEdit(GD, null, a.name[0], a.name[1], p.name));
        for (const u of a.uses) out.push(gvEdit(GD, null, u[0], u[1], p.name));
    }
    if (p.type != null && a.type) out.push(gvEdit(GD, null, a.type[0], a.type[1], p.type));
    if (p.cap != null && p.cap !== '') {
        if (a.size) out.push(gvEdit(GD, null, a.size[0], a.size[1], p.cap));
        else if (p.cap != (E.cap || '8')) out.push(gvEdit(GD, null, a.after, a.after, '(' + p.cap + ')'));
    }
    return gvEdits(out);
}

// The ports a new node of function fn has, with a new coroutine when
// p.stub: it gets the types of the edges it is given.
function gvNewNode(GD, p, ins, outs) {
    const parts = {host: gvHost(p.host), group: !!p.group || /\[\s*\]/.test(p.host || ''), spawn: !!p.spawn, name: p.fn, copies: p.copies || '', args: p.args || ''};
    if (!gvIdent(p.fn)) throw new Error('not a name: ' + p.fn);
    if (parts.host && !gvIdent(parts.host)) throw new Error('a host is a name: ' + parts.host);
    let stub = null;
    if (p.spawn) {
        // a new p.fn for every value of the edge it reads
        if (p.stub) throw new Error('spawn starts a coroutine or a graph that is there: write it first');
        const P = gvSpawnPorts(GD.M, p.fn);
        if (!P) throw new Error('spawn starts a coroutine of channels or a graph with parameters, whose last parameter is the value: ' + p.fn + ' is neither');
        gvFits(P, 'spawn ' + p.fn, ins, outs);
    } else if (p.stub) {
        if (GD.M.fn.has(p.fn) || GD.names.has(p.fn) || GV_PARTS[p.fn]) throw new Error('the name ' + p.fn + ' is taken');
        stub = gvStub(p.fn, ins, outs);
    } else {
        const P = gvPorts(GD.M, p.fn, GD.g);
        if (!P) throw new Error(p.fn + ' cannot be a node: a node is a coroutine, a function of one value, a graph with parameters, a route or a part of the library');
        if (P.needs && !/\S/.test(parts.args)) throw new Error(p.fn + ' needs its arguments: ' + p.fn + '(' + P.needs + ')');
        gvFits(P, p.fn, ins, outs);
    }
    return {text: gvNodeText(parts), stub};
}

// A new node on edge id: it reads the edge, and the readers of the edge
// read what it writes. On an edge that the graph writes as its parameter
// the node writes the edge, and reads what its writers wrote.
function gvEdInsert(GD, id, p) {
    const E = GD.edges.get(id);
    let out = E.type;
    if (p.spawn) {
        const P = gvSpawnPorts(GD.M, p.fn);
        if (!P || P.outs.length != 1) throw new Error('spawn ' + p.fn + ' does not write one channel');
        out = P.outs[0];
    } else if (!p.stub) {
        const P = gvPorts(GD.M, p.fn, GD.g);
        if (!P || !(P.ins.length == 1 || P.each) || P.manyIn || !(P.outs.length == 1 || P.one)) throw new Error(p.fn + ' does not read one channel and write one');
        out = gvOutType(GD.M, P, p, E.type);
    }
    const key = 'new', nodes = new Map();
    if (E.param && E.way == 'out') {
        const N = gvNewNode(GD, p, [E.type], [E.type]);
        for (const k of E.writers) {
            const n = GD.nodes[k];
            nodes.set(k, {reads: n.reads, writes: n.writes.map(e => e == id ? key : e)});
        }
        // in the chain of its writer when it has one
        const X = E.writers.length == 1 ? GD.nodes[E.writers[0]] : null;
        const at = X && X.writes.length == 1 ? {stmt: X.stmt, key: X.i + 0.5} : {};
        const fresh = new Map([[key, {base: p.fn + '_in', type: E.type, cap: p.cap || null, anon: !p.cap}]]);
        return gvApplyPlan(GD, {nodes, add: [Object.assign({reads: [key], writes: [id], text: N.text, fn: p.fn}, at)],
            fresh, stub: N.stub});
    }
    const N = gvNewNode(GD, p, [E.type], [out]);
    for (const k of E.readers) {
        const n = GD.nodes[k];
        nodes.set(k, {reads: n.reads.map(e => e == id ? key : e), writes: n.writes});
    }
    // in the chain of its reader when it has one reader
    const Y = E.readers.length == 1 ? GD.nodes[E.readers[0]] : null;
    const at = Y && Y.reads.length == 1 ? {stmt: Y.stmt, key: Y.i - 0.5} : {};
    const fresh = new Map([[key, {base: p.fn + '_out', type: out, cap: p.cap || null, anon: !p.cap}]]);
    return gvApplyPlan(GD, {nodes, add: [Object.assign({reads: [id], writes: [key], text: N.text, fn: p.fn}, at)],
        fresh, stub: N.stub});
}

// A new node that reads the edges reads and writes the edges writes.
function gvEdAdd(GD, p, reads, writes) {
    const t = e => GD.edges.get(e).type;
    const N = gvNewNode(GD, p, reads.map(t), writes.map(t));
    return gvApplyPlan(GD, {add: [{reads, writes, text: N.text, fn: p.fn}], stub: N.stub});
}

// Moves the nodes ids into a new graph named name, which takes their
// place as one node. The edges that only they use go with them. An edge
// that other nodes use too becomes a parameter of the new graph, and so
// does a let or a parameter of this graph that their text names.
function gvEdExtract(GD, ids, name) {
    const b = GD.b, X = new Set(ids);
    if (!gvIdent(name)) throw new Error('not a name: ' + name);
    if (GD.names.has(name) || GV_PARTS[name]) throw new Error('the name ' + name + ' is taken');
    if (!X.size) throw new Error('choose the nodes that move');
    const moved = [...X].sort((p, q) => p - q).map(k => GD.nodes[k]);
    const ends = E => (E.writers.length ? GD.nodes[E.writers[0]].fn : 'from') + '_' + (E.readers.length ? GD.nodes[E.readers[0]].fn : 'to');
    const label = E => E.name || 'from ' + E.writers.map(i => GD.nodes[i].fn).join(', ') + ' to ' + E.readers.map(i => GD.nodes[i].fn).join(', ');
    const ins = [], outs = [], inner = new Set();
    for (const E of GD.edges.values()) {
        const wi = E.writers.some(k => X.has(k)), ri = E.readers.some(k => X.has(k));
        if (!wi && !ri) continue;
        if (!E.param && E.writers.every(k => X.has(k)) && E.readers.every(k => X.has(k))) { inner.add(E.id); continue; }
        if (wi && ri) throw new Error('the chosen nodes read and write the edge ' + label(E) + ', which other nodes use too: a graph reads a parameter or writes it, not both');
        (ri ? ins : outs).push(E);
    }
    if (!ins.length && !outs.length) throw new Error('the chosen nodes share no edge with the others: a graph that is a node has an edge to read or to write');
    // the values that their text names: lets of the block and parameters
    // of the graph
    const lets = new Map();
    for (const s of GD.stmts) {
        const m = s.k == 'let' && /^let\s+([A-Za-z_]\w*)\s*(?::\s*([^=]*?))?\s*=/.exec(gvCut(b, s.s, s.e));
        if (m) lets.set(m[1], m[2] || null);
    }
    for (const p of GD.g.params || []) if (p.edge == null) lets.set(p.name, p.type);
    const decl = E => gvCut(b, GD.stmts[E.at.stmt].s, GD.stmts[E.at.stmt].e);
    const named = [...inner].map(e => GD.edges.get(e)).filter(E => !E.anon);
    const vals = [];
    for (const t of moved.map(n => n.text).concat(named.map(decl)))
        for (const m of t.replace(/"(\\.|[^"\\])*"/g, '""').matchAll(/(?<![\w.])[A-Za-z_]\w*/g))
            if (lets.has(m[0]) && !vals.includes(m[0])) vals.push(m[0]);
    for (const v of vals)
        if (!lets.get(v)) throw new Error('the let ' + v + ' has no type: write let ' + v + ': TYPE = ..., so that it can be a parameter of the new graph');
    // the names in the new graph
    const taken = new Set([...GD.M.fn.keys(), ...GD.M.graph.keys(), ...GD.M.route.keys(), name, ...vals]);
    const fresh = base => { let n = base, k = 2; while (taken.has(n) || GV_WORDS.has(n) || !gvIdent(n)) n = base + k++; taken.add(n); return n; };
    const nm = new Map();
    for (const E of named.concat(ins, outs)) if (!E.anon) { nm.set(E.id, E.name); taken.add(E.name); }
    for (const E of ins) if (E.anon) nm.set(E.id, fresh('from'));
    for (const E of outs) if (E.anon) nm.set(E.id, fresh('to'));
    const params = ins.concat(outs).map(E => nm.get(E.id) + ': chan<' + E.type + '>').concat(vals.map(v => v + ': ' + lets.get(v)));
    // chains: X |> Y through an edge without a name that only they use
    const next = new Map(), into = new Set();
    for (const A of moved) {
        if (A.writes.length != 1) continue;
        const E = GD.edges.get(A.writes[0]);
        if (!inner.has(E.id) || !E.anon || E.writers.length != 1 || E.readers.length != 1) continue;
        const B = GD.nodes[E.readers[0]];
        if (B == A || B.reads.length != 1 || into.has(B)) continue;
        next.set(A, B);
        into.add(B);
    }
    // a ring of them has no first node: it is cut
    for (const A of moved) {
        let B = next.get(A), k = 0;
        while (B && B != A && k++ < moved.length) B = next.get(B);
        if (B == A) { into.delete(next.get(A)); next.delete(A); }
    }
    const decls = named.map(decl);
    const en = id => {
        if (!nm.has(id)) {
            const E = GD.edges.get(id);
            nm.set(id, fresh(ends(E)));
            decls.push(nm.get(id) + ' = chan<' + E.type + '>');
        }
        return nm.get(id);
    };
    const side = l => l.length == 1 ? en(l[0]) : '(' + l.map(en).join(', ') + ')';
    const chain = A => {
        let t = (A.reads.length ? side(A.reads) + ' |> ' : '') + A.text;
        while (next.has(A)) { A = next.get(A); t += ' |> ' + A.text; }
        return t + (A.writes.length ? ' |> ' + side(A.writes) : '');
    };
    const lines = moved.filter(n => !into.has(n)).map(chain);
    const text = 'graph ' + name + '(' + params.join(', ') + ') {\n' + decls.map(d => '    ' + d + '\n').join('') +
        (decls.length ? '\n' : '') + lines.map(l => '    ' + l + '\n').join('') + '}\n';
    const nodes = new Map();
    for (const k of X) nodes.set(k, {gone: true});
    return gvApplyPlan(GD, {nodes, drop: inner, stub: text,
        add: [{reads: ins.map(E => E.id), writes: outs.map(E => E.id), fn: name, stmt: moved[0].stmt, key: moved[0].i - 0.5,
            text: name + (vals.length ? '(' + vals.join(', ') + ')' : '')}]});
}

// The places that make channel id with __chan_create, and the capacity
// each gives it.
function gvChanMakers(M, id) {
    const c = M.chan.get(id);
    if (!c) return [];
    return c.makers.filter(x => x.s.cap_at).map(m => ({fn: m.fn, s: m.s, file: M.G.files[M.fn.get(m.fn).file]}));
}
// The capacity that the k-th of them gives.
function gvEdCap(D, M, id, text, k) {
    const m = gvChanMakers(M, id)[k || 0];
    if (!m) throw new Error('the place of its capacity is not known');
    if (!/\S/.test(text)) throw new Error('a capacity is an expression');
    const b = gvBytes(D, m.file), [s, e] = m.s.cap_at;
    return gvEdits([{file: m.file, start: s, end: e, old: gvCut(b, s, e), text}]);
}

// Applies edits to the sources of a bundle (the tests; the server does it
// to the files).
function gvApplyEdits(D, edits) {
    const by = new Map();
    for (const x of edits) { if (!by.has(x.file)) by.set(x.file, []); by.get(x.file).push(x); }
    for (const [file, l] of by) {
        let b = gvBytes(D, file);
        // from the end, and at one place the change of the text after the
        // insertion
        for (const x of l.slice().sort((p, q) => q.start - p.start || q.end - p.end)) {
            if (gvCut(b, x.start, x.end) != x.old) throw new Error('the text of ' + file + ' changed');
            const t = GV_ENC.encode(x.text), n = new Uint8Array(b.length - (x.end - x.start) + t.length);
            n.set(b.subarray(0, x.start));
            n.set(t, x.start);
            n.set(b.subarray(x.end), x.start + t.length);
            b = n;
        }
        D.bytes[file] = b;
        D.sources[file] = GV_DEC.decode(b);
    }
}

// === The page ===

function gvStart() {
    const $ = id => document.getElementById(id);
    const svg = $('g'), canvas = $('canvas'), info = $('info'), list = $('list');
    let D = null, M = null, S = null, R = null, sel = null, zoom = 1, layout = {}, key = '';
    // the nodes of a graph block chosen besides, with Shift (editing)
    const picked = new Set();
    const lines = new Map();
    // Editing, when graphedit.py serves the page: its key, the version of
    // the files the page has, and whether a request is out. RUN: what the
    // server says about the run of the program (the live view).
    let EDIT = null, busy = false, RUN = null;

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
    const graphLink = n => `<a href="#graph/${encodeURIComponent(n)}">${gvEsc(n)}</a>`;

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
        if (F.contracts.length)
            s += row('contracts', F.contracts.map(c => gvEsc(gvContractLine(M, F, c))).join('<br>'));
        const more = gvOtherClaims(M, F);
        if (F.claims.length || more.length) {
            const n = k => F.claims.filter(c => c.answer == k).length;
            s += row('claims', gvEsc(n('proved') + ' proved' + (n('does not hold') ? ', ' + n('does not hold') + ' do not hold' : '')
                + (n('not proved') ? ', ' + n('not proved') + ' not proved' : '')) +
                F.claims.filter(c => c.answer != 'proved').map(c => '<br>' + gvEsc(GV_MARK[gvProof([c])] + ' line ' + c.line + ': ' + c.what
                    + (c.values ? ', for ' + c.values : ''))).join(''));
        }
        if (F.secret) s += row('secrets', gvEsc((F.secret.params.length ? 'in ' + F.secret.params.join(', ') : 'none in its parameters')
            + (F.secret.declared ? ' (says secret ' + F.secret.declared.join(', ') + ')' : '') + (F.secret.result ? '; its result is one' : '')));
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
        let h = `<p class="kd">channel · ${gvEsc(c.param != null ? 'a parameter of the graph' : c.via)}</p><h3>${gvEsc(c.name)}</h3>` +
            where(c.file, c.line) + '<dl>' +
            row('capacity', c.cap != null ? `<code>${gvEsc(c.cap)}</code>` : `<span class="none">${c.param != null ? 'that of the edge the graph is given' : 'not known'}</span>`);
        if (c.type) h += row('type', gvEsc(c.type));
        if (c.fn) h += row('made in', fnLink(c.fn));
        if (c.graph) h += row('graph', `<a href="#graph/${encodeURIComponent(c.graph)}">${gvEsc(c.graph)}</a>`);
        // an edge of a graph: the nodes that write and read it (the code
        // of a node sends on a channel that the graph gives it, which the
        // compiler does not follow)
        const gr = c.graph != null && M.graph.get(c.graph);
        if (gr) {
            const node = n => gvNodeKind(M, n) == 'graph' ? graphLink(n.fn) : fnLink(n.fn);
            const who = way => links([...new Map(gr.nodes.filter(n => (n[way] || []).includes(id)).map(n => [n.fn, n])).values()], node);
            h += row('written by', who('writes')) + row('read by', who('reads'));
        }
        if (!gr || c.senders.length || c.receivers.length)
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
            graph: 'A graph block: its nodes on their hosts, and the channels between them with their type and capacity. A node is a coroutine, a function, a part of the library, a route or another graph; the edges that are parameters of the graph stand at its two ends.',
            route: 'A route: the handler that each condition sends to.'
        }[S.id.split(':')[0]];
        let gh = '';
        if (S.id.startsWith('graph:')) {
            const g = M.graph.get(S.name);
            if (g) {
                const users = gvGraphUsers(M, g.name), ps = g.params || [];
                // a graph whose parameters are all values is a function too,
                // which runs it: who calls it
                const F = gvGraphFn(M, g);
                gh = `<p class="kd">graph${g.main ? ' · the graph of the program' : ''}</p><h3>${gvEsc(g.name)}</h3>` + where(g.file, g.line) + '<dl>' +
                    (ps.length ? row('parameters', gvEsc(ps.map(p => p.name + ': ' + p.type).join(', '))) : '') +
                    row('nodes', g.nodes.length) + row('edges', g.edges.length) +
                    (M.repeat.has(g.name) ? row('repeatable', M.repeat.get(g.name).repeatable ? 'yes: the same output in every run' : 'no: ' + gvEsc(M.repeat.get(g.name).why || '')) : '') +
                    (F && F.callers.length ? row('run by', links(F.callers, fnLink)) : '') +
                    (ps.length && !(F && F.callers.length) || users.length ? row('a node of', links(users.map(u => u.name), graphLink)) : '') +
                    (M.waits.has(g.name) ? row('may wait for ever', M.waits.get(g.name).map(w => gvEsc(w.node + ' waits for ' + (w.waits == 'room' ? 'room in ' : 'a value of ')
                        + (w.edge ? 'the edge ' + w.edge : 'the edge from ' + w.from + ' to ' + w.to))).join('<br>')) : '') + '</dl><hr>';
            }
        }
        return gh + `<p class="kd">program</p><h3>${gvEsc(G.program || '')}</h3><p>${cap}</p><dl>` +
            row('functions', M.fn.size) + row('files', (G.files || []).length) +
            row('coroutines started', coros) + row('threads started', thr) +
            row('channels', nchan) + row('graph blocks', (G.graphs || []).length) +
            row('routes', (G.routes || []).length) + '</dl>' + $('key-t').innerHTML;
    }
    function show() {
        let h = '';
        if (sel == null && picked.size) {
            const ns = S.nodes.filter(n => picked.has(n.id));
            h = `<p class="kd">chosen</p><h3>${ns.length} node${ns.length == 1 ? '' : 's'}</h3><p>${gvEsc(ns.map(n => n.t).join(', '))}</p>`;
        } else if (sel == null) h = overview();
        else if (sel[0] == '#') {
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
                const gr = M.G.graphs.find(x => x.name == n.graph), gn = gr.nodes[n.gnode], kind = gvNodeKind(M, gn);
                const GF = M.fn.get(gn.fn), yields = kind == 'coro' && gvYields(GF);
                const each = yields && !GF.params.some(p => gvChanType(p.type) != null) && (gn.reads || []).length == 1;
                const word = yields ? (each ? 'coroutine that yields one value for each it reads' : 'coroutine that yields')
                    : {part: 'part of lib/graph.al', route: 'route', graph: 'graph', fn: 'function', coro: 'coroutine'}[kind];
                h = `<p class="kd">${word} · node of graph ${gvEsc(gr.name)}</p><h3>${gvEsc(gn.fn)}</h3>` +
                    where(gr.file, gn.line) + src(gr.file, gn.line, gn.line, gn.line) +
                    (kind == 'part' && GV_PARTS[gn.fn] ? `<p>${gvEsc(gn.fn + (GV_PARTS[gn.fn].args ? '(' + GV_PARTS[gn.fn].args + ')' : '') + ': ' + GV_PARTS[gn.fn].says)}.</p>` : '') + '<dl>' +
                    row('host', gn.host != null ? gvEsc(gn.host) + (gn.group ? ' (a group of hosts)' : '') : '<span class="none">here</span>') +
                    (gn.copies != null ? row('copies', gvEsc(gn.copies)) : '') +
                    (gn.args ? row('args', `<code>${gvEsc(gvArgs(M, gr, gn))}</code>`) : '') +
                    row('reads', links(gn.reads || [], chanLink)) + row('writes', links(gn.writes || [], chanLink)) + '</dl>';
                if (kind == 'graph') h += `<p><a class="btn" href="#graph/${encodeURIComponent(gn.fn)}">Open the graph ${gvEsc(gn.fn)}</a></p>`;
                else if (kind == 'route') {
                    const r = M.route.get(gn.fn);
                    h += `<p><a class="btn" href="#route/${encodeURIComponent(gn.fn)}">Open the route ${gvEsc(gn.fn)}</a></p>` +
                        (r ? src(r.file, r.line, r.line + 12, r.line) : '');
                } else {
                    const f = kind == 'part' ? gvPartFn(M, gn.args) : gn.fn;
                    if (f != null && M.fn.has(f)) h += '<hr>' + showFn(f);
                }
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
        if (EDIT) h = editBanner() + h + editPanel();
        info.innerHTML = h;
        info.scrollTop = 0;
        if (EDIT) fillPorts();
    }

    function draw() {
        // what the program that runs does, on the view of a graph block
        gvLiveApply(S, RUN && RUN.live && S.id.startsWith('graph:') ? (M.G.graphs || []).find(x => 'graph:' + x.name == S.id) : null, RUN && RUN.live);
        // without a run: what the compiler found, a graph that may wait for ever
        if (!(RUN && RUN.live) && S.id.startsWith('graph:')) {
            gvWaitApply(S, M.graph.get(S.name), M);
            gvRepeatApply(S, M.graph.get(S.name), M);
        }
        R = gvBounds(S);
        const r = gvRender(S, R, sel, picked);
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
        if (EDIT) return;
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
    function route(keep) {
        if (!M) return;
        const old = S && S.id;
        S = scene();
        // after an edit a card stays chosen (an edge is a number, which
        // changes)
        if (!(keep && sel != null && sel[0] != '#' && (S.nodes.some(n => n.id == sel) || S.groups.some(g => g.id == sel)))) sel = null;
        for (const id of [...picked]) if (!keep || !S.nodes.some(n => n.id == id)) picked.delete(id);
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
    window.addEventListener('hashchange', () => route());

    function fill() {
        let h = '<p class="sh">Views</p><a href="#processes" data-v="processes">Processes</a>';
        for (const g of M.G.graphs || [])
            h += `<a href="#graph/${encodeURIComponent(g.name)}">graph ${gvEsc(g.name)}<small>${g.main ? 'runs · ' : ''}${g.nodes.length} nodes${M.waits.has(g.name) ? ' · may wait' : ''}</small></a>`;
        for (const r of M.G.routes || [])
            h += `<a href="#route/${encodeURIComponent(r.name)}">route ${gvEsc(r.name)}<small>${(r.arms || []).length} arms</small></a>`;
        let file = -1;
        for (const f of M.G.functions || []) {
            if (f.file != file) {
                file = f.file;
                h += `<p class="sh fh">${gvEsc((M.G.files || [])[file] || 'externs')}</p>`;
            }
            const F = M.fn.get(f.name), pf = F ? gvProof(F.claims) : null;
            const tags = [f.kind == 'fn' ? '' : f.kind, pf ? GV_MARK[pf] : '', F && F.secret ? 'secret' : ''].filter(x => x).join(' ');
            h += `<a class="fi" href="#fn/${encodeURIComponent(f.name)}" data-n="${gvEsc(f.name.toLowerCase())}">${gvEsc(f.name)}<small>${gvEsc(tags)}</small></a>`;
        }
        list.innerHTML = h;
    }
    function load(data, again) {
        D = data && data.alang_graph ? {graph: data, sources: {}, layout: null} : data;
        if (!D || !D.graph || !D.graph.alang_graph) throw new Error('not a graph of --emit-graph');
        M = gvModel(D.graph);
        M.D = D;
        lines.clear();
        key = 'alang-graphview:' + (D.graph.program || '');
        layout = D.layout && D.layout.views ? JSON.parse(JSON.stringify(D.layout.views)) : {};
        EDIT = D.edit || null;
        // the layout file is what an editor keeps; a page from disk keeps
        // the positions in the browser
        if (!EDIT) try {
            const l = JSON.parse(localStorage.getItem(key) || 'null');
            if (l) layout = l;
        } catch (e) { /* no storage */ }
        if (!again) {
            $('globals').checked = gvSharedGlobals(M).length <= 8;
            $('calls').checked = M.procs.reduce((a, P) => a + P.shown.size, 0) <= 40;
        }
        $('prog').textContent = D.graph.program || '';
        document.title = (D.graph.program || 'alang') + ' · graph';
        $('welcome').hidden = true;
        document.body.classList.toggle('editing', !!EDIT);
        if (EDIT) {
            $('undo').disabled = !EDIT.undo;
            $('redo').disabled = !EDIT.redo;
        }
        fill();
        if (!again) S = null;
        route(again);
    }

    // Moving cards and boxes, panning, selecting.
    const pt = ev => new DOMPoint(ev.clientX, ev.clientY).matrixTransform(svg.getScreenCTM().inverse());
    let drag = null;
    // Where a card opens: the calls of its function, or its route.
    const target = n => n.goRoute ? '#route/' + encodeURIComponent(n.goRoute)
        : n.goGraph ? '#graph/' + encodeURIComponent(n.goGraph)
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
        if (lb) { sel = '#' + lb.dataset.e; draw(); show(); return; }
        let ns = null, id = null;
        if (nd) { id = nd.dataset.id; ns = [S.nodes.find(n => n.id == id)]; }
        else if (gh) { id = gh.parentNode.dataset.g; ns = members(id); }
        if (ns) drag = {id, ns: ns.map(n => ({n, x: n.x, y: n.y})), x: p.x, y: p.y, moved: false, shift: ev.shiftKey};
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
            if (!d.moved && (sel != null || picked.size)) { sel = null; picked.clear(); draw(); show(); }
            return;
        }
        if (d.moved) {
            const v = layout[S.id] || (layout[S.id] = {});
            for (const m of d.ns) v[m.n.id] = [m.n.x, m.n.y];
            save();
            draw();
            if (EDIT) saveLayout();
            return;
        }
        // Shift and a click choose a node of a graph block besides those
        // chosen, for an edit of several nodes; the card chosen before is
        // the first of them.
        if (d.shift && EDIT && d.ns.length == 1 && d.ns[0].n.gnode != null) {
            const was = sel != null && sel[0] != '#' ? S.nodes.find(x => x.id == sel) : null;
            if (was && was.gnode != null && was.id != d.id) picked.add(was.id);
            if (picked.has(d.id)) picked.delete(d.id); else picked.add(d.id);
            sel = null;
            draw();
            show();
            return;
        }
        picked.clear();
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
        if (EDIT) saveLayout();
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
        if (ev.dataTransfer.files[0] && !EDIT) open(ev.dataTransfer.files[0]);
    });

    // === Editing, with graphedit.py ===

    let token = '';
    const api = async (path, body) => {
        const r = await fetch(path, {method: body ? 'POST' : 'GET', cache: 'no-store',
            headers: {'X-Graphview-Key': token, 'Content-Type': 'application/json'},
            body: body ? JSON.stringify(body) : undefined});
        if (!r.ok) throw new Error((await r.json().catch(() => ({}))).error || 'the server said ' + r.status);
        return r.json();
    };
    // --- the live view: graphedit.py runs the program and says what its
    // graph does ---
    let polling = null;
    function showRun() {
        const st = $('runst'), out = $('out');
        if (!RUN || RUN.run == 0) { st.textContent = ''; out.hidden = true; return; }
        const L = RUN.live, sec = L ? (L.t / 1000).toFixed(1) + ' s' : '';
        st.textContent = RUN.error ? 'did not start' : RUN.running ? 'runs' + (sec ? ', ' + sec : '') + (L ? ', ' + L.busy + ' of ' + L.workers + ' threads busy' : '')
            : (RUN.status < 0 ? 'stopped (signal ' + -RUN.status + ')' : 'ended' + (RUN.status != null ? ' with status ' + RUN.status : '')) + (sec ? ' after ' + sec : '');
        st.className = RUN.error || (RUN.status && !RUN.running) ? 'bad' : '';
        $('run').disabled = !!RUN.running;
        $('stop').disabled = !RUN.running;
        const text = RUN.error ? RUN.error : (RUN.out || []).concat((RUN.err || []).map(l => '! ' + l)).slice(-14).join('\n');
        out.textContent = text;
        out.hidden = !text;
    }
    function poll() {
        api('/live').then(r => {
            const changed = !RUN || r.run != RUN.run || r.running != RUN.running || JSON.stringify(r.live) != JSON.stringify(RUN.live)
                || (r.out || []).length != (RUN.out || []).length || (r.err || []).length != (RUN.err || []).length;
            RUN = r;
            if (changed) { showRun(); if (M && S) redraw(); }
            if (!r.running && polling) { clearInterval(polling); polling = null; }
        }).catch(() => {});
    }
    function watchRun() {
        if (!polling) polling = setInterval(poll, 300);
        poll();
    }
    $('run').onclick = () => {
        const args = ($('args').value || '').trim();
        api('/run', {args: args ? args.split(/\s+/) : []}).then(r => { RUN = r; showRun(); watchRun(); })
            .catch(e => note(e.message, true));
    };
    $('stop').onclick = () => { api('/stop', {}).then(() => watchRun()).catch(e => note(e.message, true)); };

    function startEditing(k) {
        token = k;
        api('/bundle').then(b => { load(b); if (!location.hash) location.hash = firstView(); watchRun(); })
            .catch(e => { $('err').textContent = e.message; });
        // a change of the files on disk shows in the graph
        setInterval(() => {
            if (busy || !EDIT || document.hidden) return;
            api('/version').then(v => {
                if (v.version != EDIT.version && !busy) return api('/bundle').then(b => { reload(b); note('The files changed on disk: read again.'); });
            }).catch(() => note('The server does not answer.', true));
        }, 2000);
    }
    // the graph block when there is one
    const firstView = () => {
        const gs = (M.G.graphs || []).filter(gvIsBlock), g = gs.find(x => x.main) || gs[0];
        return g ? '#graph/' + encodeURIComponent(g.name) : '#processes';
    };
    function note(text, bad) {
        const m = $('msg');
        m.textContent = text;
        m.className = bad ? 'bad' : '';
        clearTimeout(note.t);
        if (!bad) note.t = setTimeout(() => { m.textContent = ''; }, 5000);
    }
    function editBanner() {
        return EDIT.error ? `<div class="ed bad"><p><b>The program does not compile as it is</b>, so the graph is the last one that did, and editing waits until it compiles again:</p><pre>${gvEsc(EDIT.error)}</pre></div>` : '';
    }
    let saving = null;
    function saveLayout() {
        clearTimeout(saving);
        saving = setTimeout(() => {
            api('/layout', {views: layout}).then(r => { EDIT.version = r.version; D.layout = {alang_layout: 1, views: JSON.parse(JSON.stringify(layout))}; })
                .catch(e => note('The layout was not saved: ' + e.message, true));
        }, 400);
    }

    // A node of a graph block, so that it keeps its place when the block
    // is written again: its function, its text and its edges.
    const sigs = (g) => {
        const out = new Map(), nth = new Map();
        const en = id => { const c = M.chan.get(id); return c && c.name ? c.name : '~'; };
        for (const n of g.nodes) {
            nth.set(n.fn, (nth.get(n.fn) || 0) + 1);
            out.set(g.name + '/' + n.fn + '#' + nth.get(n.fn),
                [n.fn, n.host || '', n.copies || '', n.args || '', (n.reads || []).map(en).join(','), (n.writes || []).map(en).join(',')].join('|'));
        }
        return out;
    };
    // After an edit: the bundle, the positions of the nodes that stayed,
    // and new nodes where the edit was made. Once a card of a graph block
    // was moved by hand, all its cards keep their places.
    function reload(b, at) {
        const old = new Map(), cur = new Map();
        for (const g of (M && M.G.graphs) || []) if (gvIsBlock(g)) old.set(g.name, sigs(g));
        if (S) for (const n of S.nodes) cur.set(n.id, [Math.round(n.x), Math.round(n.y)]);
        const was_ = S && S.id;
        load(b, true);
        for (const g of M.G.graphs || []) {
            if (!gvIsBlock(g) || !old.has(g.name)) continue;
            const id_ = 'graph:' + g.name, v = layout[id_];
            if (!v || !Object.keys(v).length) continue;   // all of it laid out as it comes
            const here = was_ == id_, was = old.get(g.name), now = sigs(g), pos = {}, used = new Set(), left = [];
            const put = (id, from) => {
                const p = here && cur.has(from) ? cur.get(from) : v[from];
                if (p) pos[id] = p;
                used.add(from);
            };
            // the same node: the same function, arguments and edges, else
            // the same name in the block
            for (const [id, sg] of now) {
                let from = was.get(id) == sg ? id : null;
                if (!from) for (const [o, os] of was) if (os == sg && !used.has(o) && !now.has(o)) { from = o; break; }
                if (from && !used.has(from)) put(id, from); else left.push(id);
            }
            for (const id of left) {
                if (was.has(id) && !used.has(id)) put(id, id);
                else if (at && here) pos[id] = [Math.max(0, Math.round(at.x)), Math.max(12, Math.round(at.y))];
            }
            for (const n of S.groups || []) if (v[n.id]) pos[n.id] = v[n.id];
            layout[id_] = pos;
            if (S.id == id_) { gvApply(S, pos); draw(); }
            saveLayout();
        }
    }
    async function send(edits, what, at) {
        if (busy) return;
        if (!edits.length) { note('Nothing to change.'); return; }
        busy = true;
        note('Compiling…');
        try {
            const r = await api('/edit', {version: EDIT.version, edits});
            if (r.ok) { reload(r.bundle, at); note(what); }
            else {
                if (r.bundle && r.bundle.edit.version != EDIT.version) reload(r.bundle);
                note('Not changed: ' + r.error, true);
                showError(r.error);
            }
        } catch (e) { note(e.message, true); }
        busy = false;
    }
    let form = null;   // the form sent last
    function showError(t) {
        const m = (form && form.isConnected ? form : info).querySelector('.msg');
        if (m) { m.textContent = t; m.className = 'msg bad'; }
    }
    $('undo').onclick = $('redo').onclick = async ev => {
        if (busy) return;
        busy = true;
        const u = ev.currentTarget.id;
        try {
            const r = await api('/' + u, {});
            if (r.ok) { reload(r.bundle); note(u == 'undo' ? 'Undone.' : 'Done again.'); }
            else note(r.error, true);
        } catch (e) { note(e.message, true); }
        busy = false;
    };

    // --- the forms ---

    const graphOf = name => (M.G.graphs || []).find(x => x.name == name && gvIsBlock(x) && x.at);
    const edgeName = (g, id) => {
        const c = M.chan.get(id);
        if (c && c.name) return c.name;
        const w = g.nodes.filter(n => (n.writes || []).includes(id)).map(n => n.fn);
        const r = g.nodes.filter(n => (n.reads || []).includes(id)).map(n => n.fn);
        return w.join(', ') + ' → ' + r.join(', ');
    };
    const edgeOpts = (g, type, cur, none) => (none ? '<option value="">none</option>' : '') +
        g.edges.filter(id => type == null || (M.chan.get(id).type || 'i64') == type)
            .map(id => `<option value="${id}"${id == cur ? ' selected' : ''}>${gvEsc(edgeName(g, id))} (${gvEsc(M.chan.get(id).type || 'i64')})</option>`).join('');
    // the functions that can be a node: the coroutines, and the functions
    // of one value in the file of the graph (a name with a dot is a
    // function that the compiler wrote, of a graph or of a route)
    // (with spawn, what it can start: wantSpawn of its spawn ports)
    const nodeFns = (g, want, wantSpawn) => [...M.fn.values()].filter(F => {
        if (F.name.includes('.') || gvInLibGraph(M, F) || M.graph.has(F.name)) return false;
        if (F.kind != 'coro' && !(F.kind == 'fn' && F.file == g.file && F.params.length == 1)) return false;
        const P = gvPorts(M, F.name, g), Q = wantSpawn && gvSpawnPorts(M, F.name);
        return (P && (!want || want(P))) || (Q && wantSpawn(Q));
    }).map(F => F.name).sort();
    // the other things that can be one: the graphs with parameters, the
    // routes, and the parts of the library whose names the program has
    // not taken
    const nodeOthers = (g, want, wantSpawn) => {
        const ok = n => {
            if (M.fn.has(n) && !M.graph.has(n)) return false;
            const P = gvPorts(M, n, g), Q = wantSpawn && gvSpawnPorts(M, n);
            return (P && (!want || want(P))) || (Q && wantSpawn(Q));
        };
        const gs = (M.G.graphs || []).filter(x => x.name != g.name && (x.params || []).length).map(x => x.name).filter(ok);
        const rs = (M.G.routes || []).map(r => r.name).filter(n => !M.graph.has(n)).filter(ok);
        const ps = Object.keys(GV_PARTS).filter(n => !M.graph.has(n) && !M.route.has(n)).filter(ok);
        return {graphs: gs, routes: rs, parts: ps};
    };
    const field = (label, name, value, ph) => `<label>${label}<input name="${name}" value="${gvEsc(value || '')}" placeholder="${gvEsc(ph || '')}" autocomplete="off"></label>`;
    // spawn: a new one for every value of the edge it reads, at most
    // [COPIES] at once; a node that is there keeps what it is
    const placeFields = (p, fixed) => field('Host', 'host', p.host, 'here') +
        `<label class="ck"><input type="checkbox" name="group"${p.group ? ' checked' : ''}> on a group of hosts (@HOST[]/)</label>` +
        (fixed ? (p.spawn ? '<p class="none">spawn: a new one for every value of the edge it reads</p>' : '')
            : `<label class="ck"><input type="checkbox" name="spawn"${p.spawn ? ' checked' : ''}> spawn: a new one for every value</label>`) +
        field(p.spawn ? 'At most at once' : 'Copies', 'copies', p.copies, p.spawn ? 'no limit' : '1') + field('Arguments', 'args', p.args, 'none');
    // those of the file of the graph first
    const fnSelect = (g, want, cur, wantSpawn) => {
        const l = nodeFns(g, want, wantSpawn), here = l.filter(n => M.fn.get(n).file == g.file), other = l.filter(n => M.fn.get(n).file != g.file);
        const o = nodeOthers(g, want, wantSpawn);
        const opt = n => `<option${n == cur ? ' selected' : ''}>${gvEsc(n)}</option>`;
        const grp = (label, ns) => ns.length ? `<optgroup label="${label}">${ns.map(opt).join('')}</optgroup>` : '';
        return `<label>Function<select name="fn">` + here.map(opt).join('') +
            `<option value="">a new coroutine…</option>` +
            grp('from other files', other) + grp('graphs', o.graphs) + grp('routes', o.routes) + grp('parts of the library', o.parts) +
            `</select></label><p class="none hint"></p>` + field('Its name', 'newfn', '', 'a new coroutine');
    };

    function editPanel() {
        if (!S) return '';
        let h = '';
        const kind = S.id.split(':')[0];
        if (kind == 'graph') {
            const g = graphOf(S.name);
            if (!g) return '';
            const n = sel && sel[0] != '#' ? S.nodes.find(x => x.id == sel) : null;
            const e = sel && sel[0] == '#' ? S.edges[+sel.slice(1)] : null;
            if (!sel && picked.size) h = extractForm(g);
            else if (n && n.gnode != null) h = nodeForm(g, n.gnode);
            else if (n && n.port != null) h = edgeForm(g, n.chan);
            else if (e && e.sel && e.sel.chan != null) h = edgeForm(g, e.sel.chan);
            else if (!sel) h = addForm(g);
        } else {
            const c = sel && sel[0] == '#' ? S.edges[+sel.slice(1)] : null;
            const n = sel && sel[0] != '#' ? S.nodes.find(x => x.id == sel) : null;
            const id = c && c.sel && c.sel.chan != null ? c.sel.chan : n && n.chan != null ? n.chan : null;
            if (id != null && gvChanMakers(M, id).length) h = capForm(id);
        }
        return h ? '<hr>' + h : '';
    }
    function nodeForm(g, i) {
        const GD = gvEditDoc(D, M, g), N = GD.nodes[i], p = gvNodeParts(GD.b, N);
        const P = (N.spawn ? gvSpawnPorts(M, N.fn) : gvPorts(M, N.fn, g)) || {};
        const port = (side, l, names) => l.map((id, k) => `<label>${side} ${gvEsc(names ? names[k] : side == 'reads' ? 'its value' : 'its result')}<select name="${side[0]}${k}">${edgeOpts(g, M.chan.get(id).type || 'i64', id)}</select></label>`).join('');
        return `<form class="ed" data-op="node" data-i="${i}"><p class="kd">edit the node</p>` + placeFields(p, true) +
            port('reads', N.reads, P.inNames) + port('writes', N.writes, P.outNames) +
            `<div class="row"><button type="submit">Apply</button><button type="button" data-act="remove">Remove the node</button></div><p class="msg"></p></form>`;
    }
    function edgeForm(g, id) {
        const c = M.chan.get(id), type = c.type || 'i64';
        const GD = gvEditDoc(D, M, g), E = GD.edges.get(id);
        const size = E.at.size ? gvCut(GD.b, E.at.size[0], E.at.size[1]) : '8';
        // the types to choose from: the number types, and what the edges
        // of the program and the functions in the file of the graph carry
        const seen = [];
        for (const x of M.chan.values()) if (x.via == 'edge' && x.type) seen.push(x.type);
        for (const F of M.fn.values()) {
            if (F.file != g.file) continue;
            for (const q of (F.params || []).concat(F.results || [])) if (q.type && gvChanType(q.type) == null && gvIsType(q.type)) seen.push(q.type);
        }
        const types = [...new Set(GV_TYPES.concat(seen.sort()))];
        const fits = P => (P.ins.length == 1 || P.each) && !P.manyIn && (P.outs.length == 1 || P.one) && (P.ins[0] == null || P.ins[0] == type);
        return `<form class="ed" data-op="edge" data-e="${id}"><p class="kd">edit the edge</p>` +
            (E.param ? `<p class="none">A parameter of the graph, which it ${E.way == 'out' ? 'writes' : 'reads'}: it has the type and the capacity of the edge that the graph is given.</p>` + field('Name', 'name', c.name, '')
                : field('Name', 'name', c.name, 'none: between two nodes') +
                `<label>Type<input name="type" value="${gvEsc(type)}" list="gv-types" autocomplete="off"></label>` +
                `<datalist id="gv-types">${types.map(t => `<option value="${gvEsc(t)}">`).join('')}</datalist>` +
                field('Capacity', 'cap', size, '8')) +
            `<div class="row"><button type="submit">Apply</button></div><p class="msg"></p></form>` +
            `<form class="ed" data-op="insert" data-e="${id}"><p class="kd">insert a node on the edge</p>` +
            fnSelect(g, fits, null, Q => Q.outs.length == 1 && Q.ins[0] == type) + placeFields({}) +
            `<div class="row"><button type="submit">Insert</button></div><p class="msg"></p></form>`;
    }
    function addForm(g) {
        return `<form class="ed" data-op="add"><p class="kd">add a node</p><p class="none">It reads and writes edges that are there; to put a node between two others, click the edge. Shift and a click choose nodes to move into a new graph.</p>` +
            fnSelect(g, null, null, () => true) + '<div class="ports"></div>' + placeFields({}) +
            `<div class="row"><button type="submit">Add</button></div><p class="msg"></p></form>`;
    }
    function extractForm(g) {
        const ns = S.nodes.filter(n => picked.has(n.id) && n.gnode != null);
        return `<form class="ed" data-op="extract"><p class="kd">move ${ns.length == 1 ? 'the node' : 'the ' + ns.length + ' nodes'} into a new graph</p>` +
            `<p class="none">The new graph takes their place as one node of ${gvEsc(g.name)}. The edges that only they use go with them, and the edges to the other nodes become its parameters. Shift and a click choose more nodes.</p>` +
            field('Name of the graph', 'name', '', 'a new graph') +
            `<div class="row"><button type="submit">Move</button></div><p class="msg"></p></form>`;
    }
    function capForm(id) {
        const ms = gvChanMakers(M, id);
        return `<form class="ed" data-op="cap" data-c="${id}"><p class="kd">edit the channel</p>` +
            ms.map((m, k) => field('Capacity' + (ms.length > 1 ? ' in ' + gvEsc(m.fn) + ', line ' + m.s.line : ''), 'cap' + k,
                gvCut(gvBytes(D, m.file), m.s.cap_at[0], m.s.cap_at[1]), '') +
                `<p class="none">made in ${gvEsc(m.fn)}, ${gvEsc(m.file)}:${m.s.line}</p>`).join('') +
            `<div class="row"><button type="submit">Apply</button></div><p class="msg"></p></form>`;
    }
    // The ports of the function chosen in the form to add a node, and
    // what a part of the library is, in both forms.
    function fillPorts() {
        for (const x of info.querySelectorAll('form.ed')) {
            if (!x.elements.fn || !x.elements.newfn) continue;
            const fn = x.elements.fn.value, P = GV_PARTS[fn] && !M.fn.has(fn) && !M.graph.has(fn) && !M.route.has(fn) ? GV_PARTS[fn] : null;
            x.elements.newfn.parentNode.hidden = fn != '';
            const O = !P && (!M.fn.has(fn) || M.graph.has(fn)) ? gvOtherPorts(M, fn) : null;
            let hint = '', ph = 'none';
            if (P) {
                hint = fn + (P.args ? '(' + P.args + ')' : '') + ': ' + P.says + '.' + (P.args ? ' Its arguments: ' + P.args + '.' : '');
                ph = P.args || 'none';
            } else if (O && O.kind == 'graph') {
                const as = O.args.map(a => a.name + ': ' + a.type).join(', ');
                hint = 'The graph ' + fn + (O.inNames.length ? ' reads ' + O.inNames.join(', ') : ' reads no edge') +
                    (O.outNames.length ? ' and writes ' + O.outNames.join(', ') : ' and writes no edge') + '.' + (as ? ' Its arguments: ' + as + '.' : '');
                ph = as || 'none';
            } else if (O && O.kind == 'route') {
                hint = 'The route ' + fn + ' gives each value to one of ' + O.outNames.join(', ') + '. It writes one edge for all of them, or an edge for each.';
            }
            x.querySelector('.hint').textContent = hint;
            if (x.elements.args) x.elements.args.placeholder = ph;
        }
        const f = info.querySelector('form[data-op="add"]');
        if (!f) return;
        const g = graphOf(S.name), fn = f.elements.fn.value, box = f.querySelector('.ports');
        const one = (name, label, t, none) => `<label>${gvEsc(label)}<select name="${name}">${edgeOpts(g, t, null, none)}</select></label>`;
        if (fn == '') {
            box.innerHTML = one('r0', 'reads', null, true) + one('w0', 'writes', null, true);
            return;
        }
        const sp = f.elements.spawn && f.elements.spawn.checked;
        const P = sp ? gvSpawnPorts(M, fn) : gvPorts(M, fn, g);
        if (!P) {
            box.innerHTML = `<p class="none">${gvEsc(fn)} ${sp ? 'cannot be started by spawn' : 'is no node: check spawn'}.</p>`;
            return;
        }
        let h = '';
        if (P.manyIn) for (let k = 0; k < 4; k++) h += one('r' + k, k ? 'and reads' : 'reads', null, k > 0);
        else if (P.each) h += one('r0', 'reads (one value yielded for each)', null, true);
        else P.ins.forEach((t, k) => { h += one('r' + k, 'reads ' + (P.inNames ? P.inNames[k] : 'its value'), t, false); });
        if (P.manyOut) for (let k = 0; k < 4; k++) h += one('w' + k, k ? 'and writes' : 'writes', null, k > 0);
        else P.outs.forEach((t, k) => { h += one('w' + k, 'writes ' + (P.outNames ? P.outNames[k] : 'its result'), t, !!P.one && k > 0); });
        box.innerHTML = h + (P.args.length ? `<p class="none">arguments: ${gvEsc(P.args.map(a => a.name + ': ' + a.type).join(', '))}</p>` : '');
    }
    info.addEventListener('change', ev => {
        const f = ev.target.closest('form.ed');
        if (!f) return;
        if (ev.target.name == 'fn' || ev.target.name == 'spawn') fillPorts();
        if (ev.target.name == 'spawn' && f.elements.copies) {
            f.elements.copies.parentNode.firstChild.textContent = ev.target.checked ? 'At most at once' : 'Copies';
            f.elements.copies.placeholder = ev.target.checked ? 'no limit' : '1';
        }
    });
    const val = (f, n) => f.elements[n] ? f.elements[n].value.trim() : '';
    const ports = (f, l) => l.map((x, k) => f.elements[l.side + k] ? +f.elements[l.side + k].value : x);
    info.addEventListener('click', ev => {
        const b = ev.target.closest('button[data-act="remove"]');
        if (!b) return;
        const f = b.closest('form.ed'), g = graphOf(S.name);
        form = f;
        try {
            const GD = gvEditDoc(D, M, g), i = +f.dataset.i, r = gvEdRemove(GD, i);
            if (r.more.length && !confirm('Removing ' + GD.nodes[i].fn + ' also removes what only lives through it: the nodes ' +
                r.more.join(', ') + (r.edges.length ? ' and the edges ' + r.edges.join(', ') : '') + '. Remove them all?')) return;
            sel = null;
            send(r.edits, 'Removed ' + GD.nodes[i].fn + (r.more.length ? ' and ' + r.more.length + ' more' : '') + '.');
        } catch (e) { showError(e.message); }
    });
    info.addEventListener('submit', ev => {
        const f = ev.target.closest('form.ed');
        if (!f) return;
        ev.preventDefault();
        form = f;
        if (!EDIT || EDIT.error) { showError('The program has to compile first.'); return; }
        const g = S && graphOf(S.name);
        const place = () => ({host: val(f, 'host'), group: f.elements.group && f.elements.group.checked,
            spawn: f.elements.spawn ? f.elements.spawn.checked : null, copies: val(f, 'copies'), args: val(f, 'args')});
        const fnOf = () => val(f, 'fn') ? {fn: val(f, 'fn')} : {fn: val(f, 'newfn'), stub: true};
        let at = null;
        if (sel && sel[0] == '#') {
            const lb = svg.querySelector(`.lb[data-e="${sel.slice(1)}"] rect`);
            if (lb) at = {x: +lb.getAttribute('x'), y: +lb.getAttribute('y') + 30};
        } else if (S) at = {x: 40, y: Math.max(60, ...S.nodes.map(n => n.y + n.h + 40))};
        try {
            const op = f.dataset.op;
            if (op == 'cap') {
                const id = +f.dataset.c, ms = gvChanMakers(M, id), edits = [];
                ms.forEach((m, k) => { edits.push(...gvEdCap(D, M, id, val(f, 'cap' + k), k)); });
                return send(gvEdits(edits), 'Changed the capacity.');
            }
            const GD = gvEditDoc(D, M, g);
            if (op == 'node') {
                const i = +f.dataset.i, N = GD.nodes[i];
                const r = Object.assign([], N.reads, {side: 'r'}), w = Object.assign([], N.writes, {side: 'w'});
                return send(gvEdNode(GD, i, Object.assign(place(), {reads: ports(f, r), writes: ports(f, w)})), 'Changed ' + N.fn + '.');
            }
            if (op == 'edge') {
                const id = +f.dataset.e, E = GD.edges.get(id), name = val(f, 'name');
                return send(gvEdEdge(GD, id, {name: name || (E.anon ? null : E.name),
                    type: f.elements.type ? val(f, 'type') : null, cap: f.elements.cap ? val(f, 'cap') : null}), 'Changed the edge.');
            }
            if (op == 'extract') {
                const ns = S.nodes.filter(n => picked.has(n.id) && n.gnode != null), name = val(f, 'name');
                const edits = gvEdExtract(GD, ns.map(n => n.gnode), name);
                at = {x: Math.min(...ns.map(n => n.x)), y: Math.min(...ns.map(n => n.y))};
                picked.clear();
                return send(edits, 'Moved ' + (ns.length == 1 ? 'the node' : ns.length + ' nodes') + ' into the graph ' + name + '.', at);
            }
            if (op == 'insert') {
                const p = Object.assign(place(), fnOf());
                return send(gvEdInsert(GD, +f.dataset.e, p), 'Inserted ' + p.fn + '.', at);
            }
            if (op == 'add') {
                const p = Object.assign(place(), fnOf());
                const pick = side => [...f.querySelectorAll(`select[name^="${side}"]`)].map(x => x.value).filter(x => x !== '').map(Number);
                return send(gvEdAdd(GD, p, pick('r'), pick('w')), 'Added ' + p.fn + '.', at);
            }
        } catch (e) { showError(e.message); }
    });

    const t = ($('gv-data').textContent || '').trim();
    if (t && t != 'null') {
        try {
            const d = JSON.parse(t);
            if (d.edit && d.edit.load) startEditing(d.edit.token);
            else load(d);
        } catch (e) { $('err').textContent = e.message; }
    }
}

if (typeof document !== 'undefined' && document.getElementById('gv-data')) gvStart();
