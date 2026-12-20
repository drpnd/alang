// lib/aes.al: AES (FIPS 197) with keys of 128, 192 and 256 bits, and
// AES-GCM (NIST SP 800-38D), for TLS_AES_128_GCM_SHA256 and
// TLS_AES_256_GCM_SHA384 of lib/tls.al.
//
//   let ctx: i64 = __malloc(aes_size())
//   let e: i64 = aes_key(ctx, key)          // 16, 24 or 32 bytes
//   mut e = aes_gcm_seal(ctx, iv, aad, src, n, dst, tag)  // iv 12 bytes;
//                                           // n bytes at src to dst (it
//                                           // may be src), 16 at tag
//   let ok: i64 = aes_gcm_open(ctx, iv, aad, src, n, dst, tag)  // 1: the
//                                           // tag is right, dst has the
//                                           // n bytes; 0: dst untouched
//   mut e = aes_wipe(ctx)                   // before __release
//
// Constant time without the instructions of AES: four blocks at a time
// in eight words of 64 bits, each word one bit of all 64 bytes, through
// the S-box as a circuit of 113 gates (Boyar and Peralta); GHASH with
// multiplications that keep holes between the bits.  No table is read at
// an index that depends on the key or the data.  The kernels between the
// two marks below are written by lib/tests/aes_gen.py from a model of them
// in Python, which it checks against FIPS 197, the test cases of GCM and
// OpenSSL first (lib/tests/aes_check.py checks the kernels again, and that
// they are the ones the program writes).  They run as machine code or
// WebAssembly.
//
// Import it as import "lib/aes.al" (it imports nothing).

