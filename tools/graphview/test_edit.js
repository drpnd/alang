// Tests of the edits of graphview.js ("Editing"), in deno:
//   deno run --allow-read --allow-write --allow-run tools/graphview/test_edit.js \
//       COMPILER DIR [DFVM_AS]
// Run from the root of the repository (the imports are relative to it).
// Each edit is made on a program in DIR and applied to its text; the
// program must still compile (parser --emit-graph), and its new graph must
// be what the edit says. With DFVM_AS, some of the programs run as well
// (dfvm-as --run) and must print what they should.

const here = new URL('.', import.meta.url).pathname;
const api = new Function(Deno.readTextFileSync(here + 'graphview.js') +
    '\nreturn {gvModel, gvEditDoc, gvPorts, gvEdNode, gvEdRemove, gvEdEdge, gvEdInsert,' +
    ' gvEdAdd, gvEdCap, gvApplyEdits, gvChanMakers};')();
const [compiler, dir, dfvmAs] = Deno.args;
let fails = 0, checks = 0;
const expect = (what, ok, more) => {
    checks++;
    if (!ok) { fails++; console.log('FAIL: ' + what + (more ? '\n    ' + String(more).replace(/\n/g, '\n    ') : '')); }
};
const run = (cmd, args) => {
    const r = new Deno.Command(cmd, {args, stdout: 'piped', stderr: 'piped'}).outputSync();
    const d = new TextDecoder();
    return {ok: r.success, out: d.decode(r.stdout), err: d.decode(r.stderr)};
};

// The graph of a program, and what an edit needs of it.
function open(path) {
    const out = dir + '/graph.json';
    try { Deno.removeSync(out); } catch (e) { /* none */ }
    const r = run(compiler, ['--emit-graph', path, out]);
    if (!r.ok) return {error: (r.out + r.err).replace(/[A-Z][A-Z ]* DONE/g, '\n').trim()};
    const G = JSON.parse(Deno.readTextFileSync(out)), D = {graph: G, sources: {}};
    for (const f of G.files) D.sources[f] = Deno.readTextFileSync(f);
    const M = api.gvModel(G), g = G.graphs.find(x => x.kind == 'coro');
    return {G, D, M, g, GD: g && api.gvEditDoc(D, M, g)};
}
// The graph block as a list: FN(reads > writes) by the names of the edges,
// and the edges without a name as ~.
function shape(P) {
    const en = id => P.M.chan.get(id).name || '~';
    return P.g.nodes.map(n => n.fn + '(' + (n.reads || []).map(en).join(',') + '>' + (n.writes || []).map(en).join(',') + ')').join(' ');
}
const nodeOf = (P, fn, k) => P.GD.nodes.filter(n => n.fn == fn)[(k || 1) - 1].i;
const edgeOf = (P, name) => [...P.GD.edges.values()].find(e => e.name == name).id;
// the edge without a name from a node of function w to one of r
const anonOf = (P, w, r) => [...P.GD.edges.values()].find(e => e.anon &&
    e.writers.some(i => P.GD.nodes[i].fn == w) && e.readers.some(i => P.GD.nodes[i].fn == r)).id;

