"""Noise_NNpsk0+hfs_25519+MLKEM768_ChaChaPoly_SHA256 in plain Python,
written from the papers: the other side for the tests of lib/secure.al
(secure_check.py and dfvm/daemon/tests).  Slow, and its time depends on
the secrets: for tests only."""
import hashlib, hmac, os, struct

P = 2**255 - 19
M = 0xffffffff
NAME = b'Noise_NNpsk0+hfs_25519+MLKEM768_ChaChaPoly_SHA256'
PLAIN = b'Noise_NNpsk0_25519_ChaChaPoly_SHA256'      # without ML-KEM, which has published vectors
HELLO = b'dfvm-n1\n'


def x25519(k, u):
    k = bytearray(k)
    k[0] &= 248
    k[31] = k[31] & 127 | 64
    k = int.from_bytes(k, 'little')
    u = int.from_bytes(u, 'little') % 2**255 % P
    x2, z2, x3, z3 = 1, 0, u, 1
    for t in range(254, -1, -1):
        bit = k >> t & 1
        if bit:
            x2, x3, z2, z3 = x3, x2, z3, z2
        a, b = x2 + z2, x2 - z2
        aa, bb = a * a % P, b * b % P
        e, da, cb = aa - bb, (x3 - z3) * a % P, (x3 + z3) * b % P
        x3, z3 = (da + cb) ** 2 % P, u * (da - cb) ** 2 % P
        x2, z2 = aa * bb % P, e * (aa + 121665 * e) % P
        if bit:
            x2, x3, z2, z3 = x3, x2, z3, z2
    return (x2 * pow(z2, P - 2, P) % P).to_bytes(32, 'little')


def block(key, counter, nonce):
    start = struct.unpack('<16I', b'expand 32-byte k' + key + struct.pack('<I', counter) + nonce)
    x = list(start)

    def quarter(a, b, c, d):
        for p, q, t, n in ((a, b, d, 16), (c, d, b, 12), (a, b, d, 8), (c, d, b, 7)):
            x[p] = (x[p] + x[q]) & M
            v = x[t] ^ x[p]
            x[t] = (v << n | v >> (32 - n)) & M

    for _ in range(10):
        for i in range(4):
            quarter(i, i + 4, i + 8, i + 12)
        for i in range(4):
            quarter(i, (i + 1) % 4 + 4, (i + 2) % 4 + 8, (i + 3) % 4 + 12)
    return struct.pack('<16I', *((a + b) & M for a, b in zip(x, start)))


