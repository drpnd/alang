#!/usr/bin/env python3
"""The kernels of lib/aes.al, written out from a model of them.

The model below is AES with the state bitsliced in eight words of 64 bits
(four blocks at a time, the S-box as the circuit of Boyar and Peralta, as
in BearSSL's aes_ct64) and GHASH with multiplications that keep holes
between the bits (BearSSL's ghash_ctmul64), in Python.  This program
checks the model against FIPS 197, the test cases of GCM and, where it is
there, the openssl command, then writes its kernels in alang between the
two marks in lib/aes.al.

    aes_gen.py            check the model, write the kernels
    aes_gen.py --check    1 when lib/aes.al does not have them as written"""
import os, re, struct, subprocess, shutil, sys

# --- the model ---

M = (1 << 64) - 1

def sbox(q):
    x0,x1,x2,x3,x4,x5,x6,x7 = q[7],q[6],q[5],q[4],q[3],q[2],q[1],q[0]
    y14 = x3 ^ x5; y13 = x0 ^ x6; y9 = x0 ^ x3; y8 = x0 ^ x5; t0 = x1 ^ x2
    y1 = t0 ^ x7; y4 = y1 ^ x3; y12 = y13 ^ y14; y2 = y1 ^ x0; y5 = y1 ^ x6
    y3 = y5 ^ y8; t1 = x4 ^ y12; y15 = t1 ^ x5; y20 = t1 ^ x1; y6 = y15 ^ x7
    y10 = y15 ^ t0; y11 = y20 ^ y9; y7 = x7 ^ y11; y17 = y10 ^ y11; y19 = y10 ^ y8
    y16 = t0 ^ y11; y21 = y13 ^ y16; y18 = x0 ^ y16
    t2 = y12 & y15; t3 = y3 & y6; t4 = t3 ^ t2; t5 = y4 & x7; t6 = t5 ^ t2
    t7 = y13 & y16; t8 = y5 & y1; t9 = t8 ^ t7; t10 = y2 & y7; t11 = t10 ^ t7
    t12 = y9 & y11; t13 = y14 & y17; t14 = t13 ^ t12; t15 = y8 & y10; t16 = t15 ^ t12
    t17 = t4 ^ t14; t18 = t6 ^ t16; t19 = t9 ^ t14; t20 = t11 ^ t16
    t21 = t17 ^ y20; t22 = t18 ^ y19; t23 = t19 ^ y21; t24 = t20 ^ y18
    t25 = t21 ^ t22; t26 = t21 & t23; t27 = t24 ^ t26; t28 = t25 & t27; t29 = t28 ^ t22
    t30 = t23 ^ t24; t31 = t22 ^ t26; t32 = t31 & t30; t33 = t32 ^ t24; t34 = t23 ^ t33
    t35 = t27 ^ t33; t36 = t24 & t35; t37 = t36 ^ t34; t38 = t27 ^ t36; t39 = t29 & t38
    t40 = t25 ^ t39
    t41 = t40 ^ t37; t42 = t29 ^ t33; t43 = t29 ^ t40; t44 = t33 ^ t37; t45 = t42 ^ t41
    z0 = t44 & y15; z1 = t37 & y6; z2 = t33 & x7; z3 = t43 & y16; z4 = t40 & y1
    z5 = t29 & y7; z6 = t42 & y11; z7 = t45 & y17; z8 = t41 & y10; z9 = t44 & y12
    z10 = t37 & y3; z11 = t33 & y4; z12 = t43 & y13; z13 = t40 & y5; z14 = t29 & y2
    z15 = t42 & y9; z16 = t45 & y14; z17 = t41 & y8
    t46 = z15 ^ z16; t47 = z10 ^ z11; t48 = z5 ^ z13; t49 = z9 ^ z10; t50 = z2 ^ z12
    t51 = z2 ^ z5; t52 = z7 ^ z8; t53 = z0 ^ z3; t54 = z6 ^ z7; t55 = z16 ^ z17
    t56 = z12 ^ t48; t57 = t50 ^ t53; t58 = z4 ^ t46; t59 = z3 ^ t54; t60 = t46 ^ t57
    t61 = z14 ^ t57; t62 = t52 ^ t58; t63 = t49 ^ t58; t64 = z4 ^ t59; t65 = t61 ^ t62
    t66 = z1 ^ t63
    s0 = t59 ^ t63; s6 = t56 ^ (t62 ^ M); s7 = t48 ^ (t60 ^ M); t67 = t64 ^ t65
    s3 = t53 ^ t66; s4 = t51 ^ t66; s5 = t47 ^ t65; s1 = t64 ^ (s3 ^ M); s2 = t55 ^ (t67 ^ M)
    q[7],q[6],q[5],q[4],q[3],q[2],q[1],q[0] = s0,s1,s2,s3,s4,s5,s6,s7

