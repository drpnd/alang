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
    ' gvEdAdd, gvEdExtract, gvEdCap, gvApplyEdits, gvChanMakers};')();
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

// The graph of a program, and what an edit needs of it: of the graph block
// named gname, else of the one that runs.
function open(path, gname) {
    const out = dir + '/graph.json';
    try { Deno.removeSync(out); } catch (e) { /* none */ }
    const r = run(compiler, ['--emit-graph', path, out]);
    if (!r.ok) return {error: (r.out + r.err).replace(/[A-Z][A-Z ]* DONE/g, '\n').trim()};
    const G = JSON.parse(Deno.readTextFileSync(out)), D = {graph: G, sources: {}};
    for (const f of G.files) D.sources[f] = (G.texts || {})[f] ?? Deno.readTextFileSync(f);
    const M = api.gvModel(G), g = gname ? G.graphs.find(x => x.name == gname) : G.graphs.find(x => x.main) || G.graphs[0];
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
// changes of the text), and checks the program that comes out. gname: the
// graph block that is edited, when it is not the one that runs.
function check(name, text, f, want, gname) {
    const path = dir + '/' + name.replace(/[^A-Za-z0-9_]+/g, '_') + '.al';
    Deno.writeTextFileSync(path, text);
    const P = open(path, gname);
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
    // the texts of the compiler (the prelude) are no files to write
    for (const [file, t] of Object.entries(P.D.sources))
        if (!(file in (P.G.texts || {}))) Deno.writeTextFileSync(file, t);
    const Q = open(path, gname);
    if (Q.error) { expect(name + ': the edited program compiles', false, Q.error + '\n' + P.D.sources[path]); return null; }
    if (want.graphs) expect(name + ': the graphs ' + want.graphs, Q.G.graphs.map(g => g.name).join(' ') == want.graphs, Q.G.graphs.map(g => g.name).join(' '));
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
// A block comment that begins after a statement and ends on a later line:
// what is written after the statement goes behind the comment, not in it.
check('name an edge after a block comment', PIPE.replace('    work = chan<i64>(8)\n',
        '    work = chan<i64>(8) /* the doubled numbers, /* nested */\n       one by one */\n'),
    P => api.gvEdEdge(P.GD, anonOf(P, 'square', 'print'), {name: 'squares', cap: '4'}),
    {shape: 'numbers(>~) twice(~>work) square(work>squares) print(squares>)',
        text: ['one by one */\n    squares = chan<i64>(4)', 'squares |> print'], prints: ['4', '16', '36']});
check('an edge without a name stays so', PIPE, P => {
    const e = api.gvEdEdge(P.GD, anonOf(P, 'square', 'print'), {name: '', type: 'i64', cap: '8'});
    expect('an edge without a name: no change when nothing changes', e.length == 0, JSON.stringify(e));
    return e;
}, {shape: S0});
check('a host as typed', PIPE, P => api.gvEdNode(P.GD, nodeOf(P, 'square'), {host: '@left/'}),
    {text: 'work |> @left/square |> print'});
check('a name that is taken', PIPE, P => api.gvEdEdge(P.GD, anonOf(P, 'square', 'print'), {name: 'square'}), {throws: 'is taken'});
check('not a type', PIPE, P => api.gvEdEdge(P.GD, edgeOf(P, 'work'), {type: 'a b'}), {throws: 'not a type'});

// inserting a node on an edge
check('insert on a named edge', PIPE, P => api.gvEdInsert(P.GD, edgeOf(P, 'work'), {fn: 'plus', args: '1'}),
    {shape: 'numbers(>~) twice(~>work) plus(work>~) square(~>~) print(~>)', text: 'work |> plus(1) |> square |> print',
        prints: ['9', '25', '49']});
check('insert on an edge without a name', PIPE, P => api.gvEdInsert(P.GD, anonOf(P, 'numbers', 'twice'), {fn: 'square', host: 'right'}),
    {shape: 'numbers(>~) square(~>~) twice(~>work) square(work>~) print(~>)',
        text: 'numbers(n) |> @right/square |> twice |> work', prints: ['4', '64', '324']});
check('insert a new coroutine', PIPE, P => api.gvEdInsert(P.GD, anonOf(P, 'square', 'print'), {fn: 'relay', stub: true}),
    {text: ['coro relay(from: chan<i64>, to: chan<i64>) {', 'work |> square |> relay |> print'], prints: ['4', '16', '36']});
// the line of the graph begins in a block comment: the new coroutine goes
// behind the comment, not in it
check('insert a new coroutine after a block comment', PIPE.replace('graph main {', '/* the graph\n   that runs */ graph main {'),
    P => api.gvEdInsert(P.GD, anonOf(P, 'square', 'print'), {fn: 'relay', stub: true}),
    {text: ['that runs */ coro relay(from: chan<i64>, to: chan<i64>) {', 'work |> square |> relay |> print'], prints: ['4', '16', '36']});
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

// parts of the library as nodes
check('insert a part on a named edge', PIPE, P => api.gvEdInsert(P.GD, edgeOf(P, 'work'), {fn: 'filter', args: '|x| x > 2'}),
    {shape: 'numbers(>~) twice(~>work) filter(work>~) square(~>~) print(~>)', text: 'work |> filter(|x| x > 2) |> square |> print',
        prints: ['16', '36']});
check('insert a part with a function', PIPE, P => api.gvEdInsert(P.GD, anonOf(P, 'square', 'print'), {fn: 'map', args: 'twice', copies: '2'}),
    {text: 'work |> square |> map[2](twice) |> print'});
check('a part needs its arguments', PIPE, P => api.gvEdInsert(P.GD, edgeOf(P, 'work'), {fn: 'filter'}), {throws: 'needs its arguments: filter(F)'});
check('a part that does not fit an edge', PIPE, P => api.gvEdInsert(P.GD, edgeOf(P, 'work'), {fn: 'merge'}), {throws: 'does not read one channel'});
check('add a sink', PIPE, P => api.gvEdAdd(P.GD, {fn: 'sink', args: '"stdout"'}, [edgeOf(P, 'work')], []),
    {shape: S0 + ' sink(work>)', text: '    work |> sink("stdout")\n}'});
check('add a part of two edges in', PIPE.replace('    work |> square |> print\n', '    work |> square |> print\n    more = chan<i64>\n    numbers(2) |> more\n    more |> print\n'),
    P => api.gvEdAdd(P.GD, {fn: 'concat'}, [edgeOf(P, 'work'), edgeOf(P, 'more')], [anonOf(P, 'square', 'print')]),
    {text: ['(work, more) |> concat |> square_print']});
check('a part reads what it is made for', PIPE, P => api.gvEdAdd(P.GD, {fn: 'split', args: '|x| x > 2'}, [edgeOf(P, 'work')], [anonOf(P, 'square', 'print')]),
    {throws: 'split reads 1 and writes 2 channels'});
{
    Deno.writeTextFileSync(dir + '/parts.al', PIPE);
    const P = open(dir + '/parts.al');
    const p = fn => { const x = api.gvPorts(P.M, fn, P.g); return x && x.kind + ' ' + x.ins.length + (x.manyIn ? '+' : '') + '>' + x.outs.length + (x.manyOut ? '+' : ''); };
    expect('ports of the parts', ['source', 'sink', 'map', 'filter', 'reduce', 'broadcast', 'merge', 'concat', 'split', 'route'].map(p).join(' | ')
        == 'part 0>1 | part 1>0 | part 1>1 | part 1>1 | part 1>1 | part 1>1+ | part 1+>1 | part 1+>1 | part 1>2 | part 1>1+',
        ['source', 'sink', 'map', 'filter', 'reduce', 'broadcast', 'merge', 'concat', 'split', 'route'].map(p).join(' | '));
    expect('a coroutine of the program comes before a part of its name: join is no part', p('join') == 'undefined 2>1', p('join'));
}

// a graph with parameters: its edges that are parameters stay, and their
// other ends are outside of it
const NEST = `import "lib/graph.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if __chan_send_b(out, i) != 1 { break }
    }
}
coro plus(from: chan<i64>, to: chan<i64>, k: i64) {
    for v in from { let e: i64 = __chan_send_b(to, v + k) }
}
coro print(from: chan<i64>) {
    for v in from { println(v) }
}
fn twice(v: i64) (r: i64) { mut r = v * 2 }
fn square(v: i64) (r: i64) { mut r = v * v }

graph stage(from: chan<i64>, to: chan<i64>, k: i64) {
    from |> twice |> plus(k) |> to
}

graph main {
    numbers(3) |> stage(10) |> print
}
`;
const T0 = 'twice(from>~) plus(~>to)';
check('a graph with parameters: unchanged', NEST, P => [], {shape: T0, prints: ['12', '14', '16'], graphs: 'stage main'}, 'stage');
check('insert on a parameter that the graph reads', NEST, P => api.gvEdInsert(P.GD, edgeOf(P, 'from'), {fn: 'square'}),
    {shape: 'square(from>~) twice(~>~) plus(~>to)', text: 'from |> square |> twice |> plus(k) |> to', prints: ['12', '18', '28']}, 'stage');
check('insert on a parameter that the graph writes', NEST, P => api.gvEdInsert(P.GD, edgeOf(P, 'to'), {fn: 'square'}),
    {shape: 'twice(from>~) plus(~>~) square(~>to)', text: 'from |> twice |> plus(k) |> square |> to', prints: ['144', '196', '256']}, 'stage');
check('remove the node at a parameter that is read', NEST, P => api.gvEdRemove(P.GD, nodeOf(P, 'twice')),
    {shape: 'plus(from>to)', text: 'from |> plus(k) |> to', prints: ['11', '12', '13']}, 'stage');
check('remove the node at a parameter that is written', NEST, P => api.gvEdRemove(P.GD, nodeOf(P, 'plus')),
    {shape: 'twice(from>to)', text: 'from |> twice |> to', prints: ['2', '4', '6']}, 'stage');
check('rename a parameter', NEST, P => api.gvEdEdge(P.GD, edgeOf(P, 'from'), {name: 'input'}),
    {shape: 'twice(input>~) plus(~>to)', text: ['graph stage(input: chan<i64>, to: chan<i64>, k: i64)', 'input |> twice'], prints: ['12', '14', '16']}, 'stage');
check('the type of a parameter', NEST, P => api.gvEdEdge(P.GD, edgeOf(P, 'from'), {type: 'f64'}), {throws: 'is a parameter of the graph'}, 'stage');
check('a parameter that nothing would use', NEST.replace('from |> twice |> plus(k) |> to', 'from |> twice |> to'),
    P => api.gvEdRemove(P.GD, nodeOf(P, 'twice')), {throws: 'a graph needs a node'}, 'stage');
check('no node writes a parameter that the graph reads', NEST, P => api.gvEdNode(P.GD, nodeOf(P, 'plus'), {writes: [edgeOf(P, 'from')]}),
    {throws: 'no node of it can write it'}, 'stage');
check('a graph as a new node', NEST, P => api.gvEdInsert(P.GD, anonOf(P, 'numbers', 'stage'), {fn: 'stage', args: '1'}),
    {shape: 'numbers(>~) stage(~>~) stage(~>~) print(~>)', text: 'numbers(3) |> stage(1) |> stage(10) |> print', prints: ['16', '20', '24']});
check('a graph needs its edges', NEST, P => api.gvEdAdd(P.GD, {fn: 'stage', args: '1'}, [], [anonOf(P, 'stage', 'print')]),
    {throws: 'stage reads 1 and writes 1 channels'});
{
    Deno.writeTextFileSync(dir + '/nestports.al', NEST);
    const P = open(dir + '/nestports.al');
    const x = api.gvPorts(P.M, 'stage', P.g);
    expect('ports of a graph: its parameters', x && x.kind == 'graph' && x.ins.join() == 'i64' && x.outs.join() == 'i64'
        && x.inNames.join() == 'from' && x.outNames.join() == 'to' && x.args.map(a => a.name).join() == 'k', JSON.stringify(x));
}

// moving nodes into a new graph
check('move two nodes into a new graph', PIPE, P => api.gvEdExtract(P.GD, [nodeOf(P, 'twice'), nodeOf(P, 'square')], 'mid'),
    {shape: 'numbers(>~) mid(~>mid_print) print(mid_print>)', graphs: 'mid main', prints: ['4', '16', '36'],
        text: ['graph mid(from: chan<i64>, to: chan<i64>) {\n    work = chan<i64>(8)\n\n    from |> twice |> work\n    work |> square |> to\n}\n',
            'numbers(n) |> mid |> mid_print', 'mid_print |> print'],
        not: 'work = chan<i64>(8)\n    let n'});
check('move a node that uses a let', PIPE, P => api.gvEdExtract(P.GD, [nodeOf(P, 'numbers')], 'first'),
    {shape: 'first(>~) twice(~>work) square(work>~) print(~>)', prints: ['4', '16', '36'],
        text: ['graph first(to: chan<i64>, n: i64) {\n    numbers(n) |> to\n}\n', 'first(n) |> twice |> work']});
check('move a chain into a new graph', PIPE.replace('    numbers(n) |> twice |> work\n    work |> square |> print\n', '    numbers(n) |> twice |> square |> plus(n) |> print\n').replace('    work = chan<i64>(8)\n', ''),
    P => api.gvEdExtract(P.GD, [nodeOf(P, 'square'), nodeOf(P, 'twice'), nodeOf(P, 'plus')], 'body'),
    {shape: 'numbers(>~) body(~>~) print(~>)', prints: ['7', '19', '39'],
        text: ['graph body(from: chan<i64>, to: chan<i64>, n: i64) {\n    from |> twice |> square |> plus(n) |> to\n}\n', 'numbers(n) |> body(n) |> print']});
check('move a node with a host and copies', PIPE.replace('work |> square |> print', 'work |> @left/square[2] |> print'),
    P => api.gvEdExtract(P.GD, [nodeOf(P, 'square')], 'sq'),
    {text: ['graph sq(work: chan<i64>, to: chan<i64>) {\n    work |> @left/square[2] |> to\n}\n', 'work |> sq |> print']});
check('a let without a type cannot be a parameter', PIPE.replace('let n: i64 = graph_num(0, 3)', 'let n = graph_num(0, 3)'),
    P => api.gvEdExtract(P.GD, [nodeOf(P, 'numbers')], 'first'), {throws: 'the let n has no type'});
check('all nodes cannot move', PIPE, P => api.gvEdExtract(P.GD, P.GD.nodes.map(n => n.i), 'all'), {throws: 'share no edge with the others'});
check('nodes that read and write an edge of others', PIPE.replace('    work |> square |> print\n', '    work |> square |> print\n    work |> print\n'),
    P => api.gvEdExtract(P.GD, [nodeOf(P, 'twice'), nodeOf(P, 'square')], 'mid'), {throws: 'read and write the edge work'});
check('a new graph needs a new name', PIPE, P => api.gvEdExtract(P.GD, [nodeOf(P, 'twice')], 'square'), {throws: 'is taken'});
check('a new graph cannot have the name of a part', PIPE, P => api.gvEdExtract(P.GD, [nodeOf(P, 'twice')], 'merge'), {throws: 'is taken'});
check('move a node of a graph with parameters', NEST, P => api.gvEdExtract(P.GD, [nodeOf(P, 'twice')], 'pre'),
    {shape: 'pre(from>~) plus(~>to)', graphs: 'pre stage main', prints: ['12', '14', '16'],
        text: ['graph pre(from: chan<i64>, to: chan<i64>) {\n    from |> twice |> to\n}\n', 'from |> pre |> plus(k) |> to']}, 'stage');
check('move a node that uses a parameter of its graph', NEST, P => api.gvEdExtract(P.GD, [nodeOf(P, 'plus')], 'post'),
    {shape: 'twice(from>~) post(~>to)', prints: ['12', '14', '16'],
        text: ['graph post(from: chan<i64>, to: chan<i64>, k: i64) {\n    from |> plus(k) |> to\n}\n', 'from |> twice |> post(k) |> to']}, 'stage');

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

// coroutines that yield: their results are the edges they write; one
// without a channel may read one edge and yield a value for each value of
// it. No import: a program with a graph has lib/graph.al.
const YIELDS = `coro count(n: i64) (r: stream<i64>) {
    for i in 1..n + 1 { yield i }
}
coro parity(from: chan<i64>) (even: stream<i64>, odd: stream<i64>) {
    for v in from {
        if v % 2 == 0 { yield even <- v } else { yield odd <- v * 10 }
    }
}
coro stamps() (r: stream<i64>) {
    let i: i64 = 100
    loop {
        yield i
        mut i = i + 1
    }
}
coro print(from: chan<i64>) {
    for v in from { println(v) }
}
fn twice(v: i64) (r: i64) { mut r = v * 2 }

graph main {
    e = chan<i64>(8)
    o = chan<i64>(8)
    w = chan<i64>(8)
    count(3) |> parity |> (e, o)
    o |> twice |> w
    (e, w) |> concat |> print
}
`;
{
    Deno.writeTextFileSync(dir + '/yieldports.al', YIELDS);
    const P = open(dir + '/yieldports.al');
    const x = P.error ? null : api.gvPorts(P.M, 'parity', P.g);
    expect('ports of a coroutine that yields: its channel and its results', x && x.yields && x.ins.join() == 'i64' && x.outs.join() == 'i64,i64'
        && x.inNames.join() == 'from' && x.outNames.join() == 'even,odd', JSON.stringify(x) + (P.error || ''));
    const y = P.error ? null : api.gvPorts(P.M, 'count', P.g);
    expect('ports of a coroutine that yields: a source', y && y.ins.length == 0 && y.outs.join() == 'i64' && y.args.map(a => a.name).join() == 'n',
        JSON.stringify(y));
}
check('a coroutine that yields, on an edge', YIELDS, P => api.gvEdInsert(P.GD, edgeOf(P, 'o'), {fn: 'stamps'}),
    {shape: 'count(>~) parity(~>e,o) stamps(o>~) twice(~>w) concat(e,w>~) print(~>)', text: 'o |> stamps |> twice |> w', prints: ['2', '200', '202']});
check('a coroutine that yields, as a new node', YIELDS, P => api.gvEdAdd(P.GD, {fn: 'parity'}, [edgeOf(P, 'o')], []),
    {throws: 'parity reads 1 and writes 2 channels'});

// spawn NAME: the word stays when the node changes, and new nodes may be
// spawn nodes
const SPAWN = `import "lib/graph.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if __chan_send_b(out, i) != 1 { break }
    }
}
coro tell(out: chan<i64>, k: i64, v: i64) {
    let e: i64 = __chan_send_b(out, v * k)
}
coro print(from: chan<i64>) {
    for v in from { println(v) }
}
fn add(v: i64, s: i64) (r: i64) { mut r = v + s }
graph each(out: chan<i64>, v: i64) {
    numbers(v) |> out
}

graph main {
    numbers(3) |> spawn tell(10) |> reduce(add, 0) |> print
}
`;
check('spawn: a limit for the node', SPAWN, P => api.gvEdNode(P.GD, nodeOf(P, 'tell'), {copies: '2'}),
    {text: 'numbers(3) |> spawn tell[2](10) |> reduce(add, 0) |> print', prints: ['60']});
check('spawn: other arguments', SPAWN, P => api.gvEdNode(P.GD, nodeOf(P, 'tell'), {args: '100'}),
    {text: '|> spawn tell(100) |>', prints: ['600']});
check('spawn: a graph for every value, on an edge', SPAWN, P => api.gvEdInsert(P.GD, anonOf(P, 'numbers', 'tell'), {fn: 'each', spawn: true}),
    {shape: 'numbers(>~) each(~>~) tell(~>~) reduce(~>~) print(~>)', text: 'numbers(3) |> spawn each |> spawn tell(10)', prints: ['100']});
check('spawn: a coroutine that is no spawn node, on an edge', SPAWN, P => api.gvEdInsert(P.GD, anonOf(P, 'numbers', 'tell'), {fn: 'add', spawn: true}),
    {throws: 'spawn add does not write one channel'});
check('spawn: what cannot be started', SPAWN, P => api.gvEdAdd(P.GD, {fn: 'print', spawn: true}, [anonOf(P, 'reduce', 'print')], []),
    {throws: 'spawn starts a coroutine of channels or a graph with parameters'});
check('spawn: on a group of hosts', SPAWN, P => api.gvEdNode(P.GD, nodeOf(P, 'tell'), {host: 'farm[]'}),
    {text: 'numbers(3) |> @farm[]/spawn tell(10) |> reduce(add, 0) |> print', prints: ['60']});
check('spawn: removed, its edges join', SPAWN, P => api.gvEdRemove(P.GD, nodeOf(P, 'tell')),
    {shape: 'numbers(>~) reduce(~>~) print(~>)', not: 'spawn', prints: ['6']});
{
    Deno.writeTextFileSync(dir + '/spawnports.al', SPAWN);
    const P = open(dir + '/spawnports.al');
    const n = P.error ? null : P.GD.nodes[nodeOf(P, 'tell')];
    expect('spawn: the node knows it', n && n.spawn && /^spawn tell/.test(n.text), JSON.stringify(n) + (P.error || ''));
    const x = P.error ? null : api.gvPorts(P.M, 'tell', P.g);
    expect('spawn: the ports of tell as a node of its own are not those of the spawn node', x && x.outs.length == 1 && x.ins.length == 0,
        JSON.stringify(x));
}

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
