// lib/hpack.al: HPACK (RFC 7541), the compression of the headers of
// HTTP/2, for the client of lib/httpc.al.
//
//   let d: *Hpack = hpack_new(4096)       // a decoder, its table at most
//                                         // 4096 bytes (the SETTINGS of it)
//   let e: i64 = hpack_decode(d, block, out)   // the fields of a header
//                                         // block into the buffer out, each
//                                         // "name" 0 "value" 0; 0, or -1 when
//                                         // the block is not right
//   mut e = hpack_put(b, name, value, sensitive)   // one field into b
//
// The decoder takes every form of RFC 7541: fields of the static and the
// dynamic table, literals that are added to the table or not or never,
// the size of the table changed, Huffman's code; a name in upper case,
// a value with a zero byte, CR or LF, an index or a size out of bounds,
// a code that does not end as the RFC says, are errors.  The encoder
// keeps no table (so the other side's table stays empty): a field of the
// static table by its index, else a literal with the name by index where
// the static table has it, never indexed when it is sensitive (a token),
// and the strings without Huffman's code.
//
// The static table and the code of Huffman are those of RFC 7541,
// Appendix A and B.
//
// Import it as import "lib/hpack.al" (it imports lib/buf.al).

import "lib/buf.al"

struct Hpack {
    names: [[u8]],      // the dynamic table, the oldest first
    values: [[u8]],
    count: i64,
    size: i64,          // its size as RFC 7541 counts it (32 per entry)
    max: i64,           // its largest size now
    limit: i64,         // the largest it may be (the SETTINGS of it)
    most: i64           // the most bytes that the fields of one block may
                        // be, decoded (HPACK_MOST; a program may set it)
}

// The most bytes of fields that one header block decodes to.  A block
// names a field of the table with one byte, so a server could make a few
// kilobytes of block into gigabytes of fields: a block that gives more
// than this is not right.
const HPACK_MOST = 1048576

let g_hp_tree: [i64]    // the code of Huffman as a tree: node k has its
                        // children at 2k and 2k + 1; a leaf is -1 - symbol
let g_hp_codes: [i64]
let g_hp_lens: [i64]
let g_hp_static: [[u8]]  // 61 names, then 61 values