def swapn(q, i, j, cl, ch, s):
    a, b = q[i], q[j]
    q[i] = (a & cl) | ((b & cl) << s) & M
    q[j] = ((a & ch) >> s) | (b & ch)

def ortho(q):
    for i, j in ((0,1),(2,3),(4,5),(6,7)): swapn(q, i, j, 0x5555555555555555, 0xAAAAAAAAAAAAAAAA, 1)
    for i, j in ((0,2),(1,3),(4,6),(5,7)): swapn(q, i, j, 0x3333333333333333, 0xCCCCCCCCCCCCCCCC, 2)
    for i, j in ((0,4),(1,5),(2,6),(3,7)): swapn(q, i, j, 0x0F0F0F0F0F0F0F0F, 0xF0F0F0F0F0F0F0F0, 4)

def interleave_in(w):
    x = list(w)
    for k in range(4):
        x[k] |= (x[k] << 16); x[k] &= 0x0000FFFF0000FFFF
        x[k] |= (x[k] << 8); x[k] &= 0x00FF00FF00FF00FF
    return x[0] | (x[2] << 8), x[1] | (x[3] << 8)

def interleave_out(q0, q1):
    x0 = q0 & 0x00FF00FF00FF00FF; x1 = q1 & 0x00FF00FF00FF00FF
    x2 = (q0 >> 8) & 0x00FF00FF00FF00FF; x3 = (q1 >> 8) & 0x00FF00FF00FF00FF
    out = []
    for x in (x0, x1, x2, x3):
        x |= x >> 8; x &= 0x0000FFFF0000FFFF
        out.append((x | (x >> 16)) & 0xFFFFFFFF)
    return out

def sub_word(x):
    q = [0] * 8
    q[0] = x
    ortho(q); sbox(q); ortho(q)
    return q[0] & 0xFFFFFFFF

RCON = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1B, 0x36]

def keysched(key):
    n = len(key); rounds = {16: 10, 24: 12, 32: 14}[n]
    nk = n // 4; nkf = (rounds + 1) * 4
    sk = list(struct.unpack('<%dI' % nk, key)) + [0] * (nkf - nk)
    tmp = sk[nk - 1]; j = k = 0
    for i in range(nk, nkf):
        if j == 0:
            tmp = ((tmp << 24) | (tmp >> 8)) & 0xFFFFFFFF
            tmp = sub_word(tmp) ^ RCON[k]
        elif nk > 6 and j == 4:
            tmp = sub_word(tmp)
        tmp ^= sk[i - nk]; sk[i] = tmp
        j += 1
        if j == nk: j = 0; k += 1
    comp = []
    for i in range(0, nkf, 4):
        q = [0] * 8
        q[0], q[4] = interleave_in(sk[i:i + 4])
        q[1] = q[2] = q[3] = q[0]; q[5] = q[6] = q[7] = q[4]
        ortho(q)
        comp.append((q[0] & 0x1111111111111111) | (q[1] & 0x2222222222222222) | (q[2] & 0x4444444444444444) | (q[3] & 0x8888888888888888))
        comp.append((q[4] & 0x1111111111111111) | (q[5] & 0x2222222222222222) | (q[6] & 0x4444444444444444) | (q[7] & 0x8888888888888888))
    skey = []
    for c in comp:
        x0 = c & 0x1111111111111111; x1 = (c & 0x2222222222222222) >> 1
        x2 = (c & 0x4444444444444444) >> 2; x3 = (c & 0x8888888888888888) >> 3
        skey += [((x << 4) - x) & M for x in (x0, x1, x2, x3)]
    return rounds, skey

