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
| `pplus_lookup(p, hi, lo, stack)` | the value for a key (through the kernel function of the stride, when there is one) |
| `pplus_walk(p, hi, lo, stack)` | the same by the lookup as the paper has it, for every stride |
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
search with a stack: the stack is `frame([u32], 64)`, memory in the
frame of the function that every turn has for itself. Where such a
loop reads memory that is there already behind a branch (the mask of a
leaf, in the node it has just read), it says so with a `prefetch` of
it, and no turn waits there.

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
| Internet | M5 Max | 144 | 240 | 240 | 161 |
| Internet | Zen 3 | 27 | 59 | 64 | 66 |
| Hosts | M5 Max | 32 | 43 | 65 | 56 |
| Hosts | Zen 3 | 4.9 | 7.9 | 24.0 | 23.7 |

For the large table the interleaved lookups are 1.5 times as fast on
the M5 Max and 3 times as fast on the Zen 3, and for the table of the
Internet, which lies in the caches of the M5 Max, the program stays with
the loop as written there (on the Zen 3 it does not quite fit, and
interleaving wins a little). In bunches of 32 addresses a call the
Hosts table gives 39 as written and 52 chosen on the M5 Max, 7.6 and
20.5 on the Zen 3.

**Palmtrie** (`palmtrie_bench`, 2^18 packets). D_q is the access list
of a campus network of 2^q departments, 18 · 2^q ternary keys: D_8 has
4,608 keys, D_12 73,728 and D_16 1,179,648 (a Palmtrie+ of 88 MB with
the stride 6 and of 152 MB with the stride 8; made in 0.44 s plus 0.54 s
for the Palmtrie+ on the M5 Max). "Uniform" traffic is a packet for a
random key of the list, "scan" one address of the network after the
other. First the tables with a call for each packet:

| List, traffic | Machine | Sorted list | Palmtrie (8) | Palmtrie+ (6) | Palmtrie+ (8) |
|---|---|---|---|---|---|
| D_8, uniform | M5 Max | 0.27 | 2.6 | 15.0 | 9.8 |
| D_8, uniform | Zen 3 | 0.12 | 0.98 | 5.8 | 4.8 |
| D_16, uniform | M5 Max | | 0.18 | 4.4 | 3.1 |
| D_16, uniform | Zen 3 | | 0.24 | 1.5 | 1.2 |

and the Palmtrie+ with one call for all packets:

| List, traffic | Stride | M5 Max: as written | chosen | interleaved | Zen 3: as written | chosen | interleaved |
|---|---|---|---|---|---|---|---|
| D_8, uniform | 6 | 17.6 | 17.0 | 6.4 | 6.86 | 6.86 | 3.87 |
| D_8, scan | 6 | 31.3 | 28.4 | 17.4 | 9.94 | 10.03 | 8.09 |
| D_12, uniform | 6 | 12.6 | 12.8 | 5.9 | 4.72 | 4.46 | 3.56 |
| D_12, scan | 6 | 22.2 | 22.8 | 17.6 | 7.79 | 8.30 | 8.18 |
| D_16, uniform | 6 | 5.7 | 5.6 | 5.9 | 1.45 | 2.93 | 3.02 |
| D_16, uniform | 8 | 3.5 | 4.5 | 4.7 | 1.16 | 2.55 | 2.58 |
| D_16, scan | 6 | 13.3 | 14.3 | 13.8 | 3.27 | 6.16 | 6.30 |
| D_16, scan | 8 | 5.6 | 8.3 | 8.0 | 2.02 | 4.32 | 4.06 |

A call for each packet goes through the same code as one call for all
(`pplus_lookup` sends its key through the kernel function of the
stride), so it costs little more: the start of a kernel function for
every packet.

A lookup in a Palmtrie+ visits ten to twenty nodes, and only some of
them are not in the caches, so interleaving gains less here than for
Poptrie, and only for the largest list: 2 times on the Zen 3, 1.3 to
1.5 times with the stride 8 on the M5 Max, and nothing with the stride
6 there, whose lookups that processor overlaps by itself. For the lists
that fit into the caches the interleaved loop is the slower one by far
(a lookup is put aside at every node it comes to), and the program
stays with the loop as written. The numbers of the choice move by a
few percent from run to run: it is made from what the program
measures. The stride 6 is the faster one in every row here: a node of
the stride 8 is ten numbers in two lines of the cache, one of the
stride 6 is six numbers in one.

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
| LINX | M5 Max | 748 | 327 | 861 | 863 |
| LINX | Zen 3 | 279 | 61 | 163 | 174 |
| 4M addresses | M5 Max | 53 | 33 | 45 | 56 |
| 4M addresses | Zen 3 | 13.8 | 5.0 | 8.2 | 24.2 |

On the M5 Max alang's loop over the keys, as the program chooses it,
is ahead of a call of the C library for each key, in the caches and
out of them; a call of alang
for each key is half as fast as one of C. (With `-flto`, which puts
the C lookup into the loop of the program that calls it, C reached
1247 and 91 there.) On the Zen 3 the C code is 1.6 times as fast in
the caches, and for the table that is larger than the caches the
interleaved loop of alang is 1.75 times as fast as the C code.