// Writes the program, makes the edit (f gets its graph and gives the
// changes of the text), and checks the program that comes out.
function check(name, text, f, want) {
    const path = dir + '/' + name.replace(/[^A-Za-z0-9_]+/g, '_') + '.al';
    Deno.writeTextFileSync(path, text);
    const P = open(path);
    if (P.error) { expect(name + ': the program before the edit compiles', false, P.error); return null; }
    let edits;
    try { edits = f(P); }
    catch (e) {
        if (want.throws) expect(name + ': refused (' + want.throws + ')', String(e.message).includes(want.throws), e.message);
        else expect(name + ': the edit', false, e.stack);
        return null;
    }
    if (want.throws) { expect(name + ': refused (' + want.throws + ')', false, 'it was not: ' + JSON.stringify(edits)); return null; }
    if (edits.edits) edits = edits.edits;
    // every change says what it replaces
    for (const x of edits)
        expect(name + ': a change holds the old text', new TextDecoder().decode(P.D.bytes[x.file].subarray(x.start, x.end)) == x.old);
    api.gvApplyEdits(P.D, edits);
    for (const [file, t] of Object.entries(P.D.sources)) Deno.writeTextFileSync(file, t);
    const Q = open(path);
    if (Q.error) { expect(name + ': the edited program compiles', false, Q.error + '\n' + P.D.sources[path]); return null; }
    if (want.shape) expect(name + ': ' + want.shape, shape(Q) == want.shape, shape(Q) + '\n' + P.D.sources[path]);
    if (want.text) for (const t of [].concat(want.text))
        expect(name + ': the source has ' + JSON.stringify(t), P.D.sources[path].includes(t), P.D.sources[path]);
    if (want.not) for (const t of [].concat(want.not))
        expect(name + ': the source has no ' + JSON.stringify(t), !P.D.sources[path].includes(t), P.D.sources[path]);
    if (want.prints && dfvmAs) {
        const asm = path.replace(/\.al$/, '.dfasm');
        const c = run(compiler, [path, asm]);
        const r = c.ok ? run(dfvmAs, [asm, '--run']) : c;
        expect(name + ': prints ' + want.prints.join(' '), r.ok && r.out.trim().split(/\s+/).join(' ') == want.prints.join(' '), r.out + r.err);
    }
    return Q;
}

// The program most edits start from: numbers 1..3, doubled, squared,
// printed. The comment before the graph is not ASCII: the places are
// bytes.
const PIPE = `import "lib/graph.al"

// Ünïcödé before the graph: its places are in bytes, not in characters.
coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if __chan_send_b(out, i) != 1 { break }
    }
}
coro square(from: chan<i64>, to: chan<i64>) {
    for v in from { let e: i64 = __chan_send_b(to, v * v) }
}
coro plus(from: chan<i64>, to: chan<i64>, k: i64) {
    for v in from { let e: i64 = __chan_send_b(to, v + k) }
}
coro print(from: chan<i64>) {
    for v in from { println(v) }
}
// two edges in, one out: every value of a, then every value of b
coro join(a: chan<i64>, b: chan<i64>, to: chan<i64>) {
    for v in a { let e: i64 = __chan_send_b(to, v) }
    for v in b { let e: i64 = __chan_send_b(to, v) }
}
fn twice(v: i64) (r: i64) { mut r = v * 2 }

graph main {
    work = chan<i64>(8)
    let n: i64 = graph_num(0, 3)

    numbers(n) |> twice |> work
    work |> square |> print
}
`;

// what the ports of functions are
{
    Deno.writeTextFileSync(dir + '/ports.al', PIPE);
    const P = open(dir + '/ports.al');
    const p = fn => { const x = api.gvPorts(P.M, fn, P.g); return x && x.ins.join(',') + '>' + x.outs.join(',') + '/' + x.args.length; };
    expect('ports of a coroutine in the graph', p('square') == 'i64>i64/0');
    expect('ports of a coroutine not in the graph: plus reads one, writes one, has one argument', p('plus') == 'i64>i64/1');
    expect('ports of join: reads two, writes one', p('join') == 'i64,i64>i64/0', p('join'));
    expect('ports of a function of one value', p('twice') == 'i64>i64/0');
    expect('a source: numbers writes one', p('numbers') == '>i64/1');
    expect('a sink: print reads one', p('print') == 'i64>/0');
}

const S0 = 'numbers(>~) twice(~>work) square(work>~) print(~>)';
check('unchanged', PIPE, P => [], {shape: S0, prints: ['4', '16', '36']});

// the parts of a node
check('host-copies', PIPE, P => api.gvEdNode(P.GD, nodeOf(P, 'square'), {host: 'left', copies: '2'}),
    {shape: S0, text: 'work |> @left/square[2] |> print'});
check('group', PIPE, P => api.gvEdNode(P.GD, nodeOf(P, 'square'), {host: 'many', group: true}),
    {shape: S0, text: '@many[]/square'});
check('args', PIPE, P => api.gvEdNode(P.GD, nodeOf(P, 'numbers'), {args: 'n + 1'}),
    {shape: S0, text: 'numbers(n + 1) |> twice', prints: ['4', '16', '36', '64']});
