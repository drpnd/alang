// Tests of the scenes of graphview.js, in deno:
//   deno run --allow-read tools/graphview/test.js DIR
// DIR holds the graphs (parser --emit-graph) of gemma4_fast, mandel,
// channel_coro_pipeline, pipeline, route_firewall, graph_records,
// graph_nest_test and graph_yields as NAME.json, and any other graphs: of
// every one, every view is built and drawn.

const here = new URL('.', import.meta.url).pathname;
const api = new Function(Deno.readTextFileSync(here + 'graphview.js') +
    '\nreturn {gvModel, gvProcessScene, gvFunctionScene, gvGraphScene, gvRouteScene,' +
    ' gvApply, gvBounds, gvRender, gvSharedGlobals, gvPorts, gvInLibGraph, gvSpawnPorts,' +
    ' gvLiveOf, gvLiveApply, gvLiveText, gvRate, gvColumns, gvWaitApply, gvRepeatApply, gvProof, gvCheckCard};')();
const dir = Deno.args[0];
let fails = 0, checks = 0;
const expect = (what, ok) => {
    checks++;
    if (!ok) { fails++; console.log('FAIL: ' + what); }
};
const read = name => JSON.parse(Deno.readTextFileSync(dir + '/' + name));
const edge = (S, f, t, k) => S.edges.find(e => e.f == f && e.t == t && (!k || e.k == k));

// Every view of every graph is built and drawn, and every box holds its
// cards.
for (const ent of Deno.readDirSync(dir)) {
    if (!ent.name.endsWith('.json')) continue;
    const G = read(ent.name), M = api.gvModel(G);
    const scenes = [api.gvProcessScene(M, {calls: true, globals: true}),
        api.gvProcessScene(M, {calls: false, globals: true})];
    for (const F of M.fn.values()) scenes.push(api.gvFunctionScene(M, F.name));
    for (const g of G.graphs) scenes.push(api.gvGraphScene(M, g));
    for (const r of G.routes) scenes.push(api.gvRouteScene(M, r));
    let bad = '';
    for (const S of scenes) {
        const R = api.gvBounds(S), out = api.gvRender(S, R, null);
        const ids = new Set(S.nodes.map(n => n.id));
        if (ids.size != S.nodes.length) bad = bad || S.id + ': two cards with one id';
        for (const e of S.edges)
            if (!R.get(e.f) || !R.get(e.t)) bad = bad || `${S.id}: an edge ${e.f} > ${e.t} with no end`;
        for (const n of S.nodes)
            if (!(n.w > 0 && n.h > 0 && isFinite(n.x) && isFinite(n.y))) bad = bad || `${S.id}: card ${n.id} at ${n.x}, ${n.y}`;
        for (const g of S.groups) {
            const b = R.get(g.id);
            if (!b) continue;
            for (const m of g.members) {
                const r = R.get(m);
                if (r && (r.x < b.x || r.y < b.y || r.x + r.w > b.x + b.w || r.y + r.h > b.y + b.h))
                    bad = bad || `${S.id}: ${m} outside ${g.id}`;
            }
        }
        if (!(out.w > 0 && out.h > 0) || out.svg.includes('NaN') || out.svg.includes('undefined'))
            bad = bad || S.id + ': a drawing with NaN or undefined';
    }
    expect(`${ent.name}: ${scenes.length} views${bad ? ': ' + bad : ''}`, !bad);
}

