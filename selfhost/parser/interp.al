// alang self-hosting compiler (selfhost/parser.al): the interpreter of DFVM bytecode (--run-dfvm).
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === The interpreter (--run-dfvm) ===
//
// --run-dfvm FILE runs a DFVM bytecode file (written with --dfvm) here,
// without machine code: dfvm_run_file reads it and dfvm_run steps
// through it.  The floats come first, then the instructions.

// === Floats of the interpreter ===
//
// The float builtins of the interpreter (--run-dfvm) compute with whole
// numbers what the instructions of the processor compute: a float is the
// 64 bits of a double (IEEE 754 binary64), and fadd, fsub, fmul, fdiv,
// fsqrt and i2f round to nearest even, also below the smallest normal
// double and up to infinity, so the bits are those of machine code.  A
// NaN comes out as on aarch64: a NaN operand gives itself made quiet (a
// signaling one before a quiet one, the first before the second), and an
// invalid operation (inf - inf, 0 * inf, 0 / 0, inf / inf, the root of a
// negative number) gives the quiet NaN 0x7FF8000000000000 (x86-64 gives
// 0xFFF8000000000000).  f2i drops the fraction; out of range it gives
// the nearest whole number of 64 bits and 0 for a NaN, as on aarch64
// (x86-64 gives -2^63 for all of these).
//
// Inside, a number is a sign, an exponent e and a significand sig of up
// to 63 bits that stand for sig * 2^(e - 1085): with the top bit of sig
// at bit 62, e is the exponent field of the double and bits 10 and up are
// its 53 bits (dfvm_sf_pack rounds at bit 10).  A significand that went
// through a shift to the right keeps a 1 in its lowest bit when a 1 fell
// out (dfvm_sf_jam), so the rounding sees that the value lies above.

// The 52 bits of the fraction of a double
fn dfvm_sf_m52() (r: i64)
{
    mut r = (1 << 52) - 1
}

// 1 when the double a is a NaN
fn dfvm_sf_is_nan(a: i64) (r: i64)
{
    mut r = 0
    if ((a >> 52) & 2047) == 2047 {
        if (a & dfvm_sf_m52()) != 0 { mut r = 1 }
    }
}

// 1 when the double a is 0 or -0
fn dfvm_sf_is_zero(a: i64) (r: i64)
{
    mut r = 0
    if (a << 1) == 0 { mut r = 1 }
}

// The NaN of an invalid operation (as on aarch64)
fn dfvm_sf_default_nan() (r: i64)
{
    mut r = (2047 << 52) | (1 << 51)
}

// The NaN that an operation with the NaN operand a or b (or both) gives:
// a signaling NaN before a quiet one, a before b, made quiet
fn dfvm_sf_nan2(a: i64, b: i64) (r: i64)
{
    mut r = b
    if dfvm_sf_is_nan(a) == 1 { mut r = a }
    if dfvm_sf_is_nan(b) == 1 {
        if ((b >> 51) & 1) == 0 { mut r = b }
    }
    if dfvm_sf_is_nan(a) == 1 {
        if ((a >> 51) & 1) == 0 { mut r = a }
    }
    mut r = r | (1 << 51)
}

// x (0 or more) shifted right by n bits, with a 1 in the lowest bit when
// a bit that fell out was 1
fn dfvm_sf_jam(x: i64, n: i64) (r: i64)
{
    mut r = x
    if n > 0 {
        if n < 63 {
            mut r = x >> n
            if (x & ((1 << n) - 1)) != 0 { mut r = r | 1 }
        } else {
            mut r = 0
            if x != 0 { mut r = 1 }
        }
    }
}

// The place of the highest 1 bit of x (x above 0)
fn dfvm_sf_top(x: i64) (r: i64)
{
    let v: i64 = 0
    mut v = x
    mut r = 0
    if (v >> 32) != 0 {
        mut v = v >> 32
        mut r = r + 32
    }
    if (v >> 16) != 0 {
        mut v = v >> 16
        mut r = r + 16
    }
    if (v >> 8) != 0 {
        mut v = v >> 8
        mut r = r + 8
    }
    if (v >> 4) != 0 {
        mut v = v >> 4
        mut r = r + 4
    }
    if (v >> 2) != 0 {
        mut v = v >> 2
        mut r = r + 2
    }
    if (v >> 1) != 0 {
        mut r = r + 1
    }
}

// The double nearest to (-1)^sg * sig * 2^(e - 1085), sig from 0 to
// 2^63 - 1, to even when it lies halfway
fn dfvm_sf_pack(sg: i64, e: i64, sig: i64) (r: i64)
{
    let x: i64 = 0
    let ex: i64 = 0
    let t: i64 = 0
    let q: i64 = 0
    let rb: i64 = 0
    mut x = sig
    mut ex = e
    mut r = sg << 63
    if x != 0 {
        mut t = dfvm_sf_top(x)
        if t < 62 {
            mut x = x << (62 - t)
            mut ex = ex - (62 - t)
        }
        if ex >= 2047 {
            mut r = r | (2047 << 52)
        } else {
            if ex <= 0 {
                // below the smallest normal double
                mut x = dfvm_sf_jam(x, 1 - ex)
                mut ex = 1
            }
            mut q = x >> 10
            mut rb = x & 1023
            if rb > 512 { mut q = q + 1 }
            if rb == 512 { mut q = q + (q & 1) }
            // q holds the bit of 2^52 of a normal double: the exponent
            // field ex - 1 plus that bit is ex (and a carry of the
            // rounding goes on into the exponent, up to infinity)
            if (x >> 62) != 0 {
                mut r = r | (((ex - 1) << 52) + q)
            } else {
                mut r = r | q
            }
        }
    }
}

// The significand of the finite double a (not 0) with its top bit at bit
// 52, and in g_sf_exp its exponent: a = sig * 2^(g_sf_exp - 1075)
fn dfvm_sf_norm(a: i64) (r: i64)
{
    let e: i64 = 0
    let t: i64 = 0
    mut e = (a >> 52) & 2047
    mut r = a & dfvm_sf_m52()
    if e == 0 {
        mut t = dfvm_sf_top(r)
        mut r = r << (52 - t)
        mut g_sf_exp = 1 - (52 - t)
    } else {
        mut r = r | (1 << 52)
        mut g_sf_exp = e
    }
}

fn dfvm_fadd(a: i64, b: i64) (r: i64)
{
    let sa: i64 = 0
    let sb: i64 = 0
    let ea: i64 = 0
    let eb: i64 = 0
    let xa: i64 = 0
    let xb: i64 = 0
    let da: i64 = 0
    let db: i64 = 0
    let t: i64 = 0
    let sig: i64 = 0
    mut sa = (a >> 63) & 1
    mut sb = (b >> 63) & 1
    mut ea = (a >> 52) & 2047
    mut eb = (b >> 52) & 2047
    if dfvm_sf_is_nan(a) + dfvm_sf_is_nan(b) > 0 {
        mut r = dfvm_sf_nan2(a, b)
    } else if ea == 2047 {
        mut r = a
        if eb == 2047 {
            if sa != sb { mut r = dfvm_sf_default_nan() }
        }
    } else if eb == 2047 {
        mut r = b
    } else if dfvm_sf_is_zero(b) == 1 {
        mut r = a
        // -0 + -0 is -0, every other sum of zeros +0
        if dfvm_sf_is_zero(a) == 1 { mut r = (sa & sb) << 63 }
    } else if dfvm_sf_is_zero(a) == 1 {
        mut r = b
    } else {
        // both finite and not 0: significands with the
        // top at bit 61, so that a sum fits
        mut xa = a & dfvm_sf_m52()
        mut da = ea + 1
        if ea == 0 {
            mut da = 2
        } else {
            mut xa = xa | (1 << 52)
        }
        mut xb = b & dfvm_sf_m52()
        mut db = eb + 1
        if eb == 0 {
            mut db = 2
        } else {
            mut xb = xb | (1 << 52)
        }
        mut xa = xa << 9
        mut xb = xb << 9
        // a the larger in size
        mut t = 0
        if da < db { mut t = 1 }
        if da == db {
            if xa < xb { mut t = 1 }
        }
        if t == 1 {
            mut t = xa
            mut xa = xb
            mut xb = t
            mut t = da
            mut da = db
            mut db = t
            mut t = sa
            mut sa = sb
            mut sb = t
        }
        mut xb = dfvm_sf_jam(xb, da - db)
        if sa == sb {
            mut sig = xa + xb
        } else {
            mut sig = xa - xb
        }
        if sig == 0 {
            mut r = 0
        } else {
            mut r = dfvm_sf_pack(sa, da, sig)
        }
    }
}

fn dfvm_fsub(a: i64, b: i64) (r: i64)
{
    if dfvm_sf_is_nan(a) + dfvm_sf_is_nan(b) > 0 {
        mut r = dfvm_sf_nan2(a, b)
    } else {
        mut r = dfvm_fadd(a, b ^ (1 << 63))
    }
}

fn dfvm_fmul(a: i64, b: i64) (r: i64)
{
    let sg: i64 = 0
    let ea: i64 = 0
    let eb: i64 = 0
    let xa: i64 = 0
    let xb: i64 = 0
    let da: i64 = 0
    let lo: i64 = 0
    let mid: i64 = 0
    let hi: i64 = 0
    let m26: i64 = 0
    let sig: i64 = 0
    mut sg = ((a ^ b) >> 63) & 1
    mut ea = (a >> 52) & 2047
    mut eb = (b >> 52) & 2047
    if dfvm_sf_is_nan(a) + dfvm_sf_is_nan(b) > 0 {
        mut r = dfvm_sf_nan2(a, b)
    } else if ea == 2047 {
        mut r = (sg << 63) | (2047 << 52)
        if dfvm_sf_is_zero(b) == 1 { mut r = dfvm_sf_default_nan() }
    } else if eb == 2047 {
        mut r = (sg << 63) | (2047 << 52)
        if dfvm_sf_is_zero(a) == 1 { mut r = dfvm_sf_default_nan() }
    } else if dfvm_sf_is_zero(a) + dfvm_sf_is_zero(b) > 0 {
        mut r = sg << 63
    } else {
        mut xa = dfvm_sf_norm(a)
        mut da = g_sf_exp
        mut xb = dfvm_sf_norm(b)
        mut da = da + g_sf_exp
        // the 106 bits of xa * xb from halves of 26 and 27
        // bits: hi * 2^52 + lo
        mut m26 = (1 << 26) - 1
        mut lo = (xa & m26) * (xb & m26)
        mut mid = (xa >> 26) * (xb & m26) + (xa & m26) * (xb >> 26)
        mut hi = (xa >> 26) * (xb >> 26)
        mut lo = lo + ((mid & m26) << 26)
        mut hi = hi + (mid >> 26) + (lo >> 52)
        mut lo = lo & dfvm_sf_m52()
        mut sig = (hi << 9) | (lo >> 43)
        if (lo & ((1 << 43) - 1)) != 0 { mut sig = sig | 1 }
        mut r = dfvm_sf_pack(sg, da - 1022, sig)
    }
}