// --- the kernels, written by lib/tests/aes_gen.py ---
// The four blocks of 16 bytes at w (8 words) encrypted in place with the
// round keys sk of rounds rounds, in constant time: the state is bitsliced
// (word i of q holds bit i of each of the 64 bytes) and the S-box is the
// circuit of Boyar and Peralta (as in BearSSL's aes_ct64).  rounds 0: the
// S-box of the low 32 bits of w[0] (for the round keys); rounds -1: w
// becomes the bitsliced form of its four blocks (a round key, in four
// copies).
kernel fn aes_run(w: [i64], sk: [i64], rounds: i64) (r: i64) {
    let q0: i64 = 0
    let q1: i64 = 0
    let q2: i64 = 0
    let q3: i64 = 0
    let q4: i64 = 0
    let q5: i64 = 0
    let q6: i64 = 0
    let q7: i64 = 0
    if rounds == 0 {
        mut q0 = w[0] & 4294967295
    } else {
        // block 0 to q0 and q4
        let b0w0: i64 = w[0] & 4294967295
        let b0w1: i64 = (w[0] >> 32) & 4294967295
        let b0w2: i64 = w[1] & 4294967295
        let b0w3: i64 = (w[1] >> 32) & 4294967295
        mut b0w0 = (b0w0 | (b0w0 << 16)) & 0x0000FFFF0000FFFF
        mut b0w0 = (b0w0 | (b0w0 << 8)) & 0x00FF00FF00FF00FF
        mut b0w1 = (b0w1 | (b0w1 << 16)) & 0x0000FFFF0000FFFF
        mut b0w1 = (b0w1 | (b0w1 << 8)) & 0x00FF00FF00FF00FF
        mut b0w2 = (b0w2 | (b0w2 << 16)) & 0x0000FFFF0000FFFF
        mut b0w2 = (b0w2 | (b0w2 << 8)) & 0x00FF00FF00FF00FF
        mut b0w3 = (b0w3 | (b0w3 << 16)) & 0x0000FFFF0000FFFF
        mut b0w3 = (b0w3 | (b0w3 << 8)) & 0x00FF00FF00FF00FF
        mut q0 = b0w0 | (b0w2 << 8)
        mut q4 = b0w1 | (b0w3 << 8)
        // block 1 to q1 and q5
        let b1w0: i64 = w[2] & 4294967295
        let b1w1: i64 = (w[2] >> 32) & 4294967295
        let b1w2: i64 = w[3] & 4294967295
        let b1w3: i64 = (w[3] >> 32) & 4294967295
        mut b1w0 = (b1w0 | (b1w0 << 16)) & 0x0000FFFF0000FFFF
        mut b1w0 = (b1w0 | (b1w0 << 8)) & 0x00FF00FF00FF00FF
        mut b1w1 = (b1w1 | (b1w1 << 16)) & 0x0000FFFF0000FFFF
        mut b1w1 = (b1w1 | (b1w1 << 8)) & 0x00FF00FF00FF00FF
        mut b1w2 = (b1w2 | (b1w2 << 16)) & 0x0000FFFF0000FFFF
        mut b1w2 = (b1w2 | (b1w2 << 8)) & 0x00FF00FF00FF00FF
        mut b1w3 = (b1w3 | (b1w3 << 16)) & 0x0000FFFF0000FFFF
        mut b1w3 = (b1w3 | (b1w3 << 8)) & 0x00FF00FF00FF00FF
        mut q1 = b1w0 | (b1w2 << 8)
        mut q5 = b1w1 | (b1w3 << 8)
        // block 2 to q2 and q6
        let b2w0: i64 = w[4] & 4294967295
        let b2w1: i64 = (w[4] >> 32) & 4294967295
        let b2w2: i64 = w[5] & 4294967295
        let b2w3: i64 = (w[5] >> 32) & 4294967295
        mut b2w0 = (b2w0 | (b2w0 << 16)) & 0x0000FFFF0000FFFF
        mut b2w0 = (b2w0 | (b2w0 << 8)) & 0x00FF00FF00FF00FF
        mut b2w1 = (b2w1 | (b2w1 << 16)) & 0x0000FFFF0000FFFF
        mut b2w1 = (b2w1 | (b2w1 << 8)) & 0x00FF00FF00FF00FF
        mut b2w2 = (b2w2 | (b2w2 << 16)) & 0x0000FFFF0000FFFF
        mut b2w2 = (b2w2 | (b2w2 << 8)) & 0x00FF00FF00FF00FF
        mut b2w3 = (b2w3 | (b2w3 << 16)) & 0x0000FFFF0000FFFF
        mut b2w3 = (b2w3 | (b2w3 << 8)) & 0x00FF00FF00FF00FF
        mut q2 = b2w0 | (b2w2 << 8)
        mut q6 = b2w1 | (b2w3 << 8)
        // block 3 to q3 and q7
        let b3w0: i64 = w[6] & 4294967295
        let b3w1: i64 = (w[6] >> 32) & 4294967295
        let b3w2: i64 = w[7] & 4294967295
        let b3w3: i64 = (w[7] >> 32) & 4294967295
        mut b3w0 = (b3w0 | (b3w0 << 16)) & 0x0000FFFF0000FFFF
        mut b3w0 = (b3w0 | (b3w0 << 8)) & 0x00FF00FF00FF00FF
        mut b3w1 = (b3w1 | (b3w1 << 16)) & 0x0000FFFF0000FFFF
        mut b3w1 = (b3w1 | (b3w1 << 8)) & 0x00FF00FF00FF00FF
        mut b3w2 = (b3w2 | (b3w2 << 16)) & 0x0000FFFF0000FFFF
        mut b3w2 = (b3w2 | (b3w2 << 8)) & 0x00FF00FF00FF00FF
        mut b3w3 = (b3w3 | (b3w3 << 16)) & 0x0000FFFF0000FFFF
        mut b3w3 = (b3w3 | (b3w3 << 8)) & 0x00FF00FF00FF00FF
        mut q3 = b3w0 | (b3w2 << 8)
        mut q7 = b3w1 | (b3w3 << 8)
    }
    let oa01: i64 = q0
    mut q0 = (q0 & 0x5555555555555555) | ((q1 & 0x5555555555555555) << 1)
    mut q1 = ((oa01 >> 1) & 0x5555555555555555) | (q1 & !0x5555555555555555)
    let oa23: i64 = q2
    mut q2 = (q2 & 0x5555555555555555) | ((q3 & 0x5555555555555555) << 1)
    mut q3 = ((oa23 >> 1) & 0x5555555555555555) | (q3 & !0x5555555555555555)
    let oa45: i64 = q4
    mut q4 = (q4 & 0x5555555555555555) | ((q5 & 0x5555555555555555) << 1)
    mut q5 = ((oa45 >> 1) & 0x5555555555555555) | (q5 & !0x5555555555555555)
    let oa67: i64 = q6
    mut q6 = (q6 & 0x5555555555555555) | ((q7 & 0x5555555555555555) << 1)
    mut q7 = ((oa67 >> 1) & 0x5555555555555555) | (q7 & !0x5555555555555555)
    let ob02: i64 = q0
    mut q0 = (q0 & 0x3333333333333333) | ((q2 & 0x3333333333333333) << 2)
    mut q2 = ((ob02 >> 2) & 0x3333333333333333) | (q2 & !0x3333333333333333)
    let ob13: i64 = q1
    mut q1 = (q1 & 0x3333333333333333) | ((q3 & 0x3333333333333333) << 2)
    mut q3 = ((ob13 >> 2) & 0x3333333333333333) | (q3 & !0x3333333333333333)
    let ob46: i64 = q4
    mut q4 = (q4 & 0x3333333333333333) | ((q6 & 0x3333333333333333) << 2)
    mut q6 = ((ob46 >> 2) & 0x3333333333333333) | (q6 & !0x3333333333333333)
    let ob57: i64 = q5
    mut q5 = (q5 & 0x3333333333333333) | ((q7 & 0x3333333333333333) << 2)
    mut q7 = ((ob57 >> 2) & 0x3333333333333333) | (q7 & !0x3333333333333333)
    let oc04: i64 = q0
    mut q0 = (q0 & 0x0F0F0F0F0F0F0F0F) | ((q4 & 0x0F0F0F0F0F0F0F0F) << 4)
    mut q4 = ((oc04 >> 4) & 0x0F0F0F0F0F0F0F0F) | (q4 & !0x0F0F0F0F0F0F0F0F)
    let oc15: i64 = q1
    mut q1 = (q1 & 0x0F0F0F0F0F0F0F0F) | ((q5 & 0x0F0F0F0F0F0F0F0F) << 4)
    mut q5 = ((oc15 >> 4) & 0x0F0F0F0F0F0F0F0F) | (q5 & !0x0F0F0F0F0F0F0F0F)
    let oc26: i64 = q2
    mut q2 = (q2 & 0x0F0F0F0F0F0F0F0F) | ((q6 & 0x0F0F0F0F0F0F0F0F) << 4)
    mut q6 = ((oc26 >> 4) & 0x0F0F0F0F0F0F0F0F) | (q6 & !0x0F0F0F0F0F0F0F0F)
    let oc37: i64 = q3
    mut q3 = (q3 & 0x0F0F0F0F0F0F0F0F) | ((q7 & 0x0F0F0F0F0F0F0F0F) << 4)
    mut q7 = ((oc37 >> 4) & 0x0F0F0F0F0F0F0F0F) | (q7 & !0x0F0F0F0F0F0F0F0F)
    if rounds > 0 {
        mut q0 = q0 ^ sk[0]
        mut q1 = q1 ^ sk[1]
        mut q2 = q2 ^ sk[2]
        mut q3 = q3 ^ sk[3]
        mut q4 = q4 ^ sk[4]
        mut q5 = q5 ^ sk[5]
        mut q6 = q6 ^ sk[6]
        mut q7 = q7 ^ sk[7]
    }
    let last: i64 = rounds
    if rounds == 0 { mut last = 1 }
    let u: i64 = 1
    while u <= last {
        // SubBytes
        let x0: i64 = q7
        let x1: i64 = q6
        let x2: i64 = q5
        let x3: i64 = q4
        let x4: i64 = q3
        let x5: i64 = q2
        let x6: i64 = q1
        let x7: i64 = q0
        let y14: i64 = x3 ^ x5
        let y13: i64 = x0 ^ x6
        let y9: i64 = x0 ^ x3
        let y8: i64 = x0 ^ x5
        let t0: i64 = x1 ^ x2
        let y1: i64 = t0 ^ x7
        let y4: i64 = y1 ^ x3
        let y12: i64 = y13 ^ y14
        let y2: i64 = y1 ^ x0
        let y5: i64 = y1 ^ x6
        let y3: i64 = y5 ^ y8
        let t1: i64 = x4 ^ y12
        let y15: i64 = t1 ^ x5
        let y20: i64 = t1 ^ x1
        let y6: i64 = y15 ^ x7
        let y10: i64 = y15 ^ t0
        let y11: i64 = y20 ^ y9
        let y7: i64 = x7 ^ y11
        let y17: i64 = y10 ^ y11
        let y19: i64 = y10 ^ y8
        let y16: i64 = t0 ^ y11
        let y21: i64 = y13 ^ y16
        let y18: i64 = x0 ^ y16
        let t2: i64 = y12 & y15
        let t3: i64 = y3 & y6
        let t4: i64 = t3 ^ t2
        let t5: i64 = y4 & x7
        let t6: i64 = t5 ^ t2
        let t7: i64 = y13 & y16
        let t8: i64 = y5 & y1
        let t9: i64 = t8 ^ t7
        let t10: i64 = y2 & y7
        let t11: i64 = t10 ^ t7
        let t12: i64 = y9 & y11
        let t13: i64 = y14 & y17
        let t14: i64 = t13 ^ t12
        let t15: i64 = y8 & y10
        let t16: i64 = t15 ^ t12
        let t17: i64 = t4 ^ t14
        let t18: i64 = t6 ^ t16
        let t19: i64 = t9 ^ t14
        let t20: i64 = t11 ^ t16
        let t21: i64 = t17 ^ y20
        let t22: i64 = t18 ^ y19
        let t23: i64 = t19 ^ y21
        let t24: i64 = t20 ^ y18
        let t25: i64 = t21 ^ t22
        let t26: i64 = t21 & t23
        let t27: i64 = t24 ^ t26
        let t28: i64 = t25 & t27
        let t29: i64 = t28 ^ t22
        let t30: i64 = t23 ^ t24
        let t31: i64 = t22 ^ t26
        let t32: i64 = t31 & t30
        let t33: i64 = t32 ^ t24
        let t34: i64 = t23 ^ t33
        let t35: i64 = t27 ^ t33
        let t36: i64 = t24 & t35
        let t37: i64 = t36 ^ t34
        let t38: i64 = t27 ^ t36
        let t39: i64 = t29 & t38
        let t40: i64 = t25 ^ t39
        let t41: i64 = t40 ^ t37
        let t42: i64 = t29 ^ t33
        let t43: i64 = t29 ^ t40
        let t44: i64 = t33 ^ t37
        let t45: i64 = t42 ^ t41
        let z0: i64 = t44 & y15
        let z1: i64 = t37 & y6
        let z2: i64 = t33 & x7
        let z3: i64 = t43 & y16
        let z4: i64 = t40 & y1
        let z5: i64 = t29 & y7
        let z6: i64 = t42 & y11
        let z7: i64 = t45 & y17
        let z8: i64 = t41 & y10
        let z9: i64 = t44 & y12
        let z10: i64 = t37 & y3
        let z11: i64 = t33 & y4
        let z12: i64 = t43 & y13
        let z13: i64 = t40 & y5
        let z14: i64 = t29 & y2
        let z15: i64 = t42 & y9
        let z16: i64 = t45 & y14
        let z17: i64 = t41 & y8
        let t46: i64 = z15 ^ z16
        let t47: i64 = z10 ^ z11
        let t48: i64 = z5 ^ z13
        let t49: i64 = z9 ^ z10
        let t50: i64 = z2 ^ z12
        let t51: i64 = z2 ^ z5
        let t52: i64 = z7 ^ z8
        let t53: i64 = z0 ^ z3
        let t54: i64 = z6 ^ z7
        let t55: i64 = z16 ^ z17
        let t56: i64 = z12 ^ t48
        let t57: i64 = t50 ^ t53
        let t58: i64 = z4 ^ t46
        let t59: i64 = z3 ^ t54
        let t60: i64 = t46 ^ t57
        let t61: i64 = z14 ^ t57
        let t62: i64 = t52 ^ t58
        let t63: i64 = t49 ^ t58
        let t64: i64 = z4 ^ t59
        let t65: i64 = t61 ^ t62
        let t66: i64 = z1 ^ t63
        let s0: i64 = t59 ^ t63
        let s6: i64 = t56 ^ !t62
        let s7: i64 = t48 ^ !t60
        let t67: i64 = t64 ^ t65
        let s3: i64 = t53 ^ t66
        let s4: i64 = t51 ^ t66
        let s5: i64 = t47 ^ t65
        let s1: i64 = t64 ^ !s3
        let s2: i64 = t55 ^ !t67
        mut q7 = s0
        mut q6 = s1
        mut q5 = s2
        mut q4 = s3
        mut q3 = s4
        mut q2 = s5
        mut q1 = s6
        mut q0 = s7
        if rounds > 0 {
            // ShiftRows
            let f0: i64 = (q0 & 65535) | ((q0 >> 4) & 0x0FFF0000) | ((q0 & 0xF0000) << 12)
            let g0: i64 = ((q0 >> 8) & 0xFF00000000) | ((q0 & 0xFF00000000) << 8)
            mut q0 = f0 | g0 | ((q0 >> 12) & 0x000F000000000000) | ((q0 & 0x0FFF000000000000) << 4)
            let f1: i64 = (q1 & 65535) | ((q1 >> 4) & 0x0FFF0000) | ((q1 & 0xF0000) << 12)
            let g1: i64 = ((q1 >> 8) & 0xFF00000000) | ((q1 & 0xFF00000000) << 8)
            mut q1 = f1 | g1 | ((q1 >> 12) & 0x000F000000000000) | ((q1 & 0x0FFF000000000000) << 4)
            let f2: i64 = (q2 & 65535) | ((q2 >> 4) & 0x0FFF0000) | ((q2 & 0xF0000) << 12)
            let g2: i64 = ((q2 >> 8) & 0xFF00000000) | ((q2 & 0xFF00000000) << 8)
            mut q2 = f2 | g2 | ((q2 >> 12) & 0x000F000000000000) | ((q2 & 0x0FFF000000000000) << 4)
            let f3: i64 = (q3 & 65535) | ((q3 >> 4) & 0x0FFF0000) | ((q3 & 0xF0000) << 12)
            let g3: i64 = ((q3 >> 8) & 0xFF00000000) | ((q3 & 0xFF00000000) << 8)
            mut q3 = f3 | g3 | ((q3 >> 12) & 0x000F000000000000) | ((q3 & 0x0FFF000000000000) << 4)
            let f4: i64 = (q4 & 65535) | ((q4 >> 4) & 0x0FFF0000) | ((q4 & 0xF0000) << 12)
            let g4: i64 = ((q4 >> 8) & 0xFF00000000) | ((q4 & 0xFF00000000) << 8)
            mut q4 = f4 | g4 | ((q4 >> 12) & 0x000F000000000000) | ((q4 & 0x0FFF000000000000) << 4)
            let f5: i64 = (q5 & 65535) | ((q5 >> 4) & 0x0FFF0000) | ((q5 & 0xF0000) << 12)
            let g5: i64 = ((q5 >> 8) & 0xFF00000000) | ((q5 & 0xFF00000000) << 8)
            mut q5 = f5 | g5 | ((q5 >> 12) & 0x000F000000000000) | ((q5 & 0x0FFF000000000000) << 4)
            let f6: i64 = (q6 & 65535) | ((q6 >> 4) & 0x0FFF0000) | ((q6 & 0xF0000) << 12)
            let g6: i64 = ((q6 >> 8) & 0xFF00000000) | ((q6 & 0xFF00000000) << 8)
            mut q6 = f6 | g6 | ((q6 >> 12) & 0x000F000000000000) | ((q6 & 0x0FFF000000000000) << 4)
            let f7: i64 = (q7 & 65535) | ((q7 >> 4) & 0x0FFF0000) | ((q7 & 0xF0000) << 12)
            let g7: i64 = ((q7 >> 8) & 0xFF00000000) | ((q7 & 0xFF00000000) << 8)
            mut q7 = f7 | g7 | ((q7 >> 12) & 0x000F000000000000) | ((q7 & 0x0FFF000000000000) << 4)
            if u < rounds {
                // MixColumns
                let r0: i64 = ((q0 >> 16) & 0x0000FFFFFFFFFFFF) | (q0 << 48)
                let c0: i64 = q0 ^ r0
                let k0: i64 = (c0 << 32) | ((c0 >> 32) & 4294967295)
                let r1: i64 = ((q1 >> 16) & 0x0000FFFFFFFFFFFF) | (q1 << 48)
                let c1: i64 = q1 ^ r1
                let k1: i64 = (c1 << 32) | ((c1 >> 32) & 4294967295)
                let r2: i64 = ((q2 >> 16) & 0x0000FFFFFFFFFFFF) | (q2 << 48)
                let c2: i64 = q2 ^ r2
                let k2: i64 = (c2 << 32) | ((c2 >> 32) & 4294967295)
                let r3: i64 = ((q3 >> 16) & 0x0000FFFFFFFFFFFF) | (q3 << 48)
                let c3: i64 = q3 ^ r3
                let k3: i64 = (c3 << 32) | ((c3 >> 32) & 4294967295)
                let r4: i64 = ((q4 >> 16) & 0x0000FFFFFFFFFFFF) | (q4 << 48)
                let c4: i64 = q4 ^ r4
                let k4: i64 = (c4 << 32) | ((c4 >> 32) & 4294967295)
                let r5: i64 = ((q5 >> 16) & 0x0000FFFFFFFFFFFF) | (q5 << 48)
                let c5: i64 = q5 ^ r5
                let k5: i64 = (c5 << 32) | ((c5 >> 32) & 4294967295)
                let r6: i64 = ((q6 >> 16) & 0x0000FFFFFFFFFFFF) | (q6 << 48)
                let c6: i64 = q6 ^ r6
                let k6: i64 = (c6 << 32) | ((c6 >> 32) & 4294967295)
                let r7: i64 = ((q7 >> 16) & 0x0000FFFFFFFFFFFF) | (q7 << 48)
                let c7: i64 = q7 ^ r7
                let k7: i64 = (c7 << 32) | ((c7 >> 32) & 4294967295)
                mut q0 = c7 ^ r0 ^ k0
                mut q1 = c0 ^ c7 ^ r1 ^ k1
                mut q2 = c1 ^ r2 ^ k2
                mut q3 = c2 ^ c7 ^ r3 ^ k3
                mut q4 = c3 ^ c7 ^ r4 ^ k4
                mut q5 = c4 ^ r5 ^ k5
                mut q6 = c5 ^ r6 ^ k6
                mut q7 = c6 ^ r7 ^ k7
            }
            // AddRoundKey
            let at: i64 = u * 8
            mut q0 = q0 ^ sk[at + 0]
            mut q1 = q1 ^ sk[at + 1]
            mut q2 = q2 ^ sk[at + 2]
            mut q3 = q3 ^ sk[at + 3]
            mut q4 = q4 ^ sk[at + 4]
            mut q5 = q5 ^ sk[at + 5]
            mut q6 = q6 ^ sk[at + 6]
            mut q7 = q7 ^ sk[at + 7]
        }
        mut u = u + 1
    }
    if rounds < 0 {
        mut w[0] = q0
        mut w[1] = q1
        mut w[2] = q2
        mut w[3] = q3
        mut w[4] = q4
        mut w[5] = q5
        mut w[6] = q6
        mut w[7] = q7
    } else {
        let pa01: i64 = q0
        mut q0 = (q0 & 0x5555555555555555) | ((q1 & 0x5555555555555555) << 1)
        mut q1 = ((pa01 >> 1) & 0x5555555555555555) | (q1 & !0x5555555555555555)
        let pa23: i64 = q2
        mut q2 = (q2 & 0x5555555555555555) | ((q3 & 0x5555555555555555) << 1)
        mut q3 = ((pa23 >> 1) & 0x5555555555555555) | (q3 & !0x5555555555555555)
        let pa45: i64 = q4
        mut q4 = (q4 & 0x5555555555555555) | ((q5 & 0x5555555555555555) << 1)
        mut q5 = ((pa45 >> 1) & 0x5555555555555555) | (q5 & !0x5555555555555555)
        let pa67: i64 = q6
        mut q6 = (q6 & 0x5555555555555555) | ((q7 & 0x5555555555555555) << 1)
        mut q7 = ((pa67 >> 1) & 0x5555555555555555) | (q7 & !0x5555555555555555)
        let pb02: i64 = q0
        mut q0 = (q0 & 0x3333333333333333) | ((q2 & 0x3333333333333333) << 2)
        mut q2 = ((pb02 >> 2) & 0x3333333333333333) | (q2 & !0x3333333333333333)
        let pb13: i64 = q1
        mut q1 = (q1 & 0x3333333333333333) | ((q3 & 0x3333333333333333) << 2)
        mut q3 = ((pb13 >> 2) & 0x3333333333333333) | (q3 & !0x3333333333333333)
        let pb46: i64 = q4
        mut q4 = (q4 & 0x3333333333333333) | ((q6 & 0x3333333333333333) << 2)
        mut q6 = ((pb46 >> 2) & 0x3333333333333333) | (q6 & !0x3333333333333333)
        let pb57: i64 = q5
        mut q5 = (q5 & 0x3333333333333333) | ((q7 & 0x3333333333333333) << 2)
        mut q7 = ((pb57 >> 2) & 0x3333333333333333) | (q7 & !0x3333333333333333)
        let pc04: i64 = q0
        mut q0 = (q0 & 0x0F0F0F0F0F0F0F0F) | ((q4 & 0x0F0F0F0F0F0F0F0F) << 4)
        mut q4 = ((pc04 >> 4) & 0x0F0F0F0F0F0F0F0F) | (q4 & !0x0F0F0F0F0F0F0F0F)
        let pc15: i64 = q1
        mut q1 = (q1 & 0x0F0F0F0F0F0F0F0F) | ((q5 & 0x0F0F0F0F0F0F0F0F) << 4)
        mut q5 = ((pc15 >> 4) & 0x0F0F0F0F0F0F0F0F) | (q5 & !0x0F0F0F0F0F0F0F0F)
        let pc26: i64 = q2
        mut q2 = (q2 & 0x0F0F0F0F0F0F0F0F) | ((q6 & 0x0F0F0F0F0F0F0F0F) << 4)
        mut q6 = ((pc26 >> 4) & 0x0F0F0F0F0F0F0F0F) | (q6 & !0x0F0F0F0F0F0F0F0F)
        let pc37: i64 = q3
        mut q3 = (q3 & 0x0F0F0F0F0F0F0F0F) | ((q7 & 0x0F0F0F0F0F0F0F0F) << 4)
        mut q7 = ((pc37 >> 4) & 0x0F0F0F0F0F0F0F0F) | (q7 & !0x0F0F0F0F0F0F0F0F)
        if rounds == 0 {
            mut w[0] = q0 & 4294967295
        } else {
            let e0w0: i64 = q0 & 0x00FF00FF00FF00FF
            let e0w1: i64 = q4 & 0x00FF00FF00FF00FF
            let e0w2: i64 = (q0 >> 8) & 0x00FF00FF00FF00FF
            let e0w3: i64 = (q4 >> 8) & 0x00FF00FF00FF00FF
            mut e0w0 = (e0w0 | (e0w0 >> 8)) & 0x0000FFFF0000FFFF
            mut e0w0 = (e0w0 | (e0w0 >> 16)) & 4294967295
            mut e0w1 = (e0w1 | (e0w1 >> 8)) & 0x0000FFFF0000FFFF
            mut e0w1 = (e0w1 | (e0w1 >> 16)) & 4294967295
            mut e0w2 = (e0w2 | (e0w2 >> 8)) & 0x0000FFFF0000FFFF
            mut e0w2 = (e0w2 | (e0w2 >> 16)) & 4294967295
            mut e0w3 = (e0w3 | (e0w3 >> 8)) & 0x0000FFFF0000FFFF
            mut e0w3 = (e0w3 | (e0w3 >> 16)) & 4294967295
            mut w[0] = e0w0 | (e0w1 << 32)
            mut w[1] = e0w2 | (e0w3 << 32)
            let e1w0: i64 = q1 & 0x00FF00FF00FF00FF
            let e1w1: i64 = q5 & 0x00FF00FF00FF00FF
            let e1w2: i64 = (q1 >> 8) & 0x00FF00FF00FF00FF
            let e1w3: i64 = (q5 >> 8) & 0x00FF00FF00FF00FF
            mut e1w0 = (e1w0 | (e1w0 >> 8)) & 0x0000FFFF0000FFFF
            mut e1w0 = (e1w0 | (e1w0 >> 16)) & 4294967295
            mut e1w1 = (e1w1 | (e1w1 >> 8)) & 0x0000FFFF0000FFFF
            mut e1w1 = (e1w1 | (e1w1 >> 16)) & 4294967295
            mut e1w2 = (e1w2 | (e1w2 >> 8)) & 0x0000FFFF0000FFFF
            mut e1w2 = (e1w2 | (e1w2 >> 16)) & 4294967295
            mut e1w3 = (e1w3 | (e1w3 >> 8)) & 0x0000FFFF0000FFFF
            mut e1w3 = (e1w3 | (e1w3 >> 16)) & 4294967295
            mut w[2] = e1w0 | (e1w1 << 32)
            mut w[3] = e1w2 | (e1w3 << 32)
            let e2w0: i64 = q2 & 0x00FF00FF00FF00FF
            let e2w1: i64 = q6 & 0x00FF00FF00FF00FF
            let e2w2: i64 = (q2 >> 8) & 0x00FF00FF00FF00FF
            let e2w3: i64 = (q6 >> 8) & 0x00FF00FF00FF00FF
            mut e2w0 = (e2w0 | (e2w0 >> 8)) & 0x0000FFFF0000FFFF
            mut e2w0 = (e2w0 | (e2w0 >> 16)) & 4294967295
            mut e2w1 = (e2w1 | (e2w1 >> 8)) & 0x0000FFFF0000FFFF
            mut e2w1 = (e2w1 | (e2w1 >> 16)) & 4294967295
            mut e2w2 = (e2w2 | (e2w2 >> 8)) & 0x0000FFFF0000FFFF
            mut e2w2 = (e2w2 | (e2w2 >> 16)) & 4294967295
            mut e2w3 = (e2w3 | (e2w3 >> 8)) & 0x0000FFFF0000FFFF
            mut e2w3 = (e2w3 | (e2w3 >> 16)) & 4294967295
            mut w[4] = e2w0 | (e2w1 << 32)
            mut w[5] = e2w2 | (e2w3 << 32)
            let e3w0: i64 = q3 & 0x00FF00FF00FF00FF
            let e3w1: i64 = q7 & 0x00FF00FF00FF00FF
            let e3w2: i64 = (q3 >> 8) & 0x00FF00FF00FF00FF
            let e3w3: i64 = (q7 >> 8) & 0x00FF00FF00FF00FF
            mut e3w0 = (e3w0 | (e3w0 >> 8)) & 0x0000FFFF0000FFFF
            mut e3w0 = (e3w0 | (e3w0 >> 16)) & 4294967295
            mut e3w1 = (e3w1 | (e3w1 >> 8)) & 0x0000FFFF0000FFFF
            mut e3w1 = (e3w1 | (e3w1 >> 16)) & 4294967295
            mut e3w2 = (e3w2 | (e3w2 >> 8)) & 0x0000FFFF0000FFFF
            mut e3w2 = (e3w2 | (e3w2 >> 16)) & 4294967295
            mut e3w3 = (e3w3 | (e3w3 >> 8)) & 0x0000FFFF0000FFFF
            mut e3w3 = (e3w3 | (e3w3 >> 16)) & 4294967295
            mut w[6] = e3w0 | (e3w1 << 32)
            mut w[7] = e3w2 | (e3w3 << 32)
        }
    }
    mut r = 0
}