def shift_rows(q):
    for i in range(8):
        x = q[i]
        q[i] = ((x & 0x000000000000FFFF) | ((x & 0x00000000FFF00000) >> 4) | ((x & 0x00000000000F0000) << 12)
                | ((x & 0x0000FF0000000000) >> 8) | ((x & 0x000000FF00000000) << 8)
                | ((x & 0xF000000000000000) >> 12) | ((x & 0x0FFF000000000000) << 4)) & M

def rotr32(x): return ((x << 32) | (x >> 32)) & M

def mix_columns(q):
    r = [((x >> 16) | (x << 48)) & M for x in q]
    q0,q1,q2,q3,q4,q5,q6,q7 = q
    r0,r1,r2,r3,r4,r5,r6,r7 = r
    q[0] = q7 ^ r7 ^ r0 ^ rotr32(q0 ^ r0)
    q[1] = q0 ^ r0 ^ q7 ^ r7 ^ r1 ^ rotr32(q1 ^ r1)
    q[2] = q1 ^ r1 ^ r2 ^ rotr32(q2 ^ r2)
    q[3] = q2 ^ r2 ^ q7 ^ r7 ^ r3 ^ rotr32(q3 ^ r3)
    q[4] = q3 ^ r3 ^ q7 ^ r7 ^ r4 ^ rotr32(q4 ^ r4)
    q[5] = q4 ^ r4 ^ r5 ^ rotr32(q5 ^ r5)
    q[6] = q5 ^ r5 ^ r6 ^ rotr32(q6 ^ r6)
    q[7] = q6 ^ r6 ^ r7 ^ rotr32(q7 ^ r7)

def encrypt4(rounds, skey, blocks):
    # blocks: 4 blocks of 16 bytes
    w = struct.unpack('<16I', b''.join(blocks))
    q = [0] * 8
    for i in range(4):
        q[i], q[i + 4] = interleave_in(w[4 * i:4 * i + 4])
    ortho(q)
    def ark(u):
        for i in range(8): q[i] ^= skey[u * 8 + i]
    ark(0)
    for u in range(1, rounds):
        sbox(q); shift_rows(q); mix_columns(q); ark(u)
    sbox(q); shift_rows(q); ark(rounds)
    ortho(q)
    out = []
    for i in range(4):
        out += interleave_out(q[i], q[i + 4])
    data = struct.pack('<16I', *out)
    return [data[16 * i:16 * i + 16] for i in range(4)]

def bmul64(x, y):
    m = [0x1111111111111111, 0x2222222222222222, 0x4444444444444444, 0x8888888888888888]
    xs = [x & k for k in m]; ys = [y & k for k in m]
    z0 = (xs[0]*ys[0] ^ xs[1]*ys[3] ^ xs[2]*ys[2] ^ xs[3]*ys[1]) & M
    z1 = (xs[0]*ys[1] ^ xs[1]*ys[0] ^ xs[2]*ys[3] ^ xs[3]*ys[2]) & M
    z2 = (xs[0]*ys[2] ^ xs[1]*ys[1] ^ xs[2]*ys[0] ^ xs[3]*ys[3]) & M
    z3 = (xs[0]*ys[3] ^ xs[1]*ys[2] ^ xs[2]*ys[1] ^ xs[3]*ys[0]) & M
    return (z0 & m[0]) | (z1 & m[1]) | (z2 & m[2]) | (z3 & m[3])