// The codes of Huffman (RFC 7541, Appendix B), symbol by symbol.
fn hpack_codes() (r: i64) {
    mut g_hp_codes = make([i64], 257)
    mut g_hp_lens = make([i64], 257)
    mut g_hp_codes[0] = 8184
    mut g_hp_lens[0] = 13
    mut g_hp_codes[1] = 8388568
    mut g_hp_lens[1] = 23
    mut g_hp_codes[2] = 268435426
    mut g_hp_lens[2] = 28
    mut g_hp_codes[3] = 268435427
    mut g_hp_lens[3] = 28
    mut g_hp_codes[4] = 268435428
    mut g_hp_lens[4] = 28
    mut g_hp_codes[5] = 268435429
    mut g_hp_lens[5] = 28
    mut g_hp_codes[6] = 268435430
    mut g_hp_lens[6] = 28
    mut g_hp_codes[7] = 268435431
    mut g_hp_lens[7] = 28
    mut g_hp_codes[8] = 268435432
    mut g_hp_lens[8] = 28
    mut g_hp_codes[9] = 16777194
    mut g_hp_lens[9] = 24
    mut g_hp_codes[10] = 1073741820
    mut g_hp_lens[10] = 30
    mut g_hp_codes[11] = 268435433
    mut g_hp_lens[11] = 28
    mut g_hp_codes[12] = 268435434
    mut g_hp_lens[12] = 28
    mut g_hp_codes[13] = 1073741821
    mut g_hp_lens[13] = 30
    mut g_hp_codes[14] = 268435435
    mut g_hp_lens[14] = 28
    mut g_hp_codes[15] = 268435436
    mut g_hp_lens[15] = 28
    mut g_hp_codes[16] = 268435437
    mut g_hp_lens[16] = 28
    mut g_hp_codes[17] = 268435438
    mut g_hp_lens[17] = 28
    mut g_hp_codes[18] = 268435439
    mut g_hp_lens[18] = 28
    mut g_hp_codes[19] = 268435440
    mut g_hp_lens[19] = 28
    mut g_hp_codes[20] = 268435441
    mut g_hp_lens[20] = 28
    mut g_hp_codes[21] = 268435442
    mut g_hp_lens[21] = 28
    mut g_hp_codes[22] = 1073741822
    mut g_hp_lens[22] = 30
    mut g_hp_codes[23] = 268435443
    mut g_hp_lens[23] = 28
    mut g_hp_codes[24] = 268435444
    mut g_hp_lens[24] = 28
    mut g_hp_codes[25] = 268435445
    mut g_hp_lens[25] = 28
    mut g_hp_codes[26] = 268435446
    mut g_hp_lens[26] = 28
    mut g_hp_codes[27] = 268435447
    mut g_hp_lens[27] = 28
    mut g_hp_codes[28] = 268435448
    mut g_hp_lens[28] = 28
    mut g_hp_codes[29] = 268435449
    mut g_hp_lens[29] = 28
    mut g_hp_codes[30] = 268435450
    mut g_hp_lens[30] = 28
    mut g_hp_codes[31] = 268435451
    mut g_hp_lens[31] = 28
    mut g_hp_codes[32] = 20
    mut g_hp_lens[32] = 6
    mut g_hp_codes[33] = 1016
    mut g_hp_lens[33] = 10
    mut g_hp_codes[34] = 1017
    mut g_hp_lens[34] = 10
    mut g_hp_codes[35] = 4090
    mut g_hp_lens[35] = 12
    mut g_hp_codes[36] = 8185
    mut g_hp_lens[36] = 13
    mut g_hp_codes[37] = 21
    mut g_hp_lens[37] = 6
    mut g_hp_codes[38] = 248
    mut g_hp_lens[38] = 8
    mut g_hp_codes[39] = 2042
    mut g_hp_lens[39] = 11
    mut g_hp_codes[40] = 1018
    mut g_hp_lens[40] = 10
    mut g_hp_codes[41] = 1019
    mut g_hp_lens[41] = 10
    mut g_hp_codes[42] = 249
    mut g_hp_lens[42] = 8
    mut g_hp_codes[43] = 2043
    mut g_hp_lens[43] = 11
    mut g_hp_codes[44] = 250
    mut g_hp_lens[44] = 8
    mut g_hp_codes[45] = 22
    mut g_hp_lens[45] = 6
    mut g_hp_codes[46] = 23
    mut g_hp_lens[46] = 6
    mut g_hp_codes[47] = 24
    mut g_hp_lens[47] = 6
    mut g_hp_codes[48] = 0
    mut g_hp_lens[48] = 5
    mut g_hp_codes[49] = 1
    mut g_hp_lens[49] = 5
    mut g_hp_codes[50] = 2
    mut g_hp_lens[50] = 5
    mut g_hp_codes[51] = 25
    mut g_hp_lens[51] = 6
    mut g_hp_codes[52] = 26
    mut g_hp_lens[52] = 6
    mut g_hp_codes[53] = 27
    mut g_hp_lens[53] = 6
    mut g_hp_codes[54] = 28
    mut g_hp_lens[54] = 6
    mut g_hp_codes[55] = 29
    mut g_hp_lens[55] = 6
    mut g_hp_codes[56] = 30
    mut g_hp_lens[56] = 6
    mut g_hp_codes[57] = 31
    mut g_hp_lens[57] = 6
    mut g_hp_codes[58] = 92
    mut g_hp_lens[58] = 7
    mut g_hp_codes[59] = 251
    mut g_hp_lens[59] = 8
    mut g_hp_codes[60] = 32764
    mut g_hp_lens[60] = 15
    mut g_hp_codes[61] = 32
    mut g_hp_lens[61] = 6
    mut g_hp_codes[62] = 4091
    mut g_hp_lens[62] = 12
    mut g_hp_codes[63] = 1020
    mut g_hp_lens[63] = 10
    mut g_hp_codes[64] = 8186
    mut g_hp_lens[64] = 13
    mut g_hp_codes[65] = 33
    mut g_hp_lens[65] = 6
    mut g_hp_codes[66] = 93
    mut g_hp_lens[66] = 7
    mut g_hp_codes[67] = 94
    mut g_hp_lens[67] = 7
    mut g_hp_codes[68] = 95
    mut g_hp_lens[68] = 7
    mut g_hp_codes[69] = 96
    mut g_hp_lens[69] = 7
    mut g_hp_codes[70] = 97
    mut g_hp_lens[70] = 7
    mut g_hp_codes[71] = 98
    mut g_hp_lens[71] = 7
    mut g_hp_codes[72] = 99
    mut g_hp_lens[72] = 7
    mut g_hp_codes[73] = 100
    mut g_hp_lens[73] = 7
    mut g_hp_codes[74] = 101
    mut g_hp_lens[74] = 7
    mut g_hp_codes[75] = 102
    mut g_hp_lens[75] = 7
    mut g_hp_codes[76] = 103
    mut g_hp_lens[76] = 7
    mut g_hp_codes[77] = 104
    mut g_hp_lens[77] = 7
    mut g_hp_codes[78] = 105
    mut g_hp_lens[78] = 7
    mut g_hp_codes[79] = 106
    mut g_hp_lens[79] = 7
    mut g_hp_codes[80] = 107
    mut g_hp_lens[80] = 7
    mut g_hp_codes[81] = 108
    mut g_hp_lens[81] = 7
    mut g_hp_codes[82] = 109
    mut g_hp_lens[82] = 7
    mut g_hp_codes[83] = 110
    mut g_hp_lens[83] = 7
    mut g_hp_codes[84] = 111
    mut g_hp_lens[84] = 7
    mut g_hp_codes[85] = 112
    mut g_hp_lens[85] = 7
    mut g_hp_codes[86] = 113
    mut g_hp_lens[86] = 7
    mut g_hp_codes[87] = 114
    mut g_hp_lens[87] = 7
    mut g_hp_codes[88] = 252
    mut g_hp_lens[88] = 8
    mut g_hp_codes[89] = 115
    mut g_hp_lens[89] = 7
    mut g_hp_codes[90] = 253
    mut g_hp_lens[90] = 8
    mut g_hp_codes[91] = 8187
    mut g_hp_lens[91] = 13
    mut g_hp_codes[92] = 524272
    mut g_hp_lens[92] = 19
    mut g_hp_codes[93] = 8188
    mut g_hp_lens[93] = 13
    mut g_hp_codes[94] = 16380
    mut g_hp_lens[94] = 14
    mut g_hp_codes[95] = 34
    mut g_hp_lens[95] = 6
    mut g_hp_codes[96] = 32765
    mut g_hp_lens[96] = 15
    mut g_hp_codes[97] = 3
    mut g_hp_lens[97] = 5
    mut g_hp_codes[98] = 35
    mut g_hp_lens[98] = 6
    mut g_hp_codes[99] = 4
    mut g_hp_lens[99] = 5
    mut g_hp_codes[100] = 36
    mut g_hp_lens[100] = 6
    mut g_hp_codes[101] = 5
    mut g_hp_lens[101] = 5
    mut g_hp_codes[102] = 37
    mut g_hp_lens[102] = 6
    mut g_hp_codes[103] = 38
    mut g_hp_lens[103] = 6
    mut g_hp_codes[104] = 39
    mut g_hp_lens[104] = 6
    mut g_hp_codes[105] = 6
    mut g_hp_lens[105] = 5
    mut g_hp_codes[106] = 116
    mut g_hp_lens[106] = 7
    mut g_hp_codes[107] = 117
    mut g_hp_lens[107] = 7
    mut g_hp_codes[108] = 40
    mut g_hp_lens[108] = 6
    mut g_hp_codes[109] = 41
    mut g_hp_lens[109] = 6
    mut g_hp_codes[110] = 42
    mut g_hp_lens[110] = 6
    mut g_hp_codes[111] = 7
    mut g_hp_lens[111] = 5
    mut g_hp_codes[112] = 43
    mut g_hp_lens[112] = 6
    mut g_hp_codes[113] = 118
    mut g_hp_lens[113] = 7
    mut g_hp_codes[114] = 44
    mut g_hp_lens[114] = 6
    mut g_hp_codes[115] = 8
    mut g_hp_lens[115] = 5
    mut g_hp_codes[116] = 9
    mut g_hp_lens[116] = 5
    mut g_hp_codes[117] = 45
    mut g_hp_lens[117] = 6
    mut g_hp_codes[118] = 119
    mut g_hp_lens[118] = 7
    mut g_hp_codes[119] = 120
    mut g_hp_lens[119] = 7
    mut g_hp_codes[120] = 121
    mut g_hp_lens[120] = 7
    mut g_hp_codes[121] = 122
    mut g_hp_lens[121] = 7
    mut g_hp_codes[122] = 123
    mut g_hp_lens[122] = 7
    mut g_hp_codes[123] = 32766
    mut g_hp_lens[123] = 15
    mut g_hp_codes[124] = 2044
    mut g_hp_lens[124] = 11
    mut g_hp_codes[125] = 16381
    mut g_hp_lens[125] = 14
    mut g_hp_codes[126] = 8189
    mut g_hp_lens[126] = 13
    mut g_hp_codes[127] = 268435452
    mut g_hp_lens[127] = 28
    mut g_hp_codes[128] = 1048550
    mut g_hp_lens[128] = 20
    mut g_hp_codes[129] = 4194258
    mut g_hp_lens[129] = 22
    mut g_hp_codes[130] = 1048551
    mut g_hp_lens[130] = 20
    mut g_hp_codes[131] = 1048552
    mut g_hp_lens[131] = 20
    mut g_hp_codes[132] = 4194259
    mut g_hp_lens[132] = 22
    mut g_hp_codes[133] = 4194260
    mut g_hp_lens[133] = 22
    mut g_hp_codes[134] = 4194261
    mut g_hp_lens[134] = 22
    mut g_hp_codes[135] = 8388569
    mut g_hp_lens[135] = 23
    mut g_hp_codes[136] = 4194262
    mut g_hp_lens[136] = 22
    mut g_hp_codes[137] = 8388570
    mut g_hp_lens[137] = 23
    mut g_hp_codes[138] = 8388571
    mut g_hp_lens[138] = 23
    mut g_hp_codes[139] = 8388572
    mut g_hp_lens[139] = 23
    mut g_hp_codes[140] = 8388573
    mut g_hp_lens[140] = 23
    mut g_hp_codes[141] = 8388574
    mut g_hp_lens[141] = 23
    mut g_hp_codes[142] = 16777195
    mut g_hp_lens[142] = 24
    mut g_hp_codes[143] = 8388575
    mut g_hp_lens[143] = 23
    mut g_hp_codes[144] = 16777196
    mut g_hp_lens[144] = 24
    mut g_hp_codes[145] = 16777197
    mut g_hp_lens[145] = 24
    mut g_hp_codes[146] = 4194263
    mut g_hp_lens[146] = 22
    mut g_hp_codes[147] = 8388576
    mut g_hp_lens[147] = 23
    mut g_hp_codes[148] = 16777198
    mut g_hp_lens[148] = 24
    mut g_hp_codes[149] = 8388577
    mut g_hp_lens[149] = 23
    mut g_hp_codes[150] = 8388578
    mut g_hp_lens[150] = 23
    mut g_hp_codes[151] = 8388579
    mut g_hp_lens[151] = 23
    mut g_hp_codes[152] = 8388580
    mut g_hp_lens[152] = 23
    mut g_hp_codes[153] = 2097116
    mut g_hp_lens[153] = 21
    mut g_hp_codes[154] = 4194264
    mut g_hp_lens[154] = 22
    mut g_hp_codes[155] = 8388581
    mut g_hp_lens[155] = 23
    mut g_hp_codes[156] = 4194265
    mut g_hp_lens[156] = 22
    mut g_hp_codes[157] = 8388582
    mut g_hp_lens[157] = 23
    mut g_hp_codes[158] = 8388583
    mut g_hp_lens[158] = 23
    mut g_hp_codes[159] = 16777199
    mut g_hp_lens[159] = 24
    mut g_hp_codes[160] = 4194266
    mut g_hp_lens[160] = 22
    mut g_hp_codes[161] = 2097117
    mut g_hp_lens[161] = 21
    mut g_hp_codes[162] = 1048553
    mut g_hp_lens[162] = 20
    mut g_hp_codes[163] = 4194267
    mut g_hp_lens[163] = 22
    mut g_hp_codes[164] = 4194268
    mut g_hp_lens[164] = 22
    mut g_hp_codes[165] = 8388584
    mut g_hp_lens[165] = 23
    mut g_hp_codes[166] = 8388585
    mut g_hp_lens[166] = 23
    mut g_hp_codes[167] = 2097118
    mut g_hp_lens[167] = 21
    mut g_hp_codes[168] = 8388586
    mut g_hp_lens[168] = 23
    mut g_hp_codes[169] = 4194269
    mut g_hp_lens[169] = 22
    mut g_hp_codes[170] = 4194270
    mut g_hp_lens[170] = 22
    mut g_hp_codes[171] = 16777200
    mut g_hp_lens[171] = 24
    mut g_hp_codes[172] = 2097119
    mut g_hp_lens[172] = 21
    mut g_hp_codes[173] = 4194271
    mut g_hp_lens[173] = 22
    mut g_hp_codes[174] = 8388587
    mut g_hp_lens[174] = 23
    mut g_hp_codes[175] = 8388588
    mut g_hp_lens[175] = 23
    mut g_hp_codes[176] = 2097120
    mut g_hp_lens[176] = 21
    mut g_hp_codes[177] = 2097121
    mut g_hp_lens[177] = 21
    mut g_hp_codes[178] = 4194272
    mut g_hp_lens[178] = 22
    mut g_hp_codes[179] = 2097122
    mut g_hp_lens[179] = 21
    mut g_hp_codes[180] = 8388589
    mut g_hp_lens[180] = 23
    mut g_hp_codes[181] = 4194273
    mut g_hp_lens[181] = 22
    mut g_hp_codes[182] = 8388590
    mut g_hp_lens[182] = 23
    mut g_hp_codes[183] = 8388591
    mut g_hp_lens[183] = 23
    mut g_hp_codes[184] = 1048554
    mut g_hp_lens[184] = 20
    mut g_hp_codes[185] = 4194274
    mut g_hp_lens[185] = 22
    mut g_hp_codes[186] = 4194275
    mut g_hp_lens[186] = 22
    mut g_hp_codes[187] = 4194276
    mut g_hp_lens[187] = 22
    mut g_hp_codes[188] = 8388592
    mut g_hp_lens[188] = 23
    mut g_hp_codes[189] = 4194277
    mut g_hp_lens[189] = 22
    mut g_hp_codes[190] = 4194278
    mut g_hp_lens[190] = 22
    mut g_hp_codes[191] = 8388593
    mut g_hp_lens[191] = 23
    mut g_hp_codes[192] = 67108832
    mut g_hp_lens[192] = 26
    mut g_hp_codes[193] = 67108833
    mut g_hp_lens[193] = 26
    mut g_hp_codes[194] = 1048555
    mut g_hp_lens[194] = 20
    mut g_hp_codes[195] = 524273
    mut g_hp_lens[195] = 19
    mut g_hp_codes[196] = 4194279
    mut g_hp_lens[196] = 22
    mut g_hp_codes[197] = 8388594
    mut g_hp_lens[197] = 23
    mut g_hp_codes[198] = 4194280
    mut g_hp_lens[198] = 22
    mut g_hp_codes[199] = 33554412
    mut g_hp_lens[199] = 25
    mut g_hp_codes[200] = 67108834
    mut g_hp_lens[200] = 26
    mut g_hp_codes[201] = 67108835
    mut g_hp_lens[201] = 26
    mut g_hp_codes[202] = 67108836
    mut g_hp_lens[202] = 26
    mut g_hp_codes[203] = 134217694
    mut g_hp_lens[203] = 27
    mut g_hp_codes[204] = 134217695
    mut g_hp_lens[204] = 27
    mut g_hp_codes[205] = 67108837
    mut g_hp_lens[205] = 26
    mut g_hp_codes[206] = 16777201
    mut g_hp_lens[206] = 24
    mut g_hp_codes[207] = 33554413
    mut g_hp_lens[207] = 25
    mut g_hp_codes[208] = 524274
    mut g_hp_lens[208] = 19
    mut g_hp_codes[209] = 2097123
    mut g_hp_lens[209] = 21
    mut g_hp_codes[210] = 67108838
    mut g_hp_lens[210] = 26
    mut g_hp_codes[211] = 134217696
    mut g_hp_lens[211] = 27
    mut g_hp_codes[212] = 134217697
    mut g_hp_lens[212] = 27
    mut g_hp_codes[213] = 67108839
    mut g_hp_lens[213] = 26
    mut g_hp_codes[214] = 134217698
    mut g_hp_lens[214] = 27
    mut g_hp_codes[215] = 16777202
    mut g_hp_lens[215] = 24
    mut g_hp_codes[216] = 2097124
    mut g_hp_lens[216] = 21
    mut g_hp_codes[217] = 2097125
    mut g_hp_lens[217] = 21
    mut g_hp_codes[218] = 67108840
    mut g_hp_lens[218] = 26
    mut g_hp_codes[219] = 67108841
    mut g_hp_lens[219] = 26
    mut g_hp_codes[220] = 268435453
    mut g_hp_lens[220] = 28
    mut g_hp_codes[221] = 134217699
    mut g_hp_lens[221] = 27
    mut g_hp_codes[222] = 134217700
    mut g_hp_lens[222] = 27
    mut g_hp_codes[223] = 134217701
    mut g_hp_lens[223] = 27
    mut g_hp_codes[224] = 1048556
    mut g_hp_lens[224] = 20
    mut g_hp_codes[225] = 16777203
    mut g_hp_lens[225] = 24
    mut g_hp_codes[226] = 1048557
    mut g_hp_lens[226] = 20
    mut g_hp_codes[227] = 2097126
    mut g_hp_lens[227] = 21
    mut g_hp_codes[228] = 4194281
    mut g_hp_lens[228] = 22
    mut g_hp_codes[229] = 2097127
    mut g_hp_lens[229] = 21
    mut g_hp_codes[230] = 2097128
    mut g_hp_lens[230] = 21
    mut g_hp_codes[231] = 8388595
    mut g_hp_lens[231] = 23
    mut g_hp_codes[232] = 4194282
    mut g_hp_lens[232] = 22
    mut g_hp_codes[233] = 4194283
    mut g_hp_lens[233] = 22
    mut g_hp_codes[234] = 33554414
    mut g_hp_lens[234] = 25
    mut g_hp_codes[235] = 33554415
    mut g_hp_lens[235] = 25
    mut g_hp_codes[236] = 16777204
    mut g_hp_lens[236] = 24
    mut g_hp_codes[237] = 16777205
    mut g_hp_lens[237] = 24
    mut g_hp_codes[238] = 67108842
    mut g_hp_lens[238] = 26
    mut g_hp_codes[239] = 8388596
    mut g_hp_lens[239] = 23
    mut g_hp_codes[240] = 67108843
    mut g_hp_lens[240] = 26
    mut g_hp_codes[241] = 134217702
    mut g_hp_lens[241] = 27
    mut g_hp_codes[242] = 67108844
    mut g_hp_lens[242] = 26
    mut g_hp_codes[243] = 67108845
    mut g_hp_lens[243] = 26
    mut g_hp_codes[244] = 134217703
    mut g_hp_lens[244] = 27
    mut g_hp_codes[245] = 134217704
    mut g_hp_lens[245] = 27
    mut g_hp_codes[246] = 134217705
    mut g_hp_lens[246] = 27
    mut g_hp_codes[247] = 134217706
    mut g_hp_lens[247] = 27
    mut g_hp_codes[248] = 134217707
    mut g_hp_lens[248] = 27
    mut g_hp_codes[249] = 268435454
    mut g_hp_lens[249] = 28
    mut g_hp_codes[250] = 134217708
    mut g_hp_lens[250] = 27
    mut g_hp_codes[251] = 134217709
    mut g_hp_lens[251] = 27
    mut g_hp_codes[252] = 134217710
    mut g_hp_lens[252] = 27
    mut g_hp_codes[253] = 134217711
    mut g_hp_lens[253] = 27
    mut g_hp_codes[254] = 134217712
    mut g_hp_lens[254] = 27
    mut g_hp_codes[255] = 67108846
    mut g_hp_lens[255] = 26
    // EOS
    mut g_hp_codes[256] = 1073741823
    mut g_hp_lens[256] = 30
    mut r = 0
}

