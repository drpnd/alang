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
| `poptrie_bench.al`, `palmtrie_bench.al` | the measurements below, on tables that they make and on the files of the C code of the papers |
| `compare/` | `run.sh`: the same tables and packets through the reference implementations in C and through this code; `poptrie_c.c` and `palmtrie_c.c` time the C libraries |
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
poptrie_bench FILE [PREFIX]       the same for the routes of FILE (next hops may be addresses)
palmtrie_bench [Q...]             the same for the lists D_Q, Q from 0 to 16
palmtrie_bench LIST PACKETS       the same for a list and packets in the files of the C code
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

What is gained is gained over the same loop as alang runs it as
written. How both stand beside C code, whose short loop a large
processor overlaps by itself, is in "Beside the C code of the papers"
below.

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
| D_8, uniform | M5 Max | 0.27 | 1.9 | 4.6 | 4.5 |
| D_8, uniform | Zen 3 | 0.10 | 0.64 | 1.52 | 1.34 |
| D_16, uniform | M5 Max | | 0.18 | 2.9 | 2.4 |
| D_16, uniform | Zen 3 | | 0.21 | 0.74 | 0.62 |

and the Palmtrie+ with one call for all packets:

| List, traffic | Stride | M5 Max: as written | chosen | interleaved | Zen 3: as written | chosen | interleaved |
|---|---|---|---|---|---|---|---|
| D_8, uniform | 6 | 10.0 | 9.5 | 6.9 | 5.01 | 5.04 | 3.83 |
| D_8, scan | 6 | 14.5 | 16.7 | 16.4 | 6.46 | 6.58 | 7.03 |
| D_12, uniform | 6 | 8.2 | 7.6 | 6.3 | 3.65 | 3.73 | 3.51 |
| D_12, scan | 6 | 12.2 | 16.4 | 15.8 | 5.29 | 5.97 | 6.45 |
| D_16, uniform | 6 | 4.5 | 5.6 | 5.0 | 1.32 | 2.47 | 2.60 |
| D_16, uniform | 8 | 3.2 | 4.6 | 4.6 | 1.09 | 1.67 | 1.72 |
| D_16, scan | 6 | 6.9 | 13.0 | 13.2 | 2.39 | 4.81 | 5.40 |
| D_16, scan | 8 | 4.2 | 6.9 | 6.9 | 1.48 | 2.06 | 2.08 |

A lookup in a Palmtrie+ visits ten to twenty nodes, and only some of
them are not in the caches, so interleaving gains less here than for
Poptrie: up to 1.9 times on the M5 Max and 2 times on the Zen 3 for the
largest list, and nothing for uniform traffic in the lists that fit
into the caches. The numbers of the choice move by a few percent from
run to run: it is made from what the program measures, and it is not
always the better way (D_8 and D_12 with uniform traffic on the M5
Max). The stride 6 is the faster one in every row here: a node of the
stride 8 is ten numbers in two lines of the cache, one of the stride 6
is six numbers in one, and the lookup of the stride 6 is the one that
was written for the few registers of a kernel function (next section).

These tables and lists are made as the papers describe theirs. The
next section has the papers' own files.

## Beside the C code of the papers

The reference implementations in C (github.com/drpnd/poptrie at
`5373bb0`, github.com/drpnd/palmtrie at `94bf31c`) and this code,
measured on the same files with the same keys:

```bash
bash examples/trie/compare/run.sh POPTRIE_DIR PALMTRIE_DIR
```

The script compiles the C libraries of the two checkouts (it writes
nothing there) with two small programs of `compare/` that time
`poptrie_lookup()` and `palmtrie_lookup()` as the alang benchmarks time
their own lookups, and gives the alang benchmarks the same files. C is
compiled with `-O3` (Apple clang 21 on the Mac, gcc 15 with `-mpopcnt`
on the Zen 3), the Palmtrie library with keys of 128 bits
(`-DPALMTRIE_SHORT=1`), as its `run_evaluation.sh` builds it. Both sides
find the same for every key: the sums of all results agree in every
row. Millions of lookups a second:

**Poptrie**, 2^20 random addresses. "LINX" is the table of the C
repository (`tests/linx-rib.20141217.0000-p46.txt`, 518,231 routes, 1.7
MB as a Poptrie), "4M addresses" four million single addresses of
10.0.0.0/8 that the script makes (118 MB):