fn dfvm_fdiv(a: i64, b: i64) (r: i64)
{
    let sg: i64 = 0
    let ea: i64 = 0
    let eb: i64 = 0
    let xa: i64 = 0
    let xb: i64 = 0
    let da: i64 = 0
    let q: i64 = 0
    let i: i64 = 0
    mut sg = ((a ^ b) >> 63) & 1
    mut ea = (a >> 52) & 2047
    mut eb = (b >> 52) & 2047
    if dfvm_sf_is_nan(a) + dfvm_sf_is_nan(b) > 0 {
        mut r = dfvm_sf_nan2(a, b)
    } else if ea == 2047 {
        mut r = (sg << 63) | (2047 << 52)
        if eb == 2047 { mut r = dfvm_sf_default_nan() }
    } else if eb == 2047 {
        mut r = sg << 63
    } else if dfvm_sf_is_zero(b) == 1 {
        mut r = (sg << 63) | (2047 << 52)
        if dfvm_sf_is_zero(a) == 1 { mut r = dfvm_sf_default_nan() }
    } else if dfvm_sf_is_zero(a) == 1 {
        mut r = sg << 63
    } else {
        mut xa = dfvm_sf_norm(a)
        mut da = g_sf_exp
        mut xb = dfvm_sf_norm(b)
        mut da = da - g_sf_exp
        // 62 bits of xa / xb, from 2^0 down to 2^-61
        mut q = 0
        mut i = 0
        while i < 62 {
            mut q = q << 1
            if xa >= xb {
                mut xa = xa - xb
                mut q = q | 1
            }
            mut xa = xa << 1
            mut i = i + 1
        }
        if xa != 0 { mut q = q | 1 }
        mut r = dfvm_sf_pack(sg, da + 1024, q)
    }
}

fn dfvm_fsqrt(a: i64) (r: i64)
{
    let x: i64 = 0
    let k: i64 = 0
    let rem: i64 = 0
    let root: i64 = 0
    let i: i64 = 0
    let pair: i64 = 0
    let trial: i64 = 0
    mut r = a
    if dfvm_sf_is_nan(a) == 1 {
        mut r = a | (1 << 51)
    } else if dfvm_sf_is_zero(a) == 0 {
        if ((a >> 63) & 1) == 1 {
            mut r = dfvm_sf_default_nan()
        } else if ((a >> 52) & 2047) != 2047 {
            // a = x * 2^k with k even, x below 2^54
            mut x = dfvm_sf_norm(a)
            mut k = g_sf_exp - 1075
            if (k & 1) != 0 {
                mut x = x << 1
                mut k = k - 1
            }
            // the root of x * 2^62, two bits of the radicand a step
            mut i = 57
            while i >= 0 {
                mut pair = 0
                if i >= 31 { mut pair = (x >> ((i - 31) * 2)) & 3 }
                mut rem = (rem << 2) | pair
                mut trial = (root << 2) | 1
                if rem >= trial {
                    mut rem = rem - trial
                    mut root = (root << 1) | 1
                } else {
                    mut root = root << 1
                }
                mut i = i - 1
            }
            if rem != 0 { mut root = root | 1 }
            mut r = dfvm_sf_pack(0, 1054 + k / 2, root)
        }
    }
}

// The whole number of the double a toward zero; out of range the nearest
// whole number of 64 bits, 0 for a NaN (as on aarch64)
fn dfvm_f2i(a: i64) (r: i64)
{
    let e: i64 = 0
    let x: i64 = 0
    mut e = ((a >> 52) & 2047) - 1023
    mut r = 0
    if dfvm_sf_is_nan(a) == 0 {
        if e >= 63 {
            mut r = (1 << 63) - 1
            if ((a >> 63) & 1) == 1 { mut r = 1 << 63 }
        } else if e >= 0 {
            mut x = (a & dfvm_sf_m52()) | (1 << 52)
            if e >= 52 {
                mut r = x << (e - 52)
            } else {
                mut r = x >> (52 - e)
            }
            if ((a >> 63) & 1) == 1 { mut r = 0 - r }
        }
    }
}

// The double nearest to the whole number a
fn dfvm_i2f(a: i64) (r: i64)
{
    mut r = 0
    if a != 0 {
        if a == (1 << 63) {
            mut r = (1 << 63) | (1086 << 52)
        } else if a < 0 {
            mut r = dfvm_sf_pack(1, 1085, 0 - a)
        } else {
            mut r = dfvm_sf_pack(0, 1085, a)
        }
    }
}

// make_f64: the float of a literal as rt.make_f64 of machine code makes
// it, ip + fv / 10^fd with the float builtins
fn dfvm_make_float(ip: i64, fv: i64, fd: i64) (r: i64)
{
    let div_i: i64 = 0
    let j: i64 = 0
    mut div_i = 1
    mut j = 0
    while j < fd {
        mut div_i = div_i * 10
        mut j = j + 1
    }
    mut r = dfvm_i2f(ip)
    if fv > 0 {
        mut r = dfvm_fadd(r, dfvm_fdiv(dfvm_i2f(fv), dfvm_i2f(div_i)))
    }
}

fn dfvm_read_file(path: i64) (r: i64)
{
    let fp: i64 = 0
    let buf: i64 = 0
    let size: i64 = 0
    mut fp = fopen(path, "r")
    if fp == 0 {
        puts("dfvm: cannot open file")
        mut r = 0
    } else {
        mut buf = malloc(1048576)
        mut size = fread(buf, 1, 1048575, fp)
        fclose(fp)
        mut r = buf
    }
}

// Helper: print integer to stdout
fn dfvm_print_int(val: i64, nl: i64) (r: i64)
{
    let buf: i64 = 0
    let pos: i64 = 0
    let neg: i64 = 0
    let tmp: i64 = 0
    let len: i64 = 0
    let v: i64 = 0
    mut v = val
    mut buf = malloc(32)
    mut pos = 30
    mut neg = 0
    if nl == 1 {
        __byte_store(buf, 31, '\n')
    }
    if v == 0 {
        __byte_store(buf, pos, '0')
    } else {
        // the digits of a negative number from its negative remainders,
        // so that -2^63 prints too
        if v < 0 { mut neg = 1 }
        while v != 0 {
            mut tmp = v % 10
            if tmp < 0 { mut tmp = 0 - tmp }
            __byte_store(buf, pos, tmp + 48)
            mut v = v / 10
            mut pos = pos - 1
        }
        // from the last character written
        if neg == 1 {
            __byte_store(buf, pos, '-')
        } else {
            mut pos = pos + 1
        }
    }
    if nl == 1 {
        mut len = 32 - pos
    } else {
        mut len = 31 - pos
    }
    mut r = sys_write(1, buf + pos, len)
    mut r = 0
}

fn dfvm_print_str(sptr: i64) (r: i64)
{
    let len: i64 = 0
    mut len = 0
    while __byte_load(sptr, len) != 0 {
        mut len = len + 1
    }
    __byte_store(sptr, len, '\n')
    mut r = sys_write(1, sptr, len + 1)
    __byte_store(sptr, len, 0)
    mut r = 0
}

fn dfvm_print_str_noln(sptr: i64) (r: i64)
{
    let len: i64 = 0
    mut len = 0
    while __byte_load(sptr, len) != 0 {
        mut len = len + 1
    }
    mut r = sys_write(1, sptr, len)
    mut r = 0
}

// VM state helpers (use g_dfvm as struct pointer)
// +0=bc +8=pc +16=sp +24=csp +32=run +40=stk +48=loc +56=glo +64=cs

fn dfvm_push(val: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, val)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_pop() (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(sg + 16, sp - 1)
    mut r = __mem_load(stk + (sp - 1) * 8)
}

fn dfvm_push_sg(sg: i64, val: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, val)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_ru32() (r: i64)
{
    let bc: i64 = 0
    let pc: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    __mem_store(sg + 8, pc + 4)
    mut r = __byte_load(bc, pc)
    mut r = r | (__byte_load(bc, pc + 1) << 8)
    mut r = r | (__byte_load(bc, pc + 2) << 16)
    mut r = r | (__byte_load(bc, pc + 3) << 24)
}

fn dfvm_ri64() (r: i64)
{
    let bc: i64 = 0
    let pc: i64 = 0
    let v: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    __mem_store(sg + 8, pc + 8)
    mut v = __byte_load(bc, pc)
    mut v = v | (__byte_load(bc, pc + 1) << 8)
    mut v = v | (__byte_load(bc, pc + 2) << 16)
    mut v = v | (__byte_load(bc, pc + 3) << 24)
    mut v = v | (__byte_load(bc, pc + 4) << 32)
    mut v = v | (__byte_load(bc, pc + 5) << 40)
    mut v = v | (__byte_load(bc, pc + 6) << 48)
    mut v = v | (__byte_load(bc, pc + 7) << 56)
    mut r = v
}

// a / b without a sign, for b > 0 or b from 2^63 on.
fn dfvm_div_u(a: i64, b: i64) (r: i64)
{
    let low: i64 = 0
    mut low = 1 << 63
    if b < 0 {
        mut r = 0
        if (a ^ low) >= (b ^ low) { mut r = 1 }
    } else {
        // twice half the number, and the rest
        mut r = (((a >> 1) & 9223372036854775807) / b) << 1
        if ((a - r * b) ^ low) >= (b ^ low) { mut r = r + 1 }
    }
}

// Handle arithmetic opcodes (16-27)
fn dfvm_op_arith(op: i64) (r: i64)
{
    let b: i64 = 0
    let a: i64 = 0
    if op == INS_I64_NEG {
        mut b = dfvm_pop()
        mut r = dfvm_push(0 - b)
    } else {
        mut b = dfvm_pop()
        mut a = dfvm_pop()
        if op == INS_I64_ADD { mut r = dfvm_push(a + b) }
        if op == INS_I64_SUB { mut r = dfvm_push(a - b) }
        if op == INS_I64_MUL { mut r = dfvm_push(a * b) }
        if op == INS_I64_DIV { mut r = dfvm_push(a / b) }
        if op == INS_I64_REM { mut r = dfvm_push(a % b) }
        if op == INS_I64_DIV_U { mut r = dfvm_push(dfvm_div_u(a, b)) }
        if op == INS_I64_REM_U { mut r = dfvm_push(a - dfvm_div_u(a, b) * b) }
    }
    mut r = 0
}