def rev64(x):
    for mk, s in ((0x5555555555555555, 1), (0x3333333333333333, 2), (0x0F0F0F0F0F0F0F0F, 4), (0x00FF00FF00FF00FF, 8), (0x0000FFFF0000FFFF, 16)):
        x = (((x & mk) << s) | ((x >> s) & mk)) & M
    return ((x << 32) | (x >> 32)) & M

def ghash(y, h, data):
    y1, y0 = struct.unpack('>QQ', y); h1, h0 = struct.unpack('>QQ', h)
    h0r, h1r = rev64(h0), rev64(h1); h2 = h0 ^ h1; h2r = h0r ^ h1r
    data = data + bytes(-len(data) % 16)
    for i in range(0, len(data), 16):
        a, b = struct.unpack('>QQ', data[i:i + 16])
        y1 ^= a; y0 ^= b
        y0r, y1r = rev64(y0), rev64(y1); y2 = y0 ^ y1; y2r = y0r ^ y1r
        z0 = bmul64(y0, h0); z1 = bmul64(y1, h1); z2 = bmul64(y2, h2)
        z0h = bmul64(y0r, h0r); z1h = bmul64(y1r, h1r); z2h = bmul64(y2r, h2r)
        z2 ^= z0 ^ z1; z2h ^= z0h ^ z1h
        z0h = rev64(z0h) >> 1; z1h = rev64(z1h) >> 1; z2h = rev64(z2h) >> 1
        v0 = z0; v1 = z0h ^ z2; v2 = z1 ^ z2h; v3 = z1h
        v3 = ((v3 << 1) | (v2 >> 63)) & M; v2 = ((v2 << 1) | (v1 >> 63)) & M
        v1 = ((v1 << 1) | (v0 >> 63)) & M; v0 = (v0 << 1) & M
        v2 ^= v0 ^ (v0 >> 1) ^ (v0 >> 2) ^ (v0 >> 7)
        v1 ^= ((v0 << 63) ^ (v0 << 62) ^ (v0 << 57)) & M
        v3 ^= v1 ^ (v1 >> 1) ^ (v1 >> 2) ^ (v1 >> 7)
        v2 ^= ((v1 << 63) ^ (v1 << 62) ^ (v1 << 57)) & M
        y0, y1 = v2, v3
    return struct.pack('>QQ', y1, y0)

def gcm_seal(key, iv, aad, p):
    rounds, sk = keysched(key)
    enc = lambda blocks: encrypt4(rounds, sk, blocks)
    h = enc([bytes(16)] * 4)[0]
    j0 = iv + b'\0\0\0\1'
    c = b''
    ctr = 2
    for i in range(0, len(p), 64):
        blocks = [iv + struct.pack('>I', ctr + k) for k in range(4)]
        ks = b''.join(enc(blocks))
        chunk = p[i:i + 64]
        c += bytes(a ^ b for a, b in zip(chunk, ks))
        ctr += 4
    y = ghash(bytes(16), h, aad)
    y = ghash(y, h, c)
    y = ghash(y, h, struct.pack('>QQ', len(aad) * 8, len(c) * 8))
    ek = enc([j0] * 4)[0]
    return c, bytes(a ^ b for a, b in zip(y, ek))