def stream(key, nonce, text):
    out = bytearray()
    for i in range(0, len(text), 64):
        out += bytes(a ^ b for a, b in zip(text[i:i + 64], block(key, 1 + i // 64, nonce)))
    return bytes(out)


def poly1305(key, msg):
    r = int.from_bytes(key[:16], 'little') & 0x0ffffffc0ffffffc0ffffffc0fffffff
    s = int.from_bytes(key[16:], 'little')
    a = 0
    for i in range(0, len(msg), 16):
        a = (a + int.from_bytes(msg[i:i + 16] + b'\1', 'little')) * r % (2**130 - 5)
    return ((a + s) % 2**128).to_bytes(16, 'little')


def padded(b):
    return b + bytes(-len(b) % 16)


def aead_seal(key, nonce, ad, text):
    c = stream(key, nonce, text)
    lens = struct.pack('<QQ', len(ad), len(c))
    return c + poly1305(block(key, 0, nonce)[:32], padded(ad) + padded(c) + lens)


def seal(key, n, ad, text):
    return aead_seal(key, struct.pack('<IQ', 0, n), ad, text)


def unseal(key, n, ad, c):
    nonce = struct.pack('<IQ', 0, n)
    text = stream(key, nonce, c[:-16])
    if aead_seal(key, nonce, ad, text) != c:
        raise ValueError('the tag is wrong')
    return text


# === ML-KEM-768 (FIPS 203) ===

Q = 3329
ZETA = [pow(17, int(f'{i:07b}'[::-1], 2), Q) for i in range(128)]


def ntt(f):
    f, k, n = list(f), 1, 128
    while n >= 2:
        for start in range(0, 256, 2 * n):
            for j in range(start, start + n):
                t = ZETA[k] * f[j + n] % Q
                f[j + n], f[j] = (f[j] - t) % Q, (f[j] + t) % Q
            k += 1
        n //= 2
    return f


def ntt_back(f):
    f, k, n = list(f), 127, 2
    while n <= 128:
        for start in range(0, 256, 2 * n):
            for j in range(start, start + n):
                t = f[j]
                f[j] = (t + f[j + n]) % Q
                f[j + n] = ZETA[k] * (f[j + n] - t) % Q
            k -= 1
        n *= 2
    return [x * 3303 % Q for x in f]


def times(a, b):
    c = []
    for i in range(128):
        g = ZETA[i] ** 2 * 17 % Q
        c += [(a[2 * i] * b[2 * i] + a[2 * i + 1] * b[2 * i + 1] * g) % Q,
              (a[2 * i] * b[2 * i + 1] + a[2 * i + 1] * b[2 * i]) % Q]
    return c


def add(*polys):
    return [sum(x) % Q for x in zip(*polys)]


def pack(f, d):
    return sum(x << (d * i) for i, x in enumerate(f)).to_bytes(32 * d, 'little')


def unpack(b, d):
    v = int.from_bytes(b, 'little')
    return [v >> (d * i) & (1 << d) - 1 for i in range(256)]


def compress(f, d):
    return [((x << d) * 2 + Q) // (2 * Q) % (1 << d) for x in f]


def decompress(f, d):
    return [(x * Q * 2 + (1 << d)) // (2 << d) for x in f]


def matrix(rho, i, j):
    b, f = hashlib.shake_128(rho + bytes([j, i])).digest(168 * 12), []
    for k in range(0, len(b), 3):
        v = int.from_bytes(b[k:k + 3], 'little')
        f += [x for x in (v & 4095, v >> 12) if x < Q]
    return f[:256]


def small(seed, n):
    f = unpack(hashlib.shake_256(seed + bytes([n])).digest(128), 4)
    return [((v & 1) + (v >> 1 & 1) - (v >> 2 & 1) - (v >> 3)) % Q for v in f]


def kem_keys(seed):
    g = hashlib.sha3_512(seed[:32] + b'\3').digest()
    s = [ntt(small(g[32:], i)) for i in range(3)]
    e = [ntt(small(g[32:], i + 3)) for i in range(3)]
    t = [add(e[i], *(times(matrix(g[:32], i, j), s[j]) for j in range(3))) for i in range(3)]
    ek = b''.join(pack(f, 12) for f in t) + g[:32]
    return ek, b''.join(pack(f, 12) for f in s) + ek + hashlib.sha3_256(ek).digest() + seed[32:]


def kem_encrypt(ek, m, coins):
    t = [unpack(ek[384 * i:384 * i + 384], 12) for i in range(3)]
    y = [ntt(small(coins, i)) for i in range(3)]
    u = [add(ntt_back(add(*(times(matrix(ek[1152:], j, i), y[j]) for j in range(3)))), small(coins, 3 + i)) for i in range(3)]
    v = add(ntt_back(add(*(times(t[j], y[j]) for j in range(3)))), small(coins, 6), decompress(unpack(m, 1), 1))
    return b''.join(pack(compress(f, 10), 10) for f in u) + pack(compress(v, 4), 4)


def kem_wrap(ek, m):
    if any(x >= Q for i in range(3) for x in unpack(ek[384 * i:384 * i + 384], 12)):
        raise ValueError('no public key')
    g = hashlib.sha3_512(m + hashlib.sha3_256(ek).digest()).digest()
    return kem_encrypt(ek, m, g[32:]), g[:32]


def kem_unwrap(dk, c):
    u = [ntt(decompress(unpack(c[320 * i:320 * i + 320], 10), 10)) for i in range(3)]
    w = ntt_back(add(*(times(unpack(dk[384 * i:384 * i + 384], 12), u[i]) for i in range(3))))
    v = decompress(unpack(c[960:], 4), 4)
    m = pack(compress([(a - b) % Q for a, b in zip(v, w)], 1), 1)
    g = hashlib.sha3_512(m + dk[2336:2368]).digest()
    if kem_encrypt(dk[1152:2336], m, g[32:]) != c:
        return hashlib.shake_256(dk[2368:] + c).digest(32)
    return g[:32]


# === Noise ===


def sha256(b):
    return hashlib.sha256(b).digest()


def hkdf(key, b, n):
    t = hmac.new(key, b, hashlib.sha256).digest()
    out, last = [], b''
    for i in range(n):
        last = hmac.new(t, last + bytes([i + 1]), hashlib.sha256).digest()
        out.append(last)
    return out


class Noise:
    """One side of a connection; connects is 1 on the side that connects."""

    def __init__(self, connects, psk, prologue=HELLO, secret=None, name=NAME):
        self.connects = connects
        self.kem = name == NAME
        self.secret = secret or os.urandom(32)
        self.public = x25519(self.secret, (9).to_bytes(32, 'little'))
        self.h = self.ck = sha256(name)
        self.mix_hash(prologue)
        self.ck, h, self.key = hkdf(self.ck, psk, 3)
        self.mix_hash(h)
        self.n = 0

    def mix_hash(self, b):
        self.h = sha256(self.h + b)

    def mix_key(self, b):
        self.ck, self.key = hkdf(self.ck, b, 2)
        self.n = 0

    def hide(self, text):
        c = seal(self.key, self.n, self.h, text)
        self.n += 1
        self.mix_hash(c)
        return c

    def show(self, c):
        text = unseal(self.key, self.n, self.h, c)
        self.n += 1
        self.mix_hash(c)
        return text

    def write(self, text=b''):
        m = self.public
        self.mix_hash(self.public)
        self.mix_key(self.public)
        if self.connects and self.kem:
            ek, self.dk = kem_keys(os.urandom(64))
            m += self.hide(ek)
        if not self.connects:
            self.mix_key(x25519(self.secret, self.other))
            if self.kem:
                c, key = kem_wrap(self.ek, os.urandom(32))
                m += self.hide(c)
                self.mix_key(key)
        return m + self.hide(text)

    def read(self, m):
        self.other, m = m[:32], m[32:]
        self.mix_hash(self.other)
        self.mix_key(self.other)
        if self.connects:
            self.mix_key(x25519(self.secret, self.other))
            if self.kem:
                self.mix_key(kem_unwrap(self.dk, self.show(m[:1104])))
                m = m[1104:]
        elif self.kem:
            self.ek = self.show(m[:1200])
            m = m[1200:]
        return self.show(m)

    def split(self):
        a, b = hkdf(self.ck, b'', 2)
        self.out, self.into = (a, b) if self.connects else (b, a)
        self.sent = self.got = 0

    def seal(self, text):
        self.sent += 1
        return seal(self.out, self.sent - 1, b'', text)

    def unseal(self, c):
        self.got += 1
        return unseal(self.into, self.got - 1, b'', c)


class Link:
    """A connection with lib/secure.al over the socket s; the shared secret
    is the text token."""

    def __init__(self, s, connects, token, hello=HELLO):
        self.s = s
        self.noise = Noise(connects, sha256(token))
        if connects:
            s.sendall(hello + self.noise.write())
            self.noise.read(self.exact(1152))
        else:
            if self.exact(8) != HELLO:
                raise ValueError('not an encrypted connection')
            self.noise.read(self.exact(1248))
            s.sendall(self.noise.write())
        self.noise.split()

    def exact(self, n):
        b = b''
        while len(b) < n:
            got = self.s.recv(n - len(b))
            if not got:
                raise EOFError('closed')
            b += got
        return b

    def record(self, text):
        c = self.noise.seal(text)
        return struct.pack('>H', len(c)) + c

    def send(self, text):
        for i in range(0, len(text), 65519):
            self.s.sendall(self.record(text[i:i + 65519]))

    def recv(self):
        """The text of the next record, b'' for a sign of life."""
        return self.noise.unseal(self.exact(struct.unpack('>H', self.exact(2))[0]))


def check_vectors():
    """This file against published vectors: what is wrong, or None."""
    h = bytes.fromhex
    if x25519(h('a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4'),
              h('e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c')) \
            != h('c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552'):
        return 'RFC 7748, 5.2'
    text = b"Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."
    if aead_seal(bytes(range(0x80, 0xa0)), h('070000004041424344454647'),
                 h('50515253c0c1c2c3c4c5c6c7'), text)[-16:] != h('1ae10b594f09e26a7e902ecbd0600691'):
        return 'RFC 8439, 2.8.2'
    # Noise_NNpsk0_25519_ChaChaPoly_SHA256 of vectors/cacophony.txt in
    # github.com/haskell-cryptography/cacophony
    psk = h('54686973206973206d7920417573747269616e20706572737065637469766521')
    sides = [Noise(1, psk, b'John Galt', h('893e28b9dc6ca8d611ab664754b8ceb7bac5117349a4439a6b0569da977c464a'), PLAIN),
             Noise(0, psk, b'John Galt', h('bbdb4cdbd309f1a1f2e1456967fe288cadd6f712d65dc7b7793d5e63da6b375b'), PLAIN)]
    messages = [
        ('4c756477696720766f6e204d69736573',
         'ca35def5ae56cec33dc2036731ab14896bc4c75dbb07a61f879f8e3afa4c794479b962b8aff8485742ac32f905ba45369e2465fb59e138a93d67a0d1266b6a54'),
        ('4d757272617920526f746862617264',
         '95ebc60d2b1fa672c1f46a8aa265ef51bfe38e7ccb39ec5be34069f144808843d6062704d5a9c422a8e834423f8c1feada7e8d0d910a1a2cd030fb584221e3'),
        ('462e20412e20486179656b', 'e632c3763d7669067383433197a3baddf146e9e70ad4b4e9e59e0f'),
        ('4361726c204d656e676572', '64c6bee32ea91c8474bb4c21d7a700109ad45af77b29764ba5eb1e'),
        ('4a65616e2d426170746973746520536179', 'e2fa0bed0603b62d3ccac2ecabbf3fe33f3e86514909b323361626266cb2471cc8'),
        ('457567656e2042f6686d20766f6e2042617765726b', '0c01dc9cec1fe4ddd692e8dd32188aa351088dc91183639a53b57aa4692b5ebdef8b8ca111')]
    for i, (text, wire) in enumerate(messages):
        a, b = sides[i % 2], sides[1 - i % 2]
        c = a.write(h(text)) if i < 2 else a.seal(h(text))
        if c != h(wire):
            return f'the Noise vector, message {i}'
        if (b.read(c) if i < 2 else b.unseal(c)) != h(text):
            return f'the Noise vector, reading message {i}'
        if i == 1:
            if a.h != b.h or a.h != h('f4d03dc34495c95729ea6de9e1b59004b59733102488b3e24bc441e0be208eaf'):
                return 'the digest of the Noise handshake'
            a.split()
            b.split()
    return None