// The static table (RFC 7541, Appendix A): "name" TAB "value" each line.
fn hpack_static_text() (r: string) {
    mut r = ":authority\t\n:method\tGET\n:method\tPOST\n:path\t/\n:path\t/index.html\n:scheme\thttp\n:scheme\thttps\n:status\t200\n:status\t204\n:status\t206\n:status\t304\n:status\t400\n:status\t404\n:status\t500\naccept-charset\t\naccept-encoding\tgzip, deflate\naccept-language\t\naccept-ranges\t\naccept\t\naccess-control-allow-origin\t\nage\t\nallow\t\nauthorization\t\ncache-control\t\ncontent-disposition\t\ncontent-encoding\t\ncontent-language\t\ncontent-length\t\ncontent-location\t\ncontent-range\t\ncontent-type\t\ncookie\t\ndate\t\netag\t\nexpect\t\nexpires\t\nfrom\t\nhost\t\nif-match\t\nif-modified-since\t\nif-none-match\t\nif-range\t\nif-unmodified-since\t\nlast-modified\t\nlink\t\nlocation\t\nmax-forwards\t\nproxy-authenticate\t\nproxy-authorization\t\nrange\t\nreferer\t\nrefresh\t\nretry-after\t\nserver\t\nset-cookie\t\nstrict-transport-security\t\ntransfer-encoding\t\nuser-agent\t\nvary\t\nvia\t\nwww-authenticate\t\n"
}