// The server of Gemma 4, a graph (srv_graph), as view 1 of
// docs/design/26-graph-editor.md draws it: the processes, and the graph.
{
    const G = read('gemma4_fast.json'), M = api.gvModel(G);
    const P = Object.fromEntries(M.procs.map(p => [p.id, p]));
    expect('processes: main, srv_listen, srv_conn, srv_model, srv_clock, srv_ticks, team_worker in this order',
        M.procs.map(p => p.id).join(' ') == 'main srv_listen srv_conn srv_model srv_clock srv_ticks team_worker',
        M.procs.map(p => p.id).join(' '));
    expect('srv_conn: a coroutine of many instances (spawn)',
        P.srv_conn && P.srv_conn.kind == 'coro' && P.srv_conn.many && !P.srv_conn.hot);
    expect('srv_listen: one for each host (copies)', P.srv_listen && P.srv_listen.many);
    expect('srv_model: one coroutine that many send to', P.srv_model && !P.srv_model.many && P.srv_model.hot);
    expect('team_worker: threads', P.team_worker && P.team_worker.kind == 'thread' && P.team_worker.many);
    expect('no coroutine of lib/graph.al is a process', !M.procs.some(p => /^graph_/.test(p.id)));
    expect('srv_conn shows srv_route and srv_chat',
        P.srv_conn && P.srv_conn.shown.has('srv_route') && P.srv_conn.shown.has('srv_chat'));
    const S = api.gvProcessScene(M, {calls: true, globals: true});
    const jobs = edge(S, 'srv_conn/srv_chat', 'srv_model/srv_model', 'chan');
    expect('a channel from srv_chat to srv_model: chan(256) jobs, the edge of the graph', jobs && jobs.lb == 'chan(256) jobs');
    const news = edge(S, 'srv_model/srv_notify', 'srv_conn/srv_conn', 'chan');
    expect('a channel from srv_notify to srv_conn: chan(1) .news', news && news.lb == 'chan(1) .news');
    expect('the graph starts srv_conn ×N and srv_model',
        (edge(S, 'main/srv_graph.graph', 'p:srv_conn', 'spawn') || {}).lb == 'node ×N'
        && (edge(S, 'main/srv_graph.graph', 'p:srv_model', 'spawn') || {}).lb == 'node');
    expect('no channel card of lib/graph.al', !S.nodes.some(n => n.chan != null && n.k == 'chan'));
    expect('team_start starts team_worker threads', (edge(S, 'main/team_start', 'p:team_worker', 'spawn') || {}).lb == 'thread ×N');
    expect('job_run wakes team_worker', (edge(S, 'srv_model/job_run', 'team_worker/team_worker', 'spawn') || {}).lb == 'wake g_team');
    expect('srv_serve starts the thread srv_ticks, the clock of srv_clock',
        (edge(S, 'main/srv_serve', 'p:srv_ticks', 'spawn') || {}).lb == 'thread' && edge(S, 'main/srv_graph.graph', 'p:srv_clock', 'spawn'));
    // (of the server: g_srv_*; of the engine, between the thread that runs
    // a job and the team's: the matrices, which the first writes before a
    // job, the scores and choices of an index of positions, which one
    // writes and the other reads in turns, the fade and beta of the
    // heads of linear attention, written before the job that reads them,
    // and the position of the first row of the caches with a window,
    // which moves before a block's jobs)
    expect('shared globals: g_srv_conns, g_srv_slots and g_srv_waiting, and the engine\'s g_mats, g_iscore, g_isel, g_iseln, g_lgb and g_ring_base',
        api.gvSharedGlobals(M).map(g => g.name).sort().join(' ')
        == 'g_iscore g_isel g_iseln g_lgb g_mats g_ring_base g_srv_conns g_srv_slots g_srv_waiting');
    // the graph: listeners, a connection for every one that comes, the model
    const g = G.graphs.find(x => x.name == 'srv_graph'), T = g && api.gvGraphScene(M, g);
    const card = t => T.nodes.find(n => n.t == t);
    expect('srv_graph: srv_listen ×nhosts yields, spawn srv_conn, srv_model, srv_clock',
        T && T.nodes.map(n => n.t + ':' + n.tag + ':' + !!n.many).join(' ')
        == 'srv_listen:yields:true spawn srv_conn:spawn:true srv_model:node:false srv_clock:node:false');
    expect('srv_graph: came from srv_listen to spawn srv_conn, jobs from it to srv_model',
        T && (edge(T, card('srv_listen').id, card('spawn srv_conn').id, 'chan') || {}).lb == 'came: *SrvPeer (16)'
        && (edge(T, card('spawn srv_conn').id, card('srv_model').id, 'chan') || {}).lb == 'jobs: *SrvJob (256)');
    const C = api.gvProcessScene(M, {calls: false});
    expect('one card a process', C.nodes.filter(n => !n.chan).length == M.procs.length && C.id == 'processes');
    expect('one card a process: the channel from srv_conn to srv_model',
        edge(C, 'srv_conn/srv_conn', 'srv_model/srv_model', 'chan'));

    // The calls of srv_model: the loop over the edge jobs, the parameter
    // jobs to its receive, srv_sample opens its calls.
    const F = api.gvFunctionScene(M, 'srv_model');
    const recv = F.nodes.find(n => n.step && n.step.op == 'recv');
    const prefix = F.nodes.find(n => n.t == 'srv_prefix');
    expect('srv_model: a receive in the loop over jobs', recv && F.groups.some(g => g.k == 'loop' && g.l == 'for each in jobs' && g.members.includes(recv.id)));
    const j = recv && edge(F, F.nodes[0].id, recv.id, 'data');
    expect('srv_model: jobs from the parameter to the receive, drawn', j && j.lb == 'jobs' && j.near);
    expect('srv_model: srv_sample opens srv_sample', (F.nodes.find(n => n.t == 'srv_sample') || {}).go == 'srv_sample');
    expect('srv_model: a card of its params',
        F.nodes[0].head && F.nodes[0].l[0] == 'jobs: chan<*SrvJob>');
    // A layout moves a card; its box follows.
    const id = prefix.id;
    api.gvApply(F, {[id]: [900, 2000]});
    const R = api.gvBounds(F), box = F.groups.find(g => g.members.includes(id));
    expect('a layout moves a card', prefix.x == 900 && prefix.y == 2000);
    expect('its box follows', !box || (R.get(box.id).x + R.get(box.id).w >= 900 + prefix.w));
}