check('another function', PIPE, P => api.gvEdNode(P.GD, nodeOf(P, 'square'), {fn: 'plus', args: '100'}),
    {shape: 'numbers(>~) twice(~>work) plus(work>~) print(~>)', prints: ['102', '104', '106']});
check('not a host', PIPE, P => api.gvEdNode(P.GD, nodeOf(P, 'square'), {host: 'a b'}), {throws: 'a host is a name'});

// the edges
check('capacity', PIPE, P => api.gvEdEdge(P.GD, edgeOf(P, 'work'), {cap: '32'}),
    {shape: S0, text: 'work = chan<i64>(32)'});
check('rename', PIPE, P => api.gvEdEdge(P.GD, edgeOf(P, 'work'), {name: 'jobs'}),
    {shape: S0.replace(/work/g, 'jobs'), text: ['jobs = chan<i64>(8)', 'twice |> jobs', 'jobs |> square'], not: 'work'});
check('name an edge', PIPE, P => api.gvEdEdge(P.GD, anonOf(P, 'square', 'print'), {name: 'squares', cap: '4'}),
    {shape: 'numbers(>~) twice(~>work) square(work>squares) print(squares>)',
        text: ['squares = chan<i64>(4)', 'work |> square |> squares', 'squares |> print'], prints: ['4', '16', '36']});
check('an edge without a name stays so', PIPE, P => {
    const e = api.gvEdEdge(P.GD, anonOf(P, 'square', 'print'), {name: '', type: 'i64', cap: '8'});
    expect('an edge without a name: no change when nothing changes', e.length == 0, JSON.stringify(e));
    return e;
}, {shape: S0});
check('a host as typed', PIPE, P => api.gvEdNode(P.GD, nodeOf(P, 'square'), {host: '@left/'}),
    {text: 'work |> @left/square |> print'});
check('a name that is taken', PIPE, P => api.gvEdEdge(P.GD, anonOf(P, 'square', 'print'), {name: 'square'}), {throws: 'is taken'});
check('not a type', PIPE, P => api.gvEdEdge(P.GD, edgeOf(P, 'work'), {type: 'str'}), {throws: 'number type'});

// inserting a node on an edge
check('insert on a named edge', PIPE, P => api.gvEdInsert(P.GD, edgeOf(P, 'work'), {fn: 'plus', args: '1'}),
    {shape: 'numbers(>~) twice(~>work) plus(work>~) square(~>~) print(~>)', text: 'work |> plus(1) |> square |> print',
        prints: ['9', '25', '49']});
check('insert on an edge without a name', PIPE, P => api.gvEdInsert(P.GD, anonOf(P, 'numbers', 'twice'), {fn: 'square', host: 'right'}),
    {shape: 'numbers(>~) square(~>~) twice(~>work) square(work>~) print(~>)',
        text: 'numbers(n) |> @right/square |> twice |> work', prints: ['4', '64', '324']});
check('insert a new coroutine', PIPE, P => api.gvEdInsert(P.GD, anonOf(P, 'square', 'print'), {fn: 'relay', stub: true}),
    {text: ['coro relay(from: chan<i64>, to: chan<i64>) {', 'work |> square |> relay |> print'], prints: ['4', '16', '36']});
check('insert a name that is taken', PIPE, P => api.gvEdInsert(P.GD, edgeOf(P, 'work'), {fn: 'square', stub: true}), {throws: 'is taken'});
check('insert what does not fit', PIPE, P => api.gvEdInsert(P.GD, edgeOf(P, 'work'), {fn: 'join'}), {throws: 'does not read one channel'});

// removing a node
check('remove: the edge in takes its place', PIPE, P => api.gvEdRemove(P.GD, nodeOf(P, 'twice')),
    {shape: 'numbers(>work) square(work>~) print(~>)', text: 'numbers(n) |> work', prints: ['1', '4', '9']});
check('remove: the named edge out stays', PIPE, P => api.gvEdRemove(P.GD, nodeOf(P, 'square')),
    {shape: 'numbers(>~) twice(~>work) print(work>)', text: 'work |> print', prints: ['2', '4', '6']});