def self_test():
    ok = True
    pt = bytes.fromhex('00112233445566778899aabbccddeeff')
    for key, want in ((bytes(range(16)), '69c4e0d86a7b0430d8cdb78070b4c55a'), (bytes(range(24)), 'dda97ca4864cdfe06eaf70a0ec0d7191'),
                      (bytes(range(32)), '8ea2b7ca516745bfeafc49904b496089')):
        r, sk = keysched(key)
        ok &= encrypt4(r, sk, [pt] * 4)[0].hex() == want
    c, t = gcm_seal(bytes(16), bytes(12), b'', bytes(16))
    ok &= c.hex() == '0388dace60b6a392f328c2b971b2fe78' and t.hex() == 'ab6e47d42cec13bdf53a67b21257bddf'
    tool = shutil.which('openssl')
    if tool:
        for n in (16, 24, 32):
            key = os.urandom(n)
            blocks = [os.urandom(16) for _ in range(4)]
            want = subprocess.run([tool, 'enc', '-aes-%d-ecb' % (n * 8), '-K', key.hex(), '-nopad'], input=b''.join(blocks), capture_output=True).stdout
            r, sk = keysched(key)
            ok &= b''.join(encrypt4(r, sk, blocks)) == want
    return ok


# --- the kernels in alang, from the model: the S-box statement by statement ---

SRC = open(os.path.abspath(__file__)).read()
stmts = []
for line in SRC[SRC.index('def sbox(q):'):SRC.index('def swapn')].split('\n')[2:]:
    for part in line.strip().split(';'):
        part = part.strip()
        if not part or part.startswith('q['):
            continue
        name, expr = [x.strip() for x in part.split('=', 1)]
        expr = re.sub(r'\((\w+) \^ M\)', r'!\1', expr)
        stmts.append((name, expr))

L = []
def emit(ind, s):
    L.append(' ' * ind + s)

def k_swaps(ind, tag, pairs, mask, s):
    for i, j in pairs:
        emit(ind, f'let {tag}{i}{j}: i64 = q{i}')
        emit(ind, f'mut q{i} = (q{i} & {mask}) | ((q{j} & {mask}) << {s})')
        emit(ind, f'mut q{j} = (({tag}{i}{j} >> {s}) & {mask}) | (q{j} & !{mask})')

def k_ortho(ind, tag):
    k_swaps(ind, tag + 'a', ((0,1),(2,3),(4,5),(6,7)), '0x5555555555555555', 1)
    k_swaps(ind, tag + 'b', ((0,2),(1,3),(4,6),(5,7)), '0x3333333333333333', 2)
    k_swaps(ind, tag + 'c', ((0,4),(1,5),(2,6),(3,7)), '0x0F0F0F0F0F0F0F0F', 4)

def k_rev64(ind, dst, x, tag):
    emit(ind, f'let {tag}: i64 = {x}')
    for m, s in (('0x5555555555555555', 1), ('0x3333333333333333', 2), ('0x0F0F0F0F0F0F0F0F', 4), ('0x00FF00FF00FF00FF', 8), ('0x0000FFFF0000FFFF', 16)):
        emit(ind, f'mut {tag} = (({tag} & {m}) << {s}) | (({tag} >> {s}) & {m})')
    emit(ind, f'let {dst}: i64 = ({tag} << 32) | (({tag} >> 32) & 4294967295)')

def k_bmul(ind, dst, x, y, tag):
    ms = ['m1', 'm2', 'm4', 'm8']
    for k in range(4):
        emit(ind, f'let {tag}x{k}: i64 = {x} & {ms[k]}')
        emit(ind, f'let {tag}y{k}: i64 = {y} & {ms[k]}')
    pairs = [((0,0),(1,3),(2,2),(3,1)), ((0,1),(1,0),(2,3),(3,2)), ((0,2),(1,1),(2,0),(3,3)), ((0,3),(1,2),(2,1),(3,0))]
    for k, ps in enumerate(pairs):
        emit(ind, f'let {tag}z{k}: i64 = {tag}x{ps[0][0]} * {tag}y{ps[0][1]}')
        for a, b in ps[1:]:
            emit(ind, f'mut {tag}z{k} = {tag}z{k} ^ ({tag}x{a} * {tag}y{b})')
    emit(ind, f'let {dst}: i64 = ({tag}z0 & m1) | ({tag}z1 & m2) | ({tag}z2 & m4) | ({tag}z3 & m8)')