// Handle comparison opcodes (32-37)
fn dfvm_op_cmp(op: i64) (r: i64)
{
    let b: i64 = 0
    let a: i64 = 0
    mut b = dfvm_pop()
    mut a = dfvm_pop()
    if op == INS_I64_EQ { if a == b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == INS_I64_NE { if a != b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == INS_I64_LT { if a < b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == INS_I64_LE { if a <= b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == INS_I64_GT { if a > b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == INS_I64_GE { if a >= b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    // the unsigned comparisons: with the sign bits flipped, the order of
    // the signed numbers is that of the unsigned ones
    if op >= INS_I64_LT_U {
        mut a = a ^ (1 << 63)
        mut b = b ^ (1 << 63)
        if op == INS_I64_LT_U { if a < b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
        if op == INS_I64_LE_U { if a <= b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    }
    mut r = 0
}

// Handle logic opcodes (48-54)
fn dfvm_op_logic(op: i64) (r: i64)
{
    let b: i64 = 0
    let a: i64 = 0
    if op == INS_I64_EQZ {
        mut a = dfvm_pop()
        if a == 0 { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) }
    } else {
        mut b = dfvm_pop()
        mut a = dfvm_pop()
        if op == INS_I64_AND { mut r = dfvm_push(a & b) }
        if op == INS_I64_OR { mut r = dfvm_push(a | b) }
        if op == INS_I64_XOR { mut r = dfvm_push(a ^ b) }
        if op == INS_I64_SHL { mut r = dfvm_push(a << b) }
        if op == INS_I64_SHR { mut r = dfvm_push(a >> b) }
        if op == INS_I64_SHR_U {
            mut b = b & 63
            mut a = a >> b
            if b > 0 { mut a = a & ((1 << (64 - b)) - 1) }
            mut r = dfvm_push(a)
        }
    }
    mut r = 0
}

// Handle memory opcodes (64-68)
// Inlined: does not call dfvm_ru16/dfvm_pop/dfvm_push to avoid param corruption
fn dfvm_op_mem(op: i64) (r: i64)
{
    if op == INS_PUSH_LOCAL { mut r = dfvm_mem_load_local() }
    if op == INS_POP_LOCAL { mut r = dfvm_mem_store_local() }
    if op == INS_PUSH_GLOBAL { mut r = dfvm_mem_load_global() }
    if op == INS_POP_GLOBAL { mut r = dfvm_mem_store_global() }
    if op == INS_POP { mut r = dfvm_mem_drop() }
    mut r = 0
}

fn dfvm_mem_load_local() (r: i64)
{
    let sg: i64 = 0
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let loc: i64 = 0
    let vv: i64 = 0
    let rv: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    mut stk = __mem_load(sg + 40)
    mut loc = __mem_load(sg + 48)
    mut vv = __byte_load(bc, pc) | (__byte_load(bc, pc + 1) << 8)
    __mem_store(sg + 8, pc + 2)
    mut rv = __mem_load(loc + vv * 8)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, rv)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_mem_store_local() (r: i64)
{
    let sg: i64 = 0
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let loc: i64 = 0
    let vv: i64 = 0
    let rv: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    mut stk = __mem_load(sg + 40)
    mut loc = __mem_load(sg + 48)
    mut vv = __byte_load(bc, pc) | (__byte_load(bc, pc + 1) << 8)
    __mem_store(sg + 8, pc + 2)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut rv = __mem_load(stk + sp * 8)
    __mem_store(loc + vv * 8, rv)
    mut r = 0
}

fn dfvm_mem_load_global() (r: i64)
{
    let sg: i64 = 0
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let glo: i64 = 0
    let vv: i64 = 0
    let rv: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    mut stk = __mem_load(sg + 40)
    mut glo = __mem_load(sg + 56)
    mut vv = __byte_load(bc, pc) | (__byte_load(bc, pc + 1) << 8)
    __mem_store(sg + 8, pc + 2)
    mut rv = __mem_load(glo + vv * 8)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, rv)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_mem_store_global() (r: i64)
{
    let sg: i64 = 0
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let glo: i64 = 0
    let vv: i64 = 0
    let rv: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    mut stk = __mem_load(sg + 40)
    mut glo = __mem_load(sg + 56)
    mut vv = __byte_load(bc, pc) | (__byte_load(bc, pc + 1) << 8)
    __mem_store(sg + 8, pc + 2)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut rv = __mem_load(stk + sp * 8)
    __mem_store(glo + vv * 8, rv)
    mut r = 0
}

fn dfvm_mem_drop() (r: i64)
{
    let sg: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut r = 0
}

// Handle branch opcodes (80-82)
fn dfvm_op_branch(op: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    if op == INS_BR {
        mut v = dfvm_ru32()
        __mem_store(sg + 8, v)
    } else {
        mut v = dfvm_ru32()
        mut a = dfvm_pop()
        if op == INS_BR_IF {
            if a != 0 { __mem_store(sg + 8, v) }
        }
        if op == INS_BR_IFZ {
            if a == 0 { __mem_store(sg + 8, v) }
        }
    }
    mut r = 0
}

// Handle call opcodes (84, 96, 97)
fn dfvm_coro_resume_first_a(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 40, __mem_load(fd + 88))
    __mem_store(sg + 16, 0)
    __mem_store(sg + 48, __mem_load(fd + 16))
    mut r = 0
}

fn dfvm_coro_resume_first_b(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 8, __mem_load(fd + 80))
    __mem_store(fd + 96, 1)
    mut r = 0
}

fn dfvm_coro_resume_first(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_resume_first_a(sg, fd)
    mut r = dfvm_coro_resume_first_b(sg, fd)
    mut r = 0
}

fn dfvm_coro_resume_next_a(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 40, __mem_load(fd + 88))
    __mem_store(sg + 16, __mem_load(fd + 8))
    __mem_store(sg + 48, __mem_load(fd + 16))
    mut r = 0
}

fn dfvm_coro_resume_next_b(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 8, __mem_load(fd + 0))
    mut r = 0
}

fn dfvm_coro_resume_next(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_resume_next_a(sg, fd)
    mut r = dfvm_coro_resume_next_b(sg, fd)
    mut r = 0
}

fn dfvm_coro_save_caller_a(sg: i64, fd: i64) (r: i64)
{
    __mem_store(fd + 24, __mem_load(sg + 8))
    __mem_store(fd + 32, __mem_load(sg + 16))
    __mem_store(fd + 40, __mem_load(sg + 48))
    mut r = 0
}

fn dfvm_coro_save_caller_b(sg: i64, fd: i64) (r: i64)
{
    __mem_store(fd + 72, __mem_load(sg + 40))
    __mem_store(fd + 64, __mem_load(sg + 88))
    __mem_store(sg + 88, fd)
    mut r = 0
}

fn dfvm_coro_save_caller(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_save_caller_a(sg, fd)
    mut r = dfvm_coro_save_caller_b(sg, fd)
    mut r = 0
}

fn dfvm_coro_do_resume(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_save_caller(sg, fd)
    if __mem_load(fd + 96) == 0 {
        mut r = dfvm_coro_resume_first(sg, fd)
    } else {
        mut r = dfvm_coro_resume_next(sg, fd)
    }
    mut r = 0
}

fn dfvm_coro_pop_fd(sg: i64) (r: i64)
{
    let stk2: i64 = 0
    let sp3: i64 = 0
    mut stk2 = __mem_load(sg + 40)
    mut sp3 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp3)
    mut r = __mem_load(stk2 + sp3 * 8)
}

fn dfvm_coro_resume_fn(sg: i64) (r: i64)
{
    let fd: i64 = 0
    mut fd = dfvm_coro_pop_fd(sg)
    if __mem_load(fd + 56) == 1 {
        mut r = dfvm_push_sg(sg, 0)
    } else {
        mut r = dfvm_coro_do_resume(sg, fd)
    }
    mut r = 0
}

fn dfvm_coro_create_fn(sg: i64, na: i64) (r: i64)
{
    let fd: i64 = 0
    let v: i64 = 0
    let fnoff: i64 = 0
    let ai: i64 = 0
    let loc: i64 = 0
    let ip: i64 = 0
    let stk2: i64 = 0
    let sp2: i64 = 0
    mut na = na - 1
    mut fd = malloc(128)
    mut ip = malloc(65536)
    mut loc = malloc(4096)
    __mem_store(fd + 72, __mem_load(sg + 40))
    __mem_store(fd + 16, loc)
    __mem_store(fd + 48, 0)
    __mem_store(fd + 56, 0)
    __mem_store(fd + 64, 0)
    __mem_store(fd + 88, ip)
    __mem_store(fd + 96, 0)
    mut stk2 = __mem_load(sg + 40)
    mut ai = na - 1
    while ai >= 0 {
        mut sp2 = __mem_load(sg + 16) - 1
        __mem_store(sg + 16, sp2)
        mut v = __mem_load(stk2 + sp2 * 8)
        __mem_store(loc + ai * 8, v)
        mut ai = ai - 1
    }
    mut sp2 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp2)
    mut fnoff = __mem_load(stk2 + sp2 * 8)
    __mem_store(fd + 80, fnoff)
    mut sp2 = __mem_load(sg + 16)
    __mem_store(stk2 + sp2 * 8, fd)
    __mem_store(sg + 16, sp2 + 1)
    mut r = 0
}

fn dfvm_coro_done_fn(sg: i64) (r: i64)
{
    let stk2: i64 = 0
    let sp4: i64 = 0
    let fd: i64 = 0
    mut stk2 = __mem_load(sg + 40)
    mut sp4 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp4)
    mut fd = __mem_load(stk2 + sp4 * 8)
    mut sp4 = __mem_load(sg + 16)
    __mem_store(stk2 + sp4 * 8, __mem_load(fd + 56))
    __mem_store(sg + 16, sp4 + 1)
    mut r = 0
}

fn dfvm_op_coro_builtin(bid: i64, na: i64) (r: i64)
{
    let sg: i64 = 0
    mut sg = g_dfvm
    if bid == BI_CORO_CREATE {
        mut r = dfvm_coro_create_fn(sg, na)
    } else if bid == BI_CORO_RESUME {
        mut r = dfvm_coro_resume_fn(sg)
    } else if bid == BI_CORO_DONE {
        mut r = dfvm_coro_done_fn(sg)
    } else {
        __mem_store(sg + 16, __mem_load(sg + 16) - na)
        mut r = dfvm_push(0)
    }
    mut r = 0
}

fn dfvm_op_ret(sg: i64) (r: i64)
{
    let v: i64 = 0
    let cs: i64 = 0
    let csp: i64 = 0
    mut cs = __mem_load(sg + 64)
    mut v = dfvm_pop()
    mut csp = __mem_load(sg + 24)
    if csp > 0 {
        mut csp = csp - 1
        __mem_store(sg + 8, __mem_load(cs + csp * 24))
        __mem_store(sg + 16, __mem_load(cs + csp * 24 + 8))
        __mem_store(sg + 48, __mem_load(cs + csp * 24 + 16))
        __mem_store(sg + 24, csp)
        mut r = dfvm_push(v)
    } else {
        __mem_store(sg + 32, 0)
    }
    mut r = 0
}

fn dfvm_op_call_fn(sg: i64) (r: i64)
{
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let sp: i64 = 0
    let cs: i64 = 0
    let csp: i64 = 0
    let loc: i64 = 0
    let fnoff: i64 = 0
    let na: i64 = 0
    let ai: i64 = 0
    mut bc = __mem_load(sg)
    mut stk = __mem_load(sg + 40)
    mut cs = __mem_load(sg + 64)
    mut loc = __mem_load(sg + 48)
    mut fnoff = dfvm_ru32()
    mut na = __byte_load(bc, __mem_load(sg + 8))
    __mem_store(sg + 8, __mem_load(sg + 8) + 1)
    mut pc = __mem_load(sg + 8)
    mut sp = __mem_load(sg + 16)
    mut csp = __mem_load(sg + 24)
    __mem_store(cs + csp * 24, pc)
    __mem_store(cs + csp * 24 + 8, sp - na)
    __mem_store(cs + csp * 24 + 16, loc)
    __mem_store(sg + 24, csp + 1)
    mut loc = malloc(4096)
    __mem_store(sg + 48, loc)
    mut ai = 0
    while ai < na {
        __mem_store(loc + ai * 8, __mem_load(stk + (sp - na + ai) * 8))
        mut ai = ai + 1
    }
    __mem_store(sg + 16, sp - na)
    __mem_store(sg + 8, fnoff)
    mut r = 0
}