// A graph block: its nodes on their hosts and the channels between them.
{
    const G = read('mandel.json'), M = api.gvModel(G);
    const S = api.gvGraphScene(M, G.graphs[0]);
    expect('mandel: three nodes', S.nodes.map(n => n.t).join(' ') == 'view compute draw');
    expect('mandel: compute on a group of workers, stacked', S.nodes[1].tag == '@workers' && S.nodes[1].many);
    expect('mandel: jobs from view to compute', (edge(S, S.nodes[0].id, S.nodes[1].id, 'chan') || {}).lb == 'jobs: msg (16)');
    expect('mandel: tiles from compute to draw', (edge(S, S.nodes[1].id, S.nodes[2].id, 'chan') || {}).lb == 'tiles: msg (16)');
    expect('mandel: left to right', S.nodes[0].x < S.nodes[1].x && S.nodes[1].x < S.nodes[2].x);
    const P = api.gvProcessScene(M, {calls: true});
    expect('mandel: the channel jobs from the coroutine view to compute',
        edge(P, 'view/view', 'compute/compute', 'chan'));
}

// Coroutines that main makes and resumes; parts of the library; routes.
{
    const M = api.gvModel(read('channel_coro_pipeline.json'));
    expect('channel_coro_pipeline: main, generator, doubler', M.procs.map(p => p.id).join(' ') == 'main generator doubler');
    const S = api.gvProcessScene(M, {calls: true});
    expect('channel_coro_pipeline: main resumes generator', (edge(S, 'main/main', 'p:generator', 'spawn') || {}).lb != null
        && S.edges.some(e => e.f == 'main/main' && e.t == 'p:generator' && e.lb == 'resume'));
    const G = read('pipeline.json'), N = api.gvModel(G), T = api.gvGraphScene(N, G.graphs[0]);
    expect('pipeline: source, double, sink', T.nodes.map(n => n.t).join(' ') == 'source double sink');
    expect('pipeline: the parts are cards of their own kind, with their place',
        T.nodes.map(n => n.k + ':' + n.tag).join(' ') == 'part:part fn:node part:part' && T.nodes[0].l[0] == '"stdin"');
    expect('pipeline: double opens the function', T.nodes[1].go == 'double' && !T.nodes[0].go);
    const H = read('route_firewall.json'), Q = api.gvModel(H), U = api.gvRouteScene(Q, H.routes[0]);
    expect('route_firewall: Firewall to five handlers', U.nodes.length == 6 && U.edges.map(e => e.lb).join('|')
        == 'pkt == 80|pkt == 443|pkt == 53|pkt == 22|otherwise');
    const V = api.gvFunctionScene(Q, 'main');
    expect('route_firewall: main calls the route Firewall', V.nodes.some(n => n.goRoute == 'Firewall'));
}

