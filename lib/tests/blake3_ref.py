"""BLAKE3 in Python, written after the paper and the reference
implementation of the BLAKE3 team: the three modes, an output of any
length, the outboard of lib/blake3.al (the inner nodes of the tree from
the groups of 64 KiB up) and the proof of a range of groups.  Slow, and
plain on purpose: lib/tests/blake3_check.py checks it against the
official test vectors and lib/blake3.al against it; lib/tests/store_check.py
names objects with it."""
import struct

IV = (0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
      0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19)
PERM = (2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8)
CHUNK_START, CHUNK_END, PARENT, ROOT = 1, 2, 4, 8
KEYED, DERIVE_CONTEXT, DERIVE_MATERIAL = 16, 32, 64
CHUNK = 1024
GROUP = 65536
M = 0xFFFFFFFF


def compress(cv, m, counter, blen, flags):
    """The 16 words of the compression of the block m (16 words)."""
    v = list(cv) + list(IV[:4]) + [counter & M, (counter >> 32) & M, blen, flags]
    m = list(m)
    for rd in range(7):
        for i, (a, b, c, d) in enumerate(((0, 4, 8, 12), (1, 5, 9, 13), (2, 6, 10, 14), (3, 7, 11, 15),
                                          (0, 5, 10, 15), (1, 6, 11, 12), (2, 7, 8, 13), (3, 4, 9, 14))):
            v[a] = (v[a] + v[b] + m[2 * i]) & M
            x = v[d] ^ v[a]
            v[d] = ((x >> 16) | (x << 16)) & M
            v[c] = (v[c] + v[d]) & M
            x = v[b] ^ v[c]
            v[b] = ((x >> 12) | (x << 20)) & M
            v[a] = (v[a] + v[b] + m[2 * i + 1]) & M
            x = v[d] ^ v[a]
            v[d] = ((x >> 8) | (x << 24)) & M
            v[c] = (v[c] + v[d]) & M
            x = v[b] ^ v[c]
            v[b] = ((x >> 7) | (x << 25)) & M
        m = [m[p] for p in PERM]
    return [v[i] ^ v[i + 8] for i in range(8)] + [v[i + 8] ^ cv[i] for i in range(8)]


def words(block):
    return struct.unpack('<16I', block.ljust(64, b'\0'))


class Node:
    """What is compressed last for a chunk or a parent: as the root with
    the flag ROOT and the number of the output block as the counter,
    else with its own counter."""

    def __init__(self, cv, block, blen, flags, counter):
        self.cv, self.block, self.blen, self.flags, self.counter = cv, block, blen, flags, counter

    def value(self):
        return tuple(compress(self.cv, self.block, self.counter, self.blen, self.flags)[:8])

    def root(self, n):
        out = b''
        t = 0
        while len(out) < n:
            out += struct.pack('<16I', *compress(self.cv, self.block, t, self.blen, self.flags | ROOT))
            t += 1
        return out[:n]


def chunk(key, data, counter, flags):
    cv = key
    blocks = [data[i:i + 64] for i in range(0, len(data), 64)] or [b'']
    for i, b in enumerate(blocks[:-1]):
        cv = tuple(compress(cv, words(b), counter, 64, flags | (CHUNK_START if i == 0 else 0))[:8])
    last = flags | CHUNK_END | (CHUNK_START if len(blocks) == 1 else 0)
    return Node(cv, words(blocks[-1]), len(blocks[-1]), last, counter)


def parent(key, left, right, flags):
    return Node(key, left + right, 64, flags | PARENT, 0)


def split(n):
    """The largest power of two below n (n from 2)."""
    r = 1
    while r * 2 < n:
        r *= 2
    return r


def subtree(key, data, c0, flags):
    """The node of the bytes data, whose first chunk is number c0."""
    if len(data) <= CHUNK:
        return chunk(key, data, c0, flags)
    chunks = (len(data) + CHUNK - 1) // CHUNK
    left = split(chunks) * CHUNK
    return parent(key, subtree(key, data[:left], c0, flags).value(),
                  subtree(key, data[left:], c0 + left // CHUNK, flags).value(), flags)


def mode(kind='p', arg=b''):
    """The key words and the flags of a mode: p plain, k with a key of 32
    bytes, d a key derived for a context."""
    if kind == 'k':
        return struct.unpack('<8I', arg), KEYED
    if kind == 'd':
        return struct.unpack('<8I', subtree(IV, arg, 0, DERIVE_CONTEXT).root(32)), DERIVE_MATERIAL
    return IV, 0


def blake3(data, n=32, kind='p', arg=b''):
    key, flags = mode(kind, arg)
    return subtree(key, data, 0, flags).root(n)


def groups(n):
    return max(1, (n + GROUP - 1) // GROUP)


def tree(data, kind='p', arg=b''):
    """The hash (32 bytes) and the outboard of data: for every split of
    its groups, at (s - 1) * 64, the values of the groups before group s
    and of those from it on, as far as one node joins them."""
    key, flags = mode(kind, arg)
    g = groups(len(data))
    if g == 1:
        return subtree(key, data, 0, flags).root(32), b''
    nodes = [b''] * (g - 1)

    def walk(lo, hi):
        if hi - lo == 1:
            return subtree(key, data[lo * GROUP:(lo + 1) * GROUP], lo * (GROUP // CHUNK), flags).value()
        s = lo + split(hi - lo)
        left, right = walk(lo, s), walk(s, hi)
        nodes[s - 1] = struct.pack('<16I', *(left + right))
        return left + right if (lo, hi) == (0, g) else parent(key, left, right, flags).value()

    top = walk(0, g)
    return parent(key, top[:8], top[8:], flags).root(32), b''.join(nodes)


def proof(outboard, g, ga, gb):
    """The nodes that prove the groups ga..gb: every node on the way from
    the root to one of them, a node before those of its halves."""
    out = []

    def walk(lo, hi):
        if hi - lo < 2 or gb <= lo or ga >= hi:
            return
        s = lo + split(hi - lo)
        out.append(outboard[(s - 1) * 64:s * 64])
        walk(lo, s)
        walk(s, hi)

    walk(0, g)
    return b''.join(out)


def range_ok(id, length, ga, gb, nodes, data, kind='p', arg=b''):
    """Whether data is the groups ga..gb of the input of that length and
    hash, by the nodes of proof()."""
    key, flags = mode(kind, arg)
    g = groups(length)
    if not 0 <= ga < gb <= g:
        return False
    if g == 1:
        return not nodes and subtree(key, data, 0, flags).root(32) == id
    at = [0]

    def walk(lo, hi, want, root):
        if gb <= lo or ga >= hi:
            return True
        if hi - lo == 1:
            n = min(GROUP, length - lo * GROUP)
            piece = data[(lo - ga) * GROUP:(lo - ga) * GROUP + n]
            return len(piece) == n and subtree(key, piece, lo * (GROUP // CHUNK), flags).value() == want
        node = nodes[at[0]:at[0] + 64]
        at[0] += 64
        if len(node) != 64:
            return False
        w = struct.unpack('<16I', node)
        p = parent(key, w[:8], w[8:], flags)
        got = struct.unpack('<8I', p.root(32)) if root else p.value()
        if got != want:
            return False
        s = lo + split(hi - lo)
        return walk(lo, s, w[:8], False) and walk(s, hi, w[8:], False)

    return walk(0, g, struct.unpack('<8I', id), True) and at[0] == len(nodes)