fn dfvm_op_call_by_ptr(sg: i64) (r: i64)
{
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let sp: i64 = 0
    let cs: i64 = 0
    let csp: i64 = 0
    let loc: i64 = 0
    let fnoff: i64 = 0
    let na: i64 = 0
    let ai: i64 = 0
    let nargs: i64 = 0
    mut bc = __mem_load(sg)
    mut stk = __mem_load(sg + 40)
    mut cs = __mem_load(sg + 64)
    mut loc = __mem_load(sg + 48)
    mut na = __byte_load(bc, __mem_load(sg + 8))
    __mem_store(sg + 8, __mem_load(sg + 8) + 1)
    mut sp = __mem_load(sg + 16)
    // First arg on stack is function bytecode offset (at sp - na)
    mut fnoff = __mem_load(stk + (sp - na) * 8)
    // nargs = na - 1 (exclude function offset)
    mut nargs = na - 1
    mut pc = __mem_load(sg + 8)
    mut csp = __mem_load(sg + 24)
    // Save return state
    __mem_store(cs + csp * 24, pc)
    __mem_store(cs + csp * 24 + 8, sp - na)
    __mem_store(cs + csp * 24 + 16, loc)
    __mem_store(sg + 24, csp + 1)
    mut loc = malloc(4096)
    __mem_store(sg + 48, loc)
    // Copy args (skip fn index, use args 1..na-1 as params 0..nargs-1)
    mut ai = 0
    while ai < nargs {
        __mem_store(loc + ai * 8, __mem_load(stk + (sp - na + 1 + ai) * 8))
        mut ai = ai + 1
    }
    __mem_store(sg + 16, sp - na)
    __mem_store(sg + 8, fnoff)
    mut r = 0
}

fn dfvm_op_builtin_print(sg: i64, bid: i64) (r: i64)
{
    let v: i64 = 0
    let sptr: i64 = 0
    mut v = dfvm_pop()
    if bid == BI_PRINTLN_I64 {
        mut r = dfvm_print_int(v, 1)
    } else if bid == BI_PRINT_I64 {
        mut r = dfvm_print_int(v, 0)
    } else if bid == BI_PRINTLN_STR {
        mut sptr = __mem_load(sg + 72)
        if sptr > 0 { mut r = dfvm_print_str(sptr + v) }
    } else if bid == BI_PRINT_STR {
        mut sptr = __mem_load(sg + 72)
        if sptr > 0 { mut r = dfvm_print_str_noln(sptr + v) }
    } else if bid == BI_FPRINT {
        mut v = dfvm_f2i(v)
        mut r = dfvm_print_int(v, 1)
    }
    mut r = dfvm_push(0)
    mut r = 0
}

fn dfvm_op_builtin_float(sg: i64, bid: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let fd: i64 = 0
    let fv: i64 = 0
    let ip: i64 = 0
    if bid == BI_FADD {
        mut b = dfvm_pop()
        mut a = dfvm_pop()
        mut v = dfvm_fadd(a, b)
    } else if bid == BI_FSUB {
        mut b = dfvm_pop()
        mut a = dfvm_pop()
        mut v = dfvm_fsub(a, b)
    } else if bid == BI_FMUL {
        mut b = dfvm_pop()
        mut a = dfvm_pop()
        mut v = dfvm_fmul(a, b)
    } else if bid == BI_FDIV {
        mut b = dfvm_pop()
        mut a = dfvm_pop()
        mut v = dfvm_fdiv(a, b)
    } else if bid == BI_F2I {
        mut a = dfvm_pop()
        mut v = dfvm_f2i(a)
    } else if bid == BI_I2F {
        mut a = dfvm_pop()
        mut v = dfvm_i2f(a)
    } else if bid == BI_MAKE_F64 {
        mut fd = dfvm_pop()
        mut fv = dfvm_pop()
        mut ip = dfvm_pop()
        mut v = dfvm_make_float(ip, fv, fd)
    }
    mut r = dfvm_push(v)
    mut r = 0
}

fn dfvm_chan_create_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let cap: i64 = 0
    let fd: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut cap = __mem_load(stk + sp * 8)
    mut fd = g_dfvm_chan_pool + g_dfvm_chan_next
    mut g_dfvm_chan_next = g_dfvm_chan_next + 256
    __mem_store(fd + 0, cap)
    __mem_store(fd + 8, 0)
    __mem_store(fd + 16, 0)
    __mem_store(fd + 24, 0)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, fd)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_chan_send_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let val: i64 = 0
    let fd: i64 = 0
    let cnt: i64 = 0
    let cap: i64 = 0
    let head: i64 = 0
    let rv: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut val = __mem_load(stk + sp * 8)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut fd = __mem_load(stk + sp * 8)
    mut cnt = __mem_load(fd + 24)
    mut cap = __mem_load(fd + 0)
    mut rv = 0
    if cnt < cap {
        mut head = __mem_load(fd + 8)
        __mem_store(fd + 32 + head * 8, val)
        mut head = head + 1
        if head >= cap { mut head = 0 }
        __mem_store(fd + 8, head)
        __mem_store(fd + 24, cnt + 1)
        mut rv = 1
    } else {
        mut rv = 0
    }
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, rv)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_chan_recv_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let fd: i64 = 0
    let cnt: i64 = 0
    let cap: i64 = 0
    let tail: i64 = 0
    let rv: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut fd = __mem_load(stk + sp * 8)
    mut cnt = __mem_load(fd + 24)
    mut rv = 0
    if cnt > 0 {
        mut cap = __mem_load(fd + 0)
        mut tail = __mem_load(fd + 16)
        mut rv = __mem_load(fd + 32 + tail * 8)
        mut tail = tail + 1
        if tail >= cap { mut tail = 0 }
        __mem_store(fd + 16, tail)
        __mem_store(fd + 24, cnt - 1)
    } else {
        mut rv = 0
    }
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, rv)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_op_chan_builtin(bid: i64) (r: i64)
{
    let sg: i64 = 0
    mut sg = g_dfvm
    if bid == BI_CHAN_CREATE {
        mut r = dfvm_chan_create_fn(sg)
    } else if bid == BI_CHAN_SEND {
        mut r = dfvm_chan_send_fn(sg)
    } else {
        mut r = dfvm_chan_recv_fn(sg)
    }
    mut r = 0
}

fn dfvm_coro_save_coro(sg: i64, fd: i64) (r: i64)
{
    __mem_store(fd + 0, __mem_load(sg + 8))
    __mem_store(fd + 8, __mem_load(sg + 16))
    __mem_store(fd + 16, __mem_load(sg + 48))
    mut r = 0
}

fn dfvm_coro_restore_pc_sp(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 8, __mem_load(fd + 24))
    __mem_store(sg + 16, __mem_load(fd + 32))
    __mem_store(sg + 48, __mem_load(fd + 40))
    mut r = 0
}

fn dfvm_coro_restore_stk_cs(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 40, __mem_load(fd + 72))
    __mem_store(sg + 88, __mem_load(fd + 64))
    mut r = 0
}

fn dfvm_coro_restore_caller(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_restore_pc_sp(sg, fd)
    mut r = dfvm_coro_restore_stk_cs(sg, fd)
    mut r = 0
}

fn dfvm_coro_save(sg: i64, fd: i64, val: i64) (r: i64)
{
    mut r = dfvm_coro_save_coro(sg, fd)
    mut r = dfvm_coro_restore_caller(sg, fd)
    mut r = dfvm_push_sg(sg, val)
    mut r = 0
}

fn dfvm_coro_pop_val(sg: i64) (r: i64)
{
    let stk2: i64 = 0
    let sp2: i64 = 0
    mut stk2 = __mem_load(sg + 40)
    mut sp2 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp2)
    mut r = __mem_load(stk2 + sp2 * 8)
}

fn dfvm_sched_create_fn(sg: i64) (r: i64)
{
    let fd: i64 = 0
    let stk: i64 = 0
    let sp: i64 = 0
    mut fd = g_dfvm_chan_pool + g_dfvm_chan_next
    mut g_dfvm_chan_next = g_dfvm_chan_next + 512
    __mem_store(fd + 0, 0)
    __mem_store(fd + 8, 0)
    __mem_store(fd + 16, 0)
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, fd)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_sched_spawn_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let c_ptr: i64 = 0
    let q: i64 = 0
    let slot: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut c_ptr = __mem_load(stk + sp * 8)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut q = __mem_load(stk + sp * 8)
    mut slot = __mem_load(q + 8)
    __mem_store(q + 24 + slot * 8, c_ptr)
    __mem_store(q + 8, slot + 1)
    __mem_store(q + 0, __mem_load(q + 0) + 1)
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, 0)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_sched_run_fn(sg: i64) (r: i64)
{
    let q: i64 = 0
    let count: i64 = 0
    let scan: i64 = 0
    let c_ptr: i64 = 0
    let done_val: i64 = 0
    let stk2: i64 = 0
    let sp2: i64 = 0
    mut sp2 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp2)
    mut stk2 = __mem_load(sg + 40)
    mut q = __mem_load(stk2 + sp2 * 8)
    mut count = __mem_load(q + 0)
    while count > 0 {
        mut scan = __mem_load(q + 16)
        mut c_ptr = __mem_load(q + 24 + scan * 8)
        if c_ptr != 0 {
            mut sg = g_dfvm
            mut r = dfvm_push_sg(sg, c_ptr)
            mut r = dfvm_coro_resume_fn(sg)
            mut sg = g_dfvm
            mut c_ptr = __mem_load(q + 24 + scan * 8)
            mut r = dfvm_push_sg(sg, c_ptr)
            mut r = dfvm_coro_done_fn(sg)
            mut sg = g_dfvm
            mut stk2 = __mem_load(sg + 40)
            mut sp2 = __mem_load(sg + 16) - 1
            __mem_store(sg + 16, sp2)
            mut done_val = __mem_load(stk2 + sp2 * 8)
            if done_val == 1 {
                __mem_store(q + 24 + scan * 8, 0)
                mut count = count - 1
                __mem_store(q + 0, count)
            }
        }
        mut scan = scan + 1
        if scan >= 64 { mut scan = 0 }
        __mem_store(q + 16, scan)
        mut count = __mem_load(q + 0)
    }
    mut sg = g_dfvm
    mut r = dfvm_push_sg(sg, 0)
    mut r = 0
}

fn dfvm_chan_send_b_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let val: i64 = 0
    let fd: i64 = 0
    let cnt: i64 = 0
    let cap: i64 = 0
    let head: i64 = 0
    let fd_coro: i64 = 0
    let sent: i64 = 0
    mut sent = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut val = __mem_load(stk + sp * 8)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut fd = __mem_load(stk + sp * 8)
    mut cnt = __mem_load(fd + 24)
    mut cap = __mem_load(fd + 0)
    if cnt < cap {
        mut head = __mem_load(fd + 8)
        __mem_store(fd + 32 + head * 8, val)
        mut head = head + 1
        if head >= cap { mut head = 0 }
        __mem_store(fd + 8, head)
        __mem_store(fd + 24, cnt + 1)
        mut sent = 1
    }
    if sent == 1 {
        mut sp = __mem_load(sg + 16)
        __mem_store(stk + sp * 8, 1)
        __mem_store(sg + 16, sp + 1)
    } else {
        mut fd_coro = __mem_load(sg + 88)
        if fd_coro != 0 {
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, fd)
            __mem_store(sg + 16, sp + 1)
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, val)
            __mem_store(sg + 16, sp + 1)
            mut r = dfvm_coro_save(sg, fd_coro, 0)
        } else {
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, 0)
            __mem_store(sg + 16, sp + 1)
        }
    }
    mut r = 0
}