// Graphs with parameters: the edges that are parameters stand at the two
// ends, and a node that is a graph opens that graph.
{
    const G = read('graph_nest_test.json'), M = api.gvModel(G);
    const by = Object.fromEntries(G.graphs.map(g => [g.name, api.gvGraphScene(M, g)]));
    const S = by.stage, card = t => S.nodes.find(n => n.t == t);
    expect('stage: the cards square and scale, and the ports from and to',
        S.nodes.map(n => n.t + ':' + n.k).join(' ') == 'square:fn scale:coro from:port to:port');
    expect('stage: from is read (in), to is written (out), of i64',
        card('from').tag == 'in' && card('to').tag == 'out' && card('from').l[0] == 'i64');
    expect('stage: from > square > mid > scale > to',
        (edge(S, card('from').id, card('square').id, 'chan') || {}).lb == 'from: i64'
        && (edge(S, card('square').id, card('scale').id, 'chan') || {}).lb == 'mid: i64 (size)'
        && (edge(S, card('scale').id, card('to').id, 'chan') || {}).lb == 'to: i64');
    expect('stage: left to right, the port that is written last',
        card('from').x < card('square').x && card('square').x < card('scale').x && card('scale').x < card('to').x);
    const F = by.feed, st = F.nodes.find(n => n.t == 'stage');
    expect('feed: the node stage is a graph and opens it', st && st.k == 'graphn' && st.goGraph == 'stage' && st.tag == 'graph');
    const N = by.nest;
    expect('nest: four nodes that are graphs, no ports',
        N.nodes.map(n => n.k).join(' ') == 'graphn graphn graphn graphn' && N.nodes[0].tag == '@left' && N.nodes[1].many);
    expect('a picked card is drawn so', api.gvRender(S, api.gvBounds(S), null, new Set([card('scale').id])).svg.includes(' pk'));
    const P = n => { const x = api.gvPorts(M, n, G.graphs[0]); return x && x.kind + ' ' + x.ins.join(',') + '>' + x.outs.join(',') + '/' + x.args.length; };
    expect('the ports of the graph stage: one in, one out, one argument', P('stage') == 'graph i64>i64/1', P('stage'));
    expect('the ports of the graph report: two in', P('report') == 'graph i64,i64>/0', P('report'));
}

// A route of the program and parts with structs on their edges.
{
    const G = read('graph_records.json'), M = api.gvModel(G), S = api.gvGraphScene(M, G.graphs[0]);
    const card = t => S.nodes.find(n => n.t == t);
    expect('graph_records: the route price is a card that opens the route',
        card('price') && card('price').k == 'route' && card('price').goRoute == 'price');
    expect('graph_records: reduce(add, ...) opens add', card('reduce') && card('reduce').go == 'add');
    expect('graph_records: the edge from orders to filter carries Order',
        (edge(S, card('orders').id, card('filter').id, 'chan') || {}).lb == ': Order (8)');
    const x = api.gvPorts(M, 'price', G.graphs[0]);
    expect('the ports of the route price: a Line in, an f64 from each arm, or one edge',
        x && x.kind == 'route' && x.ins.join() == 'Line' && x.outs.join() == 'f64,f64' && x.one);
    const m = api.gvPorts(M, 'merge', G.graphs[0]), f = api.gvPorts(M, 'filter', G.graphs[0]);
    expect('the ports of merge: one edge or more in, one out, of one type', m && m.kind == 'part' && m.manyIn && !m.manyOut && m.same);
    expect('the ports of filter: one in, one out, needs F', f && f.ins.length == 1 && f.outs.length == 1 && f.needs == 'F');
    // with the sources, the cards have the arguments as written: the
    // closure and the float that the compiler writes as |...| ... and (float)
    const path = G.files[G.graphs[0].file];
    M.D = {graph: G, sources: {[path]: Deno.readTextFileSync(here + '../../' + path)}};
    const W = api.gvGraphScene(M, G.graphs[0]), wcard = t => W.nodes.find(n => n.t == t);
    expect('graph_records: filter shows its closure, reduce its float',
        wcard('filter').l[0] == '|o| o.items > 0' && wcard('reduce').l[0] == 'add, Total { lines: 0, cost: 0.0 }',
        wcard('filter').l[0] + ' / ' + wcard('reduce').l[0]);
    expect('graph_records: without the sources, as the compiler wrote them', card('filter').l[0] == '|...| ...');
}