| Table | Machine | C | alang: a call for each key | one call, as written | one call, default |
|---|---|---|---|---|---|
| LINX | M5 Max | 812 | 228 | 740 | 759 |
| LINX | Zen 3 | 279 | 53 | 147 | 156 |
| 4M addresses | M5 Max | 60 | 26 | 37 | 67 |
| 4M addresses | Zen 3 | 13.8 | 4.0 | 7.2 | 23.5 |

In the caches the C code is the faster one: alang's loop over the keys
keeps up with a call of the C library for each key on the M5 Max and is
half as fast on the Zen 3, and a call of alang for each key is 2 to 5
times slower than one of C. (With `-flto`, which puts the C lookup into
the loop of the program that calls it, C reaches 1247 and 91 on the M5
Max, 328 and 14.7 on the Zen 3.) For the table that is larger than the
caches, the interleaved loop of alang is 1.7 times as fast as the C
code on the Zen 3. On the M5 Max it only draws level: that processor
overlaps the lookups of the short C loop by itself, and the loop that
alang writes is too long for it to do so.

**Palmtrie+**, the lists of the paper (`datasets/tcam/acl-D8.tcam`,
`acl-D12.tcam`, `acl-D16.tcam`) with its two files of packets:
`tests/traffic.sfl2` (1,179,648 packets) and `tests/acl-1000.ross` (the
scan, 2^24 packets). The alang columns are the stride 6:

| List, packets | Machine | C, stride 8 | C, stride 6 | alang: a call for each packet | one call, as written | one call, default |
|---|---|---|---|---|---|---|
| D_8, sfl | M5 Max | 21.2 | 17.9 | 3.4 | 8.1 | 7.6 |
| D_8, sfl | Zen 3 | 9.9 | 9.7 | 1.0 | 3.9 | 4.0 |
| D_8, ross | M5 Max | 32.2 | 28.7 | 4.5 | 9.4 | 10.1 |
| D_8, ross | Zen 3 | 13.3 | 15.1 | 1.4 | 5.1 | 5.2 |
| D_12, sfl | M5 Max | 18.3 | 13.3 | 2.4 | 5.6 | 5.6 |
| D_12, sfl | Zen 3 | 7.4 | 6.3 | 0.7 | 2.6 | 2.6 |
| D_12, ross | M5 Max | 24.0 | 24.6 | 3.4 | 7.1 | 7.2 |
| D_12, ross | Zen 3 | 10.1 | 11.2 | 1.05 | 4.3 | 4.3 |
| D_16, sfl | M5 Max | 6.6 | 5.0 | 1.5 | 3.3 | 4.1 |
| D_16, sfl | Zen 3 | 2.3 | 1.7 | 0.47 | 1.05 | 1.85 |
| D_16, ross | M5 Max | 21.0 | 19.5 | 3.5 | 7.9 | 8.0 |
| D_16, ross | Zen 3 | 6.3 | 7.2 | 1.05 | 3.7 | 3.8 |

Here the C code is 2 to 3.4 times as fast as the best that alang does,
and 4 to 11 times as fast as a call of alang for each packet. Only for
the largest list with packets all over it (D_16, sfl) does the
interleaved loop come near: 4.1 against 5.0 and 6.6 on the M5 Max, 1.85
against 1.7 and 2.3 on the Zen 3.

Both visit the same nodes, 14 to 24 for a lookup in these lists; the
difference is the code of a visit. A `kernel fn` gives a variable a
register for the whole function, 15 of them on aarch64 and 6 on x86-64,
and the other variables live in memory; it checks every index; and the
assembler writes the code of one DFVM instruction after the other,
without an optimizer. clang and gcc keep everything of this loop in
registers and check nothing. The lookup for strides up to 6
(`pplus_lookup6_n`) was written a second time for few variables, which
made it 1.1 to 1.3 times as fast on the M5 Max and 1.4 to 1.5 times on
the Zen 3; the one for the stride 8 still has some forty, and so the
stride 8, the faster one in C, is the slower one here. What would close more of the gap is in the compiler and the
assembler, not in these files: registers for variables by where they
live, and checks of an index left out where a check before covers it.

Making the tables is the other way round for Poptrie: the C code reads
the routes of LINX and adds them one by one in 1.3 s on the M5 Max,
where this code reads the file in 0.28 s and makes the trie in 27 ms.
For D_16 the C code takes 0.8 s to read the list into a Palmtrie and 1.0
to 1.4 s for the Palmtrie+, this code 2.9 s and 0.6 s.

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
  rule as Python finds them. It also gives the two benchmarks a routing
  table and a list with packets in the forms of the C code, and compares
  the sums of their results with its own.
- The benchmarks run with small tables and say that every way of
  looking up gave the same.