fn dfvm_chan_recv_b_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let fd: i64 = 0
    let cnt: i64 = 0
    let cap: i64 = 0
    let tail: i64 = 0
    let rv: i64 = 0
    let fd_coro: i64 = 0
    let got: i64 = 0
    mut got = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut fd = __mem_load(stk + sp * 8)
    mut cnt = __mem_load(fd + 24)
    if cnt > 0 {
        mut cap = __mem_load(fd + 0)
        mut tail = __mem_load(fd + 16)
        mut rv = __mem_load(fd + 32 + tail * 8)
        mut tail = tail + 1
        if tail >= cap { mut tail = 0 }
        __mem_store(fd + 16, tail)
        __mem_store(fd + 24, cnt - 1)
        mut got = 1
    } else {
        mut rv = 0
    }
    if got == 1 {
        mut sp = __mem_load(sg + 16)
        __mem_store(stk + sp * 8, rv)
        __mem_store(sg + 16, sp + 1)
    } else {
        mut fd_coro = __mem_load(sg + 88)
        if fd_coro != 0 {
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, fd)
            __mem_store(sg + 16, sp + 1)
            mut r = dfvm_coro_save(sg, fd_coro, 0)
        } else {
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, 0)
            __mem_store(sg + 16, sp + 1)
        }
    }
    mut r = 0
}

fn dfvm_op_sched_builtin(bid: i64, na: i64) (r: i64)
{
    let sg: i64 = 0
    mut sg = g_dfvm
    if bid == BI_SCHED_CREATE { mut r = dfvm_sched_create_fn(sg) }
    if bid == BI_SCHED_SPAWN { mut r = dfvm_sched_spawn_fn(sg) }
    if bid == BI_SCHED_RUN { mut r = dfvm_sched_run_fn(sg) }
    if bid == BI_CHAN_SEND_B { mut r = dfvm_chan_send_b_fn(sg) }
    if bid == BI_CHAN_RECV_B { mut r = dfvm_chan_recv_b_fn(sg) }
    mut r = 0
}

fn dfvm_op_str_builtin(sg: i64, bid: i64) (r: i64)
{
    let str_table: i64 = 0
    let s1: i64 = 0
    let s2: i64 = 0
    let p1: i64 = 0
    let p2: i64 = 0
    let buf: i64 = 0
    let pos: i64 = 0
    let neg: i64 = 0
    let tmp: i64 = 0
    let v: i64 = 0
    let ch: i64 = 0
    let c1: i64 = 0
    let c2: i64 = 0
    let i: i64 = 0
    let result: i64 = 0
    let done: i64 = 0
    let len: i64 = 0
    mut str_table = __mem_load(sg + 72)
    if bid == BI_STR_FMT_INT {
        mut v = dfvm_pop()
        mut buf = malloc(32)
        mut pos = 30
        mut neg = 0
        __byte_store(buf, 31, 0)
        if v == 0 {
            __byte_store(buf, pos, '0')
            mut pos = pos - 1
        } else {
            if v < 0 {
                mut neg = 1
                mut v = 0 - v
            }
            while v > 0 {
                mut tmp = v % 10
                __byte_store(buf, pos, tmp + 48)
                mut pos = pos - 1
                mut v = v / 10
            }
            if neg == 1 {
                __byte_store(buf, pos, '-')
                mut pos = pos - 1
            }
        }
        mut r = dfvm_push(dfvm_str_add(buf + pos + 1))
    }
    if bid == BI_STR_CAT {
        mut s2 = dfvm_pop()
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut p2 = str_table + s2
        mut buf = malloc(8192)
        mut pos = 0
        mut ch = __byte_load(p1, 0)
        while ch != 0 {
            __byte_store(buf, pos, ch)
            mut pos = pos + 1
            mut ch = __byte_load(p1, pos)
        }
        mut i = 0
        mut ch = __byte_load(p2, 0)
        while ch != 0 {
            __byte_store(buf, pos, ch)
            mut pos = pos + 1
            mut i = i + 1
            mut ch = __byte_load(p2, i)
        }
        __byte_store(buf, pos, 0)
        mut r = dfvm_push(dfvm_str_add(buf))
    }
    if bid == BI_STR_CMP {
        mut s2 = dfvm_pop()
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut p2 = str_table + s2
        mut result = 0
        mut done = 0
        mut i = 0
        while done == 0 {
            mut c1 = __byte_load(p1, i)
            mut c2 = __byte_load(p2, i)
            if c1 < c2 { mut result = -1; mut done = 1 }
            if c1 > c2 { mut result = 1; mut done = 1 }
            if c1 == c2 {
                if c1 == 0 { mut done = 1 }
            }
            mut i = i + 1
        }
        mut r = dfvm_push(result)
    }
    if bid == BI_STR_LEN {
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut len = 0
        mut ch = __byte_load(p1, len)
        while ch != 0 {
            mut len = len + 1
            mut ch = __byte_load(p1, len)
        }
        mut r = dfvm_push(len)
    }
    if bid == BI_STR_EQ {
        mut s2 = dfvm_pop()
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut p2 = str_table + s2
        mut result = 1
        mut done = 0
        mut i = 0
        // 0 is no string and the same as 0 only
        if s1 == 0 || s2 == 0 {
            if s1 != s2 { mut result = 0 }
            mut done = 1
        }
        while done == 0 {
            mut c1 = __byte_load(p1, i)
            mut c2 = __byte_load(p2, i)
            if c1 != c2 { mut result = 0; mut done = 1 }
            if c1 == 0 { mut done = 1 }
            mut i = i + 1
        }
        mut r = dfvm_push(result)
    }
    if bid == BI_STR_AT {
        mut i = dfvm_pop()
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut r = dfvm_push(__byte_load(p1, i))
    }
    mut r = 0
}

// The place of the float with the bits v among all floats, smallest first
// (0.0 and -0.0 have the same one).
fn dfvm_f_place(v: i64) (r: i64)
{
    mut r = v
    if v < 0 { mut r = (1 << 63) - v }
}

// flt, fle, fgt, fge and feq (151 to 155).
fn dfvm_op_fcmp(bid: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let top: i64 = 0
    let c: i64 = 0
    mut b = dfvm_f_place(dfvm_pop())
    mut a = dfvm_f_place(dfvm_pop())
    if bid == BI_FLT && a < b { mut c = 1 }
    if bid == BI_FLE && a <= b { mut c = 1 }
    if bid == BI_FGT && a > b { mut c = 1 }
    if bid == BI_FGE && a >= b { mut c = 1 }
    if bid == BI_FEQ && a == b { mut c = 1 }
    // beyond the places of the infinities: NaN
    mut top = 9218868437227405312
    if a > top || b > top || a < 0 - top || b < 0 - top { mut c = 0 }
    mut r = dfvm_push(c)
}

// The builtins from 145 on: a u64 to a float and back, the text of a
// float or a u64 (rt_num_text, copied from the runtime of machine code),
// made in g_dfvm_num.
let g_dfvm_num: i64 = 0

// popcount, clz and ctz of v: the bits that are 1, the 0 bits above the
// highest 1 bit, the 0 bits below the lowest one (64 for 0).
fn dfvm_bits(bid: i64, v: i64) (r: i64)
{
    let i: i64 = 0
    let done: i64 = 0
    mut r = 0
    mut i = 0
    mut done = 0
    while i < 64 && done == 0 {
        if bid == BI_POPCOUNT {
            mut r = r + ((v >> i) & 1)
        } else if bid == BI_CLZ {
            if ((v >> (63 - i)) & 1) == 1 { mut done = 1 } else { mut r = r + 1 }
        } else if ((v >> i) & 1) == 1 {
            mut done = 1
        } else {
            mut r = r + 1
        }
        mut i = i + 1
    }
}

fn dfvm_op_num(bid: i64) (r: i64)
{
    let v: i64 = 0
    let kind: i64 = 0
    let buf: i64 = 0
    let n: i64 = 0
    if bid > BI_STR_FMT_F32 {
        if bid > BI_FEQ { mut r = dfvm_op_native_only() } else { mut r = dfvm_op_fcmp(bid) }
    } else {
        if bid == BI_PRINT_NUM { mut kind = dfvm_pop() }
        mut v = dfvm_pop()
        if bid == BI_U2F {
            if v < 0 {
                mut v = dfvm_i2f(((v >> 1) & 9223372036854775807) | (v & 1))
                mut v = dfvm_fadd(v, v)
            } else {
                mut v = dfvm_i2f(v)
            }
        }
        if bid == BI_F2U {
            // 2^63 is 0x43E0000000000000, infinity 0x7FF0000000000000
            if v >= 4890909195324358656 {
                if v < 4895412794951729152 {
                    mut v = dfvm_f2i(v - (1 << 52)) << 1
                } else if v > 9218868437227405312 { mut v = 0 } else { mut v = -1 }
            } else if v < 0 { mut v = 0 } else { mut v = dfvm_f2i(v) }
        }
        if bid >= BI_PRINT_NUM {
            if bid > BI_PRINT_NUM { mut kind = bid - 148 }
            if g_dfvm_num == 0 { mut g_dfvm_num = malloc(1456) }
            mut buf = g_dfvm_num
            mut n = rt_num_text(buf, v, kind & 3)
            if kind >= 4 {
                __byte_store(buf, n, '\n')
                mut n = n + 1
            }
            __byte_store(buf, n, 0)
            mut v = 0
            if bid == BI_PRINT_NUM {
                mut r = sys_write(1, buf, n)
            } else {
                mut v = dfvm_str_add(buf)
            }
        }
        mut r = dfvm_push(v)
    }
}

// >>> the text of numbers
// p = v, a number without a sign.
fn rt_num_set(p: i64, v: i64) (r: i64)
{
    __mem_store(p, 2)
    __mem_store(p + 8, v & 4294967295)
    __mem_store(p + 16, (v >> 32) & 4294967295)
    mut r = 0
}

// p = p * k, k below 2^31.
fn rt_num_mul(p: i64, k: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut n = __mem_load(p)
    mut i = 1
    while i <= n {
        mut c = c + __mem_load(p + i * 8) * k
        __mem_store(p + i * 8, c & 4294967295)
        mut c = c >> 32
        mut i = i + 1
    }
    if c != 0 {
        __mem_store(p + i * 8, c)
        __mem_store(p, n + 1)
    }
    mut r = 0
}

// p = p * 10^k
fn rt_num_pow10(p: i64, k: i64) (r: i64)
{
    while k >= 9 {
        mut r = rt_num_mul(p, 1000000000)
        mut k = k - 9
    }
    while k > 0 {
        mut r = rt_num_mul(p, 10)
        mut k = k - 1
    }
    mut r = 0
}