// Coroutines that yield are nodes: their cards say so, and their
// results are the edges they write (examples/lang/graphs/graph_yields.al).
{
    const G = read('graph_yields.json'), M = api.gvModel(G), S = api.gvGraphScene(M, G.graphs[0]);
    const card = t => S.nodes.find(n => n.t == t);
    expect('graph_yields: upto, collatz, sizes and tally yield; the parts do not',
        S.nodes.map(n => n.t + ':' + n.tag).join(' ')
        == 'upto:yields collatz:yields sizes:yields tally:yields reduce:part reduce:part concat:part sink:part');
    expect('graph_yields: the coroutines of lib/graph.al are not offered as nodes, those of the program are',
        api.gvInLibGraph(M, M.fn.get('graph_worker')) && api.gvInLibGraph(M, M.fn.get('graph_flow'))
        && !api.gvInLibGraph(M, M.fn.get('sizes')));
    expect('graph_yields: sizes writes small and big',
        ['small', 'big'].every(b => S.edges.some(e => e.f == card('sizes').id && e.k == 'chan' && (e.lb || '').startsWith(b + ':'))));
}

// Ports in the signature (examples/lang/graphs/graph_ports.al): a
// coroutine reads its parameters stream<T>, writes its results, and its
// other parameters are arguments; a graph with ports has them as its port
// cards.
{
    const G = read('graph_ports.json'), M = api.gvModel(G);
    const P = api.gvPorts(M, 'classify');
    expect('graph_ports: classify reads from, writes small and big, and takes limit',
        P && P.ins.join() == 'i64' && P.outs.join() == 'i64,Point' && P.outNames.join() == 'small,big'
        && P.args.map(a => a.name).join() == 'limit' && P.yields, JSON.stringify(P));
    const D = api.gvPorts(M, 'diff');
    expect('graph_ports: diff reads a and b', D && D.inNames.join() == 'a,b' && D.outs.join() == 'i64', JSON.stringify(D));
    const g = G.graphs.find(x => x.name == 'sorted'), S = api.gvGraphScene(M, g);
    const ports = S.nodes.filter(n => n.k == 'port').map(n => n.t + ':' + n.tag + ':' + n.l[0]).sort().join(' ');
    expect('graph_ports: the graph sorted has the ports from, small and big', ports == 'big:out:Point from:in:i64 small:out:i64', ports);
    const m = G.graphs.find(x => x.main), main = m.nodes.find(n => n.fn == 'sorted');
    expect('graph_ports: the node sorted writes s, then b, as its results say',
        main.writes.map(c => G.channels[c].name).join() == 's,b', JSON.stringify(main.writes));
}

// Edges that start with values (examples/lang/graphs/graph_loop.al):
// first: [...] of the declaration and delay(V) are in the label of the
// edge.
{
    const G = read('graph_loop.json'), M = api.gvModel(G), S = api.gvGraphScene(M, G.graphs[0]);
    const lbs = S.edges.filter(e => e.k == 'chan').map(e => e.lb);
    expect('graph_loop: a and b start with 0 and 1', lbs.some(l => l.startsWith('a: i64 (1) first: [0]'))
        && lbs.some(l => l.startsWith('b: i64 (1) first: [1]')), lbs.join(' / '));
    expect('graph_loop: delay(0) puts 0 into acc', lbs.some(l => l.startsWith('acc: i64 (1) first: [0]')), lbs.join(' / '));
    expect('graph_loop: scan is a part', S.nodes.some(n => n.t == 'scan' && n.tag == 'part'), S.nodes.map(n => n.t + ':' + n.tag).join(' '));
}

// Whether a graph repeats: the compiler says so, and why not; the viewer
// marks the node that makes it so.
{
    const L = read('graph_loop.json'), Y = read('graph_spawn.json');
    const lr = api.gvModel(L).repeat.get('main');
    expect('graph_loop: the loop with first values repeats', lr && lr.repeatable === true, JSON.stringify(lr));
    const g = Y.graphs.find(x => x.main), M = api.gvModel(Y), S = api.gvGraphScene(M, g), x = M.repeat.get(g.name);
    expect('graph_spawn: spawn with copies does not repeat', x && x.repeatable === false && /copies/.test(x.why) && x.node >= 0, JSON.stringify(x));
    api.gvRepeatApply(S, g, M);
    const bad = S.nodes.find(n => n.gnode == x.node);
    expect('graph_spawn: the viewer marks the node that does not repeat', bad && bad.lv && bad.lv.cls == 'repeat', bad && JSON.stringify(bad.lv));
}