def k_bswap(ind, v):
    emit(ind, f'mut {v} = (({v} & 0x00FF00FF00FF00FF) << 8) | (({v} >> 8) & 0x00FF00FF00FF00FF)')
    emit(ind, f'mut {v} = (({v} & 0x0000FFFF0000FFFF) << 16) | (({v} >> 16) & 0x0000FFFF0000FFFF)')
    emit(ind, f'mut {v} = ({v} << 32) | (({v} >> 32) & 4294967295)')

L.append('''// The four blocks of 16 bytes at w (8 words) encrypted in place with the
// round keys sk of rounds rounds, in constant time: the state is bitsliced
// (word i of q holds bit i of each of the 64 bytes) and the S-box is the
// circuit of Boyar and Peralta (as in BearSSL's aes_ct64).  rounds 0: the
// S-box of the low 32 bits of w[0] (for the round keys); rounds -1: w
// becomes the bitsliced form of its four blocks (a round key, in four
// copies).
kernel fn aes_run(w: [i64], sk: [i64], rounds: i64) (r: i64) {''')
for i in range(8):
    emit(4, f'let q{i}: i64 = 0')
emit(4, 'if rounds == 0 {')
emit(8, 'mut q0 = w[0] & 4294967295')
emit(4, '} else {')
for b in range(4):
    emit(8, f'// block {b} to q{b} and q{b + 4}')
    emit(8, f'let b{b}w0: i64 = w[{2 * b}] & 4294967295')
    emit(8, f'let b{b}w1: i64 = (w[{2 * b}] >> 32) & 4294967295')
    emit(8, f'let b{b}w2: i64 = w[{2 * b + 1}] & 4294967295')
    emit(8, f'let b{b}w3: i64 = (w[{2 * b + 1}] >> 32) & 4294967295')
    for k in range(4):
        emit(8, f'mut b{b}w{k} = (b{b}w{k} | (b{b}w{k} << 16)) & 0x0000FFFF0000FFFF')
        emit(8, f'mut b{b}w{k} = (b{b}w{k} | (b{b}w{k} << 8)) & 0x00FF00FF00FF00FF')
    emit(8, f'mut q{b} = b{b}w0 | (b{b}w2 << 8)')
    emit(8, f'mut q{b + 4} = b{b}w1 | (b{b}w3 << 8)')
emit(4, '}')
k_ortho(4, 'o')
emit(4, 'if rounds > 0 {')
for i in range(8):
    emit(8, f'mut q{i} = q{i} ^ sk[{i}]')
emit(4, '}')
emit(4, 'let last: i64 = rounds')
emit(4, 'if rounds == 0 { mut last = 1 }')
emit(4, 'let u: i64 = 1')
emit(4, 'while u <= last {')
emit(8, '// SubBytes')
for i in range(8):
    emit(8, f'let x{i}: i64 = q{7 - i}')
for n, e in stmts:
    emit(8, f'let {n}: i64 = {e}')
for i in range(8):
    emit(8, f'mut q{7 - i} = s{i}')
emit(8, 'if rounds > 0 {')
emit(12, '// ShiftRows')
for i in range(8):
    x = f'q{i}'
    emit(12, f'let f{i}: i64 = ({x} & 65535) | (({x} >> 4) & 0x0FFF0000) | (({x} & 0xF0000) << 12)')
    emit(12, f'let g{i}: i64 = (({x} >> 8) & 0xFF00000000) | (({x} & 0xFF00000000) << 8)')
    emit(12, f'mut {x} = f{i} | g{i} | (({x} >> 12) & 0x000F000000000000) | (({x} & 0x0FFF000000000000) << 4)')
emit(12, 'if u < rounds {')
emit(16, '// MixColumns')
for i in range(8):
    emit(16, f'let r{i}: i64 = ((q{i} >> 16) & 0x0000FFFFFFFFFFFF) | (q{i} << 48)')
    emit(16, f'let c{i}: i64 = q{i} ^ r{i}')
    emit(16, f'let k{i}: i64 = (c{i} << 32) | ((c{i} >> 32) & 4294967295)')