// p = p * 2^k
fn rt_num_shl(p: i64, k: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    mut w = k >> 5
    if w > 0 {
        mut n = __mem_load(p)
        mut i = n
        while i > 0 {
            __mem_store(p + (i + w) * 8, __mem_load(p + i * 8))
            mut i = i - 1
        }
        while i < w {
            mut i = i + 1
            __mem_store(p + i * 8, 0)
        }
        __mem_store(p, n + w)
    }
    if (k & 31) > 0 {
        mut w = k & 31
        if w > 30 {
            mut r = rt_num_mul(p, 2)
            mut w = w - 1
        }
        mut r = rt_num_mul(p, 1 << w)
    }
    mut r = 0
}

// a + m compared with b (m may be 0, for a alone): -1, 0 or 1.
fn rt_num_cmp(a: i64, m: i64, b: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    mut n = __mem_load(b)
    if __mem_load(a) > n { mut n = __mem_load(a) }
    if m != 0 {
        if __mem_load(m) > n { mut n = __mem_load(m) }
    }
    mut r = 0
    mut i = 1
    // from the lowest part up: the last difference decides, and c is
    // what the sum carries into the next part
    while i <= n {
        mut d = c
        if i <= __mem_load(a) { mut d = d + __mem_load(a + i * 8) }
        if m != 0 {
            if i <= __mem_load(m) { mut d = d + __mem_load(m + i * 8) }
        }
        mut c = d >> 32
        mut d = d & 4294967295
        if i <= __mem_load(b) { mut d = d - __mem_load(b + i * 8) }
        if d < 0 { mut r = 0 - 1 }
        if d > 0 { mut r = 1 }
        mut i = i + 1
    }
    if c > 0 { mut r = 1 }
}

// a = a - b, where b is not larger.
fn rt_num_sub(a: i64, b: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut n = __mem_load(a)
    mut i = 1
    while i <= n {
        mut c = c + __mem_load(a + i * 8)
        if i <= __mem_load(b) { mut c = c - __mem_load(b + i * 8) }
        __mem_store(a + i * 8, c & 4294967295)
        mut c = c >> 32
        mut i = i + 1
    }
    while n > 1 && __mem_load(a + n * 8) == 0 {
        mut n = n - 1
    }
    __mem_store(a, n)
    mut r = 0
}

// The digits of the number v without a sign, in decimal, at p.  Returns
// how many they are.
fn rt_num_whole(p: i64, v: i64) (r: i64)
{
    let n: i64 = 0
    let q: i64 = 0
    let i: i64 = 0
    // v / 10 without a sign is (v / 2) / 5
    mut n = 1
    mut q = ((v >> 1) & 9223372036854775807) / 5
    while q != 0 {
        mut n = n + 1
        mut q = q / 10
    }
    mut i = n
    while i > 0 {
        mut i = i - 1
        mut q = ((v >> 1) & 9223372036854775807) / 5
        __byte_store(p, i, 48 + v - q * 10)
        mut v = q
    }
    mut r = n
}

// The shortest digits of the float m * 2^e (m > 0) at p, where the next
// float below is half as far away as the one above when near is 1.  w is
// memory for the numbers.  Returns how many digits there are, and their
// exponent k in the first word of w: the float is 0.DIGITS * 10^k.
fn rt_num_digits(p: i64, w: i64, m: i64, e: i64, near: i64) (r: i64)
{
    let a: i64 = 0
    let s: i64 = 0
    let up: i64 = 0
    let dn: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    let d: i64 = 0
    let even: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    let b: i64 = 0
    mut a = w + 8
    mut s = w + 352
    mut up = w + 696
    mut dn = w + 1040
    // the float is a / s, and everything between a - dn and a + up (with
    // its ends when m is even) is read as this float
    mut r = rt_num_set(a, m)
    mut r = rt_num_set(s, 1)
    mut r = rt_num_set(up, 1)
    mut r = rt_num_set(dn, 1)
    if e >= 0 {
        mut r = rt_num_shl(a, e + 1 + near)
        mut r = rt_num_shl(s, 1 + near)
        mut r = rt_num_shl(up, e + near)
        mut r = rt_num_shl(dn, e)
    } else {
        mut r = rt_num_shl(a, 1 + near)
        mut r = rt_num_shl(s, 1 + near - e)
        mut r = rt_num_shl(up, near)
    }
    mut even = 1 - (m & 1)
    // the logarithm of the float, or one less: b bits are in m, and
    // 1233 / 4096 is a little less than the logarithm of 2
    mut b = 0
    mut k = m
    while k > 0 {
        mut b = b + 1
        mut k = k >> 1
    }
    mut k = ((e + b - 1) * 1233) >> 12
    if k >= 0 {
        mut r = rt_num_pow10(s, k)
    } else {
        mut r = rt_num_pow10(a, 0 - k)
        mut r = rt_num_pow10(up, 0 - k)
        mut r = rt_num_pow10(dn, 0 - k)
    }
    // the first digit has to stand right behind the point
    while rt_num_cmp(a, up, s) + even > 0 {
        mut r = rt_num_mul(s, 10)
        mut k = k + 1
    }
    mut n = 0
    mut lo = 0
    mut hi = 0
    while lo + hi == 0 {
        mut r = rt_num_mul(a, 10)
        mut r = rt_num_mul(up, 10)
        mut r = rt_num_mul(dn, 10)
        mut d = 0
        while rt_num_cmp(a, 0, s) >= 0 {
            mut r = rt_num_sub(a, s)
            mut d = d + 1
        }
        if rt_num_cmp(a, 0, dn) < even { mut lo = 1 }
        if rt_num_cmp(a, up, s) + even > 0 { mut hi = 1 }
        if hi == 1 {
            if lo == 1 {
                // both d and d + 1 will do: the nearer one, and the
                // even one of two that are as near
                if rt_num_cmp(a, a, s) + (d & 1) > 0 { mut d = d + 1 }
            } else {
                mut d = d + 1
            }
        }
        __byte_store(p, n, 48 + d)
        mut n = n + 1
    }
    __mem_store(w, k)
    mut r = n
}

// The text of v at buf: of the number without a sign (kind 0), of the f64
// with these bits (1), or of the f32 whose value this f64 has (2).
// Returns its length.  buf has 1456 bytes, of which the text needs 32 at
// most.
fn rt_num_text(buf: i64, v: i64, kind: i64) (r: i64)
{
    let p: i64 = 0
    let m: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let i: i64 = 0
    let low: i64 = 0
    let near: i64 = 0
    if kind == 0 {
        mut r = rt_num_whole(buf, v)
    } else {
        mut p = buf
        if v < 0 {
            __byte_store(p, 0, '-')
            mut p = p + 1
        }
        mut m = v & 4503599627370495
        mut e = (v >> 52) & 2047
        if e == 2047 {
            if m == 0 {
                // inf
                __byte_store(p, 0, 'i')
                __byte_store(p, 1, 'n')
                __byte_store(p, 2, 'f')
            } else {
                // NaN, which has no sign
                mut p = buf
                __byte_store(p, 0, 'N')
                __byte_store(p, 1, 'a')
                __byte_store(p, 2, 'N')
            }
            mut p = p + 3
        } else {
            if e == 0 {
                mut e = 1
            } else {
                mut m = m | 4503599627370496
            }
            mut e = e - 1075
            // the lowest exponent, and the bits of m in an f32
            mut low = 0 - 1074
            mut n = 52
            if kind == 2 {
                mut low = 0 - 149
                mut n = 23
            }
            if m == 0 {
                mut e = low
            }
            while e < low || m >= (1 << (n + 1)) {
                mut m = m >> 1
                mut e = e + 1
            }
            if m == (1 << n) && e > low { mut near = 1 }
            // the digits at t, 0.DIGITS * 10^k
            mut t = buf + 32
            if e <= 0 && e >= 0 - 52 && (m & ((1 << (0 - e)) - 1)) == 0 {
                // a whole number that fits: all its digits
                mut n = rt_num_whole(t, m >> (0 - e))
                mut k = n
                while n > 1 && __byte_load(t, n - 1) == '0' {
                    mut n = n - 1
                }
            } else if m == 0 {
                __byte_store(t, 0, '0')
                mut n = 1
                mut k = 1
            } else {
                mut n = rt_num_digits(t, buf + 64, m, e, near)
                mut k = __mem_load(buf + 64)
            }
            if k > 0 - 5 && k <= 16 {
                // 0.000DIGITS, DIG.ITS or DIGITS000.0
                mut i = k
                if i <= 0 {
                    __byte_store(p, 0, '0')
                    __byte_store(p, 1, '.')
                    mut p = p + 2
                    while i < 0 {
                        __byte_store(p, 0, '0')
                        mut p = p + 1
                        mut i = i + 1
                    }
                    mut k = 0 - 1
                }
                mut i = 0
                while i < n || i < k {
                    if i == k {
                        __byte_store(p, 0, '.')
                        mut p = p + 1
                    }
                    if i < n {
                        __byte_store(p, 0, __byte_load(t, i))
                    } else {
                        __byte_store(p, 0, '0')
                    }
                    mut p = p + 1
                    mut i = i + 1
                }
                if k >= n {
                    __byte_store(p, 0, '.')
                    __byte_store(p, 1, '0')
                    mut p = p + 2
                }
            } else {
                // D.IGITSeK
                mut i = 0
                while i < n {
                    if i == 1 {
                        __byte_store(p, 0, '.')
                        mut p = p + 1
                    }
                    __byte_store(p, 0, __byte_load(t, i))
                    mut p = p + 1
                    mut i = i + 1
                }
                __byte_store(p, 0, 'e')
                mut p = p + 1
                mut k = k - 1
                if k < 0 {
                    __byte_store(p, 0, '-')
                    mut p = p + 1
                    mut k = 0 - k
                }
                mut p = p + rt_num_whole(p, k)
            }
        }
        mut r = p - buf
    }
}
// <<< the text of numbers

// hash_str of the string s: what rt_hash_str of dfvm_rt.al gives.
fn dfvm_hash_str(sg: i64, s: i64) (r: i64)
{
    let p: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut r = 0
    if s != 0 {
        mut p = __mem_load(sg + 72) + s
        mut r = 0xcbf29ce484222325
        mut c = __byte_load(p, 0)
        while c != 0 {
            mut r = (r ^ c) * 0x100000001b3
            mut i = i + 1
            mut c = __byte_load(p, i)
        }
        mut r = r * 0x9e3779b97f4a7c15
        mut r = r ^ ((r >> 32) & 0xffffffff)
    }
}