// A long chain does not make one wide row: its columns wrap into bands.
{
    const G = read('graph_yields.json'), M = api.gvModel(G), S = api.gvGraphScene(M, G.graphs[0]);
    const card = t => S.nodes.find(n => n.t == t);
    const right = Math.max(...S.nodes.map(n => n.x + n.w));
    expect('graph_yields: no wider than a band', right < 1300, right);
    expect('graph_yields: upto and collatz in the first band, sizes and sink below',
        card('upto').y == card('collatz').y && card('sizes').y > card('collatz').y + card('collatz').h
        && card('sink').y > card('sizes').y, S.nodes.map(n => n.t + '@' + n.x + ',' + n.y).join(' '));
    expect('graph_yields: left to right in a band', card('upto').x < card('collatz').x);
    const short = [{card: {w: 100, h: 40}, col: 0}, {card: {w: 100, h: 40}, col: 1}];
    expect('a short chain stays one row', api.gvColumns(short, 110) == 1 && short[0].card.y == short[1].card.y);
}

// spawn NAME: a stacked card that starts a new one for every value; the
// ports of what spawn starts.
{
    const G = read('graph_spawn.json'), M = api.gvModel(G);
    const main = G.graphs.find(g => g.name == 'main'), S = api.gvGraphScene(M, main);
    const sp = S.nodes.find(n => n.t == 'spawn steps');
    expect('graph_spawn: the card spawn steps, stacked, opens the graph steps',
        sp && sp.tag == 'spawn' && sp.many && sp.goGraph == 'steps' && sp.k == 'graphn', sp && JSON.stringify(sp));
    expect('graph_spawn: it says what it does', sp && sp.l[0] == 'a new one for every value, 8 at once', sp && sp.l[0]);
    const q = api.gvSpawnPorts(M, 'steps');
    expect('the spawn ports of steps: a number in, a Count out, no argument',
        q && q.ins.join() == 'i64' && q.outs.join() == 'Count' && q.args.length == 0, JSON.stringify(q));
    const l = api.gvSpawnPorts(M, 'label');
    expect('the spawn ports of label: none, it reads a channel', l == null, JSON.stringify(l));
    expect('the spawn ports of numbers: no channel of its own to read, so it can be',
        (api.gvSpawnPorts(M, 'numbers') || {}).outs + '' == 'i64');
    const T = read('tcp_echo_spawn.json'), N = api.gvModel(T), E = api.gvGraphScene(N, T.graphs[0]);
    expect('tcp_echo_spawn: connections yields, spawn echo is a stack of coroutines',
        E.nodes.map(n => n.t + ':' + n.tag + ':' + !!n.many).join(' ') == 'connections:yields:false spawn echo:spawn:true');

    // the live view: a line of a run, summed on the cards and edges
    const steps = G.graphs.find(g => g.name == 'steps');
    const counts = main.edges.find(e => M.chan.get(e).name == 'counts');
    const L = {graph: 'main', t: 1200, end: 0, workers: 4, busy: 2,
        nodes: [{name: 'numbers', in: [['main', 0]], copies: 1, run: 0, value: 0, room: 1, io: 0, done: 0, waits: 'room in the edge from numbers to steps'},
            {name: 'steps', in: [['main', 1]], copies: 1, run: 0, value: 1, room: 0, io: 0, done: 0, spawn: {live: 3, made: 7}},
            {name: 'walk', in: [['main', 1], ['steps', 0]], copies: 3, run: 2, value: 0, room: 1, io: 0, done: 0, of: 3},
            {name: 'reduce', in: [['main', 2]], copies: 1, run: 0, value: 1, room: 0, io: 0, done: 0}],
        edges: [{name: 'counts', in: [['main', 0]], size: 16, len: 16, writers: 4, readers: 1},
            {name: '', in: [['main', 1], ['steps', 1]], size: 24, len: 5, writers: 3, readers: 3, of: 3}]};
    const V = api.gvLiveOf(main, L);
    const a = V.nodes.get(1);
    expect('live: spawn steps sums the node itself and the nodes of its copies',
        a && a.spawn && a.live == 3 && a.made == 7 && a.copies == 4 && a.run == 2 && a.room == 1 && a.value == 1, JSON.stringify(a));
    expect('live: in words', api.gvLiveText(a).text == '3 running of 7 started · 2 run · 1 waits for room · 1 waits for a value'
        && api.gvLiveText(a).cls == 'room', api.gvLiveText(a).text);
    expect('live: the edge counts of main is full', V.edges.get(counts) && V.edges.get(counts).len == 16);
    const W = api.gvLiveOf(steps, L);
    expect('live: in the view of steps, walk and the edge of the copies',
        W.nodes.get(0) && W.nodes.get(0).run == 2 && W.edges.get(steps.edges[1]) && W.edges.get(steps.edges[1]).of == 3
        && !W.nodes.has(1), JSON.stringify([...W.nodes]));
    api.gvLiveApply(S, main, L);
    const ce = S.edges.find(e => e.sel && e.sel.chan == counts);
    expect('live: the card of numbers waits for room, the edge counts is full',
        S.nodes[0].lv && S.nodes[0].lv.cls == 'room' && ce && ce.lv && ce.lv.cls == 'full' && ce.lv.text == '16/16');
    const out = api.gvRender(S, api.gvBounds(S), null);
    expect('live: drawn', out.svg.includes('lv-room') && out.svg.includes('16/16') && out.svg.includes('3 running of 7 started'));
    // values a second on an edge, the shares of the time, and the node that
    // limits the graph
    const LT = api.gvLiveText(Object.assign({n: 1, copies: 1, run: 1, value: 0, room: 0, io: 0, done: 0, live: 0, made: 0, spawn: false, waits: null},
        {time: {run: 97, value: 0, room: 2, io: 0}, slow: true}));
    expect('live: the slow node', LT.cls == 'slow' && LT.text.startsWith('limits the graph') && LT.text.includes('busy 97%'), JSON.stringify(LT));
    expect('live: values a second', api.gvRate(1333333) == '1.3M/s' && api.gvRate(950) == '950/s' && api.gvRate(12345) == '12k/s');
    // a node that says memo: its hits and misses, and one that did not run
    const VM = api.gvLiveOf(main, {nodes: [{name: 'numbers', in: [['main', 0]], copies: 2, run: 0, value: 0, room: 0, io: 0, done: 2, memo: {hits: 5, misses: 3}},
        {name: 'steps', in: [['main', 1]], copies: 1, run: 0, value: 0, room: 0, io: 0, done: 1, memo: {hits: 8, misses: 0}}], edges: []});
    expect('live: memo hits and misses', api.gvLiveText(VM.nodes.get(0)).text == 'ended · memo: 5 hits, 3 ran'
        && api.gvLiveText(VM.nodes.get(1)).text == 'ended · did not run: 8 calls from the memo table', JSON.stringify([...VM.nodes]));
    api.gvLiveApply(S, main, null);
    expect('live: without a line, nothing', S.nodes.every(n => !n.lv) && !api.gvRender(S, api.gvBounds(S), null).svg.includes('lvt'));
}

