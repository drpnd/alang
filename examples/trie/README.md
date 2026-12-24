# trie: Poptrie and Palmtrie in alang

Two tables that a router or a packet filter searches for every packet,
each from the paper that describes it:

| Table | Finds | Paper |
|---|---|---|
| **Poptrie** (`poptrie.al`) | the route with the longest prefix that an IP address starts with | Asai and Ohara, "Poptrie: A Compressed Trie with Population Count for Fast and Scalable Software IP Routing Table Lookup", SIGCOMM 2015 |
| **Palmtrie** (`palmtrie.al`) | among keys of bits that are 0, 1 or \* ("don't care") the one of the highest priority that matches: the rule of a packet filter for a packet | Asai, "Palmtrie: A Ternary Key Matching Algorithm for IP Packet Filtering Rules", CoNEXT 2020 |

Both are tries whose nodes say with bit maps which of their branches
exist and find a branch by counting bits (`popcount`), so that a large
table stays small. Both have a lookup for many keys with one call, a
`kernel fn` whose loop the assembler runs for several keys at once when
the table does not fit into the caches of the processor ("Lookups that
wait for memory" below).

| File | What |
|---|---|
| `poptrie.al` | Poptrie: nodes of 6 bits with two bit maps, leaves, direct pointing, changes of single routes; lookups of IPv4 and IPv6 addresses, and of many IPv4 addresses at once (`poptrie_lookup4_n`) |
| `rib.al` | the routes themselves, a radix tree (the RIB); the Poptrie is made from it |
| `buddy.al` | the buddy allocator for the runs of nodes and leaves |
| `tables.al` | random numbers, and routing tables with the shape of the Internet's |
| `palmtrie.al` | the Palmtrie of a stride from 1 to 8 (with 1 the basic one of the paper, a ternary Patricia trie), entries added and taken away; Palmtrie+, its compact form for lookups, of one key and of many at once (`pplus_lookup_n`) |
| `acl.al` | the rules of a packet filter as ternary keys (prefixes, ranges of ports, TCP flags), the access list of a campus network that the paper measures (D_q), its two kinds of traffic, and a sorted list to compare with |
| `addr.al` | IPv4 and IPv6 addresses and prefixes read from text |
| `poptrie_demo.al`, `palmtrie_demo.al` | a small table step by step, and tables from files |
| `poptrie_bench.al`, `palmtrie_bench.al` | the measurements below |
| `tests/` | `run.sh`: both tables against the plainest way to find the same, with the loops as written and interleaved, and against a second implementation in Python (`trie_check.py`) |

## Building and running

From the top of the repository, with the compiler and the assembler
(`parser`, `dfvm-as`):

```bash
parser examples/trie/poptrie_demo.al poptrie_demo.dfasm
dfvm-as poptrie_demo.dfasm poptrie_demo --exec
./poptrie_demo
```

and the same for `palmtrie_demo`, `poptrie_bench` and `palmtrie_bench`.

```
poptrie_demo                      a table of seven routes, step by step
poptrie_demo ROUTES ADDRESS...    the next hop of every ADDRESS
poptrie_demo ROUTES -             the same for the addresses of the standard input

palmtrie_demo                     a list of six rules, step by step
palmtrie_demo RULES PACKET...     the rule for every PACKET
palmtrie_demo RULES -             the same for the packets of the standard input

poptrie_bench [ROUTES [HOSTS]]    million lookups a second, two tables
palmtrie_bench [Q...]             the same for the lists D_Q, Q from 0 to 16
```

`ROUTES` is a file with a route a line, IPv4 or IPv6, and `RULES` one
with a rule a line, of which the first that matches a packet wins:

```
# prefix next-hop                 # action protocol source ports destination ports [flag]
0.0.0.0/0 1                       permit tcp 10.1.0.0/16 any any 80-443
10.0.0.0/8 2                      deny tcp any any 10.0.0.0/8 23
10.1.2.0/24 4                     permit tcp any any 10.0.0.0/8 any ack
2001:db8::/32 6                   deny any any any any any
```

```
$ ./poptrie_demo routes.txt 10.1.2.3 192.0.2.1 2001:db8::1
10.1.2.3 4
192.0.2.1 1
2001:db8::1 6
$ ./palmtrie_demo rules.txt tcp,10.1.5.5,40000,192.0.2.7,443,syn tcp,192.0.2.7,40000,10.2.0.9,23,syn
tcp,10.1.5.5,40000,192.0.2.7,443,syn: rule 1 permit
tcp,192.0.2.7,40000,10.2.0.9,23,syn: rule 2 deny
```

## Poptrie

A routing table maps a prefix (`10.1.0.0/16`) to a next hop, and the
route of an address is the longest prefix that it starts with. Poptrie
is a trie that takes 6 bits of the address a step, so a node has 64
children; but a node is 24 bytes, not 64 pointers:

```
vector    bit v is 1 when child v is a node, 0 when it is a leaf
leafvec   bit v is 1 when the leaf of child v differs from the leaf before it
base1     where its child nodes start in the array of nodes
base0     where its leaves start in the array of leaves
```

The child nodes of a node lie next to each other, and so do its leaves.
Child `v` is node `base1 + popcount(vector & ((2 << v) - 1)) - 1`, or
the leaf at `base0 + popcount(leafvec & ((2 << v) - 1)) - 1`: a run of
equal leaves is stored once. The first `s` bits of an address (18 in the
paper) walk no trie: they are the index into an array of 2^s entries,
each a next hop or the node to go on from (direct pointing).

```alang
import "examples/trie/poptrie.al"

fn main() (r: i64) {
    let t = poptrie_new(18, 19, 22)          // s, and room for 2^19 nodes and 2^22 leaves
    let e = poptrie_route_add(t, 0x0a00000000000000, 0, 8, 7)     // 10.0.0.0/8 -> 7
    mut e = poptrie_route_add(t, 0x0a01000000000000, 0, 16, 8)    // 10.1.0.0/16 -> 8
    println(poptrie_lookup4(t, 0x0a010203))                       // 8
    mut e = poptrie_route_del(t, 0x0a01000000000000, 0, 16)
    println(poptrie_lookup4(t, 0x0a010203))                       // 7
    mut r = 0
}
```

An address is 128 bits as two numbers `(hi, lo)` with its first bit at
the top of `hi`; an IPv4 address `a` is `(a << 32, 0)`. A next hop is a
number from 1 to 65535, and 0 is "no route".

| Function | What |
|---|---|
| `poptrie_new(s, node_order, leaf_order)`, `poptrie_free(t)` | an empty table with a direct array of 2^s entries and room for 2^node_order nodes and 2^leaf_order leaves |
| `poptrie_route_add(t, hi, lo, len, hop)` | one route more, in the routes and in the trie: 0, or -1 when the table has no room (the trie is then as it was) |
| `poptrie_route_del(t, hi, lo, len)` | one route less: 0, 1 when there was no such route, -1 when the table has no room |
| `rib_add(t.rib, hi, lo, len, hop)`, then `poptrie_build(t)` | many routes at once: 0, or -1 when the table has no room |
| `poptrie_lookup(t, hi, lo)`, `poptrie_lookup4(t, a)` | the next hop of an address of 128 bits, of an IPv4 address |
| `poptrie_lookup4_n(t.dir, t.nodes, t.leaves, t.s, keys, out)` | the next hops of many IPv4 addresses, `out[i]` for `keys[i]` |
| `poptrie_bytes(t)` | the bytes of the parts of the table that are in use |

A change of one route makes again only the entries of the direct array
that the route covers, in new nodes and leaves; an entry is switched to
them with one store, and then the old ones go back to the buddy
allocator. A lookup that runs at the same time sees the old trie or the
new one (the paper's lock-free update; a program with several threads
would give the old nodes back only when no lookup is in them any more).
After any number of changes the table has as many nodes and leaves as
one made at once from the same routes (`tests/poptrie_test.al` checks
that).

## Palmtrie

A ternary key is a string of bits each of which is 0, 1 or \*. An entry
is such a key with a priority and a value; a lookup takes a key of plain
bits and gives the value of the entry with the highest priority among
those that match it. That is what the rules of a packet filter are:
addresses with prefixes, ports, flags, and "any" for the rest. A table
that is tried rule by rule takes as many steps as it has rules. The
paper gives three tries for it, and `palmtrie.al` has them:

- The **basic Palmtrie** is a Patricia trie with three branches at a
  node, for 0, 1 and \*. A lookup follows two of them at every node: that
  of the key's bit and that of \*.
- **Palmtrie_k** tests k bits at a node (its stride): 2^k branches for
  chunks of plain bits, and 2^k - 1 more for chunks with a \* in them, by
  the bits in front of their first \*. The chunk behind such a branch
  starts right behind the \*. A lookup follows k + 1 branches at a node,
  keeps the nodes still to visit on a stack of its own, and leaves out a
  subtree whose highest priority cannot beat what it has found.
- **Palmtrie+** is Palmtrie_k made compact, as Poptrie does with a
  routing table: the nodes lie in one array, the branches of a node next
  to each other, and a node holds two bit maps and two indexes instead
  of 2^(k+1) - 1 pointers. It is made from a Palmtrie_k
  (`palmtrie_commit`).

Here one structure is the first two: a Palmtrie with a stride from 1 to
8, which with 1 is the basic one. Entries are added to it and taken
away, and it can be searched as it is; the fast lookup is that of its
Palmtrie+.

```alang
import "examples/trie/acl.al"

fn main() (r: i64) {
    let t = palmtrie_new(8)
    // priority 2, value 1: TCP from 10.1.0.0/16 to the ports 80-443 of anyone
    let keys = acl_add(t, 2, 1, ACL_TCP, 0x0a010000, 16, 0, 65535, 0, 0, 80, 443, 0, 0)
    // priority 1, value 2: everything else
    mut keys = keys + acl_add(t, 1, 2, ACL_ANY, 0, 0, 0, 65535, 0, 0, 0, 65535, 0, 0)
    println(keys)                                    // 9: the range of ports is 8 keys
    let p = palmtrie_commit(t)                       // the Palmtrie+
    let stack: [u32] = make([u32], PALM_STACK)
    let (hi, lo) = acl_key(0x0a010505, 0xc0000207, ACL_TCP, 40000, 443, TCP_SYN)
    println(pplus_lookup(p, hi, lo, stack))          // 1
    println(palmtrie_lookup(t, hi, lo))              // 1
    mut r = 0
}
```

A key is 128 bits as `(hi, lo)`, and a ternary key has a second pair,
the mask, with a 1 for every \*. `acl.al` puts the fields of a packet
into the 128 bits (addresses, protocol, ports, TCP flags) and turns a
rule into keys: a prefix is its bits and then \*, "any" is all \*, and a
range of ports is a key for every block of 2^j ports in it.

| Function | What |
|---|---|
| `palmtrie_new(k)`, `palmtrie_free(t)` | an empty Palmtrie of the stride k |
| `palmtrie_add(t, dhi, dlo, mhi, mlo, prio, val)` | an entry with the key `(dhi, dlo)`, whose \* are the 1 bits of `(mhi, mlo)`, a priority from 0 and a value that is not 0. An entry with that key gets the priority and the value if the priority is not lower than its own: 0, or 1 when it stays as it is |
| `palmtrie_del(t, dhi, dlo, mhi, mlo)` | the entry of that key is taken away: 0, or 1 when there was none |
| `palmtrie_lookup(t, hi, lo)` | the value for a key, 0 when nothing matches |
| `palmtrie_commit(t)`, `pplus_free(p)`, `pplus_bytes(p)` | the Palmtrie+ of the entries that t has now |
| `pplus_lookup(p, hi, lo, stack)` | the value for a key |
| `pplus_lookup_n(p, keys, out, stack)` | the values for many keys: `out[i]` for `(keys[2 * i], keys[2 * i + 1])` |
| `acl_key(src, dst, proto, sport, dport, flags)` | the key of a packet |
| `acl_add(t, prio, val, proto, src, slen, sp_lo, sp_hi, dst, dlen, dp_lo, dp_hi, flags, fmask)` | a rule as its keys; how many they are |
| `acl_campus(t, q)`, `acl_uniform(t, g, keys)`, `acl_scan(g, keys, first)` | the list D_q of the paper (18 · 2^q keys) and its two kinds of traffic |

## Lookups that wait for memory

A lookup in a table that does not fit into the caches of the processor
waits most of its time: it reads a node at an address that it has only
just computed, which the processor has to fetch from memory first,
about 100 ns each time. A second lookup could be under way meanwhile. That is
the idea of Deep Pipelining (Asai, "Deep Pipelining: Simultaneous
Multithreading of Software Routers", NetSoft 2019), and the Palmtrie
paper names it as what its lookup still lacks.

In alang nothing of it is written in the program. The lookups of many
keys are a `kernel fn` with a plain loop, one turn for each key:

```alang
kernel fn poptrie_lookup4_n(dir: [u32], nodes: [u64], leaves: [u16], s: i64, keys: [u32], out: [u16]) (r: i64) {
    let i: i64 = 0
    while i < keys.len && i < out.len {
        let a: u64 = keys[i]
        let d: u64 = dir[a >> (32 - s)]
        let hop: u64 = d & 0xffff
        if (d & POPTRIE_LEAF) == 0 {
            let key: u64 = a << (32 + s)
            let v: u64 = key >> 58
            let vec: u64 = nodes[d * 3]
            let lvec: u64 = nodes[d * 3 + 1]
            let b: u64 = nodes[d * 3 + 2]
            while ((vec >> v) & 1) != 0 {
                mut d = (b >> 32) + popcount(vec & ((2 << v) - 1)) - 1
                mut key = key << 6
                mut v = key >> 58
                mut vec = nodes[d * 3]
                mut lvec = nodes[d * 3 + 1]
                mut b = nodes[d * 3 + 2]
            }
            mut hop = leaves[(b & 0xffffffff) + popcount(lvec & ((2 << v) - 1)) - 1]
        }
        mut out[i] = hop
        mut i = i + 1
    }
    mut r = 0
}
```

The compiler sees that the turns of this loop do not depend on each
other (a turn reads `keys[i]`, writes `out[i]`, and every other variable
it sets before it reads it), and says so in the DFVM assembly (a line
`.turns`). The assembler then writes the loop twice: as it stands, and
interleaved, where 16 turns are under way at once. In the interleaved
code a turn that comes to a load whose address it has just computed
from loaded data asks the processor for that memory (a prefetch), and
another turn goes on; when its own turn comes again, the memory is
there. The variables of a turn stay in registers between two such
places, and only those that are needed later are kept in memory while
other turns run. A program that looks up keys in bunches (32 packets at
a time) gets the same: what the loop has learned stays from one call to
the next.

Interleaved code is slower when the table is in the caches, since
nothing waits there. So the program measures while it runs which of the
two is faster for the table and the keys it has, and takes that one
(`--pipeline=1`, the default; `--pipeline=0` leaves the loops as they
are written, `--pipeline=2` always interleaves, and `--turns=N` sets how
many turns are under way). `dfvm-as --loops` says what became of every
loop: `turns interleaved, 16 at once, 3 loads that wait, when that is
measured to be faster`. The mechanism is in `dfvm/ASSEMBLY.md`, "Turns
that wait for memory", and how to write such a loop in
`docs/guide/kernels.md`, "Lookups that wait for memory".

The Palmtrie+ lookup is such a loop too, although a turn of it is a
search with a stack: the stack is `frame([u32], 256)`, memory in the
frame of the function that every turn has for itself.

## Measurements

Millions of lookups a second on one core, the best of several runs, on
an Apple M5 Max (macOS) and on a virtual machine on an AMD EPYC of the
Zen 3 generation (Linux). "One by one" is a call
for each key; the other columns are one call for all keys, with the loop
as written (`--pipeline=0`), as the program chooses while it runs (the
default) and always interleaved (`--pipeline=2`).

**Poptrie** (`poptrie_bench`, s = 18, 2^20 random addresses). "Internet"
is a table with the shape of the IPv4 table of the Internet (910,511
routes, 6.6 MB); "Hosts" is 3,559,832 single addresses of 10.0.0.0/8, a
table of 118 MB.

| Table | Machine | One by one | As written | Chosen while it runs | Interleaved |
|---|---|---|---|---|---|
| Internet | M5 Max | 120 | 220 | 221 | 167 |
| Internet | Zen 3 | 24 | 56 | 63 | 64 |
| Hosts | M5 Max | 28 | 41 | 70 | 71 |
| Hosts | Zen 3 | 4.0 | 7.5 | 23.6 | 22.7 |

For the large table the interleaved lookups are 1.7 times as fast on
the M5 Max and 3 times as fast on the Zen 3, and for the table of the
Internet, which lies in the caches of the M5 Max, the program stays with
the loop as written there (on the Zen 3 it does not quite fit, and
interleaving wins a little). In bunches of 32 addresses a call the
Hosts table gives 37 as written and 56 chosen on the M5 Max, 7.2 and
19.1 on the Zen 3. With `--turns=32` the M5 Max reaches 77 for Hosts;
the Zen 3 is fastest with the 16 of the default.

**Palmtrie** (`palmtrie_bench`, 2^18 packets). D_q is the access list
of a campus network of 2^q departments, 18 · 2^q ternary keys: D_8 has
4,608 keys, D_12 73,728 and D_16 1,179,648 (a Palmtrie+ of 88 MB with
the stride 6 and of 152 MB with the stride 8; made in 0.44 s plus 0.54 s
for the Palmtrie+ on the M5 Max). "Uniform" traffic is a packet for a
random key of the list, "scan" one address of the network after the
other. First the tables with a call for each packet:

| List, traffic | Machine | Sorted list | Palmtrie (8) | Palmtrie+ (6) | Palmtrie+ (8) |
|---|---|---|---|---|---|
| D_8, uniform | M5 Max | 0.32 | 2.0 | 5.4 | 4.9 |
| D_8, uniform | Zen 3 | 0.11 | 0.64 | 1.75 | 1.60 |
| D_16, uniform | M5 Max | | 0.19 | 3.7 | 2.9 |
| D_16, uniform | Zen 3 | | 0.20 | 0.94 | 0.78 |

and the Palmtrie+ with one call for all packets:

| List, traffic | Stride | M5 Max: as written | chosen | interleaved | Zen 3: as written | chosen | interleaved |
|---|---|---|---|---|---|---|---|
| D_8, uniform | 6 | 10.1 | 10.1 | 6.1 | 4.18 | 4.13 | 2.46 |
| D_8, scan | 6 | 12.3 | 13.6 | 12.2 | 4.76 | 4.64 | 3.77 |
| D_12, uniform | 6 | 8.2 | 8.2 | 5.9 | 3.08 | 3.18 | 2.24 |
| D_12, scan | 6 | 10.5 | 11.5 | 10.3 | 4.08 | 4.12 | 3.33 |
| D_16, uniform | 6 | 5.4 | 5.7 | 5.8 | 1.47 | 2.00 | 1.91 |
| D_16, uniform | 8 | 3.7 | 5.0 | 5.1 | 1.04 | 1.72 | 1.72 |
| D_16, scan | 6 | 7.9 | 10.3 | 9.4 | 2.37 | 2.90 | 2.87 |
| D_16, scan | 8 | 4.4 | 7.2 | 7.4 | 1.47 | 2.14 | 2.12 |

A lookup in a Palmtrie+ visits about ten nodes, and only two or three
of them are not in the caches, so interleaving gains less here than for
Poptrie: up to 1.6 times on the M5 Max and 1.65 times on the Zen 3 for
the largest list, and little or nothing for the lists that fit into the
caches, where the program stays with the loop as written most of the
time. The numbers of the choice move by a few percent from run to run:
it is made from what the program measures, and when the two ways are
close it may be either. The stride 6 is the faster one in every row
here: a node of the stride 8 is ten numbers in two lines of the cache,
one of the stride 6 is six numbers in one.

The lists and the traffic are made as the papers describe theirs, but
they are not the same data, and the numbers are not to be set beside
those of the papers.

## Tests

```bash
bash examples/trie/tests/run.sh
```

- `tests/poptrie_test.al`: lookups against the radix tree for random
  addresses and the edges of routes, for five sizes of the direct array;
  routes added and taken away one by one, the same nodes and leaves as a
  new build, a full table that refuses routes; IPv6 (32 checks).
- `tests/palmtrie_test.al`: the Palmtrie and the Palmtrie+ of every
  stride against a look at every entry, for three kinds of random keys,
  entries taken away and added again, the access lists D_q, lookups of
  many keys at once (109 checks).
- Both are built with `--pipeline=0`, the default and `--pipeline=2`,
  and the loops of the three lookups of many keys must be interleaved.
- `tests/trie_check.py` makes 7,000 random routes and 440 random rules,
  asks the two demos for 12,000 addresses and 12,000 packets, and
  compares every answer with the longest prefix and the first matching
  rule as Python finds them.
- The benchmarks run with small tables and say that every way of
  looking up gave the same.