fn dfvm_op_call_builtin(sg: i64) (r: i64)
{
    let bc: i64 = 0
    let bid: i64 = 0
    let na: i64 = 0
    mut bc = __mem_load(sg)
    mut bid = __byte_load(bc, __mem_load(sg + 8))
    __mem_store(sg + 8, __mem_load(sg + 8) + 1)
    mut na = __byte_load(bc, __mem_load(sg + 8))
    __mem_store(sg + 8, __mem_load(sg + 8) + 1)
    if bid >= BI_ALLOC {
        // alloc and os_alloc give memory of the interpreter's block, and
        // release keeps it; f32_round and
        // fsqrt round the bits of a double as the machine does,
        // mem_load_f32, mem_store_f32 and mem_load_bf16 work in the
        // memory of alloc, bounds_fail stops as in machine code;
        // coro_self, coro_switch, the vector kernels and the rest work on
        // the machine: only machine code has them
        if bid == BI_ALLOC || bid == BI_ALLOC_RECORD || bid == BI_HEAP_ALLOC || bid == BI_OS_ALLOC {
            mut r = dfvm_op_alloc()
        } else if bid == BI_HEAP_FREE || bid == BI_RELEASE || bid == BI_OS_RELEASE {
            // heap_free, release, os_release: the interpreter keeps
            // the memory
            mut r = dfvm_pop()
            mut r = dfvm_pop()
            mut r = dfvm_push(0)
        } else if bid == BI_CHAN_FREE {
            // chan_free: so does it for a channel
            mut r = dfvm_pop()
            mut r = dfvm_push(0)
        } else if bid >= BI_ARENA_NEW && bid <= BI_ARENA_STR {
            mut r = dfvm_op_arena(bid)
        } else if bid == BI_F32_ROUND {
            mut r = dfvm_push(dfvm_f32_to_f64(dfvm_f64_to_f32(dfvm_pop())))
        } else if bid == BI_BOUNDS_FAIL {
            mut r = dfvm_op_bounds_fail()
        } else if bid == BI_FSQRT {
            mut r = dfvm_push(dfvm_fsqrt(dfvm_pop()))
        } else if bid == BI_HASH_STR {
            mut r = dfvm_push(dfvm_hash_str(sg, dfvm_pop()))
        } else if bid >= BI_POPCOUNT && bid <= BI_CTZ {
            mut r = dfvm_push(dfvm_bits(bid, dfvm_pop()))
        } else if bid == BI_PREFETCH {
            // prefetch: nothing to fetch early here
            mut r = dfvm_pop()
            mut r = dfvm_push(0)
        } else {
            if bid >= BI_MEM_LOAD_F32 {
                if bid <= BI_MEM_LOAD_BF16 { mut r = dfvm_op_mem_float(bid) }
            }
            if bid < BI_MEM_LOAD_F32 { mut r = dfvm_op_native_only() }
            if bid > BI_MEM_LOAD_BF16 {
                if bid >= BI_U2F { mut r = dfvm_op_num(bid) } else { mut r = dfvm_op_native_only() }
            }
        }
        mut bid = 999
    }
    if bid == 999 {
        mut r = 0
    } else if bid <= BI_PRINT_STR {
        mut r = dfvm_op_builtin_print(sg, bid)
    } else if bid == BI_FPRINT {
        mut r = dfvm_op_builtin_print(sg, bid)
    } else if bid >= BI_FADD {
        if bid <= BI_MAKE_F64 {
            mut r = dfvm_op_builtin_float(sg, bid)
        } else {
            if bid <= BI_CORO_DONE { mut r = dfvm_op_coro_builtin(bid, na) }
            if bid >= BI_CHAN_CREATE {
                if bid <= BI_CHAN_RECV { mut r = dfvm_op_chan_builtin(bid) }
                if bid >= BI_SCHED_CREATE { mut r = dfvm_op_sched_builtin(bid, na) }
                if bid >= BI_STR_FMT_INT { mut r = dfvm_op_str_builtin(sg, bid) }
            }
        }
    } else {
        __mem_store(sg + 16, __mem_load(sg + 16) - na)
        mut r = dfvm_push(0)
    }
    mut r = 0
}

fn dfvm_op_call(op: i64) (r: i64)
{
    let sg: i64 = 0
    mut sg = g_dfvm
    if op == INS_RET {
        mut r = dfvm_op_ret(sg)
    } else if op == INS_CALL {
        mut r = dfvm_op_call_fn(sg)
    } else if op == INS_CALL_BUILTIN {
        mut r = dfvm_op_call_builtin(sg)
    } else if op == INS_CALL_PTR {
        mut r = dfvm_op_call_by_ptr(sg)
    }
    mut r = 0
}

fn dfvm_op_coro(op: i64) (r: i64)
{
    let fd: i64 = 0
    let v: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut fd = __mem_load(sg + 88)
    mut v = dfvm_coro_pop_val(sg)
    if op == INS_CORO_RET {
        __mem_store(fd + 56, 1)
    }
    mut r = dfvm_coro_save(sg, fd, v)
    mut r = 0
}

fn dfvm_run_init(bc: i64, stk: i64, loc: i64, glo: i64, cs: i64) (r: i64)
{
    mut g_dfvm_fn_map = 0
    mut g_dfvm = malloc(96)
    let str_off: i64 = 0
    mut str_off = __mem_load(bc + 16)
    __mem_store(g_dfvm, bc + 32)
    __mem_store(g_dfvm + 8, 0)
    __mem_store(g_dfvm + 16, 0)
    __mem_store(g_dfvm + 24, 0)
    __mem_store(g_dfvm + 32, 1)
    __mem_store(g_dfvm + 40, stk)
    __mem_store(g_dfvm + 48, loc)
    __mem_store(g_dfvm + 56, glo)
    __mem_store(g_dfvm + 64, cs)
    if str_off > 32 {
        let ft_off_2: i64 = 0
        let str_size: i64 = 0
        let new_buf: i64 = 0
        let si: i64 = 0
        mut ft_off_2 = __mem_load(bc + 24)
        mut str_size = ft_off_2 - str_off
        if str_size < 0 { mut str_size = 0 }
        mut new_buf = malloc(1048576)
        mut si = 0
        while si < str_size {
            __byte_store(new_buf, si, __byte_load(bc + str_off, si))
            mut si = si + 1
        }
        __mem_store(g_dfvm + 72, new_buf)
        mut g_dfvm_str_buf = new_buf
        mut g_dfvm_str_buf_pos = str_size
    } else {
        __mem_store(g_dfvm + 72, 0)
        mut g_dfvm_str_buf = malloc(1048576)
        mut g_dfvm_str_buf_pos = 0
    }
    let ft_off: i64 = 0
    mut ft_off = __mem_load(bc + 24)
    if ft_off > 32 {
        __mem_store(g_dfvm + 80, bc + ft_off)
    } else {
        __mem_store(g_dfvm + 80, 0)
    }
    __mem_store(g_dfvm + 88, 0)
    mut g_dfvm_chan_pool = malloc(65536)
    mut g_dfvm_chan_next = 0
    mut r = 0
}

// SYSCALL_RAW calls the kernel of the host, and the builtins from 31 on
// (but alloc, f32_round and bounds_fail) work on the machine, its stack
// and its threads: the interpreter does not run them, such a program is
// assembled into an object file and linked.
fn dfvm_op_native_only() (r: i64)
{
    mut r = compile_error("the interpreter does not run system calls and the builtins of the machine; assemble the program to an object file", 0)
    __mem_store(g_dfvm + 32, 0)
    mut r = 0
}

// LOAD_PTR and STORE_PTR in the interpreter.  They work in memory that
// alloc handed out (one block of g_dfvm_heap_cap bytes, taken when the
// program first asks); any other address, such as a string, which the
// interpreter keeps as an offset into its own buffer, stops the program.
// A float in a slot is the bits of a double, as in machine code (float
// literals are written so): f32.load and bf16.load widen the float in
// memory exactly, f32.store and bf16.store round to nearest even, bit for
// bit as the machine does.
fn dfvm_mem_size(ty: i64) (r: i64)
{
    mut r = 0
    if ty == MT_I64 { mut r = 8 }
    if ty == MT_I32 { mut r = 4 }
    if ty == MT_U32 { mut r = 4 }
    if ty == MT_F32 { mut r = 4 }
    if ty == MT_I16 { mut r = 2 }
    if ty == MT_U16 { mut r = 2 }
    if ty == MT_BF16 { mut r = 2 }
    if ty == MT_I8 { mut r = 1 }
    if ty == MT_U8 { mut r = 1 }
}

// the N bytes at a, the lowest first
fn dfvm_mem_bytes(a: i64, n: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    mut k = n - 1
    while k >= 0 {
        mut r = (r << 8) | __byte_load(a, k)
        mut k = k - 1
    }
}

fn dfvm_mem_put(a: i64, n: i64, v: i64) (r: i64)
{
    let k: i64 = 0
    mut k = 0
    while k < n {
        __byte_store(a, k, (v >> (k * 8)) & 255)
        mut k = k + 1
    }
    mut r = 0
}

// The bits of a float of 4 bytes as the bits of the same double (exact;
// a NaN stays a NaN with its sign, a quiet one)
fn dfvm_f32_to_f64(b: i64) (r: i64)
{
    let sg: i64 = 0
    let e: i64 = 0
    let m: i64 = 0
    let p: i64 = 0
    mut sg = ((b >> 31) & 1) << 63
    mut e = (b >> 23) & 255
    mut m = b & 8388607
    mut r = sg
    if e == 255 {
        mut r = sg | (2047 << 52) | (m << 29)
        if m != 0 { mut r = r | (1 << 51) }
    } else if e == 0 {
        if m != 0 {
            // below the smallest normal float: m * 2^-149
            mut p = 22
            while ((m >> p) & 1) == 0 { mut p = p - 1 }
            mut r = sg | ((p - 149 + 1023) << 52) | ((m << (52 - p)) & ((1 << 52) - 1))
        }
    } else {
        mut r = sg | ((e - 127 + 1023) << 52) | (m << 29)
    }
}

// The bits of a double as the bits of the nearest float of 4 bytes (to
// even when it lies halfway), as f32.store and f32_round in machine code
fn dfvm_f64_to_f32(v: i64) (r: i64)
{
    let sg: i64 = 0
    let e: i64 = 0
    let m: i64 = 0
    let rem: i64 = 0
    let half: i64 = 0
    let sh: i64 = 0
    mut sg = ((v >> 63) & 1) << 31
    mut e = (v >> 52) & 2047
    mut m = v & ((1 << 52) - 1)
    mut r = sg
    if e == 2047 {
        mut r = sg | 2139095040
        if m != 0 { mut r = r | 4194304 | (m >> 29) }
    } else if e > 0 {
        mut e = e - 1023
        if e > 127 {
            mut r = sg | 2139095040
        } else if e >= -126 {
            mut r = ((e + 127) << 23) | (m >> 29)
            mut rem = m & 536870911
            if rem > 268435456 { mut r = r + 1 }
            if rem == 268435456 { mut r = r + (r & 1) }
            mut r = sg | r
        } else {
            // a float below the smallest normal one: (2^52 + m)
            // in units of 2^-149
            mut sh = 0 - (e + 97)
            if sh < 54 {
                mut m = m | (1 << 52)
                mut r = m >> sh
                mut rem = m & ((1 << sh) - 1)
                mut half = 1 << (sh - 1)
                if rem > half { mut r = r + 1 }
                if rem == half { mut r = r + (r & 1) }
                mut r = sg | r
            }
        }
    }
}

// The bits of a double as a bfloat16: the nearest float of 4 bytes, and
// its upper half to nearest even (a NaN stays a quiet NaN)
fn dfvm_f64_to_bf16(v: i64) (r: i64)
{
    let b: i64 = 0
    mut b = dfvm_f64_to_f32(v)
    mut r = b >> 16
    if (b & 2147483647) > 2139095040 {
        mut r = r | 64
    } else {
        if (b & 65535) > 32768 { mut r = r + 1 }
        if (b & 65535) == 32768 { mut r = r + (r & 1) }
    }
}