// GHASH of n blocks of 16 bytes at d into y (y[0] the first 8 bytes of
// the hash as a number in big-endian order, y[1] the last 8), with the
// key h in the same form.  The products of 64 bits are multiplications
// with holes between the bits, whose time does not depend on the values
// (as in BearSSL's ghash_ctmul64).
kernel fn aes_ghash(y: [i64], h: [i64], d: [i64], n: i64) (r: i64) {
    let m1: i64 = 0x1111111111111111
    let m2: i64 = m1 << 1
    let m4: i64 = m1 << 2
    let m8: i64 = m1 << 3
    let y1: i64 = y[0]
    let y0: i64 = y[1]
    let h1: i64 = h[0]
    let h0: i64 = h[1]
    let rh0: i64 = h0
    mut rh0 = ((rh0 & 0x5555555555555555) << 1) | ((rh0 >> 1) & 0x5555555555555555)
    mut rh0 = ((rh0 & 0x3333333333333333) << 2) | ((rh0 >> 2) & 0x3333333333333333)
    mut rh0 = ((rh0 & 0x0F0F0F0F0F0F0F0F) << 4) | ((rh0 >> 4) & 0x0F0F0F0F0F0F0F0F)
    mut rh0 = ((rh0 & 0x00FF00FF00FF00FF) << 8) | ((rh0 >> 8) & 0x00FF00FF00FF00FF)
    mut rh0 = ((rh0 & 0x0000FFFF0000FFFF) << 16) | ((rh0 >> 16) & 0x0000FFFF0000FFFF)
    let h0r: i64 = (rh0 << 32) | ((rh0 >> 32) & 4294967295)
    let rh1: i64 = h1
    mut rh1 = ((rh1 & 0x5555555555555555) << 1) | ((rh1 >> 1) & 0x5555555555555555)
    mut rh1 = ((rh1 & 0x3333333333333333) << 2) | ((rh1 >> 2) & 0x3333333333333333)
    mut rh1 = ((rh1 & 0x0F0F0F0F0F0F0F0F) << 4) | ((rh1 >> 4) & 0x0F0F0F0F0F0F0F0F)
    mut rh1 = ((rh1 & 0x00FF00FF00FF00FF) << 8) | ((rh1 >> 8) & 0x00FF00FF00FF00FF)
    mut rh1 = ((rh1 & 0x0000FFFF0000FFFF) << 16) | ((rh1 >> 16) & 0x0000FFFF0000FFFF)
    let h1r: i64 = (rh1 << 32) | ((rh1 >> 32) & 4294967295)
    let h2: i64 = h0 ^ h1
    let h2r: i64 = h0r ^ h1r
    let i: i64 = 0
    while i < n {
        let a: i64 = d[2 * i]
        let b: i64 = d[2 * i + 1]
        mut a = ((a & 0x00FF00FF00FF00FF) << 8) | ((a >> 8) & 0x00FF00FF00FF00FF)
        mut a = ((a & 0x0000FFFF0000FFFF) << 16) | ((a >> 16) & 0x0000FFFF0000FFFF)
        mut a = (a << 32) | ((a >> 32) & 4294967295)
        mut b = ((b & 0x00FF00FF00FF00FF) << 8) | ((b >> 8) & 0x00FF00FF00FF00FF)
        mut b = ((b & 0x0000FFFF0000FFFF) << 16) | ((b >> 16) & 0x0000FFFF0000FFFF)
        mut b = (b << 32) | ((b >> 32) & 4294967295)
        mut y1 = y1 ^ a
        mut y0 = y0 ^ b
        let ry0: i64 = y0
        mut ry0 = ((ry0 & 0x5555555555555555) << 1) | ((ry0 >> 1) & 0x5555555555555555)
        mut ry0 = ((ry0 & 0x3333333333333333) << 2) | ((ry0 >> 2) & 0x3333333333333333)
        mut ry0 = ((ry0 & 0x0F0F0F0F0F0F0F0F) << 4) | ((ry0 >> 4) & 0x0F0F0F0F0F0F0F0F)
        mut ry0 = ((ry0 & 0x00FF00FF00FF00FF) << 8) | ((ry0 >> 8) & 0x00FF00FF00FF00FF)
        mut ry0 = ((ry0 & 0x0000FFFF0000FFFF) << 16) | ((ry0 >> 16) & 0x0000FFFF0000FFFF)
        let y0r: i64 = (ry0 << 32) | ((ry0 >> 32) & 4294967295)
        let ry1: i64 = y1
        mut ry1 = ((ry1 & 0x5555555555555555) << 1) | ((ry1 >> 1) & 0x5555555555555555)
        mut ry1 = ((ry1 & 0x3333333333333333) << 2) | ((ry1 >> 2) & 0x3333333333333333)
        mut ry1 = ((ry1 & 0x0F0F0F0F0F0F0F0F) << 4) | ((ry1 >> 4) & 0x0F0F0F0F0F0F0F0F)
        mut ry1 = ((ry1 & 0x00FF00FF00FF00FF) << 8) | ((ry1 >> 8) & 0x00FF00FF00FF00FF)
        mut ry1 = ((ry1 & 0x0000FFFF0000FFFF) << 16) | ((ry1 >> 16) & 0x0000FFFF0000FFFF)
        let y1r: i64 = (ry1 << 32) | ((ry1 >> 32) & 4294967295)
        let y2: i64 = y0 ^ y1
        let y2r: i64 = y0r ^ y1r
        let max0: i64 = y0 & m1
        let may0: i64 = h0 & m1
        let max1: i64 = y0 & m2
        let may1: i64 = h0 & m2
        let max2: i64 = y0 & m4
        let may2: i64 = h0 & m4
        let max3: i64 = y0 & m8
        let may3: i64 = h0 & m8
        let maz0: i64 = max0 * may0
        mut maz0 = maz0 ^ (max1 * may3)
        mut maz0 = maz0 ^ (max2 * may2)
        mut maz0 = maz0 ^ (max3 * may1)
        let maz1: i64 = max0 * may1
        mut maz1 = maz1 ^ (max1 * may0)
        mut maz1 = maz1 ^ (max2 * may3)
        mut maz1 = maz1 ^ (max3 * may2)
        let maz2: i64 = max0 * may2
        mut maz2 = maz2 ^ (max1 * may1)
        mut maz2 = maz2 ^ (max2 * may0)
        mut maz2 = maz2 ^ (max3 * may3)
        let maz3: i64 = max0 * may3
        mut maz3 = maz3 ^ (max1 * may2)
        mut maz3 = maz3 ^ (max2 * may1)
        mut maz3 = maz3 ^ (max3 * may0)
        let z0: i64 = (maz0 & m1) | (maz1 & m2) | (maz2 & m4) | (maz3 & m8)
        let mbx0: i64 = y1 & m1
        let mby0: i64 = h1 & m1
        let mbx1: i64 = y1 & m2
        let mby1: i64 = h1 & m2
        let mbx2: i64 = y1 & m4
        let mby2: i64 = h1 & m4
        let mbx3: i64 = y1 & m8
        let mby3: i64 = h1 & m8
        let mbz0: i64 = mbx0 * mby0
        mut mbz0 = mbz0 ^ (mbx1 * mby3)
        mut mbz0 = mbz0 ^ (mbx2 * mby2)
        mut mbz0 = mbz0 ^ (mbx3 * mby1)
        let mbz1: i64 = mbx0 * mby1
        mut mbz1 = mbz1 ^ (mbx1 * mby0)
        mut mbz1 = mbz1 ^ (mbx2 * mby3)
        mut mbz1 = mbz1 ^ (mbx3 * mby2)
        let mbz2: i64 = mbx0 * mby2
        mut mbz2 = mbz2 ^ (mbx1 * mby1)
        mut mbz2 = mbz2 ^ (mbx2 * mby0)
        mut mbz2 = mbz2 ^ (mbx3 * mby3)
        let mbz3: i64 = mbx0 * mby3
        mut mbz3 = mbz3 ^ (mbx1 * mby2)
        mut mbz3 = mbz3 ^ (mbx2 * mby1)
        mut mbz3 = mbz3 ^ (mbx3 * mby0)
        let z1: i64 = (mbz0 & m1) | (mbz1 & m2) | (mbz2 & m4) | (mbz3 & m8)
        let mcx0: i64 = y2 & m1
        let mcy0: i64 = h2 & m1
        let mcx1: i64 = y2 & m2
        let mcy1: i64 = h2 & m2
        let mcx2: i64 = y2 & m4
        let mcy2: i64 = h2 & m4
        let mcx3: i64 = y2 & m8
        let mcy3: i64 = h2 & m8
        let mcz0: i64 = mcx0 * mcy0
        mut mcz0 = mcz0 ^ (mcx1 * mcy3)
        mut mcz0 = mcz0 ^ (mcx2 * mcy2)
        mut mcz0 = mcz0 ^ (mcx3 * mcy1)
        let mcz1: i64 = mcx0 * mcy1
        mut mcz1 = mcz1 ^ (mcx1 * mcy0)
        mut mcz1 = mcz1 ^ (mcx2 * mcy3)
        mut mcz1 = mcz1 ^ (mcx3 * mcy2)
        let mcz2: i64 = mcx0 * mcy2
        mut mcz2 = mcz2 ^ (mcx1 * mcy1)
        mut mcz2 = mcz2 ^ (mcx2 * mcy0)
        mut mcz2 = mcz2 ^ (mcx3 * mcy3)
        let mcz3: i64 = mcx0 * mcy3
        mut mcz3 = mcz3 ^ (mcx1 * mcy2)
        mut mcz3 = mcz3 ^ (mcx2 * mcy1)
        mut mcz3 = mcz3 ^ (mcx3 * mcy0)
        let z2: i64 = (mcz0 & m1) | (mcz1 & m2) | (mcz2 & m4) | (mcz3 & m8)
        let mdx0: i64 = y0r & m1
        let mdy0: i64 = h0r & m1
        let mdx1: i64 = y0r & m2
        let mdy1: i64 = h0r & m2
        let mdx2: i64 = y0r & m4
        let mdy2: i64 = h0r & m4
        let mdx3: i64 = y0r & m8
        let mdy3: i64 = h0r & m8
        let mdz0: i64 = mdx0 * mdy0
        mut mdz0 = mdz0 ^ (mdx1 * mdy3)
        mut mdz0 = mdz0 ^ (mdx2 * mdy2)
        mut mdz0 = mdz0 ^ (mdx3 * mdy1)
        let mdz1: i64 = mdx0 * mdy1
        mut mdz1 = mdz1 ^ (mdx1 * mdy0)
        mut mdz1 = mdz1 ^ (mdx2 * mdy3)
        mut mdz1 = mdz1 ^ (mdx3 * mdy2)
        let mdz2: i64 = mdx0 * mdy2
        mut mdz2 = mdz2 ^ (mdx1 * mdy1)
        mut mdz2 = mdz2 ^ (mdx2 * mdy0)
        mut mdz2 = mdz2 ^ (mdx3 * mdy3)
        let mdz3: i64 = mdx0 * mdy3
        mut mdz3 = mdz3 ^ (mdx1 * mdy2)
        mut mdz3 = mdz3 ^ (mdx2 * mdy1)
        mut mdz3 = mdz3 ^ (mdx3 * mdy0)
        let z0h: i64 = (mdz0 & m1) | (mdz1 & m2) | (mdz2 & m4) | (mdz3 & m8)
        let mex0: i64 = y1r & m1
        let mey0: i64 = h1r & m1
        let mex1: i64 = y1r & m2
        let mey1: i64 = h1r & m2
        let mex2: i64 = y1r & m4
        let mey2: i64 = h1r & m4
        let mex3: i64 = y1r & m8
        let mey3: i64 = h1r & m8
        let mez0: i64 = mex0 * mey0
        mut mez0 = mez0 ^ (mex1 * mey3)
        mut mez0 = mez0 ^ (mex2 * mey2)
        mut mez0 = mez0 ^ (mex3 * mey1)
        let mez1: i64 = mex0 * mey1
        mut mez1 = mez1 ^ (mex1 * mey0)
        mut mez1 = mez1 ^ (mex2 * mey3)
        mut mez1 = mez1 ^ (mex3 * mey2)
        let mez2: i64 = mex0 * mey2
        mut mez2 = mez2 ^ (mex1 * mey1)
        mut mez2 = mez2 ^ (mex2 * mey0)
        mut mez2 = mez2 ^ (mex3 * mey3)
        let mez3: i64 = mex0 * mey3
        mut mez3 = mez3 ^ (mex1 * mey2)
        mut mez3 = mez3 ^ (mex2 * mey1)
        mut mez3 = mez3 ^ (mex3 * mey0)
        let z1h: i64 = (mez0 & m1) | (mez1 & m2) | (mez2 & m4) | (mez3 & m8)
        let mfx0: i64 = y2r & m1
        let mfy0: i64 = h2r & m1
        let mfx1: i64 = y2r & m2
        let mfy1: i64 = h2r & m2
        let mfx2: i64 = y2r & m4
        let mfy2: i64 = h2r & m4
        let mfx3: i64 = y2r & m8
        let mfy3: i64 = h2r & m8
        let mfz0: i64 = mfx0 * mfy0
        mut mfz0 = mfz0 ^ (mfx1 * mfy3)
        mut mfz0 = mfz0 ^ (mfx2 * mfy2)
        mut mfz0 = mfz0 ^ (mfx3 * mfy1)
        let mfz1: i64 = mfx0 * mfy1
        mut mfz1 = mfz1 ^ (mfx1 * mfy0)
        mut mfz1 = mfz1 ^ (mfx2 * mfy3)
        mut mfz1 = mfz1 ^ (mfx3 * mfy2)
        let mfz2: i64 = mfx0 * mfy2
        mut mfz2 = mfz2 ^ (mfx1 * mfy1)
        mut mfz2 = mfz2 ^ (mfx2 * mfy0)
        mut mfz2 = mfz2 ^ (mfx3 * mfy3)
        let mfz3: i64 = mfx0 * mfy3
        mut mfz3 = mfz3 ^ (mfx1 * mfy2)
        mut mfz3 = mfz3 ^ (mfx2 * mfy1)
        mut mfz3 = mfz3 ^ (mfx3 * mfy0)
        let z2h: i64 = (mfz0 & m1) | (mfz1 & m2) | (mfz2 & m4) | (mfz3 & m8)
        mut z2 = z2 ^ z0 ^ z1
        mut z2h = z2h ^ z0h ^ z1h
        let rz0: i64 = z0h
        mut rz0 = ((rz0 & 0x5555555555555555) << 1) | ((rz0 >> 1) & 0x5555555555555555)
        mut rz0 = ((rz0 & 0x3333333333333333) << 2) | ((rz0 >> 2) & 0x3333333333333333)
        mut rz0 = ((rz0 & 0x0F0F0F0F0F0F0F0F) << 4) | ((rz0 >> 4) & 0x0F0F0F0F0F0F0F0F)
        mut rz0 = ((rz0 & 0x00FF00FF00FF00FF) << 8) | ((rz0 >> 8) & 0x00FF00FF00FF00FF)
        mut rz0 = ((rz0 & 0x0000FFFF0000FFFF) << 16) | ((rz0 >> 16) & 0x0000FFFF0000FFFF)
        let w0: i64 = (rz0 << 32) | ((rz0 >> 32) & 4294967295)
        let rz1: i64 = z1h
        mut rz1 = ((rz1 & 0x5555555555555555) << 1) | ((rz1 >> 1) & 0x5555555555555555)
        mut rz1 = ((rz1 & 0x3333333333333333) << 2) | ((rz1 >> 2) & 0x3333333333333333)
        mut rz1 = ((rz1 & 0x0F0F0F0F0F0F0F0F) << 4) | ((rz1 >> 4) & 0x0F0F0F0F0F0F0F0F)
        mut rz1 = ((rz1 & 0x00FF00FF00FF00FF) << 8) | ((rz1 >> 8) & 0x00FF00FF00FF00FF)
        mut rz1 = ((rz1 & 0x0000FFFF0000FFFF) << 16) | ((rz1 >> 16) & 0x0000FFFF0000FFFF)
        let w1: i64 = (rz1 << 32) | ((rz1 >> 32) & 4294967295)
        let rz2: i64 = z2h
        mut rz2 = ((rz2 & 0x5555555555555555) << 1) | ((rz2 >> 1) & 0x5555555555555555)
        mut rz2 = ((rz2 & 0x3333333333333333) << 2) | ((rz2 >> 2) & 0x3333333333333333)
        mut rz2 = ((rz2 & 0x0F0F0F0F0F0F0F0F) << 4) | ((rz2 >> 4) & 0x0F0F0F0F0F0F0F0F)
        mut rz2 = ((rz2 & 0x00FF00FF00FF00FF) << 8) | ((rz2 >> 8) & 0x00FF00FF00FF00FF)
        mut rz2 = ((rz2 & 0x0000FFFF0000FFFF) << 16) | ((rz2 >> 16) & 0x0000FFFF0000FFFF)
        let w2: i64 = (rz2 << 32) | ((rz2 >> 32) & 4294967295)
        let v0: i64 = z0
        let v1: i64 = ((w0 >> 1) & 0x7FFFFFFFFFFFFFFF) ^ z2
        let v2: i64 = z1 ^ ((w2 >> 1) & 0x7FFFFFFFFFFFFFFF)
        let v3: i64 = (w1 >> 1) & 0x7FFFFFFFFFFFFFFF
        mut v3 = (v3 << 1) | ((v2 >> 63) & 1)
        mut v2 = (v2 << 1) | ((v1 >> 63) & 1)
        mut v1 = (v1 << 1) | ((v0 >> 63) & 1)
        mut v0 = v0 << 1
        // reduced modulo x^128 + x^7 + x^2 + x + 1
        let s0: i64 = ((v0 >> 1) & 0x7FFFFFFFFFFFFFFF) ^ ((v0 >> 2) & 0x3FFFFFFFFFFFFFFF) ^ ((v0 >> 7) & 0x01FFFFFFFFFFFFFF)
        mut v2 = v2 ^ v0 ^ s0
        mut v1 = v1 ^ (v0 << 63) ^ (v0 << 62) ^ (v0 << 57)
        let s1: i64 = ((v1 >> 1) & 0x7FFFFFFFFFFFFFFF) ^ ((v1 >> 2) & 0x3FFFFFFFFFFFFFFF) ^ ((v1 >> 7) & 0x01FFFFFFFFFFFFFF)
        mut v3 = v3 ^ v1 ^ s1
        mut v2 = v2 ^ (v1 << 63) ^ (v1 << 62) ^ (v1 << 57)
        mut y0 = v2
        mut y1 = v3
        mut i = i + 1
    }
    mut y[0] = y1
    mut y[1] = y0
    mut r = 0
}
// --- the end of the kernels ---