check('remove: what lives only through it goes too', PIPE.replace('    work |> square |> print\n', '    work |> square |> print\n    numbers(5) |> print\n'),
    P => { const r = api.gvEdRemove(P.GD, nodeOf(P, 'print')); expect('remove: it says what else goes', r.more.join(',') == 'square,twice,numbers' && r.edges.join(',') == 'work', JSON.stringify(r)); return r; },
    {shape: 'numbers(>~) print(~>)', not: ['work', 'twice |>']});
check('remove the last node', PIPE.replace('    work = chan<i64>(8)\n', '').replace('    numbers(n) |> twice |> work\n    work |> square |> print\n', '    numbers(n) |> print\n'),
    P => api.gvEdRemove(P.GD, nodeOf(P, 'print')), {throws: 'a graph needs a node'});

// adding a node that uses edges that are there
check('add a reader', PIPE, P => api.gvEdAdd(P.GD, {fn: 'print'}, [edgeOf(P, 'work')], []),
    {shape: S0 + ' print(work>)', text: '    work |> print\n}'});
check('add a node that joins two edges', PIPE.replace('    work |> square |> print\n', '    work |> square |> print\n    more = chan<i64>\n    numbers(2) |> more\n    more |> print\n'),
    P => {
        // join reads work and more and writes into the edge to the first print
        return api.gvEdAdd(P.GD, {fn: 'join'}, [edgeOf(P, 'work'), edgeOf(P, 'more')], [anonOf(P, 'square', 'print')]);
    }, {text: ['(work, more) |> join |> square_print', 'square_print = chan<i64>']});
check('add a new source', PIPE, P => api.gvEdAdd(P.GD, {fn: 'more', stub: true}, [], [edgeOf(P, 'work')]),
    {shape: S0 + ' more(>work)', text: ['coro more(to: chan<i64>) {', '    more |> work\n']});

// rewiring
check('rewire', PIPE.replace('    work |> square |> print\n', '    work |> square |> print\n    other = chan<i64>(2)\n    numbers(2) |> other\n    other |> print\n'),
    P => api.gvEdNode(P.GD, nodeOf(P, 'square'), {reads: [edgeOf(P, 'other')]}),
    {throws: 'no node would read work'});
check('rewire and keep every edge', PIPE.replace('    work |> square |> print\n', '    work |> square |> print\n    work |> print\n    other = chan<i64>(2)\n    numbers(2) |> other\n    other |> print\n'),
    P => api.gvEdNode(P.GD, nodeOf(P, 'square'), {reads: [edgeOf(P, 'other')]}),
    {text: ['other = chan<i64>(2)\n    let n', 'other |> square |> print']});

// the capacity of a channel made in code
check('capacity of __chan_create', `fn main() (r: i32) {
    let ch = __chan_create(4)
    let e: i64 = __chan_send_b(ch, 7)
    println(__chan_recv_b(ch))
    mut r = 0
}
`, P => {
    const id = [...P.M.chan.keys()].find(k => api.gvChanMakers(P.M, k).length);
    return api.gvEdCap(P.D, P.M, id, '64');
}, {text: '__chan_create(64)', prints: ['7']});

// a bigger graph: lib/tests/graph_test.al
{
    const big = Deno.readTextFileSync('lib/tests/graph_test.al');
    check('graph_test: insert on an edge of three readers', big, P => api.gvEdInsert(P.GD, edgeOf(P, 'work'), {fn: 'twice'}),
        {text: ['numbers(n) |> twice |> work', 'work |> twice |> twice_out', 'twice_out |> @left/words[3](graph_copy()) |> msgs']});
    check('graph_test: remove a node of two edges in', big, P => {
        const r = api.gvEdRemove(P.GD, nodeOf(P, 'floats'));
        return r;
    }, {not: '@left/floats'});
    check('graph_test: rename an edge used by a tuple', big, P => api.gvEdEdge(P.GD, edgeOf(P, 'other'), {name: 'others'}),
        {text: ['others = chan<i64>(size)', '(sum, others, one) |> order |> show', '|> @left/floats |> others']});
}

console.log(`${checks - fails} of ${checks} checks of the edits`);
if (fails) Deno.exit(1);