// The tree of the code of Huffman and the static table, once.
fn hpack_setup() (r: i64) {
    mut r = 0
    if g_hp_tree.len > 0 { return }
    mut r = hpack_codes()
    // node 1 is the root; at most 2 * 257 nodes, each with two children
    let tree: [i64] = make([i64], 1024)
    for i in 0..1024 {
        mut tree[i] = 0
    }
    let next: i64 = 2
    for s in 0..257 {
        let node: i64 = 1
        let n: i64 = g_hp_lens[s]
        for k in 0..n {
            let bit: i64 = (g_hp_codes[s] >> (n - 1 - k)) & 1
            let at: i64 = 2 * node + bit
            if k == n - 1 {
                mut tree[at] = -1 - s
            } else {
                if tree[at] == 0 {
                    mut tree[at] = next
                    mut next = next + 1
                }
                mut node = tree[at]
            }
        }
    }
    mut g_hp_tree = tree
    // the static table
    let text: string = hpack_static_text()
    let st: [[u8]] = make([[u8]], 122)
    let p: [u8] = view([u8], text, str_len(text))
    let k: i64 = 0
    let s: i64 = 0
    for i in 0..p.len {
        if p[i] == '\t' || p[i] == '\n' {
            let part: [u8] = p[s..i]
            if p[i] == '\t' { mut st[k] = part } else { mut st[61 + k] = part }
            if p[i] == '\n' { mut k = k + 1 }
            mut s = i + 1
        }
    }
    mut g_hp_static = st
}