// The context: the round keys (120 words), the number of rounds (word
// 120), H (121, 122), four blocks (123 to 130), GHASH (131, 132), a block
// (133, 134) and a tag (135, 136).
fn aes_size() (r: i64) {
    mut r = 1104
}

// The 8 bytes at p as a number in big-endian order.
fn aes_be(p: i64) (r: i64) {
    mut r = 0
    for i in 0..8 {
        mut r = (r << 8) | __byte_load(p, i)
    }
}

// The number x as 8 bytes in big-endian order at p.
fn aes_put_be(p: i64, x: i64) (r: i64) {
    for i in 0..8 {
        __byte_store(p, i, (x >> (56 - 8 * i)) & 255)
    }
    mut r = 0
}

fn aes_subword(w: [i64], sk: [i64], x: i64) (r: i64) {
    mut w[0] = x
    let e: i64 = aes_run(w, sk, 0)
    mut r = w[0]
}

// The key of 16, 24 or 32 bytes: the round keys and H.  0, or -1 for a
// key of another length.
fn aes_key(ctx: i64, key: [u8]) (r: i64) secret key {
    mut r = 0 - 1
    let n: i64 = key.len
    if n != 16 && n != 24 && n != 32 { return }
    let nk: i64 = n / 4
    let rounds: i64 = nk + 6
    let nkf: i64 = (rounds + 1) * 4
    let wk: [i64] = view([i64], __alloca(480), 60)
    for i in 0..nk {
        mut wk[i] = key[4 * i] | (key[4 * i + 1] << 8) | (key[4 * i + 2] << 16) | (key[4 * i + 3] << 24)
    }
    let sk: [i64] = view([i64], ctx, 120)
    let w: [i64] = view([i64], ctx + 123 * 8, 8)
    // the words of the key schedule, in little-endian order
    let tmp: i64 = wk[nk - 1]
    let j: i64 = 0
    let rc: i64 = 1
    for i in nk..nkf {
        if j == 0 {
            mut tmp = ((tmp << 24) | (tmp >> 8)) & 4294967295
            mut tmp = aes_subword(w, sk, tmp) ^ rc
            mut rc = rc << 1
            if rc > 255 { mut rc = rc ^ 283 }
        } else {
            if nk > 6 && j == 4 { mut tmp = aes_subword(w, sk, tmp) }
        }
        mut tmp = tmp ^ wk[i - nk]
        mut wk[i] = tmp
        mut j = j + 1
        if j == nk { mut j = 0 }
    }
    // each round key bitsliced, in four copies
    for u in 0..rounds + 1 {
        for k in 0..4 {
            mut w[2 * k] = wk[4 * u] | (wk[4 * u + 1] << 32)
            mut w[2 * k + 1] = wk[4 * u + 2] | (wk[4 * u + 3] << 32)
        }
        let e: i64 = aes_run(w, sk, 0 - 1)
        for i in 0..8 {
            mut sk[8 * u + i] = w[i]
        }
    }
    for i in 0..60 {
        mut wk[i] = 0
    }
    __mem_store(ctx + 120 * 8, rounds)
    // H, the key of GHASH: the block of zeros encrypted
    for i in 0..8 {
        mut w[i] = 0
    }
    let e: i64 = aes_run(w, sk, rounds)
    __mem_store(ctx + 121 * 8, aes_be(ctx + 123 * 8))
    __mem_store(ctx + 122 * 8, aes_be(ctx + 123 * 8 + 8))
    for i in 0..8 {
        mut w[i] = 0
    }
    mut r = 0
}