mix = ['c7 ^ r0 ^ k0', 'c0 ^ c7 ^ r1 ^ k1', 'c1 ^ r2 ^ k2', 'c2 ^ c7 ^ r3 ^ k3', 'c3 ^ c7 ^ r4 ^ k4',
       'c4 ^ r5 ^ k5', 'c5 ^ r6 ^ k6', 'c6 ^ r7 ^ k7']
for i in range(8):
    emit(16, f'mut q{i} = {mix[i]}')
emit(12, '}')
emit(12, '// AddRoundKey')
emit(12, 'let at: i64 = u * 8')
for i in range(8):
    emit(12, f'mut q{i} = q{i} ^ sk[at + {i}]')
emit(8, '}')
emit(8, 'mut u = u + 1')
emit(4, '}')
emit(4, 'if rounds < 0 {')
for i in range(8):
    emit(8, f'mut w[{i}] = q{i}')
emit(4, '} else {')
k_ortho(8, 'p')
emit(8, 'if rounds == 0 {')
emit(12, 'mut w[0] = q0 & 4294967295')
emit(8, '} else {')
for b in range(4):
    emit(12, f'let e{b}w0: i64 = q{b} & 0x00FF00FF00FF00FF')
    emit(12, f'let e{b}w1: i64 = q{b + 4} & 0x00FF00FF00FF00FF')
    emit(12, f'let e{b}w2: i64 = (q{b} >> 8) & 0x00FF00FF00FF00FF')
    emit(12, f'let e{b}w3: i64 = (q{b + 4} >> 8) & 0x00FF00FF00FF00FF')
    for k in range(4):
        emit(12, f'mut e{b}w{k} = (e{b}w{k} | (e{b}w{k} >> 8)) & 0x0000FFFF0000FFFF')
        emit(12, f'mut e{b}w{k} = (e{b}w{k} | (e{b}w{k} >> 16)) & 4294967295')
    emit(12, f'mut w[{2 * b}] = e{b}w0 | (e{b}w1 << 32)')
    emit(12, f'mut w[{2 * b + 1}] = e{b}w2 | (e{b}w3 << 32)')