// A decoder whose dynamic table holds at most limit bytes (what the
// SETTINGS of the other side were told).
fn hpack_new(limit: i64) (r: *Hpack) {
    let e: i64 = hpack_setup()
    let d = make(Hpack)
    mut d.names = make([[u8]], 16)
    mut d.values = make([[u8]], 16)
    mut d.max = limit
    mut d.limit = limit
    mut d.most = HPACK_MOST
    mut r = d
}

fn hpack_free(d: *Hpack) {
    for i in 0..d.count {
        free(d.names[i])
        free(d.values[i])
    }
    free(d.names)
    free(d.values)
    free(d)
}

// The oldest entries out until the table fits in max.
fn hpack_evict(d: *Hpack, max: i64) (r: i64) {
    let k: i64 = 0
    while d.size > max && k < d.count {
        mut d.size = d.size - d.names[k].len - d.values[k].len - 32
        free(d.names[k])
        free(d.values[k])
        mut k = k + 1
    }
    if k > 0 {
        for i in k..d.count {
            mut d.names[i - k] = d.names[i]
            mut d.values[i - k] = d.values[i]
        }
        mut d.count = d.count - k
    }
    mut r = 0
}

// A new entry (copies of name and value) in the dynamic table.
fn hpack_insert(d: *Hpack, name: [u8], value: [u8]) (r: i64) {
    let need: i64 = name.len + value.len + 32
    mut r = hpack_evict(d, d.max - need)
    // an entry larger than the table empties it, and is not added
    if need > d.max { return }
    if d.count == d.names.len {
        let n2: [[u8]] = make([[u8]], 2 * d.count)
        let v2: [[u8]] = make([[u8]], 2 * d.count)
        for i in 0..d.count {
            mut n2[i] = d.names[i]
            mut v2[i] = d.values[i]
        }
        free(d.names)
        free(d.values)
        mut d.names = n2
        mut d.values = v2
    }
    let nc: [u8] = make([u8], name.len)
    let vc: [u8] = make([u8], value.len)
    for i in 0..name.len {
        mut nc[i] = name[i]
    }
    for i in 0..value.len {
        mut vc[i] = value[i]
    }
    mut d.names[d.count] = nc
    mut d.values[d.count] = vc
    mut d.count = d.count + 1
    mut d.size = d.size + need
}