// One block of 16 bytes at src encrypted to dst (for tests).
fn aes_block(ctx: i64, src: i64, dst: i64) (r: i64) {
    let w: [i64] = view([i64], ctx + 123 * 8, 8)
    for i in 0..8 {
        mut w[i] = 0
    }
    __mem_store(ctx + 123 * 8, __mem_load(src))
    __mem_store(ctx + 124 * 8, __mem_load(src + 8))
    mut r = aes_run(w, view([i64], ctx, 120), public(__mem_load(ctx + 120 * 8)))
    __mem_store(dst, __mem_load(ctx + 123 * 8))
    __mem_store(dst + 8, __mem_load(ctx + 124 * 8))
    for i in 0..8 {
        mut w[i] = 0
    }
}

// The n bytes at src added (xor) to the key stream of the counter blocks
// iv || ctr, iv || ctr + 1, ... (iv 12 bytes, the counter 32 bits in
// big-endian order), to dst (which may be src).
fn aes_ctr(ctx: i64, iv: i64, ctr: i64, src: i64, dst: i64, n: i64) (r: i64) {
    // how many rounds says only how long the key is
    let rounds: i64 = public(__mem_load(ctx + 120 * 8))
    let sk: [i64] = view([i64], ctx, 120)
    let wp: i64 = ctx + 123 * 8
    let w: [i64] = view([i64], wp, 8)
    let a: i64 = __mem_load(iv)
    let b: i64 = __byte_load(iv, 8) | (__byte_load(iv, 9) << 8) | (__byte_load(iv, 10) << 16) | (__byte_load(iv, 11) << 24)
    let at: i64 = 0
    let c: i64 = ctr
    while at < n {
        for k in 0..4 {
            let v: i64 = (c + k) & 4294967295
            let be: i64 = ((v >> 24) & 255) | (((v >> 16) & 255) << 8) | (((v >> 8) & 255) << 16) | ((v & 255) << 24)
            mut w[2 * k] = a
            mut w[2 * k + 1] = b | (be << 32)
        }
        mut r = aes_run(w, sk, rounds)
        let m: i64 = n - at
        if m > 64 { mut m = 64 }
        let i: i64 = 0
        while i + 8 <= m {
            __mem_store(dst + at + i, __mem_load(src + at + i) ^ __mem_load(wp + i))
            mut i = i + 8
        }
        while i < m {
            __byte_store(dst + at, i, __byte_load(src + at, i) ^ __byte_load(wp, i))
            mut i = i + 1
        }
        mut at = at + 64
        mut c = c + 4
    }
    for i in 0..8 {
        mut w[i] = 0
    }
    mut r = 0
}

