"""Noise_NNpsk0_25519_ChaChaPoly_SHA256 in plain Python, written from the
papers: the other side for the tests of lib/secure.al (secure_check.py
and dfvm/daemon/tests).  Slow, and its time depends on the secrets: for
tests only."""
import hashlib, hmac, os, struct

P = 2**255 - 19
M = 0xffffffff
NAME = b'Noise_NNpsk0_25519_ChaChaPoly_SHA256'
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

    def __init__(self, connects, psk, prologue=HELLO, secret=None):
        self.connects = connects
        self.secret = secret or os.urandom(32)
        self.public = x25519(self.secret, (9).to_bytes(32, 'little'))
        self.h = self.ck = sha256(NAME)
        self.mix_hash(prologue)
        self.ck, h, self.key = hkdf(self.ck, psk, 3)
        self.mix_hash(h)
        self.n = 0

    def mix_hash(self, b):
        self.h = sha256(self.h + b)

    def mix_key(self, b):
        self.ck, self.key = hkdf(self.ck, b, 2)
        self.n = 0

    def write(self, text=b''):
        self.mix_hash(self.public)
        self.mix_key(self.public)
        if not self.connects:
            self.mix_key(x25519(self.secret, self.other))
        c = seal(self.key, self.n, self.h, text)
        self.n += 1
        self.mix_hash(c)
        return self.public + c

    def read(self, m):
        self.other = m[:32]
        self.mix_hash(self.other)
        self.mix_key(self.other)
        if self.connects:
            self.mix_key(x25519(self.secret, self.other))
        text = unseal(self.key, self.n, self.h, m[32:])
        self.n += 1
        self.mix_hash(m[32:])
        return text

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
            self.noise.read(self.exact(48))
        else:
            if self.exact(8) != HELLO:
                raise ValueError('not an encrypted connection')
            self.noise.read(self.exact(48))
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
    sides = [Noise(1, psk, b'John Galt', h('893e28b9dc6ca8d611ab664754b8ceb7bac5117349a4439a6b0569da977c464a')),
             Noise(0, psk, b'John Galt', h('bbdb4cdbd309f1a1f2e1456967fe288cadd6f712d65dc7b7793d5e63da6b375b'))]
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