let g_hp_at: i64 = 0        // where the decoding is in the block
let g_hp_bad: bool = false

// An integer with an n-bit prefix at g_hp_at (RFC 7541, 5.1); g_hp_bad
// when it is cut short or too large.
fn hpack_int(b: [u8], n: i64) (r: i64) {
    mut r = 0
    if g_hp_at >= b.len {
        mut g_hp_bad = true
        return
    }
    let mask: i64 = (1 << n) - 1
    mut r = b[g_hp_at] & mask
    mut g_hp_at = g_hp_at + 1
    if r == mask {
        let m: i64 = 0
        let go: bool = true
        while go {
            if g_hp_at >= b.len || m > 28 {
                mut g_hp_bad = true
                mut go = false
            } else {
                let x: i64 = b[g_hp_at]
                mut g_hp_at = g_hp_at + 1
                mut r = r + ((x & 127) << m)
                mut m = m + 7
                if (x & 128) == 0 { mut go = false }
            }
        }
    }
}

// A string at g_hp_at (with Huffman's code or not) into out: its length,
// or -1 (g_hp_bad).
fn hpack_str(b: [u8], out: *Buf) (r: i64) {
    mut r = -1
    if g_hp_at >= b.len {
        mut g_hp_bad = true
        return
    }
    let huff: bool = (b[g_hp_at] & 128) != 0
    let n: i64 = hpack_int(b, 7)
    if g_hp_bad || n > b.len - g_hp_at {
        mut g_hp_bad = true
        return
    }
    let s: [u8] = b[g_hp_at..g_hp_at + n]
    mut g_hp_at = g_hp_at + n
    let before: i64 = buf_len(out)
    let e: i64 = 0
    if !huff {
        mut e = buf_add(out, s)
    } else {
        // the tree, bit by bit; at the end at most 7 bits, all 1 (a part
        // of EOS)
        let node: i64 = 1
        let depth: i64 = 0
        let ones: bool = true
        for i in 0..n * 8 {
            let bit: i64 = (s[i / 8] >> (7 - i % 8)) & 1
            let next: i64 = g_hp_tree[2 * node + bit]
            mut depth = depth + 1
            if bit == 0 { mut ones = false }
            if next < 0 {
                let sym: i64 = -1 - next
                if sym == 256 { mut g_hp_bad = true }
                mut e = buf_byte(out, sym & 255)
                mut node = 1
                mut depth = 0
                mut ones = true
            } else if next == 0 { mut g_hp_bad = true } else { mut node = next }
        }
        if depth > 7 || !ones { mut g_hp_bad = true }
    }
    mut r = buf_len(out) - before
}