// The n bytes at p into GHASH, the last block filled with zeros.
fn aes_ghash_add(ctx: i64, p: i64, n: i64) (r: i64) {
    let y: [i64] = view([i64], ctx + 131 * 8, 2)
    let h: [i64] = view([i64], ctx + 121 * 8, 2)
    let full: i64 = n / 16
    mut r = 0
    if full > 0 { mut r = aes_ghash(y, h, view([i64], p, full * 2), full) }
    let rest: i64 = n - full * 16
    if rest > 0 {
        let pad: i64 = ctx + 133 * 8
        __mem_store(pad, 0)
        __mem_store(pad + 8, 0)
        for i in 0..rest {
            __byte_store(pad, i, __byte_load(p + full * 16, i))
        }
        mut r = aes_ghash(y, h, view([i64], pad, 2), 1)
    }
}

// The tag of GCM of the n bytes of cipher text at c and of aad, to tag.
fn aes_gcm_tag(ctx: i64, iv: i64, aad: [u8], c: i64, n: i64, tag: i64) (r: i64) {
    __mem_store(ctx + 131 * 8, 0)
    __mem_store(ctx + 132 * 8, 0)
    mut r = aes_ghash_add(ctx, aad.ptr, aad.len)
    mut r = aes_ghash_add(ctx, c, n)
    let pad: i64 = ctx + 133 * 8
    mut r = aes_put_be(pad, aad.len * 8)
    mut r = aes_put_be(pad + 8, n * 8)
    mut r = aes_ghash(view([i64], ctx + 131 * 8, 2), view([i64], ctx + 121 * 8, 2), view([i64], pad, 2), 1)
    mut r = aes_put_be(pad, __mem_load(ctx + 131 * 8))
    mut r = aes_put_be(pad + 8, __mem_load(ctx + 132 * 8))
    // added to the first counter block encrypted
    mut r = aes_ctr(ctx, iv, 1, pad, tag, 16)
    __mem_store(ctx + 131 * 8, 0)
    __mem_store(ctx + 132 * 8, 0)
}

