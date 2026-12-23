#!/usr/bin/env python3
"""Writes the kernels that are written out (no loops, the digits of the
modulus as constants): Montgomery's product and the sum and difference
modulo p (15 digits of 26 bits) and modulo r (10 digits) of
lib/bls12381.al, and modulo the order l of ristretto255 (10 digits) of
lib/ristretto255.al.  Each library holds them between the lines
"// >>> kernels written by lib/tests/bls12381_gen.py" and "// <<<";

    python3 lib/tests/bls12381_gen.py --write    rewrites them there
    python3 lib/tests/bls12381_gen.py            prints them"""
import sys

p = 0x1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab
r = 0x73eda753299d7d483339d80809a1d80553bda402fffe5bfeffffffff00000001
l = 2 ** 252 + 27742317777372353535851937790883648493
D, MASK = 26, (1 << 26) - 1


def digits(v, n):
    return [(v >> (D * i)) & MASK for i in range(n)]


def mont(name, mod, n, what):
    m = digits(mod, n)
    minv = (-pow(mod, -1, 1 << D)) % (1 << D)
    L = [f'''// h = f g / 2^{26 * n} modulo {what} (Montgomery's product), in the order of the
// columns of the product: column k adds the products f_i g_j and u_i m_j
// with i + j = k and takes the multiple u_k of {what} that makes it 0 modulo
// 2^26 (k below {n}), or gives digit k - {n} of the result.  f below
// 2^{26 * n}, g below {what}; h below {what}, chosen with a mask.  h may be f or g.
kernel fn {name}(h: [i64], f: [i64], g: [i64]) (r: i64) {{''']
    e = lambda s: L.append('    ' + s)
    for i in range(n):
        e(f'let f{i}: i64 = f[{i}]')
    for i in range(n):
        e(f'let g{i}: i64 = g[{i}]')
    e('let acc: i64 = 0')
    e('let c: i64 = 0')
    for i in range(n):
        e(f'let u{i}: i64 = 0')
    for i in range(n):
        e(f'let d{i}: i64 = 0')
    for k in range(2 * n - 1):
        terms = [f'f{i} * g{k - i}' for i in range(n) if 0 <= k - i < n]
        e(f'mut acc = c + {terms[0]}')
        for t in terms[1:]:
            e(f'mut acc = acc + {t}')
        for i in range(n):
            j = k - i
            if 0 <= j < n and i < k and m[j] != 0:
                e(f'mut acc = acc + u{i} * {m[j]}')
        if k < n:
            e(f'mut u{k} = (acc * {minv}) & 67108863')
            if m[0] != 0:
                e(f'mut acc = acc + u{k} * {m[0]}')
        else:
            e(f'mut d{k - n} = acc & 67108863')
        e('mut c = acc >> 26')
    e(f'mut d{n - 1} = c')
    L += sub_mask(n, m)
    L.append('}')
    return '\n'.join(L)


def sub_mask(n, m):
    """d minus the modulus where that is not below 0, into h"""
    L = ['    // minus the modulus where that is not below 0',
         '    let b: i64 = 0']
    for i in range(n):
        L.append(f'    let v{i}: i64 = d{i} - {m[i]} - b')
        L.append(f'    mut b = (v{i} >> 26) & 1')
    L.append('    let keep: i64 = 0 - b')
    for i in range(n):
        L.append(f'    mut h[{i}] = (v{i} & 67108863) ^ (((v{i} & 67108863) ^ d{i}) & keep)')
    L.append('    mut r = 0')
    return L


def addk(name, mod, n, what):
    m = digits(mod, n)
    L = [f'''// h = f + g (k 1) or f - g (k -1) modulo {what}, f and g below {what}.  h may
// be f or g.
kernel fn {name}(h: [i64], f: [i64], g: [i64], k: i64) (r: i64) {{''',
         '    // f + g, or f - g + the modulus: from 0 to twice it',
         '    let back: i64 = 0 - ((1 - k) >> 1)',
         '    let c: i64 = 0']
    for i in range(n):
        L.append(f'    let w{i}: i64 = f[{i}] + k * g[{i}] + ({m[i]} & back) + c')
        L.append(f'    let d{i}: i64 = w{i} & 67108863')
        L.append(f'    mut c = w{i} >> 26')
    L += sub_mask(n, m)
    L.append('}')
    return '\n'.join(L)


def kernels():
    return '\n\n'.join([mont('bls_mont_p', p, 15, 'p'), addk('bls_add_p', p, 15, 'p'),
                        mont('bls_mont_r', r, 10, 'r'), addk('bls_add_r', r, 10, 'r')]) + '\n'


def kernels_l():
    return '\n\n'.join([mont('r255_mont_l', l, 10, 'l'), addk('r255_add_l', l, 10, 'l')]) + '\n'


def put(name, text):
    import os
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', name)
    if not os.path.exists(path):
        return
    s = open(path).read()
    a = s.index('// >>> kernels written by lib/tests/bls12381_gen.py')
    a = s.index('\n', a) + 1
    b = s.index('// <<<', a)
    open(path, 'w').write(s[:a] + text + s[b:])


if __name__ == '__main__':
    if '--write' in sys.argv:
        put('bls12381.al', kernels())
        put('ristretto255.al', kernels_l())
    else:
        sys.stdout.write(kernels() + '\n' + kernels_l())