// The entry i (1 to 61 static, then the dynamic table, the newest first)
// into out as "name" 0 "value" 0 (only the name: value 0): false when there
// is none.
fn hpack_entry(d: *Hpack, i: i64, out: *Buf, with_value: bool) (r: bool) {
    mut r = false
    let name: [u8] = view([u8], 0, 0)
    let value: [u8] = view([u8], 0, 0)
    if i >= 1 && i <= 61 {
        mut name = g_hp_static[i - 1]
        mut value = g_hp_static[60 + i]
        mut r = true
    }
    if i > 61 && i - 61 <= d.count {
        mut name = d.names[d.count - (i - 61)]
        mut value = d.values[d.count - (i - 61)]
        mut r = true
    }
    if r {
        let e: i64 = buf_add(out, name)
        mut e = buf_byte(out, 0)
        if with_value {
            mut e = buf_add(out, value)
            mut e = buf_byte(out, 0)
        }
    }
}

// true when the field from at on in out ("name" 0 "value" 0) is one that
// HTTP/2 takes: a name of lower case letters, digits and "-_.:!#$%&'*+^`|~"
// (no upper case), not empty; a value without 0, CR or LF.
fn hpack_field_ok(out: *Buf, at: i64) (r: bool) {
    let p: [u8] = buf_view(out)
    let i: i64 = at
    mut r = true
    while i < p.len && p[i] != 0 {
        let c: i64 = p[i]
        if c >= 'A' && c <= 'Z' { mut r = false }
        if c <= 32 || c >= 127 { mut r = false }
        mut i = i + 1
    }
    if i == at { mut r = false }
    mut i = i + 1
    while i < p.len && p[i] != 0 {
        if p[i] == '\r' || p[i] == '\n' { mut r = false }
        mut i = i + 1
    }
    // the value ends at the last zero: one zero inside makes three
    let zeros: i64 = 0
    for j in at..p.len {
        if p[j] == 0 { mut zeros = zeros + 1 }
    }
    if zeros != 2 { mut r = false }
}