// AES-GCM: the n bytes at src encrypted to dst (which may be src), the 16
// bytes of the tag to tag.  0, or -1 when iv is not 12 bytes.
fn aes_gcm_seal(ctx: i64, iv: [u8], aad: [u8], src: i64, n: i64, dst: i64, tag: i64) (r: i64) {
    mut r = 0 - 1
    if iv.len != 12 { return }
    // what goes to dst is encrypted, and the tag is sent: no secrets
    mut r = aes_ctr(ctx, iv.ptr, 2, src, public(dst), n)
    mut r = aes_gcm_tag(ctx, iv.ptr, aad, dst, n, public(tag))
}

// AES-GCM: 1 when tag is the tag of the n bytes at src and aad, which
// are then decrypted to dst (which may be src); else 0, and dst is left
// as it was.
fn aes_gcm_open(ctx: i64, iv: [u8], aad: [u8], src: i64, n: i64, dst: i64, tag: i64) (r: i64) {
    mut r = 0
    if iv.len != 12 { return }
    let mine: i64 = ctx + 135 * 8
    let e: i64 = aes_gcm_tag(ctx, iv.ptr, aad, src, n, mine)
    let d: i64 = (__mem_load(mine) ^ __mem_load(tag)) | (__mem_load(mine + 8) ^ __mem_load(tag + 8))
    __mem_store(mine, 0)
    __mem_store(mine + 8, 0)
    // whether the tag is right may be known; the text is the program's
    if public(d == 0) {
        mut e = aes_ctr(ctx, iv.ptr, 2, src, public(dst), n)
        mut r = 1
    }
}

// Zeros over the keys.
fn aes_wipe(ctx: i64) (r: i64) {
    for i in 0..aes_size() / 8 {
        __mem_store(ctx + i * 8, 0)
    }
    mut r = 0
}