// 1 when the N bytes at a lie in memory that alloc handed out; else
// says so and stops the program
fn dfvm_mem_ok(a: i64, n: i64) (r: i64)
{
    mut r = 0
    if g_dfvm_heap != 0 {
        if a >= g_dfvm_heap {
            if a + n <= g_dfvm_heap + g_dfvm_heap_used { mut r = 1 }
        }
    }
    if r == 0 {
        mut r = compile_error("the interpreter loads and stores only in memory that alloc gave; assemble the program to an object file", 0)
        __mem_store(g_dfvm + 32, 0)
        mut r = 0
    }
}

fn dfvm_op_load_store(op: i64) (r: i64)
{
    let ty: i64 = 0
    let off: i64 = 0
    let a: i64 = 0
    let v: i64 = 0
    let n: i64 = 0
    mut ty = __byte_load(__mem_load(g_dfvm), __mem_load(g_dfvm + 8))
    __mem_store(g_dfvm + 8, __mem_load(g_dfvm + 8) + 1)
    mut off = (dfvm_ru32() << 32) >> 32
    if op == INS_STORE { mut v = dfvm_pop() }
    mut a = dfvm_pop() + off
    mut n = dfvm_mem_size(ty)
    if n == 0 {
        mut r = compile_error("a load or store of an unknown type in the bytecode", 0)
        __mem_store(g_dfvm + 32, 0)
    } else if dfvm_mem_ok(a, n) == 1 {
        if op == INS_LOAD {
            mut v = dfvm_mem_bytes(a, n)
            if ty == MT_I32 { mut v = (v << 32) >> 32 }
            if ty == MT_I16 { mut v = (v << 48) >> 48 }
            if ty == MT_I8 { mut v = (v << 56) >> 56 }
            if ty == MT_F32 { mut v = dfvm_f32_to_f64(v) }
            if ty == MT_BF16 { mut v = dfvm_f32_to_f64(v << 16) }
            mut r = dfvm_push(v)
        } else {
            if ty == MT_F32 { mut v = dfvm_f64_to_f32(v) }
            if ty == MT_BF16 { mut v = dfvm_f64_to_bf16(v) }
            mut r = dfvm_mem_put(a, n, v)
        }
    }
    mut r = 0
}

// mem_load_f32 A, mem_store_f32 A V and mem_load_bf16 A in the memory
// that alloc gave, as f32.load, f32.store and bf16.load
fn dfvm_op_mem_float(bid: i64) (r: i64)
{
    let a: i64 = 0
    let v: i64 = 0
    if bid == BI_MEM_STORE_F32 { mut v = dfvm_pop() }
    mut a = dfvm_pop()
    if bid == BI_MEM_LOAD_BF16 {
        if dfvm_mem_ok(a, 2) == 1 { mut v = dfvm_f32_to_f64(dfvm_mem_bytes(a, 2) << 16) }
    } else if dfvm_mem_ok(a, 4) == 1 {
        if bid == BI_MEM_LOAD_F32 {
            mut v = dfvm_f32_to_f64(dfvm_mem_bytes(a, 4))
        } else {
            mut r = dfvm_mem_put(a, 4, dfvm_f64_to_f32(v))
            mut v = 0
        }
    }
    mut r = dfvm_push(v)
}

// alloc N: N bytes, zero, from the block of the interpreter (8-byte steps)
fn dfvm_op_alloc() (r: i64)
{
    let n: i64 = 0
    mut n = dfvm_pop()
    if g_dfvm_heap == 0 {
        mut g_dfvm_heap = malloc(g_dfvm_heap_cap)
        mut g_dfvm_heap_used = 0
    }
    mut n = (n + 7) & (-8)
    if n < 0 { mut n = g_dfvm_heap_cap + 1 }
    if g_dfvm_heap_used + n > g_dfvm_heap_cap {
        mut r = compile_error("the interpreter has 64 MiB for alloc; assemble the program to an object file", 0)
        __mem_store(g_dfvm + 32, 0)
        mut r = dfvm_push(0)
    } else {
        mut r = dfvm_push(g_dfvm_heap + g_dfvm_heap_used)
        mut g_dfvm_heap_used = g_dfvm_heap_used + n
    }
    mut r = 0
}

// The arenas of region blocks (builtins 164 to 167) in the interpreter:
// a piece of an arena is memory of alloc, which the interpreter keeps,
// and a string stays where it is.
fn dfvm_op_arena(bid: i64) (r: i64)
{
    let n: i64 = 0
    let e: i64 = 0
    if bid == BI_ARENA_NEW {
        mut r = dfvm_push(16)
        mut r = dfvm_op_alloc()
    }
    if bid == BI_ARENA_TAKE {
        mut n = dfvm_pop()
        mut e = dfvm_pop()
        mut r = dfvm_push(n)
        mut r = dfvm_op_alloc()
    }
    if bid == BI_ARENA_FREE {
        mut e = dfvm_pop()
        mut r = dfvm_push(0)
    }
    if bid == BI_ARENA_STR {
        mut e = dfvm_pop()
    }
    mut r = 0
}

// bounds_fail FILE LINE I N: the line of the machine code (dfvm_rt.al,
// rt.bounds_fail) on the standard error, then exit with status 101
fn dfvm_op_bounds_fail() (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let line: i64 = 0
    let file: i64 = 0
    let kind: i64 = 0
    mut n = dfvm_pop()
    mut i = dfvm_pop()
    mut line = dfvm_pop()
    mut file = dfvm_pop()
    mut kind = line >> 32
    if __mem_load(g_dfvm + 72) > 0 { mut r = err_puts(__mem_load(g_dfvm + 72) + file) }
    mut r = err_puts(":")
    mut r = err_num(line & 4294967295)
    mut r = err_puts(": ")
    if kind == 5 {
        if i == 1 { mut r = err_puts("requires") }
        if i == 2 { mut r = err_puts("ensures") }
        if i == 3 { mut r = err_puts("invariant") }
        if i == 4 { mut r = err_puts("assert") }
        if i == 5 { mut r = err_puts("decreases") }
        mut r = err_puts(" does not hold")
    } else if kind == 4 {
        mut r = err_puts("no memory for ")
        mut r = err_num(i)
        mut r = err_puts(" elements of ")
        mut r = err_num(n)
        mut r = err_puts(" bytes")
    } else if kind == 3 {
        mut r = err_puts("division by zero")
    } else if kind == 2 {
        mut r = err_puts("range starts at ")
        mut r = err_num(i)
        mut r = err_puts(" but ends at ")
        mut r = err_num(n)
    } else {
        if kind == 1 {
            mut r = err_puts("range end ")
        } else {
            mut r = err_puts("index ")
        }
        mut r = err_num(i)
        mut r = err_puts(" out of range for length ")
        mut r = err_num(n)
    }
    mut r = err_newline()
    mut r = sys_exit(101)
}

// ret2: the second word waits for push_ret2, the first is returned as by ret
fn dfvm_op_ret2() (r: i64)
{
    mut g_dfvm_ret2_val = dfvm_pop()
    mut r = dfvm_op_ret(g_dfvm)
}

// retn N: the words 2 to N wait for push_retn K (word K in place K of
// g_dfvm_retn), the first is returned as by ret.
let g_dfvm_retn: i64 = 0

fn dfvm_op_retn() (r: i64)
{
    let n: i64 = 0
    let k: i64 = 0
    if g_dfvm_retn == 0 { mut g_dfvm_retn = malloc(80) }
    mut n = __byte_load(__mem_load(g_dfvm), __mem_load(g_dfvm + 8))
    __mem_store(g_dfvm + 8, __mem_load(g_dfvm + 8) + 1)
    mut k = n
    while k >= 2 {
        __mem_store(g_dfvm_retn + k * 8, dfvm_pop())
        mut k = k - 1
    }
    mut g_dfvm_ret2_val = __mem_load(g_dfvm_retn + 16)
    mut r = dfvm_op_ret(g_dfvm)
}

fn dfvm_op_push_retn() (r: i64)
{
    let k: i64 = 0
    if g_dfvm_retn == 0 { mut g_dfvm_retn = malloc(80) }
    mut k = __byte_load(__mem_load(g_dfvm), __mem_load(g_dfvm + 8))
    __mem_store(g_dfvm + 8, __mem_load(g_dfvm + 8) + 1)
    mut r = dfvm_push(__mem_load(g_dfvm_retn + (k & 15) * 8))
}

fn dfvm_run(bc: i64, stk: i64, loc: i64, glo: i64, cs: i64) (r: i64)
{
    mut r = dfvm_run_init(bc, stk, loc, glo, cs)
    let op: i64 = 0
    while __mem_load(g_dfvm + 32) == 1 {
        mut op = __byte_load(__mem_load(g_dfvm), __mem_load(g_dfvm + 8))
        __mem_store(g_dfvm + 8, __mem_load(g_dfvm + 8) + 1)
        if op == INS_PUSH_I64 {
            mut r = dfvm_push(dfvm_ri64())
        }
        if op == INS_PUSH_STR {
            mut r = dfvm_push(dfvm_ru32())
        }
        if op == INS_PUSH_NULL {
            mut r = dfvm_push(0)
        }
        if op >= INS_I64_ADD {
            if op <= INS_I64_REM_U { mut r = dfvm_op_arith(op) }
        }
        if op >= INS_I64_EQ {
            if op <= INS_I64_LE_U { mut r = dfvm_op_cmp(op) }
        }
        if op >= INS_I64_AND {
            if op <= INS_I64_SHR_U { mut r = dfvm_op_logic(op) }
        }
        if op >= INS_PUSH_LOCAL {
            if op <= INS_POP { mut r = dfvm_op_mem(op) }
        }
        if op >= INS_BR {
            if op <= INS_BR_IFZ { mut r = dfvm_op_branch(op) }
        }
        if op == INS_RET { mut r = dfvm_op_call(op) }
        if op == INS_CALL { mut r = dfvm_op_call(op) }
        if op == INS_CALL_BUILTIN { mut r = dfvm_op_call(op) }
        if op == INS_CALL_PTR { mut r = dfvm_op_call(op) }
        if op == INS_LOAD { mut r = dfvm_op_load_store(op) }
        if op == INS_STORE { mut r = dfvm_op_load_store(op) }
        if op == INS_SYSCALL { mut r = dfvm_op_native_only() }
        if op == INS_RET2 { mut r = dfvm_op_ret2() }
        if op == INS_PUSH_RET2 { mut r = dfvm_push(g_dfvm_ret2_val) }
        if op == INS_RETN { mut r = dfvm_op_retn() }
        if op == INS_PUSH_RETN { mut r = dfvm_op_push_retn() }
        if op == INS_YIELD { mut r = dfvm_op_coro(op) }
        if op == INS_CORO_RET { mut r = dfvm_op_coro(op) }
        if op == INS_HALT { __mem_store(g_dfvm + 32, 0) }
    }
    mut r = 0
}

fn dfvm_run_file(path: i64) (r: i64)
{
    let bc: i64 = 0
    let stk: i64 = 0
    let loc: i64 = 0
    let glo: i64 = 0
    let cs: i64 = 0
    mut bc = dfvm_read_file(path)
    if bc == 0 {
        mut r = 1
    } else {
        mut stk = malloc(65536)
        mut loc = malloc(65536)
        mut glo = malloc(65536)
        mut cs = malloc(65536)
        mut r = dfvm_run(bc, stk, loc, glo, cs)
    }
    mut r = 0
}