// The fields of the header block into out, each "name" 0 "value" 0: 0, or
// -1 when the block is not right (a COMPRESSION_ERROR of HTTP/2).
fn hpack_decode(d: *Hpack, b: [u8], out: *Buf) (r: i64) {
    mut g_hp_at = 0
    mut g_hp_bad = false
    let first: bool = true
    let e: i64 = 0
    let start: i64 = buf_len(out)
    while g_hp_at < b.len && !g_hp_bad {
        let x: i64 = b[g_hp_at]
        let at: i64 = buf_len(out)
        if (x & 128) != 0 {
            // an indexed field
            let i: i64 = hpack_int(b, 7)
            if i == 0 || !hpack_entry(d, i, out, true) { mut g_hp_bad = true }
            mut first = false
        } else if (x & 224) == 32 {
            // a new size of the dynamic table: only at the start
            let n: i64 = hpack_int(b, 5)
            if !first || n > d.limit {
                mut g_hp_bad = true
            } else {
                mut d.max = n
                mut e = hpack_evict(d, n)
            }
        } else {
            // a literal: with indexing (01), without (0000), never
            // indexed (0001)
            let add: bool = (x & 192) == 64
            let bits: i64 = 4
            if add { mut bits = 6 }
            let i: i64 = hpack_int(b, bits)
            if i == 0 {
                mut e = hpack_str(b, out)
                mut e = buf_byte(out, 0)
            } else if !hpack_entry(d, i, out, false) { mut g_hp_bad = true }
            if !g_hp_bad {
                let vat: i64 = buf_len(out)
                mut e = hpack_str(b, out)
                mut e = buf_byte(out, 0)
                if add && !g_hp_bad {
                    let p: [u8] = buf_view(out)
                    mut e = hpack_insert(d, p[at..vat - 1], p[vat..p.len - 1])
                }
            }
            mut first = false
        }
        if !g_hp_bad && buf_len(out) > at && !hpack_field_ok(out, at) { mut g_hp_bad = true }
        // more fields than a block may give
        if buf_len(out) - start > d.most { mut g_hp_bad = true }
    }
    mut r = 0
    if g_hp_bad { mut r = -1 }
}

// --- the encoder ---

// The integer v with an n-bit prefix whose other bits are top.
fn hpack_put_int(b: *Buf, top: i64, n: i64, v: i64) (r: i64) {
    let mask: i64 = (1 << n) - 1
    if v < mask {
        mut r = buf_byte(b, top | v)
    } else {
        mut r = buf_byte(b, top | mask)
        let x: i64 = v - mask
        while x >= 128 {
            mut r = buf_byte(b, (x & 127) | 128)
            mut x = x >> 7
        }
        mut r = buf_byte(b, x)
    }
}

fn hpack_put_str(b: *Buf, s: [u8]) (r: i64) {
    mut r = hpack_put_int(b, 0, 7, s.len)
    mut r = buf_add(b, s)
}

fn hpack_same(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    let i: i64 = 0
    while r && i < a.len {
        if a[i] != b[i] { mut r = false }
        mut i = i + 1
    }
}

// The field name: value into b; sensitive: never indexed (a token, a
// password).  The name in lower case.
fn hpack_put(b: *Buf, name: [u8], value: [u8], sensitive: bool) (r: i64) {
    mut r = hpack_setup()
    let full: i64 = 0
    let named: i64 = 0
    for i in 0..61 {
        if hpack_same(g_hp_static[i], name) {
            if named == 0 { mut named = i + 1 }
            if full == 0 && hpack_same(g_hp_static[61 + i], value) { mut full = i + 1 }
        }
    }
    if full > 0 && !sensitive {
        mut r = hpack_put_int(b, 128, 7, full)
        return
    }
    let top: i64 = 0
    if sensitive { mut top = 16 }
    mut r = hpack_put_int(b, top, 4, named)
    if named == 0 { mut r = hpack_put_str(b, name) }
    mut r = hpack_put_str(b, value)
}