// What the checks of the compiler found (checks.json of
// run_graph_tests.sh): the card of a function's contracts and secrets, and
// a graph that may wait for ever marked as the live view marks one.
try {
    const G = read('checks.json'), M = api.gvModel(G);
    const F = api.gvFunctionScene(M, 'same');
    const c = F.nodes.find(n => n.k == 'check');
    expect('checks: the card of contracts and secrets', c && c.l.includes('secret key') && c.l.includes('decreases p.len - i')
        && c.l.includes('secrets in: key') && c.proof == null);
    const half = api.gvFunctionScene(M, 'half').nodes.find(n => n.k == 'check');
    expect('checks: contracts without proofs have no mark', half && half.l.join() == 'requires x >= 0,ensures r >= 0');
    expect('checks: proofs', api.gvProof([{answer: 'proved'}]) == 'ok' && api.gvProof([{answer: 'proved'}, {answer: 'not proved'}]) == 'open'
        && api.gvProof([{answer: 'does not hold'}, {answer: 'not proved'}]) == 'bad' && api.gvProof([]) == null);
    const g = G.graphs.find(x => x.name == 'main'), S = api.gvGraphScene(M, g);
    api.gvWaitApply(S, g, M);
    const by = Object.fromEntries(S.nodes.filter(n => n.lv).map(n => [n.t, n.lv]));
    expect('checks: the nodes that may wait for ever', by.feed && by.feed.cls == 'room' && by.feed.text == 'may wait for room in right'
        && by.pair && by.pair.cls == 'value' && by.sink && by.sink.text.includes('the edge from pair to sink'));
    expect('checks: the edges that may wait for ever', S.edges.length == 3 && S.edges.every(e => e.lv && e.lv.cls == 'wait' && e.lv.text == 'may wait'));
    expect('checks: drawn', api.gvRender(S, api.gvBounds(S), null).svg.includes('lv-wait'));
} catch (e) {
    expect('checks: ' + e, false);
}
console.log(`${checks - fails} of ${checks} checks of the viewer passed`);
if (fails) Deno.exit(1);
