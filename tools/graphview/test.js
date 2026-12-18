// Tests of the scenes of graphview.js, in deno:
//   deno run --allow-read tools/graphview/test.js DIR
// DIR holds the graphs (parser --emit-graph) of gemma4_fast, mandel,
// channel_coro_pipeline, pipeline and route_firewall as NAME.json, and any
// other graphs: of every one, every view is built and drawn.

const here = new URL('.', import.meta.url).pathname;
const api = new Function(Deno.readTextFileSync(here + 'graphview.js') +
    '\nreturn {gvModel, gvProcessScene, gvFunctionScene, gvGraphScene, gvRouteScene,' +
    ' gvApply, gvBounds, gvRender, gvSharedGlobals};')();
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

// The server of Gemma 4, as view 1 of docs/design/26-graph-editor.md
// draws it.
{
    const M = api.gvModel(read('gemma4_fast.json'));
    const P = Object.fromEntries(M.procs.map(p => [p.id, p]));
    expect('processes: main, srv_listener, srv_conn, srv_model, team_worker in this order',
        M.procs.map(p => p.id).join(' ') == 'main srv_listener srv_conn srv_model team_worker');
    expect('srv_conn: a coroutine of many instances',
        P.srv_conn && P.srv_conn.kind == 'coro' && P.srv_conn.many && !P.srv_conn.hot);
    expect('srv_model: one coroutine that many send to', P.srv_model && !P.srv_model.many && P.srv_model.hot);
    expect('team_worker: threads', P.team_worker && P.team_worker.kind == 'thread' && P.team_worker.many);
    expect('srv_conn shows srv_route and srv_chat',
        P.srv_conn && P.srv_conn.shown.has('srv_route') && P.srv_conn.shown.has('srv_chat'));
    const S = api.gvProcessScene(M, {calls: true, globals: true});
    const jobs = edge(S, 'srv_conn/srv_chat', 'srv_model/srv_model', 'chan');
    expect('a channel from srv_chat to srv_model: chan(256) g_srv_jobs', jobs && jobs.lb == 'chan(256) g_srv_jobs');
    const news = edge(S, 'srv_model/srv_notify', 'srv_conn/srv_conn', 'chan');
    expect('a channel from srv_notify to srv_conn: chan(1) .news', news && news.lb == 'chan(1) .news');
    const sp = edge(S, 'srv_listener/srv_listener', 'p:srv_conn', 'spawn');
    expect('srv_listener spawns srv_conn ×N', sp && sp.lb == 'spawn ×N');
    expect('srv_serve spawns srv_listener and srv_model',
        edge(S, 'main/srv_serve', 'p:srv_listener', 'spawn') && edge(S, 'main/srv_serve', 'p:srv_model', 'spawn'));
    expect('team_start starts team_worker threads', (edge(S, 'main/team_start', 'p:team_worker', 'spawn') || {}).lb == 'thread ×N');
    expect('job_run wakes team_worker', (edge(S, 'srv_model/job_run', 'team_worker/team_worker', 'spawn') || {}).lb == 'wake g_team');
    expect('shared globals: g_srv_conns and g_srv_waiting',
        api.gvSharedGlobals(M).map(g => g.name).sort().join(' ') == 'g_srv_conns g_srv_waiting');
    const C = api.gvProcessScene(M, {calls: false});
    expect('one card a process', C.nodes.filter(n => !n.chan).length == M.procs.length && C.id == 'processes');
    expect('one card a process: the channel from srv_conn to srv_model',
        edge(C, 'srv_conn/srv_conn', 'srv_model/srv_model', 'chan'));

    // The calls of srv_model: the loop that receives a job, the variable j
    // from the receive to srv_prefix, srv_chat opens its calls.
    const F = api.gvFunctionScene(M, 'srv_model');
    const recv = F.nodes.find(n => n.step && n.step.op == 'recv');
    const prefix = F.nodes.find(n => n.t == 'srv_prefix');
    expect('srv_model: a receive in a loop', recv && F.groups.some(g => g.k == 'loop' && g.members.includes(recv.id)));
    const j = recv && prefix && edge(F, recv.id, prefix.id, 'data');
    expect('srv_model: j from the receive to srv_prefix, drawn', j && j.lb == 'j' && j.near);
    expect('srv_model: srv_sample opens srv_sample', (F.nodes.find(n => n.t == 'srv_sample') || {}).go == 'srv_sample');
    expect('srv_model: a card of its params',
        F.nodes[0].head && F.nodes[0].l[0] == 'x: i64');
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
    const H = read('route_firewall.json'), Q = api.gvModel(H), U = api.gvRouteScene(Q, H.routes[0]);
    expect('route_firewall: Firewall to five handlers', U.nodes.length == 6 && U.edges.map(e => e.lb).join('|')
        == 'pkt == 80|pkt == 443|pkt == 53|pkt == 22|otherwise');
    const V = api.gvFunctionScene(Q, 'main');
    expect('route_firewall: main calls the route Firewall', V.nodes.some(n => n.goRoute == 'Firewall'));
}

console.log(`${checks - fails} of ${checks} checks of the viewer passed`);
if (fails) Deno.exit(1);