**Palmtrie+**, the lists of the paper (`datasets/tcam/acl-D8.tcam`,
`acl-D12.tcam`, `acl-D16.tcam`) with its two files of packets:
`tests/traffic.sfl2` (1,179,648 packets) and `tests/acl-1000.ross` (the
scan, 2^24 packets). For each stride of alang: a call for each packet,
one call with the loop as written, one call as the program chooses:

| List, packets | Machine | C, stride 8 | C, stride 6 | alang, stride 6 | alang, stride 8 |
|---|---|---|---|---|---|
| D_8, sfl | M5 Max | 19.7 | 16.6 | 13.1, 14.8, 15.2 | 10.7, 11.9, 11.9 |
| D_8, sfl | Zen 3 | 9.9 | 9.7 | 4.9, 5.5, 5.7 | 4.8, 5.4, 5.4 |
| D_8, ross | M5 Max | 32.0 | 33.8 | 17.9, 21.1, 20.3 | 12.4, 13.9, 13.4 |
| D_8, ross | Zen 3 | 13.3 | 15.1 | 6.7, 8.0, 8.2 | 5.6, 6.5, 6.6 |
| D_12, sfl | M5 Max | 16.9 | 12.8 | 8.2, 9.9, 8.7 | 7.2, 8.0, 7.0 |
| D_12, sfl | Zen 3 | 7.4 | 6.3 | 3.2, 3.4, 3.5 | 3.2, 3.6, 3.5 |
| D_12, ross | M5 Max | 21.7 | 25.2 | 12.8, 14.5, 14.0 | 8.9, 9.6, 9.3 |
| D_12, ross | Zen 3 | 10.1 | 11.2 | 5.3, 6.0, 6.2 | 4.0, 4.6, 4.6 |
| D_16, sfl | M5 Max | 6.4 | 4.6 | 3.7, 3.6, 4.4 | 3.9, 3.7, 3.4 |
| D_16, sfl | Zen 3 | 2.3 | 1.7 | 1.1, 1.1, 2.2 | 1.4, 1.5, 2.0 |
| D_16, ross | M5 Max | 16.8 | 16.9 | 14.7, 16.1, 16.4 | 9.7, 10.2, 9.7 |
| D_16, ross | Zen 3 | 6.3 | 7.2 | 4.6, 5.1, 5.2 | 3.4, 3.8, 3.8 |

(The C numbers of the Zen 3, and all of `-flto`, are those of the
first comparison; the C code has not changed.) With the stride 6 on
the M5 Max this code reaches 58 to 97 % of the C code with the same
stride, and a call for each packet 50 to 87 %; on the Zen 3 it is 54
to 72 %, and ahead for the largest list with packets all over it (2.2
against 1.7), where the lookups take turns. The stride 8, the faster one in C for
most rows, is the slower one here.

### Where the time went

The first version of this comparison had the C code 2 to 3.4 times
ahead of the best that alang did, and 4 to 11 times ahead of a call of
alang for each packet (D_8 with sfl on the M5 Max: 21.2 and 17.9 for
C, 8.1 for one call, 3.4 for a call each). What closed most of that
was found with three tools, which are part of alang since
(`docs/guide/debugging.md`, "Where the time goes"): `lib/perf.al`
counts the instructions and the cycles of a stretch of code, `dfvm-as
--profile` says which functions, lines and instructions a program
spends its time in, and `dfvm-as --locals` says which variables of a
function live in registers.

A lookup in D_8 took 2000 instructions and 554 cycles in alang's
kernel function against 890 and 250 in the C code. Leaving out every
index check took away a sixth of the instructions and one cycle in
forty; the registers were not it either. The answer came from writing
alang's lookup the same way in C: clang's code of it was as slow as
alang's own, so the time was in how the lookup was written, and
changing that C piece by piece toward the loop of the paper showed
where:

- It counted bits (`popcount`) to find every branch in front of a \*,
  also the branch of no bits, which is the first of its row and needs
  no count. Most nodes with such branches have only that one. A count
  is one cycle on x86-64 and about twelve on an Apple processor, where
  the value goes through a vector register, and the count is on the
  way from a node to the next. The loop of the paper tests the
  branches one by one, and the C compiler sees that the first needs no
  count. This was most of the gap on the M5 Max and nothing on the
  Zen 3.
- The branch of the chunk, which is visited next, went onto the stack
  and came back: a store and a load on the way down. It is a variable
  now.
- The stack of a lookup, 1 KiB of the frame, was cleared for every
  packet: a seventh of the time on the M5 Max and a quarter on the
  Zen 3. With the branch of the chunk out of it, 64 numbers are enough.
- A call for each packet was a function of its own, written for every
  stride, 4 times as many instructions as the kernel function. Now
  the one key goes through the kernel function.

The rest is in the assembler and helps every program: variables that
are never needed at the same time share a register (the kernel of the
stride 8 keeps 27 of its 45 variables in the 15 registers of aarch64,
where it kept 15), a load has its address in
the instruction and goes straight into the register of its variable,
`x / 64` and `x % 64` are shifts, the frame of a kernel function is
cleared only when a variable needs it, and `popcount` is the one
instruction of the processor where it has one (the Apple processors
from the M4 on; the program asks when it starts). With that last one
the C code would gain too: compiled for such a processor, the same
lookup in C takes 244 cycles.

What is left: the C compiler keeps every value of the loop in
registers and checks no index; alang checks each index, has 6
registers for variables on x86-64, and its trie makes a lookup visit
18 nodes in D_8 where the trie of the C code makes it visit 16.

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