emit(8, '}')
emit(4, '}')
emit(4, 'mut r = 0')
L.append('}')
L.append('')
L.append('''// GHASH of n blocks of 16 bytes at d into y (y[0] the first 8 bytes of
// the hash as a number in big-endian order, y[1] the last 8), with the
// key h in the same form.  The products of 64 bits are multiplications
// with holes between the bits, whose time does not depend on the values
// (as in BearSSL's ghash_ctmul64).
kernel fn aes_ghash(y: [i64], h: [i64], d: [i64], n: i64) (r: i64) {''')
emit(4, 'let m1: i64 = 0x1111111111111111')
emit(4, 'let m2: i64 = m1 << 1')
emit(4, 'let m4: i64 = m1 << 2')
emit(4, 'let m8: i64 = m1 << 3')
emit(4, 'let y1: i64 = y[0]')
emit(4, 'let y0: i64 = y[1]')
emit(4, 'let h1: i64 = h[0]')
emit(4, 'let h0: i64 = h[1]')
k_rev64(4, 'h0r', 'h0', 'rh0')
k_rev64(4, 'h1r', 'h1', 'rh1')
emit(4, 'let h2: i64 = h0 ^ h1')
emit(4, 'let h2r: i64 = h0r ^ h1r')
emit(4, 'let i: i64 = 0')
emit(4, 'while i < n {')
emit(8, 'let a: i64 = d[2 * i]')
emit(8, 'let b: i64 = d[2 * i + 1]')
k_bswap(8, 'a')
k_bswap(8, 'b')
emit(8, 'mut y1 = y1 ^ a')
emit(8, 'mut y0 = y0 ^ b')
k_rev64(8, 'y0r', 'y0', 'ry0')
k_rev64(8, 'y1r', 'y1', 'ry1')
emit(8, 'let y2: i64 = y0 ^ y1')
emit(8, 'let y2r: i64 = y0r ^ y1r')
k_bmul(8, 'z0', 'y0', 'h0', 'ma')
k_bmul(8, 'z1', 'y1', 'h1', 'mb')
k_bmul(8, 'z2', 'y2', 'h2', 'mc')
k_bmul(8, 'z0h', 'y0r', 'h0r', 'md')
k_bmul(8, 'z1h', 'y1r', 'h1r', 'me')
k_bmul(8, 'z2h', 'y2r', 'h2r', 'mf')
emit(8, 'mut z2 = z2 ^ z0 ^ z1')
emit(8, 'mut z2h = z2h ^ z0h ^ z1h')
k_rev64(8, 'w0', 'z0h', 'rz0')
k_rev64(8, 'w1', 'z1h', 'rz1')
k_rev64(8, 'w2', 'z2h', 'rz2')
emit(8, 'let v0: i64 = z0')
emit(8, 'let v1: i64 = ((w0 >> 1) & 0x7FFFFFFFFFFFFFFF) ^ z2')
emit(8, 'let v2: i64 = z1 ^ ((w2 >> 1) & 0x7FFFFFFFFFFFFFFF)')
emit(8, 'let v3: i64 = (w1 >> 1) & 0x7FFFFFFFFFFFFFFF')
emit(8, 'mut v3 = (v3 << 1) | ((v2 >> 63) & 1)')
emit(8, 'mut v2 = (v2 << 1) | ((v1 >> 63) & 1)')
emit(8, 'mut v1 = (v1 << 1) | ((v0 >> 63) & 1)')
emit(8, 'mut v0 = v0 << 1')
emit(8, '// reduced modulo x^128 + x^7 + x^2 + x + 1')
emit(8, 'let s0: i64 = ((v0 >> 1) & 0x7FFFFFFFFFFFFFFF) ^ ((v0 >> 2) & 0x3FFFFFFFFFFFFFFF) ^ ((v0 >> 7) & 0x01FFFFFFFFFFFFFF)')
emit(8, 'mut v2 = v2 ^ v0 ^ s0')
emit(8, 'mut v1 = v1 ^ (v0 << 63) ^ (v0 << 62) ^ (v0 << 57)')
emit(8, 'let s1: i64 = ((v1 >> 1) & 0x7FFFFFFFFFFFFFFF) ^ ((v1 >> 2) & 0x3FFFFFFFFFFFFFFF) ^ ((v1 >> 7) & 0x01FFFFFFFFFFFFFF)')
emit(8, 'mut v3 = v3 ^ v1 ^ s1')
emit(8, 'mut v2 = v2 ^ (v1 << 63) ^ (v1 << 62) ^ (v1 << 57)')
emit(8, 'mut y0 = v2')
emit(8, 'mut y1 = v3')
emit(8, 'mut i = i + 1')
emit(4, '}')
emit(4, 'mut y[0] = y1')
emit(4, 'mut y[1] = y0')
emit(4, 'mut r = 0')
L.append('}')
L.append('')

BEGIN = '// --- the kernels, written by lib/tests/aes_gen.py ---\n'
END = '// --- the end of the kernels ---\n'
path = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'aes.al')
text = open(path).read()
a, b = text.index(BEGIN) + len(BEGIN), text.index(END)
new = text[:a] + '\n'.join(L).strip('\n') + '\n' + text[b:]
if sys.argv[1:] == ['--check']:
    if new != text:
        print('FAIL aes: the kernels of lib/aes.al are not those of lib/tests/aes_gen.py')
        sys.exit(1)
    sys.exit(0)
if not self_test():
    sys.exit('FAIL aes_gen: the model does not give the vectors')
open(path, 'w').write(new)
print('aes_gen: the model gives the vectors; the kernels written to lib/aes.al')
