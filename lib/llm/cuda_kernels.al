// lib/llm/cuda_kernels.al: the kernels of lib/llm/cuda_kernels.cu as the
// text of PTX, for the engine on NVIDIA's GPUs (cuda_engine.al).
// lib/llm/cuda_embed.sh wrote this file with nvcc (CUDA 13.5):
// change cuda_kernels.cu, and run the script.

import "lib/buf.al"

// The text of the module at the end of b.
fn cuda_kernels_ptx(b: *Buf) (r: i64) {
    mut r = 1
    mut r = buf_str(b, ".version 7.0
.target sm_80
.address_size 64
.visible .entry k_q8(
.param .u64 k_q8_param_0,
.param .u64 k_q8_param_1,
.param .u64 k_q8_param_2,
.param .u32 k_q8_param_3,
.param .u64 k_q8_param_4
)
{
.reg .pred 	%p<12>;
.reg .b16 	%rs<5>;
.reg .f32 	%f<24>;
.reg .b32 	%r<32>;
.reg .b64 	%rd<24>;
ld.param.u64 	%rd3, [k_q8_param_0];
ld.param.u64 	%rd4, [k_q8_param_1];
ld.param.u64 	%rd5, [k_q8_param_2];
ld.param.u32 	%r5, [k_q8_param_3];
ld.param.u64 	%rd6, [k_q8_param_4];
mov.u32 	%r6, %tid.x;
and.b32  	%r1, %r6, 31;
mov.u32 	%r7, %ntid.x;
shr.u32 	%r8, %r7, 5;
mov.u32 	%r9, %ctaid.x;
shr.u32 	%r10, %r6, 5;
mad.lo.s32 	%r2, %r8, %r9, %r10;
add.s32 	%r11, %r5, 31;
shr.s32 	%r3, %r11, 5;
setp.ge.s32 	%p1, %r2, %r3;
@%p1 bra 	$L__BB0_7;
mov.u32 	%r12, %ctaid.y;
cvt.u64.u32 	%rd1, %r12;
shl.b32 	%r13, %r2, 5;
or.b32  	%r4, %r13, %r1;
setp.ge.s32 	%p2, %r4, %r5;
mov.f32 	%f23, 0f00000000;
@%p2 bra 	$L__BB0_3;
mul.lo.s64 	%rd7, %rd1, %rd6;
cvt.s64.s32 	%rd8, %r4;
add.s64 	%rd9, %rd7, %rd8;
cvta.to.global.u64 	%rd10, %rd5;
shl.b64 	%rd11, %rd9, 2;
add.s64 	%rd12, %rd10, %rd11;
ld.global.f32 	%f23, [%rd12];
$L__BB0_3:
abs.f32 	%f5, %f23;
mov.b32 	%r14, %f5;
mov.u32 	%r15, 31;
mov.u32 	%r16, 16;
mov.u32 	%r17, -1;
shfl.sync.bfly.b32 	%r18|%p3, %r14, %r16, %r15, %r17;
mov.b32 	%f6, %r18;
max.f32 	%f7, %f5, %f6;
mov.b32 	%r19, %f7;
mov.u32 	%r20, 8;
shfl.sync.bfly.b32 	%r21|%p4, %r19, %r20, %r15, %r17;
mov.b32 	%f8, %r21;
max.f32 	%f9, %f7, %f8;
mov.b32 	%r22, %f9;
mov.u32 	%r23, 4;
shfl.sync.bfly.b32 	%r24|%p5, %r22, %r23, %r15, %r17;
mov.b32 	%f10, %r24;
")
    mut r = buf_str(b, "max.f32 	%f11, %f9, %f10;
mov.b32 	%r25, %f11;
mov.u32 	%r26, 2;
shfl.sync.bfly.b32 	%r27|%p6, %r25, %r26, %r15, %r17;
mov.b32 	%f12, %r27;
max.f32 	%f13, %f11, %f12;
mov.b32 	%r28, %f13;
mov.u32 	%r29, 1;
shfl.sync.bfly.b32 	%r30|%p7, %r28, %r29, %r15, %r17;
mov.b32 	%f14, %r30;
max.f32 	%f15, %f13, %f14;
mov.f32 	%f16, 0f42FE0000;
div.rn.f32 	%f3, %f15, %f16;
setp.eq.f32 	%p8, %f3, 0f00000000;
or.pred  	%p10, %p8, %p2;
mov.u16 	%rs4, 0;
@%p10 bra 	$L__BB0_5;
div.rn.f32 	%f17, %f23, %f3;
cvt.rni.f32.f32 	%f18, %f17;
mov.f32 	%f19, 0fC2FE0000;
max.f32 	%f20, %f18, %f19;
min.f32 	%f22, %f20, %f16;
cvt.rzi.s32.f32 	%r31, %f22;
cvt.u16.u32 	%rs4, %r31;
$L__BB0_5:
cvt.s64.s32 	%rd13, %r3;
mul.lo.s64 	%rd2, %rd13, %rd1;
shl.b64 	%rd14, %rd2, 5;
cvt.s64.s32 	%rd15, %r4;
add.s64 	%rd16, %rd14, %rd15;
cvta.to.global.u64 	%rd17, %rd3;
add.s64 	%rd18, %rd17, %rd16;
st.global.u8 	[%rd18], %rs4;
setp.ne.s32 	%p11, %r1, 0;
@%p11 bra 	$L__BB0_7;
cvt.s64.s32 	%rd19, %r2;
add.s64 	%rd20, %rd2, %rd19;
cvta.to.global.u64 	%rd21, %rd4;
shl.b64 	%rd22, %rd20, 2;
add.s64 	%rd23, %rd21, %rd22;
st.global.f32 	[%rd23], %f3;
$L__BB0_7:
ret;
}
.visible .entry k_wq8(
.param .u64 k_wq8_param_0,
.param .u64 k_wq8_param_1,
.param .u64 k_wq8_param_2,
.param .u32 k_wq8_param_3,
.param .u32 k_wq8_param_4,
.param .u64 k_wq8_param_5
)
{
.reg .pred 	%p<14>;
.reg .b16 	%rs<7>;
.reg .f32 	%f<28>;
.reg .b32 	%r<34>;
.reg .b64 	%rd<27>;
ld.param.u64 	%rd7, [k_wq8_param_0];
ld.param.u64 	%rd8, [k_wq8_param_1];
ld.param.u64 	%rd10, [k_wq8_param_2];
ld.param.u32 	%r4, [k_wq8_param_3];
ld.param.u32 	%r5, [k_wq8_param_4];
ld.param.u64 	%rd9, [k_wq8_param_5];
")
    mut r = buf_str(b, "cvta.to.global.u64 	%rd1, %rd10;
mov.u32 	%r6, %tid.x;
and.b32  	%r1, %r6, 31;
mov.u32 	%r7, %ntid.x;
shr.u32 	%r8, %r7, 5;
mov.u32 	%r9, %ctaid.x;
shr.u32 	%r10, %r6, 5;
mad.lo.s32 	%r2, %r8, %r9, %r10;
add.s32 	%r11, %r5, 31;
shr.s32 	%r3, %r11, 5;
setp.ge.s32 	%p1, %r2, %r3;
@%p1 bra 	$L__BB1_11;
mov.u32 	%r12, %ctaid.y;
cvt.u64.u32 	%rd2, %r12;
cvt.s64.s32 	%rd11, %r5;
mul.lo.s64 	%rd12, %rd11, %rd2;
shl.b32 	%r13, %r2, 5;
or.b32  	%r14, %r13, %r1;
cvt.s64.s32 	%rd3, %r14;
add.s64 	%rd4, %rd12, %rd3;
setp.ge.s32 	%p2, %r14, %r5;
mov.f32 	%f27, 0f00000000;
@%p2 bra 	$L__BB1_7;
shl.b64 	%rd13, %rd4, 1;
add.s64 	%rd5, %rd1, %rd13;
setp.eq.s32 	%p3, %r4, 0;
@%p3 bra 	$L__BB1_5;
setp.ne.s32 	%p4, %r4, 1;
@%p4 bra 	$L__BB1_6;
ld.global.u16 	%rs3, [%rd5];
{  cvt.f32.f16 %f27, %rs3;}
bra.uni 	$L__BB1_7;
$L__BB1_5:
ld.global.u16 	%rs4, [%rd5];
{ mov.b32 %f27, {0,%rs4};}
bra.uni 	$L__BB1_7;
$L__BB1_6:
shl.b64 	%rd14, %rd4, 2;
add.s64 	%rd15, %rd1, %rd14;
ld.global.f32 	%f27, [%rd15];
$L__BB1_7:
cvt.u32.u64 	%r15, %rd3;
abs.f32 	%f9, %f27;
mov.b32 	%r16, %f9;
mov.u32 	%r17, 31;
mov.u32 	%r18, 16;
mov.u32 	%r19, -1;
shfl.sync.bfly.b32 	%r20|%p5, %r16, %r18, %r17, %r19;
mov.b32 	%f10, %r20;
max.f32 	%f11, %f9, %f10;
mov.b32 	%r21, %f11;
mov.u32 	%r22, 8;
shfl.sync.bfly.b32 	%r23|%p6, %r21, %r22, %r17, %r19;
mov.b32 	%f12, %r23;
max.f32 	%f13, %f11, %f12;
mov.b32 	%r24, %f13;
mov.u32 	%r25, 4;
shfl.sync.bfly.b32 	%r26|%p7, %r24, %r25, %r17, %r19;
mov.b32 	%f14, %r26;
max.f32 	%f15, %f13, %f14;
mov.b32 	%r27, %f15;
mov.u32 	%r28, 2;
shfl.sync.bfly.b32 	%r29|%p8, %r27, %r28, %r17, %r19;
mov.b32 	%f16, %r29;
")
    mut r = buf_str(b, "max.f32 	%f17, %f15, %f16;
mov.b32 	%r30, %f17;
mov.u32 	%r31, 1;
shfl.sync.bfly.b32 	%r32|%p9, %r30, %r31, %r17, %r19;
mov.b32 	%f18, %r32;
max.f32 	%f19, %f17, %f18;
mov.f32 	%f20, 0f42FE0000;
div.rn.f32 	%f5, %f19, %f20;
setp.eq.f32 	%p10, %f5, 0f00000000;
setp.ge.s32 	%p11, %r15, %r5;
or.pred  	%p12, %p10, %p11;
mov.u16 	%rs6, 0;
@%p12 bra 	$L__BB1_9;
div.rn.f32 	%f21, %f27, %f5;
cvt.rni.f32.f32 	%f22, %f21;
mov.f32 	%f23, 0fC2FE0000;
max.f32 	%f24, %f22, %f23;
min.f32 	%f26, %f24, %f20;
cvt.rzi.s32.f32 	%r33, %f26;
cvt.u16.u32 	%rs6, %r33;
$L__BB1_9:
cvt.s64.s32 	%rd16, %r3;
add.s64 	%rd17, %rd2, %rd9;
mul.lo.s64 	%rd6, %rd17, %rd16;
shl.b64 	%rd18, %rd6, 5;
add.s64 	%rd19, %rd18, %rd3;
cvta.to.global.u64 	%rd20, %rd7;
add.s64 	%rd21, %rd20, %rd19;
st.global.u8 	[%rd21], %rs6;
setp.ne.s32 	%p13, %r1, 0;
@%p13 bra 	$L__BB1_11;
cvt.s64.s32 	%rd22, %r2;
add.s64 	%rd23, %rd6, %rd22;
cvta.to.global.u64 	%rd24, %rd8;
shl.b64 	%rd25, %rd23, 2;
add.s64 	%rd26, %rd24, %rd25;
st.global.f32 	[%rd26], %f5;
$L__BB1_11:
ret;
}
.visible .entry k_q8k(
.param .u64 k_q8k_param_0,
.param .u64 k_q8k_param_1,
.param .u32 k_q8k_param_2,
.param .u64 k_q8k_param_3
)
{
.reg .pred 	%p<21>;
.reg .f32 	%f<86>;
.reg .b32 	%r<90>;
.reg .b64 	%rd<27>;
ld.param.u64 	%rd7, [k_q8k_param_0];
ld.param.u64 	%rd5, [k_q8k_param_1];
ld.param.u32 	%r24, [k_q8k_param_2];
ld.param.u64 	%rd6, [k_q8k_param_3];
cvta.to.global.u64 	%rd1, %rd7;
mov.u32 	%r1, %tid.x;
and.b32  	%r2, %r1, 31;
mov.u32 	%r25, %ntid.x;
shr.u32 	%r26, %r25, 5;
mov.u32 	%r27, %ctaid.x;
shr.u32 	%r28, %r1, 5;
mad.lo.s32 	%r3, %r26, %r27, %r28;
shr.s32 	%r4, %r24, 8;
")
    mut r = buf_str(b, "setp.ge.s32 	%p1, %r3, %r4;
@%p1 bra 	$L__BB2_23;
mov.u32 	%r30, %ctaid.y;
cvt.u64.u32 	%rd8, %r30;
mul.lo.s64 	%rd9, %rd8, %rd6;
shl.b32 	%r31, %r2, 3;
shl.b32 	%r32, %r3, 8;
mov.u32 	%r33, 8;
or.b32  	%r34, %r32, %r31;
cvt.s64.s32 	%rd10, %r34;
add.s64 	%rd11, %rd9, %rd10;
cvta.to.global.u64 	%rd12, %rd5;
shl.b64 	%rd13, %rd11, 2;
add.s64 	%rd14, %rd12, %rd13;
ld.global.f32 	%f1, [%rd14];
abs.f32 	%f10, %f1;
mov.f32 	%f11, 0f00000000;
max.f32 	%f12, %f11, %f10;
ld.global.f32 	%f2, [%rd14+4];
abs.f32 	%f13, %f2;
max.f32 	%f14, %f12, %f13;
ld.global.f32 	%f3, [%rd14+8];
abs.f32 	%f15, %f3;
max.f32 	%f16, %f14, %f15;
ld.global.f32 	%f4, [%rd14+12];
abs.f32 	%f17, %f4;
max.f32 	%f18, %f16, %f17;
ld.global.f32 	%f5, [%rd14+16];
abs.f32 	%f19, %f5;
max.f32 	%f20, %f18, %f19;
ld.global.f32 	%f6, [%rd14+20];
abs.f32 	%f21, %f6;
max.f32 	%f22, %f20, %f21;
ld.global.f32 	%f7, [%rd14+24];
abs.f32 	%f23, %f7;
max.f32 	%f24, %f22, %f23;
ld.global.f32 	%f8, [%rd14+28];
abs.f32 	%f25, %f8;
max.f32 	%f26, %f24, %f25;
cvt.u64.u32 	%rd2, %r31;
mov.b32 	%r35, %f26;
mov.u32 	%r36, 31;
mov.u32 	%r37, 16;
mov.u32 	%r38, -1;
shfl.sync.bfly.b32 	%r39|%p2, %r35, %r37, %r36, %r38;
mov.b32 	%f27, %r39;
max.f32 	%f28, %f26, %f27;
mov.b32 	%r40, %f28;
shfl.sync.bfly.b32 	%r41|%p3, %r40, %r33, %r36, %r38;
mov.b32 	%f29, %r41;
max.f32 	%f30, %f28, %f29;
mov.b32 	%r42, %f30;
mov.u32 	%r43, 4;
shfl.sync.bfly.b32 	%r44|%p4, %r42, %r43, %r36, %r38;
mov.b32 	%f31, %r44;
max.f32 	%f32, %f30, %f31;
mov.b32 	%r45, %f32;
mov.u32 	%r46, 2;
shfl.sync.bfly.b32 	%r47|%p5, %r45, %r46, %r36, %r38;
mov.b32 	%f33, %r47;
max.f32 	%f34, %f32, %f33;
mov.b32 	%r48, %f34;
mov.u32 	%r49, 1;
shfl.sync.bfly.b32 	%r50|%p6, %r48, %r49, %r36, %r38;
")
    mut r = buf_str(b, "mov.b32 	%f35, %r50;
max.f32 	%f36, %f34, %f35;
mov.f32 	%f37, 0f42FE0000;
div.rn.f32 	%f9, %f36, %f37;
cvt.s64.s32 	%rd15, %r4;
mul.lo.s64 	%rd16, %rd15, %rd8;
cvt.s64.s32 	%rd17, %r3;
add.s64 	%rd3, %rd16, %rd17;
setp.eq.f32 	%p7, %f9, 0f00000000;
mov.u32 	%r83, 0;
mov.u32 	%r82, %r83;
@%p7 bra 	$L__BB2_3;
div.rn.f32 	%f38, %f1, %f9;
cvt.rni.f32.f32 	%f39, %f38;
mov.f32 	%f40, 0fC2FE0000;
max.f32 	%f41, %f39, %f40;
min.f32 	%f43, %f41, %f37;
cvt.rzi.s32.f32 	%r82, %f43;
$L__BB2_3:
@%p7 bra 	$L__BB2_5;
div.rn.f32 	%f44, %f2, %f9;
cvt.rni.f32.f32 	%f45, %f44;
mov.f32 	%f46, 0fC2FE0000;
max.f32 	%f47, %f45, %f46;
mov.f32 	%f48, 0f42FE0000;
min.f32 	%f49, %f47, %f48;
cvt.rzi.s32.f32 	%r83, %f49;
$L__BB2_5:
mov.u32 	%r85, 0;
mov.u32 	%r84, %r85;
@%p7 bra 	$L__BB2_7;
div.rn.f32 	%f50, %f3, %f9;
cvt.rni.f32.f32 	%f51, %f50;
mov.f32 	%f52, 0fC2FE0000;
max.f32 	%f53, %f51, %f52;
mov.f32 	%f54, 0f42FE0000;
min.f32 	%f55, %f53, %f54;
cvt.rzi.s32.f32 	%r84, %f55;
$L__BB2_7:
@%p7 bra 	$L__BB2_9;
div.rn.f32 	%f56, %f4, %f9;
cvt.rni.f32.f32 	%f57, %f56;
mov.f32 	%f58, 0fC2FE0000;
max.f32 	%f59, %f57, %f58;
mov.f32 	%f60, 0f42FE0000;
min.f32 	%f61, %f59, %f60;
cvt.rzi.s32.f32 	%r85, %f61;
$L__BB2_9:
add.s32 	%r55, %r83, %r82;
add.s32 	%r56, %r84, %r55;
add.s32 	%r13, %r85, %r56;
mov.u32 	%r57, 64;
prmt.b32 	%r58, %r82, %r83, %r57;
mov.u32 	%r59, 1040;
prmt.b32 	%r60, %r58, %r84, %r59;
mov.u32 	%r61, 16912;
prmt.b32 	%r14, %r60, %r85, %r61;
mov.u32 	%r87, 0;
mov.u32 	%r86, %r87;
@%p7 bra 	$L__BB2_11;
div.rn.f32 	%f62, %f5, %f9;
cvt.rni.f32.f32 	%f63, %f62;
mov.f32 	%f64, 0fC2FE0000;
max.f32 	%f65, %f63, %f64;
")
    mut r = buf_str(b, "mov.f32 	%f66, 0f42FE0000;
min.f32 	%f67, %f65, %f66;
cvt.rzi.s32.f32 	%r86, %f67;
$L__BB2_11:
@%p7 bra 	$L__BB2_13;
div.rn.f32 	%f68, %f6, %f9;
cvt.rni.f32.f32 	%f69, %f68;
mov.f32 	%f70, 0fC2FE0000;
max.f32 	%f71, %f69, %f70;
mov.f32 	%f72, 0f42FE0000;
min.f32 	%f73, %f71, %f72;
cvt.rzi.s32.f32 	%r87, %f73;
$L__BB2_13:
mov.u32 	%r89, 0;
mov.u32 	%r88, %r89;
@%p7 bra 	$L__BB2_15;
div.rn.f32 	%f74, %f7, %f9;
cvt.rni.f32.f32 	%f75, %f74;
mov.f32 	%f76, 0fC2FE0000;
max.f32 	%f77, %f75, %f76;
mov.f32 	%f78, 0f42FE0000;
min.f32 	%f79, %f77, %f78;
cvt.rzi.s32.f32 	%r88, %f79;
$L__BB2_15:
@%p7 bra 	$L__BB2_17;
div.rn.f32 	%f80, %f8, %f9;
cvt.rni.f32.f32 	%f81, %f80;
mov.f32 	%f82, 0fC2FE0000;
max.f32 	%f83, %f81, %f82;
mov.f32 	%f84, 0f42FE0000;
min.f32 	%f85, %f83, %f84;
cvt.rzi.s32.f32 	%r89, %f85;
$L__BB2_17:
mov.u32 	%r65, 64;
prmt.b32 	%r66, %r86, %r87, %r65;
mov.u32 	%r67, 1040;
prmt.b32 	%r68, %r66, %r88, %r67;
mov.u32 	%r69, 16912;
prmt.b32 	%r70, %r68, %r89, %r69;
mul.lo.s64 	%rd4, %rd3, 304;
add.s64 	%rd18, %rd4, %rd2;
add.s64 	%rd19, %rd1, %rd18;
st.global.u32 	[%rd19], %r14;
st.global.u32 	[%rd19+4], %r70;
add.s32 	%r71, %r86, %r13;
add.s32 	%r72, %r87, %r71;
add.s32 	%r73, %r88, %r72;
add.s32 	%r74, %r89, %r73;
mov.u32 	%r75, 31;
mov.u32 	%r76, 1;
mov.u32 	%r77, -1;
shfl.sync.bfly.b32 	%r78|%p15, %r74, %r76, %r75, %r77;
add.s32 	%r23, %r78, %r74;
and.b32  	%r79, %r1, 1;
setp.eq.b32 	%p16, %r79, 1;
mov.pred 	%p17, 0;
xor.pred  	%p18, %p16, %p17;
@%p18 bra 	$L__BB2_19;
add.s64 	%rd20, %rd1, %rd4;
and.b32  	%r80, %r2, 30;
cvt.u64.u32 	%rd21, %r80;
add.s64 	%rd22, %rd20, %rd21;
st.global.u16 	[%rd22+256], %r23;
$L__BB2_19:
")
    mut r = buf_str(b, "setp.ne.s32 	%p19, %r2, 0;
@%p19 bra 	$L__BB2_21;
add.s64 	%rd23, %rd1, %rd4;
st.global.f32 	[%rd23+288], %f9;
$L__BB2_21:
setp.gt.u32 	%p20, %r2, 2;
@%p20 bra 	$L__BB2_23;
add.s64 	%rd24, %rd1, %rd4;
mul.wide.u32 	%rd25, %r2, 4;
add.s64 	%rd26, %rd24, %rd25;
mov.u32 	%r81, 0;
st.global.u32 	[%rd26+292], %r81;
$L__BB2_23:
ret;
}
.visible .entry k_post(
.param .u64 k_post_param_0,
.param .u64 k_post_param_1,
.param .u64 k_post_param_2,
.param .f64 k_post_param_3,
.param .f32 k_post_param_4,
.param .u32 k_post_param_5,
.param .u64 k_post_param_6,
.param .f64 k_post_param_7,
.param .u64 k_post_param_8,
.param .u32 k_post_param_9,
.param .u64 k_post_param_10,
.param .u64 k_post_param_11,
.param .u64 k_post_param_12,
.param .u32 k_post_param_13,
.param .u64 k_post_param_14
)
.maxntid 512, 1, 1
{
.reg .pred 	%p<597>;
.reg .b16 	%rs<65>;
.reg .f32 	%f<1540>;
.reg .b32 	%r<1445>;
.reg .f64 	%fd<17>;
.reg .b64 	%rd<1193>;
.shared .align 4 .b8 _ZZ6k_postE4part[128];
.shared .align 4 .b8 _ZZ6k_postE3red[128];
ld.param.u64 	%rd69, [k_post_param_0];
ld.param.u64 	%rd70, [k_post_param_1];
ld.param.u64 	%rd71, [k_post_param_2];
ld.param.f32 	%f375, [k_post_param_4];
ld.param.u64 	%rd72, [k_post_param_6];
ld.param.u64 	%rd73, [k_post_param_8];
ld.param.u64 	%rd74, [k_post_param_10];
ld.param.u64 	%rd75, [k_post_param_11];
ld.param.u64 	%rd77, [k_post_param_12];
ld.param.u32 	%r88, [k_post_param_13];
ld.param.u64 	%rd76, [k_post_param_14];
cvta.to.global.u64 	%rd1, %rd77;
mov.u32 	%r89, %ctaid.x;
cvt.u64.u32 	%rd78, %r89;
mul.lo.s64 	%rd2, %rd78, %rd76;
mov.u32 	%r1, %ntid.x;
mov.u32 	%r2, %tid.x;
setp.ge.s32 	%p1, %r2, %r88;
cvt.s64.s32 	%rd79, %r2;
add.s64 	%rd80, %rd2, %rd79;
cvta.to.global.u64 	%rd3, %rd69;
shl.b64 	%rd81, %rd80, 2;
")
    mut r = buf_str(b, "add.s64 	%rd4, %rd3, %rd81;
mov.f32 	%f1478, 0f00000000;
mov.f32 	%f1477, %f1478;
@%p1 bra 	$L__BB3_2;
ld.global.f32 	%f1477, [%rd4];
$L__BB3_2:
add.s32 	%r3, %r1, %r2;
setp.ge.s32 	%p2, %r3, %r88;
cvt.s64.s32 	%rd82, %r3;
add.s64 	%rd83, %rd2, %rd82;
shl.b64 	%rd84, %rd83, 2;
add.s64 	%rd5, %rd3, %rd84;
@%p2 bra 	$L__BB3_4;
ld.global.f32 	%f1478, [%rd5];
$L__BB3_4:
add.s32 	%r4, %r3, %r1;
setp.ge.s32 	%p3, %r4, %r88;
cvt.s64.s32 	%rd85, %r4;
add.s64 	%rd86, %rd2, %rd85;
shl.b64 	%rd87, %rd86, 2;
add.s64 	%rd6, %rd3, %rd87;
mov.f32 	%f1480, 0f00000000;
mov.f32 	%f1479, %f1480;
@%p3 bra 	$L__BB3_6;
ld.global.f32 	%f1479, [%rd6];
$L__BB3_6:
add.s32 	%r5, %r4, %r1;
setp.ge.s32 	%p4, %r5, %r88;
cvt.s64.s32 	%rd88, %r5;
add.s64 	%rd89, %rd2, %rd88;
shl.b64 	%rd90, %rd89, 2;
add.s64 	%rd7, %rd3, %rd90;
@%p4 bra 	$L__BB3_8;
ld.global.f32 	%f1480, [%rd7];
$L__BB3_8:
add.s32 	%r6, %r5, %r1;
setp.ge.s32 	%p5, %r6, %r88;
cvt.s64.s32 	%rd91, %r6;
add.s64 	%rd92, %rd2, %rd91;
shl.b64 	%rd93, %rd92, 2;
add.s64 	%rd8, %rd3, %rd93;
mov.f32 	%f1482, 0f00000000;
mov.f32 	%f1481, %f1482;
@%p5 bra 	$L__BB3_10;
ld.global.f32 	%f1481, [%rd8];
$L__BB3_10:
add.s32 	%r7, %r6, %r1;
setp.ge.s32 	%p6, %r7, %r88;
cvt.s64.s32 	%rd94, %r7;
add.s64 	%rd95, %rd2, %rd94;
shl.b64 	%rd96, %rd95, 2;
add.s64 	%rd9, %rd3, %rd96;
@%p6 bra 	$L__BB3_12;
ld.global.f32 	%f1482, [%rd9];
$L__BB3_12:
add.s32 	%r8, %r7, %r1;
setp.ge.s32 	%p7, %r8, %r88;
cvt.s64.s32 	%rd97, %r8;
add.s64 	%rd98, %rd2, %rd97;
shl.b64 	%rd99, %rd98, 2;
add.s64 	%rd10, %rd3, %rd99;
mov.f32 	%f1484, 0f00000000;
mov.f32 	%f1483, %f1484;
@%p7 bra 	$L__BB3_14;
")
    mut r = buf_str(b, "ld.global.f32 	%f1483, [%rd10];
$L__BB3_14:
add.s32 	%r9, %r8, %r1;
setp.ge.s32 	%p8, %r9, %r88;
cvt.s64.s32 	%rd100, %r9;
add.s64 	%rd101, %rd2, %rd100;
shl.b64 	%rd102, %rd101, 2;
add.s64 	%rd11, %rd3, %rd102;
@%p8 bra 	$L__BB3_16;
ld.global.f32 	%f1484, [%rd11];
$L__BB3_16:
add.s32 	%r10, %r9, %r1;
setp.ge.s32 	%p9, %r10, %r88;
cvt.s64.s32 	%rd103, %r10;
add.s64 	%rd104, %rd2, %rd103;
shl.b64 	%rd105, %rd104, 2;
add.s64 	%rd12, %rd3, %rd105;
mov.f32 	%f1486, 0f00000000;
mov.f32 	%f1485, %f1486;
@%p9 bra 	$L__BB3_18;
ld.global.f32 	%f1485, [%rd12];
$L__BB3_18:
add.s32 	%r11, %r10, %r1;
setp.ge.s32 	%p10, %r11, %r88;
cvt.s64.s32 	%rd106, %r11;
add.s64 	%rd107, %rd2, %rd106;
shl.b64 	%rd108, %rd107, 2;
add.s64 	%rd13, %rd3, %rd108;
@%p10 bra 	$L__BB3_20;
ld.global.f32 	%f1486, [%rd13];
$L__BB3_20:
add.s32 	%r12, %r11, %r1;
setp.ge.s32 	%p11, %r12, %r88;
cvt.s64.s32 	%rd109, %r12;
add.s64 	%rd110, %rd2, %rd109;
shl.b64 	%rd111, %rd110, 2;
add.s64 	%rd14, %rd3, %rd111;
mov.f32 	%f1488, 0f00000000;
mov.f32 	%f1487, %f1488;
@%p11 bra 	$L__BB3_22;
ld.global.f32 	%f1487, [%rd14];
$L__BB3_22:
add.s32 	%r13, %r12, %r1;
setp.ge.s32 	%p12, %r13, %r88;
cvt.s64.s32 	%rd112, %r13;
add.s64 	%rd113, %rd2, %rd112;
shl.b64 	%rd114, %rd113, 2;
add.s64 	%rd15, %rd3, %rd114;
@%p12 bra 	$L__BB3_24;
ld.global.f32 	%f1488, [%rd15];
$L__BB3_24:
add.s32 	%r14, %r13, %r1;
setp.ge.s32 	%p13, %r14, %r88;
cvt.s64.s32 	%rd115, %r14;
add.s64 	%rd116, %rd2, %rd115;
shl.b64 	%rd117, %rd116, 2;
add.s64 	%rd16, %rd3, %rd117;
mov.f32 	%f1490, 0f00000000;
mov.f32 	%f1489, %f1490;
@%p13 bra 	$L__BB3_26;
ld.global.f32 	%f1489, [%rd16];
$L__BB3_26:
add.s32 	%r15, %r14, %r1;
setp.ge.s32 	%p14, %r15, %r88;
")
    mut r = buf_str(b, "cvt.s64.s32 	%rd118, %r15;
add.s64 	%rd119, %rd2, %rd118;
shl.b64 	%rd120, %rd119, 2;
add.s64 	%rd17, %rd3, %rd120;
@%p14 bra 	$L__BB3_28;
ld.global.f32 	%f1490, [%rd17];
$L__BB3_28:
add.s32 	%r16, %r15, %r1;
setp.ge.s32 	%p15, %r16, %r88;
cvt.s64.s32 	%rd121, %r16;
add.s64 	%rd122, %rd2, %rd121;
shl.b64 	%rd123, %rd122, 2;
add.s64 	%rd18, %rd3, %rd123;
mov.f32 	%f1492, 0f00000000;
mov.f32 	%f1491, %f1492;
@%p15 bra 	$L__BB3_30;
ld.global.f32 	%f1491, [%rd18];
$L__BB3_30:
add.s32 	%r17, %r16, %r1;
setp.ge.s32 	%p16, %r17, %r88;
cvt.s64.s32 	%rd124, %r17;
add.s64 	%rd125, %rd2, %rd124;
shl.b64 	%rd126, %rd125, 2;
add.s64 	%rd19, %rd3, %rd126;
@%p16 bra 	$L__BB3_32;
ld.global.f32 	%f1492, [%rd19];
$L__BB3_32:
cvta.to.global.u64 	%rd20, %rd70;
setp.eq.s64 	%p17, %rd70, 0;
@%p17 bra 	$L__BB3_203;
mov.f32 	%f37, 0f00000000;
mov.f32 	%f34, %f37;
@%p1 bra 	$L__BB3_35;
add.s64 	%rd130, %rd20, %rd81;
ld.global.f32 	%f34, [%rd130];
$L__BB3_35:
fma.rn.f32 	%f35, %f34, %f34, 0f00000000;
@%p2 bra 	$L__BB3_37;
add.s64 	%rd134, %rd20, %rd84;
ld.global.f32 	%f37, [%rd134];
$L__BB3_37:
fma.rn.f32 	%f38, %f37, %f37, %f35;
mov.f32 	%f43, 0f00000000;
mov.f32 	%f40, %f43;
@%p3 bra 	$L__BB3_39;
add.s64 	%rd138, %rd20, %rd87;
ld.global.f32 	%f40, [%rd138];
$L__BB3_39:
fma.rn.f32 	%f41, %f40, %f40, %f38;
@%p4 bra 	$L__BB3_41;
add.s64 	%rd142, %rd20, %rd90;
ld.global.f32 	%f43, [%rd142];
$L__BB3_41:
fma.rn.f32 	%f44, %f43, %f43, %f41;
mov.f32 	%f49, 0f00000000;
mov.f32 	%f46, %f49;
@%p5 bra 	$L__BB3_43;
add.s64 	%rd146, %rd20, %rd93;
ld.global.f32 	%f46, [%rd146];
$L__BB3_43:
fma.rn.f32 	%f47, %f46, %f46, %f44;
@%p6 bra 	$L__BB3_45;
add.s64 	%rd150, %rd20, %rd96;
ld.global.f32 	%f49, [%rd150];
")
    mut r = buf_str(b, "$L__BB3_45:
fma.rn.f32 	%f50, %f49, %f49, %f47;
mov.f32 	%f52, 0f00000000;
@%p7 bra 	$L__BB3_47;
add.s64 	%rd154, %rd20, %rd99;
ld.global.f32 	%f52, [%rd154];
$L__BB3_47:
mov.f32 	%f55, 0f00000000;
fma.rn.f32 	%f53, %f52, %f52, %f50;
@%p8 bra 	$L__BB3_49;
add.s64 	%rd158, %rd20, %rd102;
ld.global.f32 	%f55, [%rd158];
$L__BB3_49:
fma.rn.f32 	%f56, %f55, %f55, %f53;
mov.f32 	%f58, 0f00000000;
@%p9 bra 	$L__BB3_51;
add.s64 	%rd162, %rd20, %rd105;
ld.global.f32 	%f58, [%rd162];
$L__BB3_51:
mov.f32 	%f61, 0f00000000;
fma.rn.f32 	%f59, %f58, %f58, %f56;
@%p10 bra 	$L__BB3_53;
add.s64 	%rd166, %rd20, %rd108;
ld.global.f32 	%f61, [%rd166];
$L__BB3_53:
fma.rn.f32 	%f62, %f61, %f61, %f59;
mov.f32 	%f64, 0f00000000;
@%p11 bra 	$L__BB3_55;
add.s64 	%rd170, %rd20, %rd111;
ld.global.f32 	%f64, [%rd170];
$L__BB3_55:
mov.f32 	%f67, 0f00000000;
fma.rn.f32 	%f65, %f64, %f64, %f62;
@%p12 bra 	$L__BB3_57;
add.s64 	%rd174, %rd20, %rd114;
ld.global.f32 	%f67, [%rd174];
$L__BB3_57:
fma.rn.f32 	%f68, %f67, %f67, %f65;
mov.f32 	%f70, 0f00000000;
@%p13 bra 	$L__BB3_59;
add.s64 	%rd178, %rd20, %rd117;
ld.global.f32 	%f70, [%rd178];
$L__BB3_59:
mov.f32 	%f73, 0f00000000;
fma.rn.f32 	%f71, %f70, %f70, %f68;
@%p14 bra 	$L__BB3_61;
ld.param.u64 	%rd1192, [k_post_param_1];
cvta.to.global.u64 	%rd1191, %rd1192;
add.s64 	%rd182, %rd1191, %rd120;
ld.global.f32 	%f73, [%rd182];
$L__BB3_61:
fma.rn.f32 	%f74, %f73, %f73, %f71;
mov.f32 	%f76, 0f00000000;
@%p15 bra 	$L__BB3_63;
ld.param.u64 	%rd1190, [k_post_param_1];
cvta.to.global.u64 	%rd1189, %rd1190;
add.s64 	%rd189, %rd1189, %rd123;
ld.global.f32 	%f76, [%rd189];
$L__BB3_63:
mov.f32 	%f79, 0f00000000;
fma.rn.f32 	%f77, %f76, %f76, %f74;
@%p16 bra 	$L__BB3_65;
ld.param.u64 	%rd1188, [k_post_param_1];
cvta.to.global.u64 	%rd1187, %rd1188;
")
    mut r = buf_str(b, "add.s64 	%rd196, %rd1187, %rd126;
ld.global.f32 	%f79, [%rd196];
$L__BB3_65:
fma.rn.f32 	%f80, %f79, %f79, %f77;
setp.eq.s64 	%p34, %rd71, 0;
mov.f32 	%f1415, 0f3F800000;
@%p34 bra 	$L__BB3_73;
and.b32  	%r92, %r2, 31;
mov.u32 	%r93, 31;
mov.b32 	%r94, %f80;
mov.u32 	%r95, 16;
mov.u32 	%r96, -1;
shfl.sync.bfly.b32 	%r97|%p35, %r94, %r95, %r93, %r96;
mov.b32 	%f409, %r97;
add.f32 	%f410, %f80, %f409;
mov.b32 	%r98, %f410;
mov.u32 	%r99, 8;
shfl.sync.bfly.b32 	%r100|%p36, %r98, %r99, %r93, %r96;
mov.b32 	%f411, %r100;
add.f32 	%f412, %f410, %f411;
mov.b32 	%r101, %f412;
mov.u32 	%r102, 4;
shfl.sync.bfly.b32 	%r103|%p37, %r101, %r102, %r93, %r96;
mov.b32 	%f413, %r103;
add.f32 	%f414, %f412, %f413;
mov.b32 	%r104, %f414;
mov.u32 	%r105, 2;
shfl.sync.bfly.b32 	%r106|%p38, %r104, %r105, %r93, %r96;
mov.b32 	%f415, %r106;
add.f32 	%f416, %f414, %f415;
mov.b32 	%r107, %f416;
mov.u32 	%r108, 1;
shfl.sync.bfly.b32 	%r109|%p39, %r107, %r108, %r93, %r96;
mov.b32 	%f417, %r109;
add.f32 	%f81, %f416, %f417;
bar.sync 	0;
setp.ne.s32 	%p40, %r92, 0;
@%p40 bra 	$L__BB3_68;
shr.u32 	%r110, %r2, 3;
and.b32  	%r111, %r110, 536870908;
mov.u32 	%r112, _ZZ6k_postE4part;
add.s32 	%r113, %r112, %r111;
st.shared.f32 	[%r113], %f81;
$L__BB3_68:
bar.sync 	0;
shr.u32 	%r115, %r1, 5;
setp.ge.u32 	%p41, %r92, %r115;
mov.f32 	%f1414, 0f00000000;
@%p41 bra 	$L__BB3_70;
shl.b32 	%r117, %r2, 2;
and.b32  	%r118, %r117, 124;
mov.u32 	%r119, _ZZ6k_postE4part;
add.s32 	%r120, %r119, %r118;
ld.shared.f32 	%f1414, [%r120];
$L__BB3_70:
mov.b32 	%r121, %f1414;
mov.u32 	%r122, 31;
mov.u32 	%r123, 16;
mov.u32 	%r124, -1;
shfl.sync.bfly.b32 	%r125|%p42, %r121, %r123, %r122, %r124;
mov.b32 	%f419, %r125;
add.f32 	%f420, %f1414, %f419;
mov.b32 	%r126, %f420;
mov.u32 	%r127, 8;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r128|%p43, %r126, %r127, %r122, %r124;
mov.b32 	%f421, %r128;
add.f32 	%f422, %f420, %f421;
mov.b32 	%r129, %f422;
mov.u32 	%r130, 4;
shfl.sync.bfly.b32 	%r131|%p44, %r129, %r130, %r122, %r124;
mov.b32 	%f423, %r131;
add.f32 	%f424, %f422, %f423;
mov.b32 	%r132, %f424;
mov.u32 	%r133, 2;
shfl.sync.bfly.b32 	%r134|%p45, %r132, %r133, %r122, %r124;
mov.b32 	%f425, %r134;
add.f32 	%f426, %f424, %f425;
mov.b32 	%r135, %f426;
mov.u32 	%r136, 1;
shfl.sync.bfly.b32 	%r137|%p46, %r135, %r136, %r122, %r124;
mov.b32 	%f427, %r137;
add.f32 	%f84, %f426, %f427;
bar.sync 	0;
setp.ne.s32 	%p47, %r2, 0;
@%p47 bra 	$L__BB3_72;
ld.param.f64 	%fd16, [k_post_param_3];
cvt.f64.f32 	%fd3, %f84;
cvt.rn.f64.s32 	%fd4, %r88;
div.rn.f64 	%fd5, %fd3, %fd4;
add.f64 	%fd6, %fd5, %fd16;
sqrt.rn.f64 	%fd7, %fd6;
rcp.rn.f64 	%fd8, %fd7;
cvt.rn.f32.f64 	%f428, %fd8;
st.shared.f32 	[_ZZ6k_postE4part], %f428;
$L__BB3_72:
bar.sync 	0;
ld.shared.f32 	%f1415, [_ZZ6k_postE4part];
$L__BB3_73:
setp.eq.s64 	%p596, %rd71, 0;
@%p596 bra 	$L__BB3_138;
@%p1 bra 	$L__BB3_78;
mul.rn.f32 	%f429, %f34, %f1415;
cvta.to.global.u64 	%rd197, %rd71;
mul.wide.s32 	%rd198, %r2, 4;
add.s64 	%rd199, %rd197, %rd198;
ld.global.f32 	%f430, [%rd199];
mul.rn.f32 	%f431, %f429, %f430;
add.rn.f32 	%f1477, %f1477, %f431;
setp.eq.f32 	%p50, %f375, 0f3F800000;
@%p50 bra 	$L__BB3_77;
mul.rn.f32 	%f1477, %f1477, %f375;
$L__BB3_77:
st.global.f32 	[%rd4], %f1477;
$L__BB3_78:
@%p2 bra 	$L__BB3_82;
add.s32 	%r1428, %r1, %r2;
mul.rn.f32 	%f432, %f37, %f1415;
cvta.to.global.u64 	%rd207, %rd71;
mul.wide.s32 	%rd208, %r1428, 4;
add.s64 	%rd209, %rd207, %rd208;
ld.global.f32 	%f433, [%rd209];
mul.rn.f32 	%f434, %f432, %f433;
add.rn.f32 	%f1478, %f1478, %f434;
setp.eq.f32 	%p52, %f375, 0f3F800000;
@%p52 bra 	$L__BB3_81;
mul.rn.f32 	%f1478, %f1478, %f375;
$L__BB3_81:
st.global.f32 	[%rd5], %f1478;
")
    mut r = buf_str(b, "$L__BB3_82:
@%p3 bra 	$L__BB3_86;
mul.rn.f32 	%f435, %f40, %f1415;
cvta.to.global.u64 	%rd217, %rd71;
mul.wide.s32 	%rd218, %r4, 4;
add.s64 	%rd219, %rd217, %rd218;
ld.global.f32 	%f436, [%rd219];
mul.rn.f32 	%f437, %f435, %f436;
add.rn.f32 	%f1479, %f1479, %f437;
setp.eq.f32 	%p54, %f375, 0f3F800000;
@%p54 bra 	$L__BB3_85;
mul.rn.f32 	%f1479, %f1479, %f375;
$L__BB3_85:
st.global.f32 	[%rd6], %f1479;
$L__BB3_86:
@%p4 bra 	$L__BB3_90;
mul.rn.f32 	%f438, %f43, %f1415;
cvta.to.global.u64 	%rd227, %rd71;
mul.wide.s32 	%rd228, %r5, 4;
add.s64 	%rd229, %rd227, %rd228;
ld.global.f32 	%f439, [%rd229];
mul.rn.f32 	%f440, %f438, %f439;
add.rn.f32 	%f1480, %f1480, %f440;
setp.eq.f32 	%p56, %f375, 0f3F800000;
@%p56 bra 	$L__BB3_89;
mul.rn.f32 	%f1480, %f1480, %f375;
$L__BB3_89:
st.global.f32 	[%rd7], %f1480;
$L__BB3_90:
@%p5 bra 	$L__BB3_94;
mul.rn.f32 	%f441, %f46, %f1415;
cvta.to.global.u64 	%rd237, %rd71;
mul.wide.s32 	%rd238, %r6, 4;
add.s64 	%rd239, %rd237, %rd238;
ld.global.f32 	%f442, [%rd239];
mul.rn.f32 	%f443, %f441, %f442;
add.rn.f32 	%f1481, %f1481, %f443;
setp.eq.f32 	%p58, %f375, 0f3F800000;
@%p58 bra 	$L__BB3_93;
mul.rn.f32 	%f1481, %f1481, %f375;
$L__BB3_93:
st.global.f32 	[%rd8], %f1481;
$L__BB3_94:
@%p6 bra 	$L__BB3_98;
mul.rn.f32 	%f444, %f49, %f1415;
cvta.to.global.u64 	%rd247, %rd71;
mul.wide.s32 	%rd248, %r7, 4;
add.s64 	%rd249, %rd247, %rd248;
ld.global.f32 	%f445, [%rd249];
mul.rn.f32 	%f446, %f444, %f445;
add.rn.f32 	%f1482, %f1482, %f446;
setp.eq.f32 	%p60, %f375, 0f3F800000;
@%p60 bra 	$L__BB3_97;
mul.rn.f32 	%f1482, %f1482, %f375;
$L__BB3_97:
st.global.f32 	[%rd9], %f1482;
$L__BB3_98:
@%p7 bra 	$L__BB3_102;
mul.rn.f32 	%f447, %f52, %f1415;
cvta.to.global.u64 	%rd257, %rd71;
mul.wide.s32 	%rd258, %r8, 4;
add.s64 	%rd259, %rd257, %rd258;
ld.global.f32 	%f448, [%rd259];
mul.rn.f32 	%f449, %f447, %f448;
")
    mut r = buf_str(b, "add.rn.f32 	%f1483, %f1483, %f449;
setp.eq.f32 	%p62, %f375, 0f3F800000;
@%p62 bra 	$L__BB3_101;
mul.rn.f32 	%f1483, %f1483, %f375;
$L__BB3_101:
st.global.f32 	[%rd10], %f1483;
$L__BB3_102:
@%p8 bra 	$L__BB3_106;
mul.rn.f32 	%f450, %f55, %f1415;
cvta.to.global.u64 	%rd267, %rd71;
mul.wide.s32 	%rd268, %r9, 4;
add.s64 	%rd269, %rd267, %rd268;
ld.global.f32 	%f451, [%rd269];
mul.rn.f32 	%f452, %f450, %f451;
add.rn.f32 	%f1484, %f1484, %f452;
setp.eq.f32 	%p64, %f375, 0f3F800000;
@%p64 bra 	$L__BB3_105;
mul.rn.f32 	%f1484, %f1484, %f375;
$L__BB3_105:
st.global.f32 	[%rd11], %f1484;
$L__BB3_106:
@%p9 bra 	$L__BB3_110;
mul.rn.f32 	%f453, %f58, %f1415;
cvta.to.global.u64 	%rd277, %rd71;
mul.wide.s32 	%rd278, %r10, 4;
add.s64 	%rd279, %rd277, %rd278;
ld.global.f32 	%f454, [%rd279];
mul.rn.f32 	%f455, %f453, %f454;
add.rn.f32 	%f1485, %f1485, %f455;
setp.eq.f32 	%p66, %f375, 0f3F800000;
@%p66 bra 	$L__BB3_109;
mul.rn.f32 	%f1485, %f1485, %f375;
$L__BB3_109:
st.global.f32 	[%rd12], %f1485;
$L__BB3_110:
@%p10 bra 	$L__BB3_114;
add.s32 	%r1427, %r10, %r1;
mul.rn.f32 	%f456, %f61, %f1415;
cvta.to.global.u64 	%rd287, %rd71;
mul.wide.s32 	%rd288, %r1427, 4;
add.s64 	%rd289, %rd287, %rd288;
ld.global.f32 	%f457, [%rd289];
mul.rn.f32 	%f458, %f456, %f457;
add.rn.f32 	%f1486, %f1486, %f458;
setp.eq.f32 	%p68, %f375, 0f3F800000;
@%p68 bra 	$L__BB3_113;
mul.rn.f32 	%f1486, %f1486, %f375;
$L__BB3_113:
st.global.f32 	[%rd13], %f1486;
$L__BB3_114:
@%p11 bra 	$L__BB3_118;
mul.rn.f32 	%f459, %f64, %f1415;
cvta.to.global.u64 	%rd297, %rd71;
mul.wide.s32 	%rd298, %r12, 4;
add.s64 	%rd299, %rd297, %rd298;
ld.global.f32 	%f460, [%rd299];
mul.rn.f32 	%f461, %f459, %f460;
add.rn.f32 	%f1487, %f1487, %f461;
setp.eq.f32 	%p70, %f375, 0f3F800000;
@%p70 bra 	$L__BB3_117;
mul.rn.f32 	%f1487, %f1487, %f375;
$L__BB3_117:
st.global.f32 	[%rd14], %f1487;
$L__BB3_118:
")
    mut r = buf_str(b, "@%p12 bra 	$L__BB3_122;
mul.rn.f32 	%f462, %f67, %f1415;
cvta.to.global.u64 	%rd307, %rd71;
mul.wide.s32 	%rd308, %r13, 4;
add.s64 	%rd309, %rd307, %rd308;
ld.global.f32 	%f463, [%rd309];
mul.rn.f32 	%f464, %f462, %f463;
add.rn.f32 	%f1488, %f1488, %f464;
setp.eq.f32 	%p72, %f375, 0f3F800000;
@%p72 bra 	$L__BB3_121;
mul.rn.f32 	%f1488, %f1488, %f375;
$L__BB3_121:
st.global.f32 	[%rd15], %f1488;
$L__BB3_122:
@%p13 bra 	$L__BB3_126;
mul.rn.f32 	%f465, %f70, %f1415;
cvta.to.global.u64 	%rd317, %rd71;
mul.wide.s32 	%rd318, %r14, 4;
add.s64 	%rd319, %rd317, %rd318;
ld.global.f32 	%f466, [%rd319];
mul.rn.f32 	%f467, %f465, %f466;
add.rn.f32 	%f1489, %f1489, %f467;
setp.eq.f32 	%p74, %f375, 0f3F800000;
@%p74 bra 	$L__BB3_125;
mul.rn.f32 	%f1489, %f1489, %f375;
$L__BB3_125:
st.global.f32 	[%rd16], %f1489;
$L__BB3_126:
@%p14 bra 	$L__BB3_130;
mul.rn.f32 	%f468, %f73, %f1415;
cvta.to.global.u64 	%rd327, %rd71;
mul.wide.s32 	%rd328, %r15, 4;
add.s64 	%rd329, %rd327, %rd328;
ld.global.f32 	%f469, [%rd329];
mul.rn.f32 	%f470, %f468, %f469;
add.rn.f32 	%f1490, %f1490, %f470;
setp.eq.f32 	%p76, %f375, 0f3F800000;
@%p76 bra 	$L__BB3_129;
mul.rn.f32 	%f1490, %f1490, %f375;
$L__BB3_129:
st.global.f32 	[%rd17], %f1490;
$L__BB3_130:
@%p15 bra 	$L__BB3_134;
mul.rn.f32 	%f471, %f76, %f1415;
cvta.to.global.u64 	%rd337, %rd71;
mul.wide.s32 	%rd338, %r16, 4;
add.s64 	%rd339, %rd337, %rd338;
ld.global.f32 	%f472, [%rd339];
mul.rn.f32 	%f473, %f471, %f472;
add.rn.f32 	%f1491, %f1491, %f473;
setp.eq.f32 	%p78, %f375, 0f3F800000;
@%p78 bra 	$L__BB3_133;
mul.rn.f32 	%f1491, %f1491, %f375;
$L__BB3_133:
st.global.f32 	[%rd18], %f1491;
$L__BB3_134:
@%p16 bra 	$L__BB3_203;
mul.rn.f32 	%f474, %f79, %f1415;
cvta.to.global.u64 	%rd347, %rd71;
mul.wide.s32 	%rd348, %r17, 4;
add.s64 	%rd349, %rd347, %rd348;
ld.global.f32 	%f475, [%rd349];
mul.rn.f32 	%f476, %f474, %f475;
add.rn.f32 	%f1492, %f1492, %f476;
")
    mut r = buf_str(b, "setp.eq.f32 	%p80, %f375, 0f3F800000;
@%p80 bra 	$L__BB3_137;
mul.rn.f32 	%f1492, %f1492, %f375;
$L__BB3_137:
st.global.f32 	[%rd19], %f1492;
bra.uni 	$L__BB3_203;
$L__BB3_138:
setp.neu.f32 	%p81, %f375, 0f3F800000;
@%p81 bra 	$L__BB3_171;
bra.uni 	$L__BB3_139;
$L__BB3_171:
@%p1 bra 	$L__BB3_173;
add.rn.f32 	%f477, %f1477, %f34;
mul.rn.f32 	%f1477, %f477, %f375;
st.global.f32 	[%rd4], %f1477;
$L__BB3_173:
@%p2 bra 	$L__BB3_175;
add.rn.f32 	%f478, %f1478, %f37;
mul.rn.f32 	%f1478, %f478, %f375;
st.global.f32 	[%rd5], %f1478;
$L__BB3_175:
@%p3 bra 	$L__BB3_177;
add.rn.f32 	%f479, %f1479, %f40;
mul.rn.f32 	%f1479, %f479, %f375;
st.global.f32 	[%rd6], %f1479;
$L__BB3_177:
@%p4 bra 	$L__BB3_179;
add.rn.f32 	%f480, %f1480, %f43;
mul.rn.f32 	%f1480, %f480, %f375;
st.global.f32 	[%rd7], %f1480;
$L__BB3_179:
@%p5 bra 	$L__BB3_181;
add.rn.f32 	%f481, %f1481, %f46;
mul.rn.f32 	%f1481, %f481, %f375;
st.global.f32 	[%rd8], %f1481;
$L__BB3_181:
@%p6 bra 	$L__BB3_183;
add.rn.f32 	%f482, %f1482, %f49;
mul.rn.f32 	%f1482, %f482, %f375;
st.global.f32 	[%rd9], %f1482;
$L__BB3_183:
@%p7 bra 	$L__BB3_185;
add.rn.f32 	%f483, %f1483, %f52;
mul.rn.f32 	%f1483, %f483, %f375;
st.global.f32 	[%rd10], %f1483;
$L__BB3_185:
@%p8 bra 	$L__BB3_187;
add.rn.f32 	%f484, %f1484, %f55;
mul.rn.f32 	%f1484, %f484, %f375;
st.global.f32 	[%rd11], %f1484;
$L__BB3_187:
@%p9 bra 	$L__BB3_189;
add.rn.f32 	%f485, %f1485, %f58;
mul.rn.f32 	%f1485, %f485, %f375;
st.global.f32 	[%rd12], %f1485;
$L__BB3_189:
@%p10 bra 	$L__BB3_191;
add.rn.f32 	%f486, %f1486, %f61;
mul.rn.f32 	%f1486, %f486, %f375;
st.global.f32 	[%rd13], %f1486;
$L__BB3_191:
@%p11 bra 	$L__BB3_193;
add.rn.f32 	%f487, %f1487, %f64;
mul.rn.f32 	%f1487, %f487, %f375;
")
    mut r = buf_str(b, "st.global.f32 	[%rd14], %f1487;
$L__BB3_193:
@%p12 bra 	$L__BB3_195;
add.rn.f32 	%f488, %f1488, %f67;
mul.rn.f32 	%f1488, %f488, %f375;
st.global.f32 	[%rd15], %f1488;
$L__BB3_195:
@%p13 bra 	$L__BB3_197;
add.rn.f32 	%f489, %f1489, %f70;
mul.rn.f32 	%f1489, %f489, %f375;
st.global.f32 	[%rd16], %f1489;
$L__BB3_197:
@%p14 bra 	$L__BB3_199;
add.rn.f32 	%f490, %f1490, %f73;
mul.rn.f32 	%f1490, %f490, %f375;
st.global.f32 	[%rd17], %f1490;
$L__BB3_199:
@%p15 bra 	$L__BB3_201;
add.rn.f32 	%f491, %f1491, %f76;
mul.rn.f32 	%f1491, %f491, %f375;
st.global.f32 	[%rd18], %f1491;
$L__BB3_201:
@%p16 bra 	$L__BB3_203;
add.rn.f32 	%f492, %f1492, %f79;
mul.rn.f32 	%f1492, %f492, %f375;
st.global.f32 	[%rd19], %f1492;
bra.uni 	$L__BB3_203;
$L__BB3_139:
@%p1 bra 	$L__BB3_141;
add.rn.f32 	%f1477, %f1477, %f34;
st.global.f32 	[%rd4], %f1477;
$L__BB3_141:
@%p2 bra 	$L__BB3_143;
add.rn.f32 	%f1478, %f1478, %f37;
st.global.f32 	[%rd5], %f1478;
$L__BB3_143:
@%p3 bra 	$L__BB3_145;
add.rn.f32 	%f1479, %f1479, %f40;
st.global.f32 	[%rd6], %f1479;
$L__BB3_145:
@%p4 bra 	$L__BB3_147;
add.rn.f32 	%f1480, %f1480, %f43;
st.global.f32 	[%rd7], %f1480;
$L__BB3_147:
@%p5 bra 	$L__BB3_149;
add.rn.f32 	%f1481, %f1481, %f46;
st.global.f32 	[%rd8], %f1481;
$L__BB3_149:
@%p6 bra 	$L__BB3_151;
add.rn.f32 	%f1482, %f1482, %f49;
st.global.f32 	[%rd9], %f1482;
$L__BB3_151:
@%p7 bra 	$L__BB3_153;
add.rn.f32 	%f1483, %f1483, %f52;
st.global.f32 	[%rd10], %f1483;
$L__BB3_153:
@%p8 bra 	$L__BB3_155;
add.rn.f32 	%f1484, %f1484, %f55;
st.global.f32 	[%rd11], %f1484;
$L__BB3_155:
@%p9 bra 	$L__BB3_157;
add.rn.f32 	%f1485, %f1485, %f58;
st.global.f32 	[%rd12], %f1485;
$L__BB3_157:
")
    mut r = buf_str(b, "@%p10 bra 	$L__BB3_159;
add.rn.f32 	%f1486, %f1486, %f61;
st.global.f32 	[%rd13], %f1486;
$L__BB3_159:
@%p11 bra 	$L__BB3_161;
add.rn.f32 	%f1487, %f1487, %f64;
st.global.f32 	[%rd14], %f1487;
$L__BB3_161:
@%p12 bra 	$L__BB3_163;
add.rn.f32 	%f1488, %f1488, %f67;
st.global.f32 	[%rd15], %f1488;
$L__BB3_163:
@%p13 bra 	$L__BB3_165;
add.rn.f32 	%f1489, %f1489, %f70;
st.global.f32 	[%rd16], %f1489;
$L__BB3_165:
@%p14 bra 	$L__BB3_167;
add.rn.f32 	%f1490, %f1490, %f73;
st.global.f32 	[%rd17], %f1490;
$L__BB3_167:
@%p15 bra 	$L__BB3_169;
add.rn.f32 	%f1491, %f1491, %f76;
st.global.f32 	[%rd18], %f1491;
$L__BB3_169:
@%p16 bra 	$L__BB3_203;
add.rn.f32 	%f1492, %f1492, %f79;
st.global.f32 	[%rd19], %f1492;
$L__BB3_203:
ld.param.u32 	%r1413, [k_post_param_5];
setp.eq.s32 	%p114, %r1413, 0;
@%p114 bra 	$L__BB3_275;
fma.rn.f32 	%f493, %f1477, %f1477, 0f00000000;
fma.rn.f32 	%f494, %f1478, %f1478, %f493;
fma.rn.f32 	%f495, %f1479, %f1479, %f494;
fma.rn.f32 	%f496, %f1480, %f1480, %f495;
fma.rn.f32 	%f497, %f1481, %f1481, %f496;
fma.rn.f32 	%f498, %f1482, %f1482, %f497;
fma.rn.f32 	%f499, %f1483, %f1483, %f498;
fma.rn.f32 	%f500, %f1484, %f1484, %f499;
fma.rn.f32 	%f501, %f1485, %f1485, %f500;
fma.rn.f32 	%f502, %f1486, %f1486, %f501;
fma.rn.f32 	%f503, %f1487, %f1487, %f502;
fma.rn.f32 	%f504, %f1488, %f1488, %f503;
fma.rn.f32 	%f505, %f1489, %f1489, %f504;
fma.rn.f32 	%f506, %f1490, %f1490, %f505;
fma.rn.f32 	%f507, %f1491, %f1491, %f506;
fma.rn.f32 	%f508, %f1492, %f1492, %f507;
mov.b32 	%r279, %f508;
mov.u32 	%r280, 31;
mov.u32 	%r281, 16;
mov.u32 	%r282, -1;
shfl.sync.bfly.b32 	%r283|%p115, %r279, %r281, %r280, %r282;
mov.b32 	%f509, %r283;
add.f32 	%f510, %f508, %f509;
mov.b32 	%r284, %f510;
mov.u32 	%r285, 8;
shfl.sync.bfly.b32 	%r286|%p116, %r284, %r285, %r280, %r282;
mov.b32 	%f511, %r286;
add.f32 	%f512, %f510, %f511;
mov.b32 	%r287, %f512;
mov.u32 	%r288, 4;
shfl.sync.bfly.b32 	%r289|%p117, %r287, %r288, %r280, %r282;
mov.b32 	%f513, %r289;
add.f32 	%f514, %f512, %f513;
")
    mut r = buf_str(b, "mov.b32 	%r290, %f514;
mov.u32 	%r291, 2;
shfl.sync.bfly.b32 	%r292|%p118, %r290, %r291, %r280, %r282;
mov.b32 	%f515, %r292;
add.f32 	%f516, %f514, %f515;
mov.b32 	%r293, %f516;
mov.u32 	%r294, 1;
shfl.sync.bfly.b32 	%r295|%p119, %r293, %r294, %r280, %r282;
mov.b32 	%f517, %r295;
add.f32 	%f228, %f516, %f517;
bar.sync 	0;
and.b32  	%r296, %r2, 31;
setp.ne.s32 	%p120, %r296, 0;
@%p120 bra 	$L__BB3_206;
shr.u32 	%r297, %r2, 3;
and.b32  	%r298, %r297, 536870908;
mov.u32 	%r299, _ZZ6k_postE4part;
add.s32 	%r300, %r299, %r298;
st.shared.f32 	[%r300], %f228;
$L__BB3_206:
bar.sync 	0;
shr.u32 	%r303, %r1, 5;
setp.ge.u32 	%p121, %r296, %r303;
mov.f32 	%f1493, 0f00000000;
@%p121 bra 	$L__BB3_208;
shl.b32 	%r304, %r2, 2;
and.b32  	%r305, %r304, 124;
mov.u32 	%r306, _ZZ6k_postE4part;
add.s32 	%r307, %r306, %r305;
ld.shared.f32 	%f1493, [%r307];
$L__BB3_208:
mov.b32 	%r308, %f1493;
mov.u32 	%r309, 31;
mov.u32 	%r310, 16;
mov.u32 	%r311, -1;
shfl.sync.bfly.b32 	%r312|%p122, %r308, %r310, %r309, %r311;
mov.b32 	%f519, %r312;
add.f32 	%f520, %f1493, %f519;
mov.b32 	%r313, %f520;
mov.u32 	%r314, 8;
shfl.sync.bfly.b32 	%r315|%p123, %r313, %r314, %r309, %r311;
mov.b32 	%f521, %r315;
add.f32 	%f522, %f520, %f521;
mov.b32 	%r316, %f522;
mov.u32 	%r317, 4;
shfl.sync.bfly.b32 	%r318|%p124, %r316, %r317, %r309, %r311;
mov.b32 	%f523, %r318;
add.f32 	%f524, %f522, %f523;
mov.b32 	%r319, %f524;
mov.u32 	%r320, 2;
shfl.sync.bfly.b32 	%r321|%p125, %r319, %r320, %r309, %r311;
mov.b32 	%f525, %r321;
add.f32 	%f526, %f524, %f525;
mov.b32 	%r322, %f526;
mov.u32 	%r323, 1;
shfl.sync.bfly.b32 	%r324|%p126, %r322, %r323, %r309, %r311;
mov.b32 	%f527, %r324;
add.f32 	%f231, %f526, %f527;
bar.sync 	0;
setp.ne.s32 	%p127, %r2, 0;
@%p127 bra 	$L__BB3_210;
ld.param.f64 	%fd15, [k_post_param_7];
cvt.f64.f32 	%fd9, %f231;
cvt.rn.f64.s32 	%fd10, %r88;
")
    mut r = buf_str(b, "div.rn.f64 	%fd11, %fd9, %fd10;
add.f64 	%fd12, %fd11, %fd15;
sqrt.rn.f64 	%fd13, %fd12;
rcp.rn.f64 	%fd14, %fd13;
cvt.rn.f32.f64 	%f528, %fd14;
st.shared.f32 	[_ZZ6k_postE4part], %f528;
$L__BB3_210:
bar.sync 	0;
ld.shared.f32 	%f232, [_ZZ6k_postE4part];
setp.eq.s64 	%p128, %rd72, 0;
@%p128 bra 	$L__BB3_243;
@%p1 bra 	$L__BB3_213;
mul.rn.f32 	%f529, %f1477, %f232;
cvta.to.global.u64 	%rd581, %rd72;
mul.wide.s32 	%rd582, %r2, 4;
add.s64 	%rd583, %rd581, %rd582;
ld.global.f32 	%f530, [%rd583];
mul.rn.f32 	%f1477, %f529, %f530;
$L__BB3_213:
@%p2 bra 	$L__BB3_215;
add.s32 	%r1415, %r1, %r2;
mul.rn.f32 	%f531, %f1478, %f232;
cvta.to.global.u64 	%rd584, %rd72;
mul.wide.s32 	%rd585, %r1415, 4;
add.s64 	%rd586, %rd584, %rd585;
ld.global.f32 	%f532, [%rd586];
mul.rn.f32 	%f1478, %f531, %f532;
$L__BB3_215:
@%p3 bra 	$L__BB3_217;
mul.rn.f32 	%f533, %f1479, %f232;
cvta.to.global.u64 	%rd587, %rd72;
mul.wide.s32 	%rd588, %r4, 4;
add.s64 	%rd589, %rd587, %rd588;
ld.global.f32 	%f534, [%rd589];
mul.rn.f32 	%f1479, %f533, %f534;
$L__BB3_217:
@%p4 bra 	$L__BB3_219;
mul.rn.f32 	%f535, %f1480, %f232;
cvta.to.global.u64 	%rd590, %rd72;
mul.wide.s32 	%rd591, %r5, 4;
add.s64 	%rd592, %rd590, %rd591;
ld.global.f32 	%f536, [%rd592];
mul.rn.f32 	%f1480, %f535, %f536;
$L__BB3_219:
@%p5 bra 	$L__BB3_221;
mul.rn.f32 	%f537, %f1481, %f232;
cvta.to.global.u64 	%rd593, %rd72;
mul.wide.s32 	%rd594, %r6, 4;
add.s64 	%rd595, %rd593, %rd594;
ld.global.f32 	%f538, [%rd595];
mul.rn.f32 	%f1481, %f537, %f538;
$L__BB3_221:
@%p6 bra 	$L__BB3_223;
mul.rn.f32 	%f539, %f1482, %f232;
cvta.to.global.u64 	%rd596, %rd72;
mul.wide.s32 	%rd597, %r7, 4;
add.s64 	%rd598, %rd596, %rd597;
ld.global.f32 	%f540, [%rd598];
mul.rn.f32 	%f1482, %f539, %f540;
$L__BB3_223:
@%p7 bra 	$L__BB3_225;
mul.rn.f32 	%f541, %f1483, %f232;
cvta.to.global.u64 	%rd599, %rd72;
mul.wide.s32 	%rd600, %r8, 4;
")
    mut r = buf_str(b, "add.s64 	%rd601, %rd599, %rd600;
ld.global.f32 	%f542, [%rd601];
mul.rn.f32 	%f1483, %f541, %f542;
$L__BB3_225:
@%p8 bra 	$L__BB3_227;
mul.rn.f32 	%f543, %f1484, %f232;
cvta.to.global.u64 	%rd602, %rd72;
mul.wide.s32 	%rd603, %r9, 4;
add.s64 	%rd604, %rd602, %rd603;
ld.global.f32 	%f544, [%rd604];
mul.rn.f32 	%f1484, %f543, %f544;
$L__BB3_227:
@%p9 bra 	$L__BB3_229;
mul.rn.f32 	%f545, %f1485, %f232;
cvta.to.global.u64 	%rd605, %rd72;
mul.wide.s32 	%rd606, %r10, 4;
add.s64 	%rd607, %rd605, %rd606;
ld.global.f32 	%f546, [%rd607];
mul.rn.f32 	%f1485, %f545, %f546;
$L__BB3_229:
@%p10 bra 	$L__BB3_231;
add.s32 	%r1414, %r10, %r1;
mul.rn.f32 	%f547, %f1486, %f232;
cvta.to.global.u64 	%rd608, %rd72;
mul.wide.s32 	%rd609, %r1414, 4;
add.s64 	%rd610, %rd608, %rd609;
ld.global.f32 	%f548, [%rd610];
mul.rn.f32 	%f1486, %f547, %f548;
$L__BB3_231:
@%p11 bra 	$L__BB3_233;
mul.rn.f32 	%f549, %f1487, %f232;
cvta.to.global.u64 	%rd611, %rd72;
mul.wide.s32 	%rd612, %r12, 4;
add.s64 	%rd613, %rd611, %rd612;
ld.global.f32 	%f550, [%rd613];
mul.rn.f32 	%f1487, %f549, %f550;
$L__BB3_233:
@%p12 bra 	$L__BB3_235;
mul.rn.f32 	%f551, %f1488, %f232;
cvta.to.global.u64 	%rd614, %rd72;
mul.wide.s32 	%rd615, %r13, 4;
add.s64 	%rd616, %rd614, %rd615;
ld.global.f32 	%f552, [%rd616];
mul.rn.f32 	%f1488, %f551, %f552;
$L__BB3_235:
@%p13 bra 	$L__BB3_237;
mul.rn.f32 	%f553, %f1489, %f232;
cvta.to.global.u64 	%rd617, %rd72;
mul.wide.s32 	%rd618, %r14, 4;
add.s64 	%rd619, %rd617, %rd618;
ld.global.f32 	%f554, [%rd619];
mul.rn.f32 	%f1489, %f553, %f554;
$L__BB3_237:
@%p14 bra 	$L__BB3_239;
mul.rn.f32 	%f555, %f1490, %f232;
cvta.to.global.u64 	%rd620, %rd72;
mul.wide.s32 	%rd621, %r15, 4;
add.s64 	%rd622, %rd620, %rd621;
ld.global.f32 	%f556, [%rd622];
mul.rn.f32 	%f1490, %f555, %f556;
$L__BB3_239:
@%p15 bra 	$L__BB3_241;
mul.rn.f32 	%f557, %f1491, %f232;
cvta.to.global.u64 	%rd623, %rd72;
")
    mut r = buf_str(b, "mul.wide.s32 	%rd624, %r16, 4;
add.s64 	%rd625, %rd623, %rd624;
ld.global.f32 	%f558, [%rd625];
mul.rn.f32 	%f1491, %f557, %f558;
$L__BB3_241:
@%p16 bra 	$L__BB3_275;
mul.rn.f32 	%f559, %f1492, %f232;
cvta.to.global.u64 	%rd626, %rd72;
mul.wide.s32 	%rd627, %r17, 4;
add.s64 	%rd628, %rd626, %rd627;
ld.global.f32 	%f560, [%rd628];
mul.rn.f32 	%f1492, %f559, %f560;
bra.uni 	$L__BB3_275;
$L__BB3_243:
@%p1 bra 	$L__BB3_245;
mul.rn.f32 	%f1477, %f1477, %f232;
$L__BB3_245:
@%p2 bra 	$L__BB3_247;
mul.rn.f32 	%f1478, %f1478, %f232;
$L__BB3_247:
@%p3 bra 	$L__BB3_249;
mul.rn.f32 	%f1479, %f1479, %f232;
$L__BB3_249:
@%p4 bra 	$L__BB3_251;
mul.rn.f32 	%f1480, %f1480, %f232;
$L__BB3_251:
@%p5 bra 	$L__BB3_253;
mul.rn.f32 	%f1481, %f1481, %f232;
$L__BB3_253:
@%p6 bra 	$L__BB3_255;
mul.rn.f32 	%f1482, %f1482, %f232;
$L__BB3_255:
@%p7 bra 	$L__BB3_257;
mul.rn.f32 	%f1483, %f1483, %f232;
$L__BB3_257:
@%p8 bra 	$L__BB3_259;
mul.rn.f32 	%f1484, %f1484, %f232;
$L__BB3_259:
@%p9 bra 	$L__BB3_261;
mul.rn.f32 	%f1485, %f1485, %f232;
$L__BB3_261:
@%p10 bra 	$L__BB3_263;
mul.rn.f32 	%f1486, %f1486, %f232;
$L__BB3_263:
@%p11 bra 	$L__BB3_265;
mul.rn.f32 	%f1487, %f1487, %f232;
$L__BB3_265:
@%p12 bra 	$L__BB3_267;
mul.rn.f32 	%f1488, %f1488, %f232;
$L__BB3_267:
@%p13 bra 	$L__BB3_269;
mul.rn.f32 	%f1489, %f1489, %f232;
$L__BB3_269:
@%p14 bra 	$L__BB3_271;
mul.rn.f32 	%f1490, %f1490, %f232;
$L__BB3_271:
@%p15 bra 	$L__BB3_273;
mul.rn.f32 	%f1491, %f1491, %f232;
$L__BB3_273:
@%p16 bra 	$L__BB3_275;
mul.rn.f32 	%f1492, %f1492, %f232;
$L__BB3_275:
setp.eq.s64 	%p161, %rd73, 0;
@%p161 bra 	$L__BB3_308;
")
    mut r = buf_str(b, "@%p1 bra 	$L__BB3_278;
cvta.to.global.u64 	%rd633, %rd73;
add.s64 	%rd635, %rd633, %rd81;
st.global.f32 	[%rd635], %f1477;
$L__BB3_278:
@%p2 bra 	$L__BB3_280;
cvta.to.global.u64 	%rd640, %rd73;
add.s64 	%rd642, %rd640, %rd84;
st.global.f32 	[%rd642], %f1478;
$L__BB3_280:
@%p3 bra 	$L__BB3_282;
cvta.to.global.u64 	%rd647, %rd73;
add.s64 	%rd649, %rd647, %rd87;
st.global.f32 	[%rd649], %f1479;
$L__BB3_282:
@%p4 bra 	$L__BB3_284;
cvta.to.global.u64 	%rd654, %rd73;
add.s64 	%rd656, %rd654, %rd90;
st.global.f32 	[%rd656], %f1480;
$L__BB3_284:
@%p5 bra 	$L__BB3_286;
cvta.to.global.u64 	%rd661, %rd73;
add.s64 	%rd663, %rd661, %rd93;
st.global.f32 	[%rd663], %f1481;
$L__BB3_286:
@%p6 bra 	$L__BB3_288;
cvta.to.global.u64 	%rd668, %rd73;
add.s64 	%rd670, %rd668, %rd96;
st.global.f32 	[%rd670], %f1482;
$L__BB3_288:
@%p7 bra 	$L__BB3_290;
cvta.to.global.u64 	%rd675, %rd73;
add.s64 	%rd677, %rd675, %rd99;
st.global.f32 	[%rd677], %f1483;
$L__BB3_290:
@%p8 bra 	$L__BB3_292;
cvta.to.global.u64 	%rd682, %rd73;
add.s64 	%rd684, %rd682, %rd102;
st.global.f32 	[%rd684], %f1484;
$L__BB3_292:
@%p9 bra 	$L__BB3_294;
cvta.to.global.u64 	%rd689, %rd73;
add.s64 	%rd691, %rd689, %rd105;
st.global.f32 	[%rd691], %f1485;
$L__BB3_294:
@%p10 bra 	$L__BB3_296;
cvta.to.global.u64 	%rd696, %rd73;
add.s64 	%rd698, %rd696, %rd108;
st.global.f32 	[%rd698], %f1486;
$L__BB3_296:
@%p11 bra 	$L__BB3_298;
cvta.to.global.u64 	%rd703, %rd73;
add.s64 	%rd705, %rd703, %rd111;
st.global.f32 	[%rd705], %f1487;
$L__BB3_298:
@%p12 bra 	$L__BB3_300;
cvta.to.global.u64 	%rd710, %rd73;
add.s64 	%rd712, %rd710, %rd114;
st.global.f32 	[%rd712], %f1488;
$L__BB3_300:
@%p13 bra 	$L__BB3_302;
cvta.to.global.u64 	%rd717, %rd73;
add.s64 	%rd719, %rd717, %rd117;
st.global.f32 	[%rd719], %f1489;
")
    mut r = buf_str(b, "$L__BB3_302:
@%p14 bra 	$L__BB3_304;
cvta.to.global.u64 	%rd724, %rd73;
add.s64 	%rd726, %rd724, %rd120;
st.global.f32 	[%rd726], %f1490;
$L__BB3_304:
@%p15 bra 	$L__BB3_306;
cvta.to.global.u64 	%rd731, %rd73;
add.s64 	%rd733, %rd731, %rd123;
st.global.f32 	[%rd733], %f1491;
$L__BB3_306:
@%p16 bra 	$L__BB3_308;
cvta.to.global.u64 	%rd738, %rd73;
add.s64 	%rd740, %rd738, %rd126;
st.global.f32 	[%rd740], %f1492;
$L__BB3_308:
ld.param.u32 	%r1416, [k_post_param_9];
setp.eq.s32 	%p178, %r1416, 1;
@%p178 bra 	$L__BB3_486;
ld.param.u32 	%r1417, [k_post_param_9];
setp.ne.s32 	%p179, %r1417, 2;
@%p179 bra 	$L__BB3_566;
setp.lt.s32 	%p180, %r88, 1;
shr.u32 	%r341, %r2, 3;
and.b32  	%r342, %r341, 536870908;
mov.u32 	%r343, _ZZ6k_postE3red;
add.s32 	%r18, %r343, %r342;
and.b32  	%r344, %r341, 536870880;
add.s32 	%r19, %r343, %r344;
@%p180 bra 	$L__BB3_321;
abs.f32 	%f561, %f1477;
mov.b32 	%r345, %f561;
mov.u32 	%r346, 31;
mov.u32 	%r347, 16;
mov.u32 	%r348, -1;
shfl.sync.bfly.b32 	%r349|%p181, %r345, %r347, %r346, %r348;
mov.b32 	%f562, %r349;
max.f32 	%f563, %f561, %f562;
mov.b32 	%r350, %f563;
mov.u32 	%r351, 8;
shfl.sync.bfly.b32 	%r352|%p182, %r350, %r351, %r346, %r348;
mov.b32 	%f564, %r352;
max.f32 	%f565, %f563, %f564;
mov.b32 	%r353, %f565;
mov.u32 	%r354, 4;
shfl.sync.bfly.b32 	%r355|%p183, %r353, %r354, %r346, %r348;
mov.b32 	%f566, %r355;
max.f32 	%f567, %f565, %f566;
mov.b32 	%r356, %f567;
mov.u32 	%r357, 2;
shfl.sync.bfly.b32 	%r358|%p184, %r356, %r357, %r346, %r348;
mov.b32 	%f568, %r358;
max.f32 	%f569, %f567, %f568;
mov.b32 	%r359, %f569;
mov.u32 	%r360, 1;
shfl.sync.bfly.b32 	%r361|%p185, %r359, %r360, %r346, %r348;
mov.b32 	%f570, %r361;
max.f32 	%f311, %f569, %f570;
bar.sync 	0;
and.b32  	%r362, %r2, 31;
setp.ne.s32 	%p186, %r362, 0;
@%p186 bra 	$L__BB3_313;
st.shared.f32 	[%r18], %f311;
$L__BB3_313:
")
    mut r = buf_str(b, "bar.sync 	0;
ld.shared.f32 	%f571, [%r19];
mov.u32 	%r1429, 0;
max.f32 	%f572, %f311, %f571;
ld.shared.f32 	%f573, [%r19+4];
max.f32 	%f574, %f572, %f573;
ld.shared.f32 	%f575, [%r19+8];
max.f32 	%f576, %f574, %f575;
ld.shared.f32 	%f577, [%r19+12];
max.f32 	%f578, %f576, %f577;
ld.shared.f32 	%f579, [%r19+16];
max.f32 	%f580, %f578, %f579;
ld.shared.f32 	%f581, [%r19+20];
max.f32 	%f582, %f580, %f581;
ld.shared.f32 	%f583, [%r19+24];
max.f32 	%f584, %f582, %f583;
ld.shared.f32 	%f585, [%r19+28];
max.f32 	%f586, %f584, %f585;
mov.f32 	%f587, 0f42FE0000;
div.rn.f32 	%f312, %f586, %f587;
setp.eq.f32 	%p187, %f312, 0f00000000;
@%p187 bra 	$L__BB3_315;
div.rn.f32 	%f588, %f1477, %f312;
cvt.rni.f32.f32 	%f589, %f588;
mov.f32 	%f590, 0fC2FE0000;
max.f32 	%f591, %f589, %f590;
min.f32 	%f593, %f591, %f587;
cvt.rzi.s32.f32 	%r1429, %f593;
$L__BB3_315:
mov.u32 	%r1420, %ctaid.x;
shr.u32 	%r365, %r88, 8;
mov.u32 	%r366, 8;
mul.wide.u32 	%rd741, %r365, %r1420;
shr.s32 	%r367, %r2, 8;
cvt.s64.s32 	%rd742, %r367;
add.s64 	%rd743, %rd741, %rd742;
mul.lo.s64 	%rd21, %rd743, 304;
and.b32  	%r368, %r2, 255;
cvt.u64.u32 	%rd22, %r368;
add.s64 	%rd744, %rd21, %rd22;
add.s64 	%rd745, %rd1, %rd744;
st.global.u8 	[%rd745], %r1429;
mov.u32 	%r369, 31;
mov.u32 	%r370, 1;
mov.u32 	%r371, -1;
shfl.sync.bfly.b32 	%r372|%p188, %r1429, %r370, %r369, %r371;
add.s32 	%r373, %r372, %r1429;
mov.u32 	%r374, 2;
shfl.sync.bfly.b32 	%r375|%p189, %r373, %r374, %r369, %r371;
add.s32 	%r376, %r373, %r375;
mov.u32 	%r377, 4;
shfl.sync.bfly.b32 	%r378|%p190, %r376, %r377, %r369, %r371;
add.s32 	%r379, %r376, %r378;
shfl.sync.bfly.b32 	%r380|%p191, %r379, %r366, %r369, %r371;
add.s32 	%r22, %r379, %r380;
and.b32  	%r381, %r2, 15;
setp.ne.s32 	%p192, %r381, 0;
@%p192 bra 	$L__BB3_317;
cvt.u32.u64 	%r382, %rd22;
add.s64 	%rd746, %rd1, %rd21;
shr.u32 	%r383, %r382, 4;
mul.wide.u32 	%rd747, %r383, 2;
add.s64 	%rd748, %rd746, %rd747;
st.global.u16 	[%rd748+256], %r22;
")
    mut r = buf_str(b, "$L__BB3_317:
cvt.u32.u64 	%r384, %rd22;
setp.ne.s32 	%p193, %r384, 0;
@%p193 bra 	$L__BB3_319;
add.s64 	%rd749, %rd1, %rd21;
st.global.f32 	[%rd749+288], %f312;
$L__BB3_319:
setp.gt.u32 	%p194, %r384, 2;
@%p194 bra 	$L__BB3_321;
add.s64 	%rd750, %rd1, %rd21;
shl.b64 	%rd751, %rd22, 2;
add.s64 	%rd752, %rd750, %rd751;
mov.u32 	%r386, 0;
st.global.u32 	[%rd752+292], %r386;
$L__BB3_321:
setp.ge.s32 	%p195, %r1, %r88;
@%p195 bra 	$L__BB3_332;
abs.f32 	%f594, %f1478;
mov.b32 	%r388, %f594;
mov.u32 	%r389, 31;
mov.u32 	%r390, 16;
mov.u32 	%r391, -1;
shfl.sync.bfly.b32 	%r392|%p196, %r388, %r390, %r389, %r391;
mov.b32 	%f595, %r392;
max.f32 	%f596, %f594, %f595;
mov.b32 	%r393, %f596;
mov.u32 	%r394, 8;
shfl.sync.bfly.b32 	%r395|%p197, %r393, %r394, %r389, %r391;
mov.b32 	%f597, %r395;
max.f32 	%f598, %f596, %f597;
mov.b32 	%r396, %f598;
mov.u32 	%r397, 4;
shfl.sync.bfly.b32 	%r398|%p198, %r396, %r397, %r389, %r391;
mov.b32 	%f599, %r398;
max.f32 	%f600, %f598, %f599;
mov.b32 	%r399, %f600;
mov.u32 	%r400, 2;
shfl.sync.bfly.b32 	%r401|%p199, %r399, %r400, %r389, %r391;
mov.b32 	%f601, %r401;
max.f32 	%f602, %f600, %f601;
mov.b32 	%r402, %f602;
mov.u32 	%r403, 1;
shfl.sync.bfly.b32 	%r404|%p200, %r402, %r403, %r389, %r391;
mov.b32 	%f603, %r404;
max.f32 	%f313, %f602, %f603;
bar.sync 	0;
and.b32  	%r405, %r2, 31;
setp.ne.s32 	%p201, %r405, 0;
@%p201 bra 	$L__BB3_324;
st.shared.f32 	[%r18], %f313;
$L__BB3_324:
bar.sync 	0;
ld.shared.f32 	%f604, [%r19];
mov.u32 	%r1430, 0;
max.f32 	%f605, %f313, %f604;
ld.shared.f32 	%f606, [%r19+4];
max.f32 	%f607, %f605, %f606;
ld.shared.f32 	%f608, [%r19+8];
max.f32 	%f609, %f607, %f608;
ld.shared.f32 	%f610, [%r19+12];
max.f32 	%f611, %f609, %f610;
ld.shared.f32 	%f612, [%r19+16];
max.f32 	%f613, %f611, %f612;
ld.shared.f32 	%f614, [%r19+20];
")
    mut r = buf_str(b, "max.f32 	%f615, %f613, %f614;
ld.shared.f32 	%f616, [%r19+24];
max.f32 	%f617, %f615, %f616;
ld.shared.f32 	%f618, [%r19+28];
max.f32 	%f619, %f617, %f618;
mov.f32 	%f620, 0f42FE0000;
div.rn.f32 	%f314, %f619, %f620;
setp.eq.f32 	%p202, %f314, 0f00000000;
@%p202 bra 	$L__BB3_326;
div.rn.f32 	%f621, %f1478, %f314;
cvt.rni.f32.f32 	%f622, %f621;
mov.f32 	%f623, 0fC2FE0000;
max.f32 	%f624, %f622, %f623;
min.f32 	%f626, %f624, %f620;
cvt.rzi.s32.f32 	%r1430, %f626;
$L__BB3_326:
add.s32 	%r1419, %r1, %r2;
shr.s32 	%r408, %r88, 8;
mov.u32 	%r409, 8;
cvt.s64.s32 	%rd754, %r408;
mul.lo.s64 	%rd755, %rd754, %rd78;
shr.s32 	%r410, %r1419, 8;
cvt.s64.s32 	%rd756, %r410;
add.s64 	%rd757, %rd755, %rd756;
mul.lo.s64 	%rd23, %rd757, 304;
and.b32  	%r411, %r2, 255;
cvt.u64.u32 	%rd24, %r411;
add.s64 	%rd758, %rd23, %rd24;
add.s64 	%rd759, %rd1, %rd758;
st.global.u8 	[%rd759], %r1430;
mov.u32 	%r412, 31;
mov.u32 	%r413, 1;
mov.u32 	%r414, -1;
shfl.sync.bfly.b32 	%r415|%p203, %r1430, %r413, %r412, %r414;
add.s32 	%r416, %r415, %r1430;
mov.u32 	%r417, 2;
shfl.sync.bfly.b32 	%r418|%p204, %r416, %r417, %r412, %r414;
add.s32 	%r419, %r416, %r418;
mov.u32 	%r420, 4;
shfl.sync.bfly.b32 	%r421|%p205, %r419, %r420, %r412, %r414;
add.s32 	%r422, %r419, %r421;
shfl.sync.bfly.b32 	%r423|%p206, %r422, %r409, %r412, %r414;
add.s32 	%r25, %r422, %r423;
and.b32  	%r424, %r2, 15;
setp.ne.s32 	%p207, %r424, 0;
@%p207 bra 	$L__BB3_328;
cvt.u32.u64 	%r425, %rd24;
add.s64 	%rd760, %rd1, %rd23;
shr.u32 	%r426, %r425, 4;
mul.wide.u32 	%rd761, %r426, 2;
add.s64 	%rd762, %rd760, %rd761;
st.global.u16 	[%rd762+256], %r25;
$L__BB3_328:
cvt.u32.u64 	%r427, %rd24;
setp.ne.s32 	%p208, %r427, 0;
@%p208 bra 	$L__BB3_330;
add.s64 	%rd763, %rd1, %rd23;
st.global.f32 	[%rd763+288], %f314;
$L__BB3_330:
setp.gt.u32 	%p209, %r427, 2;
@%p209 bra 	$L__BB3_332;
add.s64 	%rd764, %rd1, %rd23;
shl.b64 	%rd765, %rd24, 2;
add.s64 	%rd766, %rd764, %rd765;
")
    mut r = buf_str(b, "mov.u32 	%r429, 0;
st.global.u32 	[%rd766+292], %r429;
$L__BB3_332:
shl.b32 	%r431, %r1, 1;
setp.ge.s32 	%p210, %r431, %r88;
@%p210 bra 	$L__BB3_343;
abs.f32 	%f627, %f1479;
mov.b32 	%r432, %f627;
mov.u32 	%r433, 31;
mov.u32 	%r434, 16;
mov.u32 	%r435, -1;
shfl.sync.bfly.b32 	%r436|%p211, %r432, %r434, %r433, %r435;
mov.b32 	%f628, %r436;
max.f32 	%f629, %f627, %f628;
mov.b32 	%r437, %f629;
mov.u32 	%r438, 8;
shfl.sync.bfly.b32 	%r439|%p212, %r437, %r438, %r433, %r435;
mov.b32 	%f630, %r439;
max.f32 	%f631, %f629, %f630;
mov.b32 	%r440, %f631;
mov.u32 	%r441, 4;
shfl.sync.bfly.b32 	%r442|%p213, %r440, %r441, %r433, %r435;
mov.b32 	%f632, %r442;
max.f32 	%f633, %f631, %f632;
mov.b32 	%r443, %f633;
mov.u32 	%r444, 2;
shfl.sync.bfly.b32 	%r445|%p214, %r443, %r444, %r433, %r435;
mov.b32 	%f634, %r445;
max.f32 	%f635, %f633, %f634;
mov.b32 	%r446, %f635;
mov.u32 	%r447, 1;
shfl.sync.bfly.b32 	%r448|%p215, %r446, %r447, %r433, %r435;
mov.b32 	%f636, %r448;
max.f32 	%f315, %f635, %f636;
bar.sync 	0;
and.b32  	%r449, %r2, 31;
setp.ne.s32 	%p216, %r449, 0;
@%p216 bra 	$L__BB3_335;
st.shared.f32 	[%r18], %f315;
$L__BB3_335:
bar.sync 	0;
ld.shared.f32 	%f637, [%r19];
mov.u32 	%r1431, 0;
max.f32 	%f638, %f315, %f637;
ld.shared.f32 	%f639, [%r19+4];
max.f32 	%f640, %f638, %f639;
ld.shared.f32 	%f641, [%r19+8];
max.f32 	%f642, %f640, %f641;
ld.shared.f32 	%f643, [%r19+12];
max.f32 	%f644, %f642, %f643;
ld.shared.f32 	%f645, [%r19+16];
max.f32 	%f646, %f644, %f645;
ld.shared.f32 	%f647, [%r19+20];
max.f32 	%f648, %f646, %f647;
ld.shared.f32 	%f649, [%r19+24];
max.f32 	%f650, %f648, %f649;
ld.shared.f32 	%f651, [%r19+28];
max.f32 	%f652, %f650, %f651;
mov.f32 	%f653, 0f42FE0000;
div.rn.f32 	%f316, %f652, %f653;
setp.eq.f32 	%p217, %f316, 0f00000000;
@%p217 bra 	$L__BB3_337;
div.rn.f32 	%f654, %f1479, %f316;
cvt.rni.f32.f32 	%f655, %f654;
")
    mut r = buf_str(b, "mov.f32 	%f656, 0fC2FE0000;
max.f32 	%f657, %f655, %f656;
min.f32 	%f659, %f657, %f653;
cvt.rzi.s32.f32 	%r1431, %f659;
$L__BB3_337:
shr.s32 	%r452, %r88, 8;
mov.u32 	%r453, 8;
cvt.s64.s32 	%rd768, %r452;
mul.lo.s64 	%rd769, %rd768, %rd78;
shr.s32 	%r454, %r4, 8;
cvt.s64.s32 	%rd770, %r454;
add.s64 	%rd771, %rd769, %rd770;
mul.lo.s64 	%rd25, %rd771, 304;
and.b32  	%r455, %r2, 255;
cvt.u64.u32 	%rd26, %r455;
add.s64 	%rd772, %rd25, %rd26;
add.s64 	%rd773, %rd1, %rd772;
st.global.u8 	[%rd773], %r1431;
mov.u32 	%r456, 31;
mov.u32 	%r457, 1;
mov.u32 	%r458, -1;
shfl.sync.bfly.b32 	%r459|%p218, %r1431, %r457, %r456, %r458;
add.s32 	%r460, %r459, %r1431;
mov.u32 	%r461, 2;
shfl.sync.bfly.b32 	%r462|%p219, %r460, %r461, %r456, %r458;
add.s32 	%r463, %r460, %r462;
mov.u32 	%r464, 4;
shfl.sync.bfly.b32 	%r465|%p220, %r463, %r464, %r456, %r458;
add.s32 	%r466, %r463, %r465;
shfl.sync.bfly.b32 	%r467|%p221, %r466, %r453, %r456, %r458;
add.s32 	%r28, %r466, %r467;
and.b32  	%r468, %r2, 15;
setp.ne.s32 	%p222, %r468, 0;
@%p222 bra 	$L__BB3_339;
cvt.u32.u64 	%r469, %rd26;
add.s64 	%rd774, %rd1, %rd25;
shr.u32 	%r470, %r469, 4;
mul.wide.u32 	%rd775, %r470, 2;
add.s64 	%rd776, %rd774, %rd775;
st.global.u16 	[%rd776+256], %r28;
$L__BB3_339:
cvt.u32.u64 	%r471, %rd26;
setp.ne.s32 	%p223, %r471, 0;
@%p223 bra 	$L__BB3_341;
add.s64 	%rd777, %rd1, %rd25;
st.global.f32 	[%rd777+288], %f316;
$L__BB3_341:
setp.gt.u32 	%p224, %r471, 2;
@%p224 bra 	$L__BB3_343;
add.s64 	%rd778, %rd1, %rd25;
shl.b64 	%rd779, %rd26, 2;
add.s64 	%rd780, %rd778, %rd779;
mov.u32 	%r473, 0;
st.global.u32 	[%rd780+292], %r473;
$L__BB3_343:
mul.lo.s32 	%r475, %r1, 3;
setp.ge.s32 	%p225, %r475, %r88;
@%p225 bra 	$L__BB3_354;
abs.f32 	%f660, %f1480;
mov.b32 	%r476, %f660;
mov.u32 	%r477, 31;
mov.u32 	%r478, 16;
mov.u32 	%r479, -1;
shfl.sync.bfly.b32 	%r480|%p226, %r476, %r478, %r477, %r479;
")
    mut r = buf_str(b, "mov.b32 	%f661, %r480;
max.f32 	%f662, %f660, %f661;
mov.b32 	%r481, %f662;
mov.u32 	%r482, 8;
shfl.sync.bfly.b32 	%r483|%p227, %r481, %r482, %r477, %r479;
mov.b32 	%f663, %r483;
max.f32 	%f664, %f662, %f663;
mov.b32 	%r484, %f664;
mov.u32 	%r485, 4;
shfl.sync.bfly.b32 	%r486|%p228, %r484, %r485, %r477, %r479;
mov.b32 	%f665, %r486;
max.f32 	%f666, %f664, %f665;
mov.b32 	%r487, %f666;
mov.u32 	%r488, 2;
shfl.sync.bfly.b32 	%r489|%p229, %r487, %r488, %r477, %r479;
mov.b32 	%f667, %r489;
max.f32 	%f668, %f666, %f667;
mov.b32 	%r490, %f668;
mov.u32 	%r491, 1;
shfl.sync.bfly.b32 	%r492|%p230, %r490, %r491, %r477, %r479;
mov.b32 	%f669, %r492;
max.f32 	%f317, %f668, %f669;
bar.sync 	0;
and.b32  	%r493, %r2, 31;
setp.ne.s32 	%p231, %r493, 0;
@%p231 bra 	$L__BB3_346;
st.shared.f32 	[%r18], %f317;
$L__BB3_346:
bar.sync 	0;
ld.shared.f32 	%f670, [%r19];
mov.u32 	%r1432, 0;
max.f32 	%f671, %f317, %f670;
ld.shared.f32 	%f672, [%r19+4];
max.f32 	%f673, %f671, %f672;
ld.shared.f32 	%f674, [%r19+8];
max.f32 	%f675, %f673, %f674;
ld.shared.f32 	%f676, [%r19+12];
max.f32 	%f677, %f675, %f676;
ld.shared.f32 	%f678, [%r19+16];
max.f32 	%f679, %f677, %f678;
ld.shared.f32 	%f680, [%r19+20];
max.f32 	%f681, %f679, %f680;
ld.shared.f32 	%f682, [%r19+24];
max.f32 	%f683, %f681, %f682;
ld.shared.f32 	%f684, [%r19+28];
max.f32 	%f685, %f683, %f684;
mov.f32 	%f686, 0f42FE0000;
div.rn.f32 	%f318, %f685, %f686;
setp.eq.f32 	%p232, %f318, 0f00000000;
@%p232 bra 	$L__BB3_348;
div.rn.f32 	%f687, %f1480, %f318;
cvt.rni.f32.f32 	%f688, %f687;
mov.f32 	%f689, 0fC2FE0000;
max.f32 	%f690, %f688, %f689;
min.f32 	%f692, %f690, %f686;
cvt.rzi.s32.f32 	%r1432, %f692;
$L__BB3_348:
shr.s32 	%r496, %r88, 8;
mov.u32 	%r497, 8;
cvt.s64.s32 	%rd782, %r496;
mul.lo.s64 	%rd783, %rd782, %rd78;
shr.s32 	%r498, %r5, 8;
cvt.s64.s32 	%rd784, %r498;
add.s64 	%rd785, %rd783, %rd784;
")
    mut r = buf_str(b, "mul.lo.s64 	%rd27, %rd785, 304;
and.b32  	%r499, %r2, 255;
cvt.u64.u32 	%rd28, %r499;
add.s64 	%rd786, %rd27, %rd28;
add.s64 	%rd787, %rd1, %rd786;
st.global.u8 	[%rd787], %r1432;
mov.u32 	%r500, 31;
mov.u32 	%r501, 1;
mov.u32 	%r502, -1;
shfl.sync.bfly.b32 	%r503|%p233, %r1432, %r501, %r500, %r502;
add.s32 	%r504, %r503, %r1432;
mov.u32 	%r505, 2;
shfl.sync.bfly.b32 	%r506|%p234, %r504, %r505, %r500, %r502;
add.s32 	%r507, %r504, %r506;
mov.u32 	%r508, 4;
shfl.sync.bfly.b32 	%r509|%p235, %r507, %r508, %r500, %r502;
add.s32 	%r510, %r507, %r509;
shfl.sync.bfly.b32 	%r511|%p236, %r510, %r497, %r500, %r502;
add.s32 	%r31, %r510, %r511;
and.b32  	%r512, %r2, 15;
setp.ne.s32 	%p237, %r512, 0;
@%p237 bra 	$L__BB3_350;
cvt.u32.u64 	%r513, %rd28;
add.s64 	%rd788, %rd1, %rd27;
shr.u32 	%r514, %r513, 4;
mul.wide.u32 	%rd789, %r514, 2;
add.s64 	%rd790, %rd788, %rd789;
st.global.u16 	[%rd790+256], %r31;
$L__BB3_350:
cvt.u32.u64 	%r515, %rd28;
setp.ne.s32 	%p238, %r515, 0;
@%p238 bra 	$L__BB3_352;
add.s64 	%rd791, %rd1, %rd27;
st.global.f32 	[%rd791+288], %f318;
$L__BB3_352:
setp.gt.u32 	%p239, %r515, 2;
@%p239 bra 	$L__BB3_354;
add.s64 	%rd792, %rd1, %rd27;
shl.b64 	%rd793, %rd28, 2;
add.s64 	%rd794, %rd792, %rd793;
mov.u32 	%r517, 0;
st.global.u32 	[%rd794+292], %r517;
$L__BB3_354:
shl.b32 	%r519, %r1, 2;
setp.ge.s32 	%p240, %r519, %r88;
@%p240 bra 	$L__BB3_365;
abs.f32 	%f693, %f1481;
mov.b32 	%r520, %f693;
mov.u32 	%r521, 31;
mov.u32 	%r522, 16;
mov.u32 	%r523, -1;
shfl.sync.bfly.b32 	%r524|%p241, %r520, %r522, %r521, %r523;
mov.b32 	%f694, %r524;
max.f32 	%f695, %f693, %f694;
mov.b32 	%r525, %f695;
mov.u32 	%r526, 8;
shfl.sync.bfly.b32 	%r527|%p242, %r525, %r526, %r521, %r523;
mov.b32 	%f696, %r527;
max.f32 	%f697, %f695, %f696;
mov.b32 	%r528, %f697;
mov.u32 	%r529, 4;
shfl.sync.bfly.b32 	%r530|%p243, %r528, %r529, %r521, %r523;
mov.b32 	%f698, %r530;
max.f32 	%f699, %f697, %f698;
")
    mut r = buf_str(b, "mov.b32 	%r531, %f699;
mov.u32 	%r532, 2;
shfl.sync.bfly.b32 	%r533|%p244, %r531, %r532, %r521, %r523;
mov.b32 	%f700, %r533;
max.f32 	%f701, %f699, %f700;
mov.b32 	%r534, %f701;
mov.u32 	%r535, 1;
shfl.sync.bfly.b32 	%r536|%p245, %r534, %r535, %r521, %r523;
mov.b32 	%f702, %r536;
max.f32 	%f319, %f701, %f702;
bar.sync 	0;
and.b32  	%r537, %r2, 31;
setp.ne.s32 	%p246, %r537, 0;
@%p246 bra 	$L__BB3_357;
st.shared.f32 	[%r18], %f319;
$L__BB3_357:
bar.sync 	0;
ld.shared.f32 	%f703, [%r19];
mov.u32 	%r1433, 0;
max.f32 	%f704, %f319, %f703;
ld.shared.f32 	%f705, [%r19+4];
max.f32 	%f706, %f704, %f705;
ld.shared.f32 	%f707, [%r19+8];
max.f32 	%f708, %f706, %f707;
ld.shared.f32 	%f709, [%r19+12];
max.f32 	%f710, %f708, %f709;
ld.shared.f32 	%f711, [%r19+16];
max.f32 	%f712, %f710, %f711;
ld.shared.f32 	%f713, [%r19+20];
max.f32 	%f714, %f712, %f713;
ld.shared.f32 	%f715, [%r19+24];
max.f32 	%f716, %f714, %f715;
ld.shared.f32 	%f717, [%r19+28];
max.f32 	%f718, %f716, %f717;
mov.f32 	%f719, 0f42FE0000;
div.rn.f32 	%f320, %f718, %f719;
setp.eq.f32 	%p247, %f320, 0f00000000;
@%p247 bra 	$L__BB3_359;
div.rn.f32 	%f720, %f1481, %f320;
cvt.rni.f32.f32 	%f721, %f720;
mov.f32 	%f722, 0fC2FE0000;
max.f32 	%f723, %f721, %f722;
min.f32 	%f725, %f723, %f719;
cvt.rzi.s32.f32 	%r1433, %f725;
$L__BB3_359:
shr.s32 	%r540, %r88, 8;
mov.u32 	%r541, 8;
cvt.s64.s32 	%rd796, %r540;
mul.lo.s64 	%rd797, %rd796, %rd78;
shr.s32 	%r542, %r6, 8;
cvt.s64.s32 	%rd798, %r542;
add.s64 	%rd799, %rd797, %rd798;
mul.lo.s64 	%rd29, %rd799, 304;
and.b32  	%r543, %r2, 255;
cvt.u64.u32 	%rd30, %r543;
add.s64 	%rd800, %rd29, %rd30;
add.s64 	%rd801, %rd1, %rd800;
st.global.u8 	[%rd801], %r1433;
mov.u32 	%r544, 31;
mov.u32 	%r545, 1;
mov.u32 	%r546, -1;
shfl.sync.bfly.b32 	%r547|%p248, %r1433, %r545, %r544, %r546;
add.s32 	%r548, %r547, %r1433;
mov.u32 	%r549, 2;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r550|%p249, %r548, %r549, %r544, %r546;
add.s32 	%r551, %r548, %r550;
mov.u32 	%r552, 4;
shfl.sync.bfly.b32 	%r553|%p250, %r551, %r552, %r544, %r546;
add.s32 	%r554, %r551, %r553;
shfl.sync.bfly.b32 	%r555|%p251, %r554, %r541, %r544, %r546;
add.s32 	%r34, %r554, %r555;
and.b32  	%r556, %r2, 15;
setp.ne.s32 	%p252, %r556, 0;
@%p252 bra 	$L__BB3_361;
cvt.u32.u64 	%r557, %rd30;
add.s64 	%rd802, %rd1, %rd29;
shr.u32 	%r558, %r557, 4;
mul.wide.u32 	%rd803, %r558, 2;
add.s64 	%rd804, %rd802, %rd803;
st.global.u16 	[%rd804+256], %r34;
$L__BB3_361:
cvt.u32.u64 	%r559, %rd30;
setp.ne.s32 	%p253, %r559, 0;
@%p253 bra 	$L__BB3_363;
add.s64 	%rd805, %rd1, %rd29;
st.global.f32 	[%rd805+288], %f320;
$L__BB3_363:
setp.gt.u32 	%p254, %r559, 2;
@%p254 bra 	$L__BB3_365;
add.s64 	%rd806, %rd1, %rd29;
shl.b64 	%rd807, %rd30, 2;
add.s64 	%rd808, %rd806, %rd807;
mov.u32 	%r561, 0;
st.global.u32 	[%rd808+292], %r561;
$L__BB3_365:
mul.lo.s32 	%r563, %r1, 5;
setp.ge.s32 	%p255, %r563, %r88;
@%p255 bra 	$L__BB3_376;
abs.f32 	%f726, %f1482;
mov.b32 	%r564, %f726;
mov.u32 	%r565, 31;
mov.u32 	%r566, 16;
mov.u32 	%r567, -1;
shfl.sync.bfly.b32 	%r568|%p256, %r564, %r566, %r565, %r567;
mov.b32 	%f727, %r568;
max.f32 	%f728, %f726, %f727;
mov.b32 	%r569, %f728;
mov.u32 	%r570, 8;
shfl.sync.bfly.b32 	%r571|%p257, %r569, %r570, %r565, %r567;
mov.b32 	%f729, %r571;
max.f32 	%f730, %f728, %f729;
mov.b32 	%r572, %f730;
mov.u32 	%r573, 4;
shfl.sync.bfly.b32 	%r574|%p258, %r572, %r573, %r565, %r567;
mov.b32 	%f731, %r574;
max.f32 	%f732, %f730, %f731;
mov.b32 	%r575, %f732;
mov.u32 	%r576, 2;
shfl.sync.bfly.b32 	%r577|%p259, %r575, %r576, %r565, %r567;
mov.b32 	%f733, %r577;
max.f32 	%f734, %f732, %f733;
mov.b32 	%r578, %f734;
mov.u32 	%r579, 1;
shfl.sync.bfly.b32 	%r580|%p260, %r578, %r579, %r565, %r567;
mov.b32 	%f735, %r580;
max.f32 	%f321, %f734, %f735;
bar.sync 	0;
and.b32  	%r581, %r2, 31;
")
    mut r = buf_str(b, "setp.ne.s32 	%p261, %r581, 0;
@%p261 bra 	$L__BB3_368;
st.shared.f32 	[%r18], %f321;
$L__BB3_368:
bar.sync 	0;
ld.shared.f32 	%f736, [%r19];
mov.u32 	%r1434, 0;
max.f32 	%f737, %f321, %f736;
ld.shared.f32 	%f738, [%r19+4];
max.f32 	%f739, %f737, %f738;
ld.shared.f32 	%f740, [%r19+8];
max.f32 	%f741, %f739, %f740;
ld.shared.f32 	%f742, [%r19+12];
max.f32 	%f743, %f741, %f742;
ld.shared.f32 	%f744, [%r19+16];
max.f32 	%f745, %f743, %f744;
ld.shared.f32 	%f746, [%r19+20];
max.f32 	%f747, %f745, %f746;
ld.shared.f32 	%f748, [%r19+24];
max.f32 	%f749, %f747, %f748;
ld.shared.f32 	%f750, [%r19+28];
max.f32 	%f751, %f749, %f750;
mov.f32 	%f752, 0f42FE0000;
div.rn.f32 	%f322, %f751, %f752;
setp.eq.f32 	%p262, %f322, 0f00000000;
@%p262 bra 	$L__BB3_370;
div.rn.f32 	%f753, %f1482, %f322;
cvt.rni.f32.f32 	%f754, %f753;
mov.f32 	%f755, 0fC2FE0000;
max.f32 	%f756, %f754, %f755;
min.f32 	%f758, %f756, %f752;
cvt.rzi.s32.f32 	%r1434, %f758;
$L__BB3_370:
shr.s32 	%r584, %r88, 8;
mov.u32 	%r585, 8;
cvt.s64.s32 	%rd810, %r584;
mul.lo.s64 	%rd811, %rd810, %rd78;
shr.s32 	%r586, %r7, 8;
cvt.s64.s32 	%rd812, %r586;
add.s64 	%rd813, %rd811, %rd812;
mul.lo.s64 	%rd31, %rd813, 304;
and.b32  	%r587, %r2, 255;
cvt.u64.u32 	%rd32, %r587;
add.s64 	%rd814, %rd31, %rd32;
add.s64 	%rd815, %rd1, %rd814;
st.global.u8 	[%rd815], %r1434;
mov.u32 	%r588, 31;
mov.u32 	%r589, 1;
mov.u32 	%r590, -1;
shfl.sync.bfly.b32 	%r591|%p263, %r1434, %r589, %r588, %r590;
add.s32 	%r592, %r591, %r1434;
mov.u32 	%r593, 2;
shfl.sync.bfly.b32 	%r594|%p264, %r592, %r593, %r588, %r590;
add.s32 	%r595, %r592, %r594;
mov.u32 	%r596, 4;
shfl.sync.bfly.b32 	%r597|%p265, %r595, %r596, %r588, %r590;
add.s32 	%r598, %r595, %r597;
shfl.sync.bfly.b32 	%r599|%p266, %r598, %r585, %r588, %r590;
add.s32 	%r37, %r598, %r599;
and.b32  	%r600, %r2, 15;
setp.ne.s32 	%p267, %r600, 0;
@%p267 bra 	$L__BB3_372;
cvt.u32.u64 	%r601, %rd32;
add.s64 	%rd816, %rd1, %rd31;
")
    mut r = buf_str(b, "shr.u32 	%r602, %r601, 4;
mul.wide.u32 	%rd817, %r602, 2;
add.s64 	%rd818, %rd816, %rd817;
st.global.u16 	[%rd818+256], %r37;
$L__BB3_372:
cvt.u32.u64 	%r603, %rd32;
setp.ne.s32 	%p268, %r603, 0;
@%p268 bra 	$L__BB3_374;
add.s64 	%rd819, %rd1, %rd31;
st.global.f32 	[%rd819+288], %f322;
$L__BB3_374:
setp.gt.u32 	%p269, %r603, 2;
@%p269 bra 	$L__BB3_376;
add.s64 	%rd820, %rd1, %rd31;
shl.b64 	%rd821, %rd32, 2;
add.s64 	%rd822, %rd820, %rd821;
mov.u32 	%r605, 0;
st.global.u32 	[%rd822+292], %r605;
$L__BB3_376:
mul.lo.s32 	%r607, %r1, 6;
setp.ge.s32 	%p270, %r607, %r88;
@%p270 bra 	$L__BB3_387;
abs.f32 	%f759, %f1483;
mov.b32 	%r608, %f759;
mov.u32 	%r609, 31;
mov.u32 	%r610, 16;
mov.u32 	%r611, -1;
shfl.sync.bfly.b32 	%r612|%p271, %r608, %r610, %r609, %r611;
mov.b32 	%f760, %r612;
max.f32 	%f761, %f759, %f760;
mov.b32 	%r613, %f761;
mov.u32 	%r614, 8;
shfl.sync.bfly.b32 	%r615|%p272, %r613, %r614, %r609, %r611;
mov.b32 	%f762, %r615;
max.f32 	%f763, %f761, %f762;
mov.b32 	%r616, %f763;
mov.u32 	%r617, 4;
shfl.sync.bfly.b32 	%r618|%p273, %r616, %r617, %r609, %r611;
mov.b32 	%f764, %r618;
max.f32 	%f765, %f763, %f764;
mov.b32 	%r619, %f765;
mov.u32 	%r620, 2;
shfl.sync.bfly.b32 	%r621|%p274, %r619, %r620, %r609, %r611;
mov.b32 	%f766, %r621;
max.f32 	%f767, %f765, %f766;
mov.b32 	%r622, %f767;
mov.u32 	%r623, 1;
shfl.sync.bfly.b32 	%r624|%p275, %r622, %r623, %r609, %r611;
mov.b32 	%f768, %r624;
max.f32 	%f323, %f767, %f768;
bar.sync 	0;
and.b32  	%r625, %r2, 31;
setp.ne.s32 	%p276, %r625, 0;
@%p276 bra 	$L__BB3_379;
st.shared.f32 	[%r18], %f323;
$L__BB3_379:
bar.sync 	0;
ld.shared.f32 	%f769, [%r19];
mov.u32 	%r1435, 0;
max.f32 	%f770, %f323, %f769;
ld.shared.f32 	%f771, [%r19+4];
max.f32 	%f772, %f770, %f771;
ld.shared.f32 	%f773, [%r19+8];
max.f32 	%f774, %f772, %f773;
")
    mut r = buf_str(b, "ld.shared.f32 	%f775, [%r19+12];
max.f32 	%f776, %f774, %f775;
ld.shared.f32 	%f777, [%r19+16];
max.f32 	%f778, %f776, %f777;
ld.shared.f32 	%f779, [%r19+20];
max.f32 	%f780, %f778, %f779;
ld.shared.f32 	%f781, [%r19+24];
max.f32 	%f782, %f780, %f781;
ld.shared.f32 	%f783, [%r19+28];
max.f32 	%f784, %f782, %f783;
mov.f32 	%f785, 0f42FE0000;
div.rn.f32 	%f324, %f784, %f785;
setp.eq.f32 	%p277, %f324, 0f00000000;
@%p277 bra 	$L__BB3_381;
div.rn.f32 	%f786, %f1483, %f324;
cvt.rni.f32.f32 	%f787, %f786;
mov.f32 	%f788, 0fC2FE0000;
max.f32 	%f789, %f787, %f788;
min.f32 	%f791, %f789, %f785;
cvt.rzi.s32.f32 	%r1435, %f791;
$L__BB3_381:
shr.s32 	%r628, %r88, 8;
mov.u32 	%r629, 8;
cvt.s64.s32 	%rd824, %r628;
mul.lo.s64 	%rd825, %rd824, %rd78;
shr.s32 	%r630, %r8, 8;
cvt.s64.s32 	%rd826, %r630;
add.s64 	%rd827, %rd825, %rd826;
mul.lo.s64 	%rd33, %rd827, 304;
and.b32  	%r631, %r2, 255;
cvt.u64.u32 	%rd34, %r631;
add.s64 	%rd828, %rd33, %rd34;
add.s64 	%rd829, %rd1, %rd828;
st.global.u8 	[%rd829], %r1435;
mov.u32 	%r632, 31;
mov.u32 	%r633, 1;
mov.u32 	%r634, -1;
shfl.sync.bfly.b32 	%r635|%p278, %r1435, %r633, %r632, %r634;
add.s32 	%r636, %r635, %r1435;
mov.u32 	%r637, 2;
shfl.sync.bfly.b32 	%r638|%p279, %r636, %r637, %r632, %r634;
add.s32 	%r639, %r636, %r638;
mov.u32 	%r640, 4;
shfl.sync.bfly.b32 	%r641|%p280, %r639, %r640, %r632, %r634;
add.s32 	%r642, %r639, %r641;
shfl.sync.bfly.b32 	%r643|%p281, %r642, %r629, %r632, %r634;
add.s32 	%r40, %r642, %r643;
and.b32  	%r644, %r2, 15;
setp.ne.s32 	%p282, %r644, 0;
@%p282 bra 	$L__BB3_383;
cvt.u32.u64 	%r645, %rd34;
add.s64 	%rd830, %rd1, %rd33;
shr.u32 	%r646, %r645, 4;
mul.wide.u32 	%rd831, %r646, 2;
add.s64 	%rd832, %rd830, %rd831;
st.global.u16 	[%rd832+256], %r40;
$L__BB3_383:
cvt.u32.u64 	%r647, %rd34;
setp.ne.s32 	%p283, %r647, 0;
@%p283 bra 	$L__BB3_385;
add.s64 	%rd833, %rd1, %rd33;
st.global.f32 	[%rd833+288], %f324;
$L__BB3_385:
setp.gt.u32 	%p284, %r647, 2;
")
    mut r = buf_str(b, "@%p284 bra 	$L__BB3_387;
add.s64 	%rd834, %rd1, %rd33;
shl.b64 	%rd835, %rd34, 2;
add.s64 	%rd836, %rd834, %rd835;
mov.u32 	%r649, 0;
st.global.u32 	[%rd836+292], %r649;
$L__BB3_387:
mul.lo.s32 	%r651, %r1, 7;
setp.ge.s32 	%p285, %r651, %r88;
@%p285 bra 	$L__BB3_398;
abs.f32 	%f792, %f1484;
mov.b32 	%r652, %f792;
mov.u32 	%r653, 31;
mov.u32 	%r654, 16;
mov.u32 	%r655, -1;
shfl.sync.bfly.b32 	%r656|%p286, %r652, %r654, %r653, %r655;
mov.b32 	%f793, %r656;
max.f32 	%f794, %f792, %f793;
mov.b32 	%r657, %f794;
mov.u32 	%r658, 8;
shfl.sync.bfly.b32 	%r659|%p287, %r657, %r658, %r653, %r655;
mov.b32 	%f795, %r659;
max.f32 	%f796, %f794, %f795;
mov.b32 	%r660, %f796;
mov.u32 	%r661, 4;
shfl.sync.bfly.b32 	%r662|%p288, %r660, %r661, %r653, %r655;
mov.b32 	%f797, %r662;
max.f32 	%f798, %f796, %f797;
mov.b32 	%r663, %f798;
mov.u32 	%r664, 2;
shfl.sync.bfly.b32 	%r665|%p289, %r663, %r664, %r653, %r655;
mov.b32 	%f799, %r665;
max.f32 	%f800, %f798, %f799;
mov.b32 	%r666, %f800;
mov.u32 	%r667, 1;
shfl.sync.bfly.b32 	%r668|%p290, %r666, %r667, %r653, %r655;
mov.b32 	%f801, %r668;
max.f32 	%f325, %f800, %f801;
bar.sync 	0;
and.b32  	%r669, %r2, 31;
setp.ne.s32 	%p291, %r669, 0;
@%p291 bra 	$L__BB3_390;
st.shared.f32 	[%r18], %f325;
$L__BB3_390:
bar.sync 	0;
ld.shared.f32 	%f802, [%r19];
mov.u32 	%r1436, 0;
max.f32 	%f803, %f325, %f802;
ld.shared.f32 	%f804, [%r19+4];
max.f32 	%f805, %f803, %f804;
ld.shared.f32 	%f806, [%r19+8];
max.f32 	%f807, %f805, %f806;
ld.shared.f32 	%f808, [%r19+12];
max.f32 	%f809, %f807, %f808;
ld.shared.f32 	%f810, [%r19+16];
max.f32 	%f811, %f809, %f810;
ld.shared.f32 	%f812, [%r19+20];
max.f32 	%f813, %f811, %f812;
ld.shared.f32 	%f814, [%r19+24];
max.f32 	%f815, %f813, %f814;
ld.shared.f32 	%f816, [%r19+28];
max.f32 	%f817, %f815, %f816;
mov.f32 	%f818, 0f42FE0000;
div.rn.f32 	%f326, %f817, %f818;
")
    mut r = buf_str(b, "setp.eq.f32 	%p292, %f326, 0f00000000;
@%p292 bra 	$L__BB3_392;
div.rn.f32 	%f819, %f1484, %f326;
cvt.rni.f32.f32 	%f820, %f819;
mov.f32 	%f821, 0fC2FE0000;
max.f32 	%f822, %f820, %f821;
min.f32 	%f824, %f822, %f818;
cvt.rzi.s32.f32 	%r1436, %f824;
$L__BB3_392:
shr.s32 	%r672, %r88, 8;
mov.u32 	%r673, 8;
cvt.s64.s32 	%rd838, %r672;
mul.lo.s64 	%rd839, %rd838, %rd78;
shr.s32 	%r674, %r9, 8;
cvt.s64.s32 	%rd840, %r674;
add.s64 	%rd841, %rd839, %rd840;
mul.lo.s64 	%rd35, %rd841, 304;
and.b32  	%r675, %r2, 255;
cvt.u64.u32 	%rd36, %r675;
add.s64 	%rd842, %rd35, %rd36;
add.s64 	%rd843, %rd1, %rd842;
st.global.u8 	[%rd843], %r1436;
mov.u32 	%r676, 31;
mov.u32 	%r677, 1;
mov.u32 	%r678, -1;
shfl.sync.bfly.b32 	%r679|%p293, %r1436, %r677, %r676, %r678;
add.s32 	%r680, %r679, %r1436;
mov.u32 	%r681, 2;
shfl.sync.bfly.b32 	%r682|%p294, %r680, %r681, %r676, %r678;
add.s32 	%r683, %r680, %r682;
mov.u32 	%r684, 4;
shfl.sync.bfly.b32 	%r685|%p295, %r683, %r684, %r676, %r678;
add.s32 	%r686, %r683, %r685;
shfl.sync.bfly.b32 	%r687|%p296, %r686, %r673, %r676, %r678;
add.s32 	%r43, %r686, %r687;
and.b32  	%r688, %r2, 15;
setp.ne.s32 	%p297, %r688, 0;
@%p297 bra 	$L__BB3_394;
cvt.u32.u64 	%r689, %rd36;
add.s64 	%rd844, %rd1, %rd35;
shr.u32 	%r690, %r689, 4;
mul.wide.u32 	%rd845, %r690, 2;
add.s64 	%rd846, %rd844, %rd845;
st.global.u16 	[%rd846+256], %r43;
$L__BB3_394:
cvt.u32.u64 	%r691, %rd36;
setp.ne.s32 	%p298, %r691, 0;
@%p298 bra 	$L__BB3_396;
add.s64 	%rd847, %rd1, %rd35;
st.global.f32 	[%rd847+288], %f326;
$L__BB3_396:
setp.gt.u32 	%p299, %r691, 2;
@%p299 bra 	$L__BB3_398;
add.s64 	%rd848, %rd1, %rd35;
shl.b64 	%rd849, %rd36, 2;
add.s64 	%rd850, %rd848, %rd849;
mov.u32 	%r693, 0;
st.global.u32 	[%rd850+292], %r693;
$L__BB3_398:
shl.b32 	%r695, %r1, 3;
setp.ge.s32 	%p300, %r695, %r88;
@%p300 bra 	$L__BB3_409;
abs.f32 	%f825, %f1485;
mov.b32 	%r696, %f825;
")
    mut r = buf_str(b, "mov.u32 	%r697, 31;
mov.u32 	%r698, 16;
mov.u32 	%r699, -1;
shfl.sync.bfly.b32 	%r700|%p301, %r696, %r698, %r697, %r699;
mov.b32 	%f826, %r700;
max.f32 	%f827, %f825, %f826;
mov.b32 	%r701, %f827;
mov.u32 	%r702, 8;
shfl.sync.bfly.b32 	%r703|%p302, %r701, %r702, %r697, %r699;
mov.b32 	%f828, %r703;
max.f32 	%f829, %f827, %f828;
mov.b32 	%r704, %f829;
mov.u32 	%r705, 4;
shfl.sync.bfly.b32 	%r706|%p303, %r704, %r705, %r697, %r699;
mov.b32 	%f830, %r706;
max.f32 	%f831, %f829, %f830;
mov.b32 	%r707, %f831;
mov.u32 	%r708, 2;
shfl.sync.bfly.b32 	%r709|%p304, %r707, %r708, %r697, %r699;
mov.b32 	%f832, %r709;
max.f32 	%f833, %f831, %f832;
mov.b32 	%r710, %f833;
mov.u32 	%r711, 1;
shfl.sync.bfly.b32 	%r712|%p305, %r710, %r711, %r697, %r699;
mov.b32 	%f834, %r712;
max.f32 	%f327, %f833, %f834;
bar.sync 	0;
and.b32  	%r713, %r2, 31;
setp.ne.s32 	%p306, %r713, 0;
@%p306 bra 	$L__BB3_401;
st.shared.f32 	[%r18], %f327;
$L__BB3_401:
bar.sync 	0;
ld.shared.f32 	%f835, [%r19];
mov.u32 	%r1437, 0;
max.f32 	%f836, %f327, %f835;
ld.shared.f32 	%f837, [%r19+4];
max.f32 	%f838, %f836, %f837;
ld.shared.f32 	%f839, [%r19+8];
max.f32 	%f840, %f838, %f839;
ld.shared.f32 	%f841, [%r19+12];
max.f32 	%f842, %f840, %f841;
ld.shared.f32 	%f843, [%r19+16];
max.f32 	%f844, %f842, %f843;
ld.shared.f32 	%f845, [%r19+20];
max.f32 	%f846, %f844, %f845;
ld.shared.f32 	%f847, [%r19+24];
max.f32 	%f848, %f846, %f847;
ld.shared.f32 	%f849, [%r19+28];
max.f32 	%f850, %f848, %f849;
mov.f32 	%f851, 0f42FE0000;
div.rn.f32 	%f328, %f850, %f851;
setp.eq.f32 	%p307, %f328, 0f00000000;
@%p307 bra 	$L__BB3_403;
div.rn.f32 	%f852, %f1485, %f328;
cvt.rni.f32.f32 	%f853, %f852;
mov.f32 	%f854, 0fC2FE0000;
max.f32 	%f855, %f853, %f854;
min.f32 	%f857, %f855, %f851;
cvt.rzi.s32.f32 	%r1437, %f857;
$L__BB3_403:
shr.s32 	%r716, %r88, 8;
mov.u32 	%r717, 8;
cvt.s64.s32 	%rd852, %r716;
")
    mut r = buf_str(b, "mul.lo.s64 	%rd853, %rd852, %rd78;
shr.s32 	%r718, %r10, 8;
cvt.s64.s32 	%rd854, %r718;
add.s64 	%rd855, %rd853, %rd854;
mul.lo.s64 	%rd37, %rd855, 304;
and.b32  	%r719, %r2, 255;
cvt.u64.u32 	%rd38, %r719;
add.s64 	%rd856, %rd37, %rd38;
add.s64 	%rd857, %rd1, %rd856;
st.global.u8 	[%rd857], %r1437;
mov.u32 	%r720, 31;
mov.u32 	%r721, 1;
mov.u32 	%r722, -1;
shfl.sync.bfly.b32 	%r723|%p308, %r1437, %r721, %r720, %r722;
add.s32 	%r724, %r723, %r1437;
mov.u32 	%r725, 2;
shfl.sync.bfly.b32 	%r726|%p309, %r724, %r725, %r720, %r722;
add.s32 	%r727, %r724, %r726;
mov.u32 	%r728, 4;
shfl.sync.bfly.b32 	%r729|%p310, %r727, %r728, %r720, %r722;
add.s32 	%r730, %r727, %r729;
shfl.sync.bfly.b32 	%r731|%p311, %r730, %r717, %r720, %r722;
add.s32 	%r46, %r730, %r731;
and.b32  	%r732, %r2, 15;
setp.ne.s32 	%p312, %r732, 0;
@%p312 bra 	$L__BB3_405;
cvt.u32.u64 	%r733, %rd38;
add.s64 	%rd858, %rd1, %rd37;
shr.u32 	%r734, %r733, 4;
mul.wide.u32 	%rd859, %r734, 2;
add.s64 	%rd860, %rd858, %rd859;
st.global.u16 	[%rd860+256], %r46;
$L__BB3_405:
cvt.u32.u64 	%r735, %rd38;
setp.ne.s32 	%p313, %r735, 0;
@%p313 bra 	$L__BB3_407;
add.s64 	%rd861, %rd1, %rd37;
st.global.f32 	[%rd861+288], %f328;
$L__BB3_407:
setp.gt.u32 	%p314, %r735, 2;
@%p314 bra 	$L__BB3_409;
add.s64 	%rd862, %rd1, %rd37;
shl.b64 	%rd863, %rd38, 2;
add.s64 	%rd864, %rd862, %rd863;
mov.u32 	%r737, 0;
st.global.u32 	[%rd864+292], %r737;
$L__BB3_409:
mul.lo.s32 	%r739, %r1, 9;
setp.ge.s32 	%p315, %r739, %r88;
@%p315 bra 	$L__BB3_420;
abs.f32 	%f858, %f1486;
mov.b32 	%r740, %f858;
mov.u32 	%r741, 31;
mov.u32 	%r742, 16;
mov.u32 	%r743, -1;
shfl.sync.bfly.b32 	%r744|%p316, %r740, %r742, %r741, %r743;
mov.b32 	%f859, %r744;
max.f32 	%f860, %f858, %f859;
mov.b32 	%r745, %f860;
mov.u32 	%r746, 8;
shfl.sync.bfly.b32 	%r747|%p317, %r745, %r746, %r741, %r743;
mov.b32 	%f861, %r747;
max.f32 	%f862, %f860, %f861;
mov.b32 	%r748, %f862;
")
    mut r = buf_str(b, "mov.u32 	%r749, 4;
shfl.sync.bfly.b32 	%r750|%p318, %r748, %r749, %r741, %r743;
mov.b32 	%f863, %r750;
max.f32 	%f864, %f862, %f863;
mov.b32 	%r751, %f864;
mov.u32 	%r752, 2;
shfl.sync.bfly.b32 	%r753|%p319, %r751, %r752, %r741, %r743;
mov.b32 	%f865, %r753;
max.f32 	%f866, %f864, %f865;
mov.b32 	%r754, %f866;
mov.u32 	%r755, 1;
shfl.sync.bfly.b32 	%r756|%p320, %r754, %r755, %r741, %r743;
mov.b32 	%f867, %r756;
max.f32 	%f329, %f866, %f867;
bar.sync 	0;
and.b32  	%r757, %r2, 31;
setp.ne.s32 	%p321, %r757, 0;
@%p321 bra 	$L__BB3_412;
st.shared.f32 	[%r18], %f329;
$L__BB3_412:
bar.sync 	0;
ld.shared.f32 	%f868, [%r19];
mov.u32 	%r1438, 0;
max.f32 	%f869, %f329, %f868;
ld.shared.f32 	%f870, [%r19+4];
max.f32 	%f871, %f869, %f870;
ld.shared.f32 	%f872, [%r19+8];
max.f32 	%f873, %f871, %f872;
ld.shared.f32 	%f874, [%r19+12];
max.f32 	%f875, %f873, %f874;
ld.shared.f32 	%f876, [%r19+16];
max.f32 	%f877, %f875, %f876;
ld.shared.f32 	%f878, [%r19+20];
max.f32 	%f879, %f877, %f878;
ld.shared.f32 	%f880, [%r19+24];
max.f32 	%f881, %f879, %f880;
ld.shared.f32 	%f882, [%r19+28];
max.f32 	%f883, %f881, %f882;
mov.f32 	%f884, 0f42FE0000;
div.rn.f32 	%f330, %f883, %f884;
setp.eq.f32 	%p322, %f330, 0f00000000;
@%p322 bra 	$L__BB3_414;
div.rn.f32 	%f885, %f1486, %f330;
cvt.rni.f32.f32 	%f886, %f885;
mov.f32 	%f887, 0fC2FE0000;
max.f32 	%f888, %f886, %f887;
min.f32 	%f890, %f888, %f884;
cvt.rzi.s32.f32 	%r1438, %f890;
$L__BB3_414:
add.s32 	%r1418, %r10, %r1;
shr.s32 	%r760, %r88, 8;
mov.u32 	%r761, 8;
cvt.s64.s32 	%rd866, %r760;
mul.lo.s64 	%rd867, %rd866, %rd78;
shr.s32 	%r762, %r1418, 8;
cvt.s64.s32 	%rd868, %r762;
add.s64 	%rd869, %rd867, %rd868;
mul.lo.s64 	%rd39, %rd869, 304;
and.b32  	%r763, %r2, 255;
cvt.u64.u32 	%rd40, %r763;
add.s64 	%rd870, %rd39, %rd40;
add.s64 	%rd871, %rd1, %rd870;
st.global.u8 	[%rd871], %r1438;
mov.u32 	%r764, 31;
")
    mut r = buf_str(b, "mov.u32 	%r765, 1;
mov.u32 	%r766, -1;
shfl.sync.bfly.b32 	%r767|%p323, %r1438, %r765, %r764, %r766;
add.s32 	%r768, %r767, %r1438;
mov.u32 	%r769, 2;
shfl.sync.bfly.b32 	%r770|%p324, %r768, %r769, %r764, %r766;
add.s32 	%r771, %r768, %r770;
mov.u32 	%r772, 4;
shfl.sync.bfly.b32 	%r773|%p325, %r771, %r772, %r764, %r766;
add.s32 	%r774, %r771, %r773;
shfl.sync.bfly.b32 	%r775|%p326, %r774, %r761, %r764, %r766;
add.s32 	%r49, %r774, %r775;
and.b32  	%r776, %r2, 15;
setp.ne.s32 	%p327, %r776, 0;
@%p327 bra 	$L__BB3_416;
cvt.u32.u64 	%r777, %rd40;
add.s64 	%rd872, %rd1, %rd39;
shr.u32 	%r778, %r777, 4;
mul.wide.u32 	%rd873, %r778, 2;
add.s64 	%rd874, %rd872, %rd873;
st.global.u16 	[%rd874+256], %r49;
$L__BB3_416:
cvt.u32.u64 	%r779, %rd40;
setp.ne.s32 	%p328, %r779, 0;
@%p328 bra 	$L__BB3_418;
add.s64 	%rd875, %rd1, %rd39;
st.global.f32 	[%rd875+288], %f330;
$L__BB3_418:
setp.gt.u32 	%p329, %r779, 2;
@%p329 bra 	$L__BB3_420;
add.s64 	%rd876, %rd1, %rd39;
shl.b64 	%rd877, %rd40, 2;
add.s64 	%rd878, %rd876, %rd877;
mov.u32 	%r781, 0;
st.global.u32 	[%rd878+292], %r781;
$L__BB3_420:
mul.lo.s32 	%r783, %r1, 10;
setp.ge.s32 	%p330, %r783, %r88;
@%p330 bra 	$L__BB3_431;
abs.f32 	%f891, %f1487;
mov.b32 	%r784, %f891;
mov.u32 	%r785, 31;
mov.u32 	%r786, 16;
mov.u32 	%r787, -1;
shfl.sync.bfly.b32 	%r788|%p331, %r784, %r786, %r785, %r787;
mov.b32 	%f892, %r788;
max.f32 	%f893, %f891, %f892;
mov.b32 	%r789, %f893;
mov.u32 	%r790, 8;
shfl.sync.bfly.b32 	%r791|%p332, %r789, %r790, %r785, %r787;
mov.b32 	%f894, %r791;
max.f32 	%f895, %f893, %f894;
mov.b32 	%r792, %f895;
mov.u32 	%r793, 4;
shfl.sync.bfly.b32 	%r794|%p333, %r792, %r793, %r785, %r787;
mov.b32 	%f896, %r794;
max.f32 	%f897, %f895, %f896;
mov.b32 	%r795, %f897;
mov.u32 	%r796, 2;
shfl.sync.bfly.b32 	%r797|%p334, %r795, %r796, %r785, %r787;
mov.b32 	%f898, %r797;
max.f32 	%f899, %f897, %f898;
mov.b32 	%r798, %f899;
mov.u32 	%r799, 1;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r800|%p335, %r798, %r799, %r785, %r787;
mov.b32 	%f900, %r800;
max.f32 	%f331, %f899, %f900;
bar.sync 	0;
and.b32  	%r801, %r2, 31;
setp.ne.s32 	%p336, %r801, 0;
@%p336 bra 	$L__BB3_423;
st.shared.f32 	[%r18], %f331;
$L__BB3_423:
bar.sync 	0;
ld.shared.f32 	%f901, [%r19];
mov.u32 	%r1439, 0;
max.f32 	%f902, %f331, %f901;
ld.shared.f32 	%f903, [%r19+4];
max.f32 	%f904, %f902, %f903;
ld.shared.f32 	%f905, [%r19+8];
max.f32 	%f906, %f904, %f905;
ld.shared.f32 	%f907, [%r19+12];
max.f32 	%f908, %f906, %f907;
ld.shared.f32 	%f909, [%r19+16];
max.f32 	%f910, %f908, %f909;
ld.shared.f32 	%f911, [%r19+20];
max.f32 	%f912, %f910, %f911;
ld.shared.f32 	%f913, [%r19+24];
max.f32 	%f914, %f912, %f913;
ld.shared.f32 	%f915, [%r19+28];
max.f32 	%f916, %f914, %f915;
mov.f32 	%f917, 0f42FE0000;
div.rn.f32 	%f332, %f916, %f917;
setp.eq.f32 	%p337, %f332, 0f00000000;
@%p337 bra 	$L__BB3_425;
div.rn.f32 	%f918, %f1487, %f332;
cvt.rni.f32.f32 	%f919, %f918;
mov.f32 	%f920, 0fC2FE0000;
max.f32 	%f921, %f919, %f920;
min.f32 	%f923, %f921, %f917;
cvt.rzi.s32.f32 	%r1439, %f923;
$L__BB3_425:
shr.s32 	%r804, %r88, 8;
mov.u32 	%r805, 8;
cvt.s64.s32 	%rd880, %r804;
mul.lo.s64 	%rd881, %rd880, %rd78;
shr.s32 	%r806, %r12, 8;
cvt.s64.s32 	%rd882, %r806;
add.s64 	%rd883, %rd881, %rd882;
mul.lo.s64 	%rd41, %rd883, 304;
and.b32  	%r807, %r2, 255;
cvt.u64.u32 	%rd42, %r807;
add.s64 	%rd884, %rd41, %rd42;
add.s64 	%rd885, %rd1, %rd884;
st.global.u8 	[%rd885], %r1439;
mov.u32 	%r808, 31;
mov.u32 	%r809, 1;
mov.u32 	%r810, -1;
shfl.sync.bfly.b32 	%r811|%p338, %r1439, %r809, %r808, %r810;
add.s32 	%r812, %r811, %r1439;
mov.u32 	%r813, 2;
shfl.sync.bfly.b32 	%r814|%p339, %r812, %r813, %r808, %r810;
add.s32 	%r815, %r812, %r814;
mov.u32 	%r816, 4;
shfl.sync.bfly.b32 	%r817|%p340, %r815, %r816, %r808, %r810;
add.s32 	%r818, %r815, %r817;
shfl.sync.bfly.b32 	%r819|%p341, %r818, %r805, %r808, %r810;
add.s32 	%r52, %r818, %r819;
")
    mut r = buf_str(b, "and.b32  	%r820, %r2, 15;
setp.ne.s32 	%p342, %r820, 0;
@%p342 bra 	$L__BB3_427;
cvt.u32.u64 	%r821, %rd42;
add.s64 	%rd886, %rd1, %rd41;
shr.u32 	%r822, %r821, 4;
mul.wide.u32 	%rd887, %r822, 2;
add.s64 	%rd888, %rd886, %rd887;
st.global.u16 	[%rd888+256], %r52;
$L__BB3_427:
cvt.u32.u64 	%r823, %rd42;
setp.ne.s32 	%p343, %r823, 0;
@%p343 bra 	$L__BB3_429;
add.s64 	%rd889, %rd1, %rd41;
st.global.f32 	[%rd889+288], %f332;
$L__BB3_429:
setp.gt.u32 	%p344, %r823, 2;
@%p344 bra 	$L__BB3_431;
add.s64 	%rd890, %rd1, %rd41;
shl.b64 	%rd891, %rd42, 2;
add.s64 	%rd892, %rd890, %rd891;
mov.u32 	%r825, 0;
st.global.u32 	[%rd892+292], %r825;
$L__BB3_431:
mul.lo.s32 	%r827, %r1, 11;
setp.ge.s32 	%p345, %r827, %r88;
@%p345 bra 	$L__BB3_442;
abs.f32 	%f924, %f1488;
mov.b32 	%r828, %f924;
mov.u32 	%r829, 31;
mov.u32 	%r830, 16;
mov.u32 	%r831, -1;
shfl.sync.bfly.b32 	%r832|%p346, %r828, %r830, %r829, %r831;
mov.b32 	%f925, %r832;
max.f32 	%f926, %f924, %f925;
mov.b32 	%r833, %f926;
mov.u32 	%r834, 8;
shfl.sync.bfly.b32 	%r835|%p347, %r833, %r834, %r829, %r831;
mov.b32 	%f927, %r835;
max.f32 	%f928, %f926, %f927;
mov.b32 	%r836, %f928;
mov.u32 	%r837, 4;
shfl.sync.bfly.b32 	%r838|%p348, %r836, %r837, %r829, %r831;
mov.b32 	%f929, %r838;
max.f32 	%f930, %f928, %f929;
mov.b32 	%r839, %f930;
mov.u32 	%r840, 2;
shfl.sync.bfly.b32 	%r841|%p349, %r839, %r840, %r829, %r831;
mov.b32 	%f931, %r841;
max.f32 	%f932, %f930, %f931;
mov.b32 	%r842, %f932;
mov.u32 	%r843, 1;
shfl.sync.bfly.b32 	%r844|%p350, %r842, %r843, %r829, %r831;
mov.b32 	%f933, %r844;
max.f32 	%f333, %f932, %f933;
bar.sync 	0;
and.b32  	%r845, %r2, 31;
setp.ne.s32 	%p351, %r845, 0;
@%p351 bra 	$L__BB3_434;
st.shared.f32 	[%r18], %f333;
$L__BB3_434:
bar.sync 	0;
ld.shared.f32 	%f934, [%r19];
mov.u32 	%r1440, 0;
")
    mut r = buf_str(b, "max.f32 	%f935, %f333, %f934;
ld.shared.f32 	%f936, [%r19+4];
max.f32 	%f937, %f935, %f936;
ld.shared.f32 	%f938, [%r19+8];
max.f32 	%f939, %f937, %f938;
ld.shared.f32 	%f940, [%r19+12];
max.f32 	%f941, %f939, %f940;
ld.shared.f32 	%f942, [%r19+16];
max.f32 	%f943, %f941, %f942;
ld.shared.f32 	%f944, [%r19+20];
max.f32 	%f945, %f943, %f944;
ld.shared.f32 	%f946, [%r19+24];
max.f32 	%f947, %f945, %f946;
ld.shared.f32 	%f948, [%r19+28];
max.f32 	%f949, %f947, %f948;
mov.f32 	%f950, 0f42FE0000;
div.rn.f32 	%f334, %f949, %f950;
setp.eq.f32 	%p352, %f334, 0f00000000;
@%p352 bra 	$L__BB3_436;
div.rn.f32 	%f951, %f1488, %f334;
cvt.rni.f32.f32 	%f952, %f951;
mov.f32 	%f953, 0fC2FE0000;
max.f32 	%f954, %f952, %f953;
min.f32 	%f956, %f954, %f950;
cvt.rzi.s32.f32 	%r1440, %f956;
$L__BB3_436:
shr.s32 	%r848, %r88, 8;
mov.u32 	%r849, 8;
cvt.s64.s32 	%rd894, %r848;
mul.lo.s64 	%rd895, %rd894, %rd78;
shr.s32 	%r850, %r13, 8;
cvt.s64.s32 	%rd896, %r850;
add.s64 	%rd897, %rd895, %rd896;
mul.lo.s64 	%rd43, %rd897, 304;
and.b32  	%r851, %r2, 255;
cvt.u64.u32 	%rd44, %r851;
add.s64 	%rd898, %rd43, %rd44;
add.s64 	%rd899, %rd1, %rd898;
st.global.u8 	[%rd899], %r1440;
mov.u32 	%r852, 31;
mov.u32 	%r853, 1;
mov.u32 	%r854, -1;
shfl.sync.bfly.b32 	%r855|%p353, %r1440, %r853, %r852, %r854;
add.s32 	%r856, %r855, %r1440;
mov.u32 	%r857, 2;
shfl.sync.bfly.b32 	%r858|%p354, %r856, %r857, %r852, %r854;
add.s32 	%r859, %r856, %r858;
mov.u32 	%r860, 4;
shfl.sync.bfly.b32 	%r861|%p355, %r859, %r860, %r852, %r854;
add.s32 	%r862, %r859, %r861;
shfl.sync.bfly.b32 	%r863|%p356, %r862, %r849, %r852, %r854;
add.s32 	%r55, %r862, %r863;
and.b32  	%r864, %r2, 15;
setp.ne.s32 	%p357, %r864, 0;
@%p357 bra 	$L__BB3_438;
cvt.u32.u64 	%r865, %rd44;
add.s64 	%rd900, %rd1, %rd43;
shr.u32 	%r866, %r865, 4;
mul.wide.u32 	%rd901, %r866, 2;
add.s64 	%rd902, %rd900, %rd901;
st.global.u16 	[%rd902+256], %r55;
$L__BB3_438:
cvt.u32.u64 	%r867, %rd44;
setp.ne.s32 	%p358, %r867, 0;
")
    mut r = buf_str(b, "@%p358 bra 	$L__BB3_440;
add.s64 	%rd903, %rd1, %rd43;
st.global.f32 	[%rd903+288], %f334;
$L__BB3_440:
setp.gt.u32 	%p359, %r867, 2;
@%p359 bra 	$L__BB3_442;
add.s64 	%rd904, %rd1, %rd43;
shl.b64 	%rd905, %rd44, 2;
add.s64 	%rd906, %rd904, %rd905;
mov.u32 	%r869, 0;
st.global.u32 	[%rd906+292], %r869;
$L__BB3_442:
mul.lo.s32 	%r871, %r1, 12;
setp.ge.s32 	%p360, %r871, %r88;
@%p360 bra 	$L__BB3_453;
abs.f32 	%f957, %f1489;
mov.b32 	%r872, %f957;
mov.u32 	%r873, 31;
mov.u32 	%r874, 16;
mov.u32 	%r875, -1;
shfl.sync.bfly.b32 	%r876|%p361, %r872, %r874, %r873, %r875;
mov.b32 	%f958, %r876;
max.f32 	%f959, %f957, %f958;
mov.b32 	%r877, %f959;
mov.u32 	%r878, 8;
shfl.sync.bfly.b32 	%r879|%p362, %r877, %r878, %r873, %r875;
mov.b32 	%f960, %r879;
max.f32 	%f961, %f959, %f960;
mov.b32 	%r880, %f961;
mov.u32 	%r881, 4;
shfl.sync.bfly.b32 	%r882|%p363, %r880, %r881, %r873, %r875;
mov.b32 	%f962, %r882;
max.f32 	%f963, %f961, %f962;
mov.b32 	%r883, %f963;
mov.u32 	%r884, 2;
shfl.sync.bfly.b32 	%r885|%p364, %r883, %r884, %r873, %r875;
mov.b32 	%f964, %r885;
max.f32 	%f965, %f963, %f964;
mov.b32 	%r886, %f965;
mov.u32 	%r887, 1;
shfl.sync.bfly.b32 	%r888|%p365, %r886, %r887, %r873, %r875;
mov.b32 	%f966, %r888;
max.f32 	%f335, %f965, %f966;
bar.sync 	0;
and.b32  	%r889, %r2, 31;
setp.ne.s32 	%p366, %r889, 0;
@%p366 bra 	$L__BB3_445;
st.shared.f32 	[%r18], %f335;
$L__BB3_445:
bar.sync 	0;
ld.shared.f32 	%f967, [%r19];
mov.u32 	%r1441, 0;
max.f32 	%f968, %f335, %f967;
ld.shared.f32 	%f969, [%r19+4];
max.f32 	%f970, %f968, %f969;
ld.shared.f32 	%f971, [%r19+8];
max.f32 	%f972, %f970, %f971;
ld.shared.f32 	%f973, [%r19+12];
max.f32 	%f974, %f972, %f973;
ld.shared.f32 	%f975, [%r19+16];
max.f32 	%f976, %f974, %f975;
ld.shared.f32 	%f977, [%r19+20];
max.f32 	%f978, %f976, %f977;
ld.shared.f32 	%f979, [%r19+24];
")
    mut r = buf_str(b, "max.f32 	%f980, %f978, %f979;
ld.shared.f32 	%f981, [%r19+28];
max.f32 	%f982, %f980, %f981;
mov.f32 	%f983, 0f42FE0000;
div.rn.f32 	%f336, %f982, %f983;
setp.eq.f32 	%p367, %f336, 0f00000000;
@%p367 bra 	$L__BB3_447;
div.rn.f32 	%f984, %f1489, %f336;
cvt.rni.f32.f32 	%f985, %f984;
mov.f32 	%f986, 0fC2FE0000;
max.f32 	%f987, %f985, %f986;
min.f32 	%f989, %f987, %f983;
cvt.rzi.s32.f32 	%r1441, %f989;
$L__BB3_447:
shr.s32 	%r892, %r88, 8;
mov.u32 	%r893, 8;
cvt.s64.s32 	%rd908, %r892;
mul.lo.s64 	%rd909, %rd908, %rd78;
shr.s32 	%r894, %r14, 8;
cvt.s64.s32 	%rd910, %r894;
add.s64 	%rd911, %rd909, %rd910;
mul.lo.s64 	%rd45, %rd911, 304;
and.b32  	%r895, %r2, 255;
cvt.u64.u32 	%rd46, %r895;
add.s64 	%rd912, %rd45, %rd46;
add.s64 	%rd913, %rd1, %rd912;
st.global.u8 	[%rd913], %r1441;
mov.u32 	%r896, 31;
mov.u32 	%r897, 1;
mov.u32 	%r898, -1;
shfl.sync.bfly.b32 	%r899|%p368, %r1441, %r897, %r896, %r898;
add.s32 	%r900, %r899, %r1441;
mov.u32 	%r901, 2;
shfl.sync.bfly.b32 	%r902|%p369, %r900, %r901, %r896, %r898;
add.s32 	%r903, %r900, %r902;
mov.u32 	%r904, 4;
shfl.sync.bfly.b32 	%r905|%p370, %r903, %r904, %r896, %r898;
add.s32 	%r906, %r903, %r905;
shfl.sync.bfly.b32 	%r907|%p371, %r906, %r893, %r896, %r898;
add.s32 	%r58, %r906, %r907;
and.b32  	%r908, %r2, 15;
setp.ne.s32 	%p372, %r908, 0;
@%p372 bra 	$L__BB3_449;
cvt.u32.u64 	%r909, %rd46;
add.s64 	%rd914, %rd1, %rd45;
shr.u32 	%r910, %r909, 4;
mul.wide.u32 	%rd915, %r910, 2;
add.s64 	%rd916, %rd914, %rd915;
st.global.u16 	[%rd916+256], %r58;
$L__BB3_449:
cvt.u32.u64 	%r911, %rd46;
setp.ne.s32 	%p373, %r911, 0;
@%p373 bra 	$L__BB3_451;
add.s64 	%rd917, %rd1, %rd45;
st.global.f32 	[%rd917+288], %f336;
$L__BB3_451:
setp.gt.u32 	%p374, %r911, 2;
@%p374 bra 	$L__BB3_453;
add.s64 	%rd918, %rd1, %rd45;
shl.b64 	%rd919, %rd46, 2;
add.s64 	%rd920, %rd918, %rd919;
mov.u32 	%r913, 0;
st.global.u32 	[%rd920+292], %r913;
$L__BB3_453:
")
    mut r = buf_str(b, "mul.lo.s32 	%r915, %r1, 13;
setp.ge.s32 	%p375, %r915, %r88;
@%p375 bra 	$L__BB3_464;
abs.f32 	%f990, %f1490;
mov.b32 	%r916, %f990;
mov.u32 	%r917, 31;
mov.u32 	%r918, 16;
mov.u32 	%r919, -1;
shfl.sync.bfly.b32 	%r920|%p376, %r916, %r918, %r917, %r919;
mov.b32 	%f991, %r920;
max.f32 	%f992, %f990, %f991;
mov.b32 	%r921, %f992;
mov.u32 	%r922, 8;
shfl.sync.bfly.b32 	%r923|%p377, %r921, %r922, %r917, %r919;
mov.b32 	%f993, %r923;
max.f32 	%f994, %f992, %f993;
mov.b32 	%r924, %f994;
mov.u32 	%r925, 4;
shfl.sync.bfly.b32 	%r926|%p378, %r924, %r925, %r917, %r919;
mov.b32 	%f995, %r926;
max.f32 	%f996, %f994, %f995;
mov.b32 	%r927, %f996;
mov.u32 	%r928, 2;
shfl.sync.bfly.b32 	%r929|%p379, %r927, %r928, %r917, %r919;
mov.b32 	%f997, %r929;
max.f32 	%f998, %f996, %f997;
mov.b32 	%r930, %f998;
mov.u32 	%r931, 1;
shfl.sync.bfly.b32 	%r932|%p380, %r930, %r931, %r917, %r919;
mov.b32 	%f999, %r932;
max.f32 	%f337, %f998, %f999;
bar.sync 	0;
and.b32  	%r933, %r2, 31;
setp.ne.s32 	%p381, %r933, 0;
@%p381 bra 	$L__BB3_456;
st.shared.f32 	[%r18], %f337;
$L__BB3_456:
bar.sync 	0;
ld.shared.f32 	%f1000, [%r19];
mov.u32 	%r1442, 0;
max.f32 	%f1001, %f337, %f1000;
ld.shared.f32 	%f1002, [%r19+4];
max.f32 	%f1003, %f1001, %f1002;
ld.shared.f32 	%f1004, [%r19+8];
max.f32 	%f1005, %f1003, %f1004;
ld.shared.f32 	%f1006, [%r19+12];
max.f32 	%f1007, %f1005, %f1006;
ld.shared.f32 	%f1008, [%r19+16];
max.f32 	%f1009, %f1007, %f1008;
ld.shared.f32 	%f1010, [%r19+20];
max.f32 	%f1011, %f1009, %f1010;
ld.shared.f32 	%f1012, [%r19+24];
max.f32 	%f1013, %f1011, %f1012;
ld.shared.f32 	%f1014, [%r19+28];
max.f32 	%f1015, %f1013, %f1014;
mov.f32 	%f1016, 0f42FE0000;
div.rn.f32 	%f338, %f1015, %f1016;
setp.eq.f32 	%p382, %f338, 0f00000000;
@%p382 bra 	$L__BB3_458;
div.rn.f32 	%f1017, %f1490, %f338;
cvt.rni.f32.f32 	%f1018, %f1017;
mov.f32 	%f1019, 0fC2FE0000;
max.f32 	%f1020, %f1018, %f1019;
min.f32 	%f1022, %f1020, %f1016;
")
    mut r = buf_str(b, "cvt.rzi.s32.f32 	%r1442, %f1022;
$L__BB3_458:
shr.s32 	%r936, %r88, 8;
mov.u32 	%r937, 8;
cvt.s64.s32 	%rd922, %r936;
mul.lo.s64 	%rd923, %rd922, %rd78;
shr.s32 	%r938, %r15, 8;
cvt.s64.s32 	%rd924, %r938;
add.s64 	%rd925, %rd923, %rd924;
mul.lo.s64 	%rd47, %rd925, 304;
and.b32  	%r939, %r2, 255;
cvt.u64.u32 	%rd48, %r939;
add.s64 	%rd926, %rd47, %rd48;
add.s64 	%rd927, %rd1, %rd926;
st.global.u8 	[%rd927], %r1442;
mov.u32 	%r940, 31;
mov.u32 	%r941, 1;
mov.u32 	%r942, -1;
shfl.sync.bfly.b32 	%r943|%p383, %r1442, %r941, %r940, %r942;
add.s32 	%r944, %r943, %r1442;
mov.u32 	%r945, 2;
shfl.sync.bfly.b32 	%r946|%p384, %r944, %r945, %r940, %r942;
add.s32 	%r947, %r944, %r946;
mov.u32 	%r948, 4;
shfl.sync.bfly.b32 	%r949|%p385, %r947, %r948, %r940, %r942;
add.s32 	%r950, %r947, %r949;
shfl.sync.bfly.b32 	%r951|%p386, %r950, %r937, %r940, %r942;
add.s32 	%r61, %r950, %r951;
and.b32  	%r952, %r2, 15;
setp.ne.s32 	%p387, %r952, 0;
@%p387 bra 	$L__BB3_460;
cvt.u32.u64 	%r953, %rd48;
add.s64 	%rd928, %rd1, %rd47;
shr.u32 	%r954, %r953, 4;
mul.wide.u32 	%rd929, %r954, 2;
add.s64 	%rd930, %rd928, %rd929;
st.global.u16 	[%rd930+256], %r61;
$L__BB3_460:
cvt.u32.u64 	%r955, %rd48;
setp.ne.s32 	%p388, %r955, 0;
@%p388 bra 	$L__BB3_462;
add.s64 	%rd931, %rd1, %rd47;
st.global.f32 	[%rd931+288], %f338;
$L__BB3_462:
setp.gt.u32 	%p389, %r955, 2;
@%p389 bra 	$L__BB3_464;
add.s64 	%rd932, %rd1, %rd47;
shl.b64 	%rd933, %rd48, 2;
add.s64 	%rd934, %rd932, %rd933;
mov.u32 	%r957, 0;
st.global.u32 	[%rd934+292], %r957;
$L__BB3_464:
mul.lo.s32 	%r959, %r1, 14;
setp.ge.s32 	%p390, %r959, %r88;
@%p390 bra 	$L__BB3_475;
abs.f32 	%f1023, %f1491;
mov.b32 	%r960, %f1023;
mov.u32 	%r961, 31;
mov.u32 	%r962, 16;
mov.u32 	%r963, -1;
shfl.sync.bfly.b32 	%r964|%p391, %r960, %r962, %r961, %r963;
mov.b32 	%f1024, %r964;
max.f32 	%f1025, %f1023, %f1024;
mov.b32 	%r965, %f1025;
")
    mut r = buf_str(b, "mov.u32 	%r966, 8;
shfl.sync.bfly.b32 	%r967|%p392, %r965, %r966, %r961, %r963;
mov.b32 	%f1026, %r967;
max.f32 	%f1027, %f1025, %f1026;
mov.b32 	%r968, %f1027;
mov.u32 	%r969, 4;
shfl.sync.bfly.b32 	%r970|%p393, %r968, %r969, %r961, %r963;
mov.b32 	%f1028, %r970;
max.f32 	%f1029, %f1027, %f1028;
mov.b32 	%r971, %f1029;
mov.u32 	%r972, 2;
shfl.sync.bfly.b32 	%r973|%p394, %r971, %r972, %r961, %r963;
mov.b32 	%f1030, %r973;
max.f32 	%f1031, %f1029, %f1030;
mov.b32 	%r974, %f1031;
mov.u32 	%r975, 1;
shfl.sync.bfly.b32 	%r976|%p395, %r974, %r975, %r961, %r963;
mov.b32 	%f1032, %r976;
max.f32 	%f339, %f1031, %f1032;
bar.sync 	0;
and.b32  	%r977, %r2, 31;
setp.ne.s32 	%p396, %r977, 0;
@%p396 bra 	$L__BB3_467;
st.shared.f32 	[%r18], %f339;
$L__BB3_467:
bar.sync 	0;
ld.shared.f32 	%f1033, [%r19];
mov.u32 	%r1443, 0;
max.f32 	%f1034, %f339, %f1033;
ld.shared.f32 	%f1035, [%r19+4];
max.f32 	%f1036, %f1034, %f1035;
ld.shared.f32 	%f1037, [%r19+8];
max.f32 	%f1038, %f1036, %f1037;
ld.shared.f32 	%f1039, [%r19+12];
max.f32 	%f1040, %f1038, %f1039;
ld.shared.f32 	%f1041, [%r19+16];
max.f32 	%f1042, %f1040, %f1041;
ld.shared.f32 	%f1043, [%r19+20];
max.f32 	%f1044, %f1042, %f1043;
ld.shared.f32 	%f1045, [%r19+24];
max.f32 	%f1046, %f1044, %f1045;
ld.shared.f32 	%f1047, [%r19+28];
max.f32 	%f1048, %f1046, %f1047;
mov.f32 	%f1049, 0f42FE0000;
div.rn.f32 	%f340, %f1048, %f1049;
setp.eq.f32 	%p397, %f340, 0f00000000;
@%p397 bra 	$L__BB3_469;
div.rn.f32 	%f1050, %f1491, %f340;
cvt.rni.f32.f32 	%f1051, %f1050;
mov.f32 	%f1052, 0fC2FE0000;
max.f32 	%f1053, %f1051, %f1052;
min.f32 	%f1055, %f1053, %f1049;
cvt.rzi.s32.f32 	%r1443, %f1055;
$L__BB3_469:
shr.s32 	%r980, %r88, 8;
mov.u32 	%r981, 8;
cvt.s64.s32 	%rd936, %r980;
mul.lo.s64 	%rd937, %rd936, %rd78;
shr.s32 	%r982, %r16, 8;
cvt.s64.s32 	%rd938, %r982;
add.s64 	%rd939, %rd937, %rd938;
mul.lo.s64 	%rd49, %rd939, 304;
and.b32  	%r983, %r2, 255;
cvt.u64.u32 	%rd50, %r983;
")
    mut r = buf_str(b, "add.s64 	%rd940, %rd49, %rd50;
add.s64 	%rd941, %rd1, %rd940;
st.global.u8 	[%rd941], %r1443;
mov.u32 	%r984, 31;
mov.u32 	%r985, 1;
mov.u32 	%r986, -1;
shfl.sync.bfly.b32 	%r987|%p398, %r1443, %r985, %r984, %r986;
add.s32 	%r988, %r987, %r1443;
mov.u32 	%r989, 2;
shfl.sync.bfly.b32 	%r990|%p399, %r988, %r989, %r984, %r986;
add.s32 	%r991, %r988, %r990;
mov.u32 	%r992, 4;
shfl.sync.bfly.b32 	%r993|%p400, %r991, %r992, %r984, %r986;
add.s32 	%r994, %r991, %r993;
shfl.sync.bfly.b32 	%r995|%p401, %r994, %r981, %r984, %r986;
add.s32 	%r64, %r994, %r995;
and.b32  	%r996, %r2, 15;
setp.ne.s32 	%p402, %r996, 0;
@%p402 bra 	$L__BB3_471;
cvt.u32.u64 	%r997, %rd50;
add.s64 	%rd942, %rd1, %rd49;
shr.u32 	%r998, %r997, 4;
mul.wide.u32 	%rd943, %r998, 2;
add.s64 	%rd944, %rd942, %rd943;
st.global.u16 	[%rd944+256], %r64;
$L__BB3_471:
cvt.u32.u64 	%r999, %rd50;
setp.ne.s32 	%p403, %r999, 0;
@%p403 bra 	$L__BB3_473;
add.s64 	%rd945, %rd1, %rd49;
st.global.f32 	[%rd945+288], %f340;
$L__BB3_473:
setp.gt.u32 	%p404, %r999, 2;
@%p404 bra 	$L__BB3_475;
add.s64 	%rd946, %rd1, %rd49;
shl.b64 	%rd947, %rd50, 2;
add.s64 	%rd948, %rd946, %rd947;
mov.u32 	%r1001, 0;
st.global.u32 	[%rd948+292], %r1001;
$L__BB3_475:
mul.lo.s32 	%r1003, %r1, 15;
setp.ge.s32 	%p405, %r1003, %r88;
@%p405 bra 	$L__BB3_566;
abs.f32 	%f1056, %f1492;
mov.b32 	%r1004, %f1056;
mov.u32 	%r1005, 31;
mov.u32 	%r1006, 16;
mov.u32 	%r1007, -1;
shfl.sync.bfly.b32 	%r1008|%p406, %r1004, %r1006, %r1005, %r1007;
mov.b32 	%f1057, %r1008;
max.f32 	%f1058, %f1056, %f1057;
mov.b32 	%r1009, %f1058;
mov.u32 	%r1010, 8;
shfl.sync.bfly.b32 	%r1011|%p407, %r1009, %r1010, %r1005, %r1007;
mov.b32 	%f1059, %r1011;
max.f32 	%f1060, %f1058, %f1059;
mov.b32 	%r1012, %f1060;
mov.u32 	%r1013, 4;
shfl.sync.bfly.b32 	%r1014|%p408, %r1012, %r1013, %r1005, %r1007;
mov.b32 	%f1061, %r1014;
max.f32 	%f1062, %f1060, %f1061;
mov.b32 	%r1015, %f1062;
mov.u32 	%r1016, 2;
shfl.sync.bfly.b32 	%r1017|%p409, %r1015, %r1016, %r1005, %r1007;
")
    mut r = buf_str(b, "mov.b32 	%f1063, %r1017;
max.f32 	%f1064, %f1062, %f1063;
mov.b32 	%r1018, %f1064;
mov.u32 	%r1019, 1;
shfl.sync.bfly.b32 	%r1020|%p410, %r1018, %r1019, %r1005, %r1007;
mov.b32 	%f1065, %r1020;
max.f32 	%f341, %f1064, %f1065;
bar.sync 	0;
and.b32  	%r1021, %r2, 31;
setp.ne.s32 	%p411, %r1021, 0;
@%p411 bra 	$L__BB3_478;
st.shared.f32 	[%r18], %f341;
$L__BB3_478:
bar.sync 	0;
ld.shared.f32 	%f1066, [%r19];
mov.u32 	%r1444, 0;
max.f32 	%f1067, %f341, %f1066;
ld.shared.f32 	%f1068, [%r19+4];
max.f32 	%f1069, %f1067, %f1068;
ld.shared.f32 	%f1070, [%r19+8];
max.f32 	%f1071, %f1069, %f1070;
ld.shared.f32 	%f1072, [%r19+12];
max.f32 	%f1073, %f1071, %f1072;
ld.shared.f32 	%f1074, [%r19+16];
max.f32 	%f1075, %f1073, %f1074;
ld.shared.f32 	%f1076, [%r19+20];
max.f32 	%f1077, %f1075, %f1076;
ld.shared.f32 	%f1078, [%r19+24];
max.f32 	%f1079, %f1077, %f1078;
ld.shared.f32 	%f1080, [%r19+28];
max.f32 	%f1081, %f1079, %f1080;
mov.f32 	%f1082, 0f42FE0000;
div.rn.f32 	%f342, %f1081, %f1082;
setp.eq.f32 	%p412, %f342, 0f00000000;
@%p412 bra 	$L__BB3_480;
div.rn.f32 	%f1083, %f1492, %f342;
cvt.rni.f32.f32 	%f1084, %f1083;
mov.f32 	%f1085, 0fC2FE0000;
max.f32 	%f1086, %f1084, %f1085;
min.f32 	%f1088, %f1086, %f1082;
cvt.rzi.s32.f32 	%r1444, %f1088;
$L__BB3_480:
shr.s32 	%r1024, %r88, 8;
mov.u32 	%r1025, 8;
cvt.s64.s32 	%rd950, %r1024;
mul.lo.s64 	%rd951, %rd950, %rd78;
shr.s32 	%r1026, %r17, 8;
cvt.s64.s32 	%rd952, %r1026;
add.s64 	%rd953, %rd951, %rd952;
mul.lo.s64 	%rd51, %rd953, 304;
and.b32  	%r1027, %r2, 255;
cvt.u64.u32 	%rd52, %r1027;
add.s64 	%rd954, %rd51, %rd52;
add.s64 	%rd955, %rd1, %rd954;
st.global.u8 	[%rd955], %r1444;
mov.u32 	%r1028, 31;
mov.u32 	%r1029, 1;
mov.u32 	%r1030, -1;
shfl.sync.bfly.b32 	%r1031|%p413, %r1444, %r1029, %r1028, %r1030;
add.s32 	%r1032, %r1031, %r1444;
mov.u32 	%r1033, 2;
shfl.sync.bfly.b32 	%r1034|%p414, %r1032, %r1033, %r1028, %r1030;
add.s32 	%r1035, %r1032, %r1034;
mov.u32 	%r1036, 4;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r1037|%p415, %r1035, %r1036, %r1028, %r1030;
add.s32 	%r1038, %r1035, %r1037;
shfl.sync.bfly.b32 	%r1039|%p416, %r1038, %r1025, %r1028, %r1030;
add.s32 	%r67, %r1038, %r1039;
and.b32  	%r1040, %r2, 15;
setp.ne.s32 	%p417, %r1040, 0;
@%p417 bra 	$L__BB3_482;
cvt.u32.u64 	%r1041, %rd52;
add.s64 	%rd956, %rd1, %rd51;
shr.u32 	%r1042, %r1041, 4;
mul.wide.u32 	%rd957, %r1042, 2;
add.s64 	%rd958, %rd956, %rd957;
st.global.u16 	[%rd958+256], %r67;
$L__BB3_482:
cvt.u32.u64 	%r1043, %rd52;
setp.ne.s32 	%p418, %r1043, 0;
@%p418 bra 	$L__BB3_484;
add.s64 	%rd959, %rd1, %rd51;
st.global.f32 	[%rd959+288], %f342;
$L__BB3_484:
setp.gt.u32 	%p419, %r1043, 2;
@%p419 bra 	$L__BB3_566;
add.s64 	%rd960, %rd1, %rd51;
shl.b64 	%rd961, %rd52, 2;
add.s64 	%rd962, %rd960, %rd961;
mov.u32 	%r1045, 0;
st.global.u32 	[%rd962+292], %r1045;
bra.uni 	$L__BB3_566;
$L__BB3_486:
add.s32 	%r68, %r88, 31;
and.b32  	%r69, %r68, -32;
and.b32  	%r70, %r2, 31;
and.b32  	%r71, %r2, -32;
setp.ge.u32 	%p420, %r71, %r69;
@%p420 bra 	$L__BB3_491;
setp.lt.s32 	%p421, %r2, %r88;
selp.f32 	%f343, %f1477, 0f00000000, %p421;
abs.f32 	%f1089, %f343;
mov.b32 	%r1046, %f1089;
mov.u32 	%r1047, 31;
mov.u32 	%r1048, 16;
mov.u32 	%r1049, -1;
shfl.sync.bfly.b32 	%r1050|%p422, %r1046, %r1048, %r1047, %r1049;
mov.b32 	%f1090, %r1050;
max.f32 	%f1091, %f1089, %f1090;
mov.b32 	%r1051, %f1091;
mov.u32 	%r1052, 8;
shfl.sync.bfly.b32 	%r1053|%p423, %r1051, %r1052, %r1047, %r1049;
mov.b32 	%f1092, %r1053;
max.f32 	%f1093, %f1091, %f1092;
mov.b32 	%r1054, %f1093;
mov.u32 	%r1055, 4;
shfl.sync.bfly.b32 	%r1056|%p424, %r1054, %r1055, %r1047, %r1049;
mov.b32 	%f1094, %r1056;
max.f32 	%f1095, %f1093, %f1094;
mov.b32 	%r1057, %f1095;
mov.u32 	%r1058, 2;
shfl.sync.bfly.b32 	%r1059|%p425, %r1057, %r1058, %r1047, %r1049;
mov.b32 	%f1096, %r1059;
max.f32 	%f1097, %f1095, %f1096;
mov.b32 	%r1060, %f1097;
mov.u32 	%r1061, 1;
shfl.sync.bfly.b32 	%r1062|%p426, %r1060, %r1061, %r1047, %r1049;
mov.b32 	%f1098, %r1062;
")
    mut r = buf_str(b, "max.f32 	%f1099, %f1097, %f1098;
mov.f32 	%f1100, 0f42FE0000;
div.rn.f32 	%f344, %f1099, %f1100;
setp.eq.f32 	%p427, %f344, 0f00000000;
or.pred  	%p429, %p1, %p427;
mov.u16 	%rs49, 0;
@%p429 bra 	$L__BB3_489;
div.rn.f32 	%f1101, %f343, %f344;
cvt.rni.f32.f32 	%f1102, %f1101;
mov.f32 	%f1103, 0fC2FE0000;
max.f32 	%f1104, %f1102, %f1103;
min.f32 	%f1106, %f1104, %f1100;
cvt.rzi.s32.f32 	%r1063, %f1106;
cvt.u16.u32 	%rs49, %r1063;
$L__BB3_489:
shr.s32 	%r1065, %r68, 5;
cvt.s64.s32 	%rd964, %r1065;
mul.lo.s64 	%rd53, %rd964, %rd78;
shl.b64 	%rd965, %rd53, 5;
cvt.u64.u32 	%rd966, %r70;
or.b64  	%rd967, %rd965, %rd966;
cvt.s64.s32 	%rd968, %r71;
add.s64 	%rd969, %rd967, %rd968;
cvta.to.global.u64 	%rd970, %rd74;
add.s64 	%rd971, %rd970, %rd969;
st.global.u8 	[%rd971], %rs49;
setp.ne.s32 	%p430, %r70, 0;
@%p430 bra 	$L__BB3_491;
shr.s32 	%r1066, %r2, 5;
cvt.s64.s32 	%rd972, %r1066;
add.s64 	%rd973, %rd53, %rd972;
cvta.to.global.u64 	%rd974, %rd75;
shl.b64 	%rd975, %rd973, 2;
add.s64 	%rd976, %rd974, %rd975;
st.global.f32 	[%rd976], %f344;
$L__BB3_491:
add.s32 	%r72, %r1, %r71;
setp.ge.u32 	%p431, %r72, %r69;
@%p431 bra 	$L__BB3_496;
add.s32 	%r1424, %r1, %r2;
setp.lt.s32 	%p432, %r1424, %r88;
selp.f32 	%f345, %f1478, 0f00000000, %p432;
abs.f32 	%f1107, %f345;
mov.b32 	%r1068, %f1107;
mov.u32 	%r1069, 31;
mov.u32 	%r1070, 16;
mov.u32 	%r1071, -1;
shfl.sync.bfly.b32 	%r1072|%p433, %r1068, %r1070, %r1069, %r1071;
mov.b32 	%f1108, %r1072;
max.f32 	%f1109, %f1107, %f1108;
mov.b32 	%r1073, %f1109;
mov.u32 	%r1074, 8;
shfl.sync.bfly.b32 	%r1075|%p434, %r1073, %r1074, %r1069, %r1071;
mov.b32 	%f1110, %r1075;
max.f32 	%f1111, %f1109, %f1110;
mov.b32 	%r1076, %f1111;
mov.u32 	%r1077, 4;
shfl.sync.bfly.b32 	%r1078|%p435, %r1076, %r1077, %r1069, %r1071;
mov.b32 	%f1112, %r1078;
max.f32 	%f1113, %f1111, %f1112;
mov.b32 	%r1079, %f1113;
mov.u32 	%r1080, 2;
shfl.sync.bfly.b32 	%r1081|%p436, %r1079, %r1080, %r1069, %r1071;
mov.b32 	%f1114, %r1081;
")
    mut r = buf_str(b, "max.f32 	%f1115, %f1113, %f1114;
mov.b32 	%r1082, %f1115;
mov.u32 	%r1083, 1;
shfl.sync.bfly.b32 	%r1084|%p437, %r1082, %r1083, %r1069, %r1071;
mov.b32 	%f1116, %r1084;
max.f32 	%f1117, %f1115, %f1116;
mov.f32 	%f1118, 0f42FE0000;
div.rn.f32 	%f346, %f1117, %f1118;
setp.eq.f32 	%p438, %f346, 0f00000000;
or.pred  	%p440, %p2, %p438;
mov.u16 	%rs50, 0;
@%p440 bra 	$L__BB3_494;
div.rn.f32 	%f1119, %f345, %f346;
cvt.rni.f32.f32 	%f1120, %f1119;
mov.f32 	%f1121, 0fC2FE0000;
max.f32 	%f1122, %f1120, %f1121;
min.f32 	%f1124, %f1122, %f1118;
cvt.rzi.s32.f32 	%r1085, %f1124;
cvt.u16.u32 	%rs50, %r1085;
$L__BB3_494:
add.s32 	%r1425, %r1, %r2;
shr.s32 	%r1087, %r68, 5;
cvt.s64.s32 	%rd978, %r1087;
mul.lo.s64 	%rd54, %rd978, %rd78;
shl.b64 	%rd979, %rd54, 5;
and.b32  	%r1088, %r1425, -32;
cvt.s64.s32 	%rd980, %r1088;
cvt.u64.u32 	%rd981, %r70;
or.b64  	%rd982, %rd979, %rd981;
add.s64 	%rd983, %rd982, %rd980;
cvta.to.global.u64 	%rd984, %rd74;
add.s64 	%rd985, %rd984, %rd983;
st.global.u8 	[%rd985], %rs50;
setp.ne.s32 	%p441, %r70, 0;
@%p441 bra 	$L__BB3_496;
add.s32 	%r1426, %r1, %r2;
shr.s32 	%r1089, %r1426, 5;
cvt.s64.s32 	%rd986, %r1089;
add.s64 	%rd987, %rd54, %rd986;
cvta.to.global.u64 	%rd988, %rd75;
shl.b64 	%rd989, %rd987, 2;
add.s64 	%rd990, %rd988, %rd989;
st.global.f32 	[%rd990], %f346;
$L__BB3_496:
add.s32 	%r73, %r72, %r1;
setp.ge.u32 	%p442, %r73, %r69;
@%p442 bra 	$L__BB3_501;
setp.lt.s32 	%p443, %r4, %r88;
selp.f32 	%f347, %f1479, 0f00000000, %p443;
abs.f32 	%f1125, %f347;
mov.b32 	%r1091, %f1125;
mov.u32 	%r1092, 31;
mov.u32 	%r1093, 16;
mov.u32 	%r1094, -1;
shfl.sync.bfly.b32 	%r1095|%p444, %r1091, %r1093, %r1092, %r1094;
mov.b32 	%f1126, %r1095;
max.f32 	%f1127, %f1125, %f1126;
mov.b32 	%r1096, %f1127;
mov.u32 	%r1097, 8;
shfl.sync.bfly.b32 	%r1098|%p445, %r1096, %r1097, %r1092, %r1094;
mov.b32 	%f1128, %r1098;
max.f32 	%f1129, %f1127, %f1128;
mov.b32 	%r1099, %f1129;
mov.u32 	%r1100, 4;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r1101|%p446, %r1099, %r1100, %r1092, %r1094;
mov.b32 	%f1130, %r1101;
max.f32 	%f1131, %f1129, %f1130;
mov.b32 	%r1102, %f1131;
mov.u32 	%r1103, 2;
shfl.sync.bfly.b32 	%r1104|%p447, %r1102, %r1103, %r1092, %r1094;
mov.b32 	%f1132, %r1104;
max.f32 	%f1133, %f1131, %f1132;
mov.b32 	%r1105, %f1133;
mov.u32 	%r1106, 1;
shfl.sync.bfly.b32 	%r1107|%p448, %r1105, %r1106, %r1092, %r1094;
mov.b32 	%f1134, %r1107;
max.f32 	%f1135, %f1133, %f1134;
mov.f32 	%f1136, 0f42FE0000;
div.rn.f32 	%f348, %f1135, %f1136;
setp.eq.f32 	%p449, %f348, 0f00000000;
or.pred  	%p451, %p3, %p449;
mov.u16 	%rs51, 0;
@%p451 bra 	$L__BB3_499;
div.rn.f32 	%f1137, %f347, %f348;
cvt.rni.f32.f32 	%f1138, %f1137;
mov.f32 	%f1139, 0fC2FE0000;
max.f32 	%f1140, %f1138, %f1139;
min.f32 	%f1142, %f1140, %f1136;
cvt.rzi.s32.f32 	%r1108, %f1142;
cvt.u16.u32 	%rs51, %r1108;
$L__BB3_499:
shr.s32 	%r1110, %r68, 5;
cvt.s64.s32 	%rd992, %r1110;
mul.lo.s64 	%rd55, %rd992, %rd78;
shl.b64 	%rd993, %rd55, 5;
and.b32  	%r1111, %r4, -32;
cvt.s64.s32 	%rd994, %r1111;
cvt.u64.u32 	%rd995, %r70;
or.b64  	%rd996, %rd993, %rd995;
add.s64 	%rd997, %rd996, %rd994;
cvta.to.global.u64 	%rd998, %rd74;
add.s64 	%rd999, %rd998, %rd997;
st.global.u8 	[%rd999], %rs51;
setp.ne.s32 	%p452, %r70, 0;
@%p452 bra 	$L__BB3_501;
shr.s32 	%r1112, %r4, 5;
cvt.s64.s32 	%rd1000, %r1112;
add.s64 	%rd1001, %rd55, %rd1000;
cvta.to.global.u64 	%rd1002, %rd75;
shl.b64 	%rd1003, %rd1001, 2;
add.s64 	%rd1004, %rd1002, %rd1003;
st.global.f32 	[%rd1004], %f348;
$L__BB3_501:
add.s32 	%r74, %r73, %r1;
setp.ge.u32 	%p453, %r74, %r69;
@%p453 bra 	$L__BB3_506;
setp.lt.s32 	%p454, %r5, %r88;
selp.f32 	%f349, %f1480, 0f00000000, %p454;
abs.f32 	%f1143, %f349;
mov.b32 	%r1114, %f1143;
mov.u32 	%r1115, 31;
mov.u32 	%r1116, 16;
mov.u32 	%r1117, -1;
shfl.sync.bfly.b32 	%r1118|%p455, %r1114, %r1116, %r1115, %r1117;
mov.b32 	%f1144, %r1118;
max.f32 	%f1145, %f1143, %f1144;
mov.b32 	%r1119, %f1145;
mov.u32 	%r1120, 8;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r1121|%p456, %r1119, %r1120, %r1115, %r1117;
mov.b32 	%f1146, %r1121;
max.f32 	%f1147, %f1145, %f1146;
mov.b32 	%r1122, %f1147;
mov.u32 	%r1123, 4;
shfl.sync.bfly.b32 	%r1124|%p457, %r1122, %r1123, %r1115, %r1117;
mov.b32 	%f1148, %r1124;
max.f32 	%f1149, %f1147, %f1148;
mov.b32 	%r1125, %f1149;
mov.u32 	%r1126, 2;
shfl.sync.bfly.b32 	%r1127|%p458, %r1125, %r1126, %r1115, %r1117;
mov.b32 	%f1150, %r1127;
max.f32 	%f1151, %f1149, %f1150;
mov.b32 	%r1128, %f1151;
mov.u32 	%r1129, 1;
shfl.sync.bfly.b32 	%r1130|%p459, %r1128, %r1129, %r1115, %r1117;
mov.b32 	%f1152, %r1130;
max.f32 	%f1153, %f1151, %f1152;
mov.f32 	%f1154, 0f42FE0000;
div.rn.f32 	%f350, %f1153, %f1154;
setp.eq.f32 	%p460, %f350, 0f00000000;
or.pred  	%p462, %p4, %p460;
mov.u16 	%rs52, 0;
@%p462 bra 	$L__BB3_504;
div.rn.f32 	%f1155, %f349, %f350;
cvt.rni.f32.f32 	%f1156, %f1155;
mov.f32 	%f1157, 0fC2FE0000;
max.f32 	%f1158, %f1156, %f1157;
min.f32 	%f1160, %f1158, %f1154;
cvt.rzi.s32.f32 	%r1131, %f1160;
cvt.u16.u32 	%rs52, %r1131;
$L__BB3_504:
shr.s32 	%r1133, %r68, 5;
cvt.s64.s32 	%rd1006, %r1133;
mul.lo.s64 	%rd56, %rd1006, %rd78;
shl.b64 	%rd1007, %rd56, 5;
and.b32  	%r1134, %r5, -32;
cvt.s64.s32 	%rd1008, %r1134;
cvt.u64.u32 	%rd1009, %r70;
or.b64  	%rd1010, %rd1007, %rd1009;
add.s64 	%rd1011, %rd1010, %rd1008;
cvta.to.global.u64 	%rd1012, %rd74;
add.s64 	%rd1013, %rd1012, %rd1011;
st.global.u8 	[%rd1013], %rs52;
setp.ne.s32 	%p463, %r70, 0;
@%p463 bra 	$L__BB3_506;
shr.s32 	%r1135, %r5, 5;
cvt.s64.s32 	%rd1014, %r1135;
add.s64 	%rd1015, %rd56, %rd1014;
cvta.to.global.u64 	%rd1016, %rd75;
shl.b64 	%rd1017, %rd1015, 2;
add.s64 	%rd1018, %rd1016, %rd1017;
st.global.f32 	[%rd1018], %f350;
$L__BB3_506:
add.s32 	%r75, %r74, %r1;
setp.ge.u32 	%p464, %r75, %r69;
@%p464 bra 	$L__BB3_511;
setp.lt.s32 	%p465, %r6, %r88;
selp.f32 	%f351, %f1481, 0f00000000, %p465;
abs.f32 	%f1161, %f351;
mov.b32 	%r1137, %f1161;
mov.u32 	%r1138, 31;
mov.u32 	%r1139, 16;
mov.u32 	%r1140, -1;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r1141|%p466, %r1137, %r1139, %r1138, %r1140;
mov.b32 	%f1162, %r1141;
max.f32 	%f1163, %f1161, %f1162;
mov.b32 	%r1142, %f1163;
mov.u32 	%r1143, 8;
shfl.sync.bfly.b32 	%r1144|%p467, %r1142, %r1143, %r1138, %r1140;
mov.b32 	%f1164, %r1144;
max.f32 	%f1165, %f1163, %f1164;
mov.b32 	%r1145, %f1165;
mov.u32 	%r1146, 4;
shfl.sync.bfly.b32 	%r1147|%p468, %r1145, %r1146, %r1138, %r1140;
mov.b32 	%f1166, %r1147;
max.f32 	%f1167, %f1165, %f1166;
mov.b32 	%r1148, %f1167;
mov.u32 	%r1149, 2;
shfl.sync.bfly.b32 	%r1150|%p469, %r1148, %r1149, %r1138, %r1140;
mov.b32 	%f1168, %r1150;
max.f32 	%f1169, %f1167, %f1168;
mov.b32 	%r1151, %f1169;
mov.u32 	%r1152, 1;
shfl.sync.bfly.b32 	%r1153|%p470, %r1151, %r1152, %r1138, %r1140;
mov.b32 	%f1170, %r1153;
max.f32 	%f1171, %f1169, %f1170;
mov.f32 	%f1172, 0f42FE0000;
div.rn.f32 	%f352, %f1171, %f1172;
setp.eq.f32 	%p471, %f352, 0f00000000;
or.pred  	%p473, %p5, %p471;
mov.u16 	%rs53, 0;
@%p473 bra 	$L__BB3_509;
div.rn.f32 	%f1173, %f351, %f352;
cvt.rni.f32.f32 	%f1174, %f1173;
mov.f32 	%f1175, 0fC2FE0000;
max.f32 	%f1176, %f1174, %f1175;
min.f32 	%f1178, %f1176, %f1172;
cvt.rzi.s32.f32 	%r1154, %f1178;
cvt.u16.u32 	%rs53, %r1154;
$L__BB3_509:
shr.s32 	%r1156, %r68, 5;
cvt.s64.s32 	%rd1020, %r1156;
mul.lo.s64 	%rd57, %rd1020, %rd78;
shl.b64 	%rd1021, %rd57, 5;
and.b32  	%r1157, %r6, -32;
cvt.s64.s32 	%rd1022, %r1157;
cvt.u64.u32 	%rd1023, %r70;
or.b64  	%rd1024, %rd1021, %rd1023;
add.s64 	%rd1025, %rd1024, %rd1022;
cvta.to.global.u64 	%rd1026, %rd74;
add.s64 	%rd1027, %rd1026, %rd1025;
st.global.u8 	[%rd1027], %rs53;
setp.ne.s32 	%p474, %r70, 0;
@%p474 bra 	$L__BB3_511;
shr.s32 	%r1158, %r6, 5;
cvt.s64.s32 	%rd1028, %r1158;
add.s64 	%rd1029, %rd57, %rd1028;
cvta.to.global.u64 	%rd1030, %rd75;
shl.b64 	%rd1031, %rd1029, 2;
add.s64 	%rd1032, %rd1030, %rd1031;
st.global.f32 	[%rd1032], %f352;
$L__BB3_511:
add.s32 	%r76, %r75, %r1;
setp.ge.u32 	%p475, %r76, %r69;
@%p475 bra 	$L__BB3_516;
setp.lt.s32 	%p476, %r7, %r88;
selp.f32 	%f353, %f1482, 0f00000000, %p476;
")
    mut r = buf_str(b, "abs.f32 	%f1179, %f353;
mov.b32 	%r1160, %f1179;
mov.u32 	%r1161, 31;
mov.u32 	%r1162, 16;
mov.u32 	%r1163, -1;
shfl.sync.bfly.b32 	%r1164|%p477, %r1160, %r1162, %r1161, %r1163;
mov.b32 	%f1180, %r1164;
max.f32 	%f1181, %f1179, %f1180;
mov.b32 	%r1165, %f1181;
mov.u32 	%r1166, 8;
shfl.sync.bfly.b32 	%r1167|%p478, %r1165, %r1166, %r1161, %r1163;
mov.b32 	%f1182, %r1167;
max.f32 	%f1183, %f1181, %f1182;
mov.b32 	%r1168, %f1183;
mov.u32 	%r1169, 4;
shfl.sync.bfly.b32 	%r1170|%p479, %r1168, %r1169, %r1161, %r1163;
mov.b32 	%f1184, %r1170;
max.f32 	%f1185, %f1183, %f1184;
mov.b32 	%r1171, %f1185;
mov.u32 	%r1172, 2;
shfl.sync.bfly.b32 	%r1173|%p480, %r1171, %r1172, %r1161, %r1163;
mov.b32 	%f1186, %r1173;
max.f32 	%f1187, %f1185, %f1186;
mov.b32 	%r1174, %f1187;
mov.u32 	%r1175, 1;
shfl.sync.bfly.b32 	%r1176|%p481, %r1174, %r1175, %r1161, %r1163;
mov.b32 	%f1188, %r1176;
max.f32 	%f1189, %f1187, %f1188;
mov.f32 	%f1190, 0f42FE0000;
div.rn.f32 	%f354, %f1189, %f1190;
setp.eq.f32 	%p482, %f354, 0f00000000;
or.pred  	%p484, %p6, %p482;
mov.u16 	%rs54, 0;
@%p484 bra 	$L__BB3_514;
div.rn.f32 	%f1191, %f353, %f354;
cvt.rni.f32.f32 	%f1192, %f1191;
mov.f32 	%f1193, 0fC2FE0000;
max.f32 	%f1194, %f1192, %f1193;
min.f32 	%f1196, %f1194, %f1190;
cvt.rzi.s32.f32 	%r1177, %f1196;
cvt.u16.u32 	%rs54, %r1177;
$L__BB3_514:
shr.s32 	%r1179, %r68, 5;
cvt.s64.s32 	%rd1034, %r1179;
mul.lo.s64 	%rd58, %rd1034, %rd78;
shl.b64 	%rd1035, %rd58, 5;
and.b32  	%r1180, %r7, -32;
cvt.s64.s32 	%rd1036, %r1180;
cvt.u64.u32 	%rd1037, %r70;
or.b64  	%rd1038, %rd1035, %rd1037;
add.s64 	%rd1039, %rd1038, %rd1036;
cvta.to.global.u64 	%rd1040, %rd74;
add.s64 	%rd1041, %rd1040, %rd1039;
st.global.u8 	[%rd1041], %rs54;
setp.ne.s32 	%p485, %r70, 0;
@%p485 bra 	$L__BB3_516;
shr.s32 	%r1181, %r7, 5;
cvt.s64.s32 	%rd1042, %r1181;
add.s64 	%rd1043, %rd58, %rd1042;
cvta.to.global.u64 	%rd1044, %rd75;
shl.b64 	%rd1045, %rd1043, 2;
add.s64 	%rd1046, %rd1044, %rd1045;
st.global.f32 	[%rd1046], %f354;
$L__BB3_516:
")
    mut r = buf_str(b, "add.s32 	%r77, %r76, %r1;
setp.ge.u32 	%p486, %r77, %r69;
@%p486 bra 	$L__BB3_521;
setp.lt.s32 	%p487, %r8, %r88;
selp.f32 	%f355, %f1483, 0f00000000, %p487;
abs.f32 	%f1197, %f355;
mov.b32 	%r1183, %f1197;
mov.u32 	%r1184, 31;
mov.u32 	%r1185, 16;
mov.u32 	%r1186, -1;
shfl.sync.bfly.b32 	%r1187|%p488, %r1183, %r1185, %r1184, %r1186;
mov.b32 	%f1198, %r1187;
max.f32 	%f1199, %f1197, %f1198;
mov.b32 	%r1188, %f1199;
mov.u32 	%r1189, 8;
shfl.sync.bfly.b32 	%r1190|%p489, %r1188, %r1189, %r1184, %r1186;
mov.b32 	%f1200, %r1190;
max.f32 	%f1201, %f1199, %f1200;
mov.b32 	%r1191, %f1201;
mov.u32 	%r1192, 4;
shfl.sync.bfly.b32 	%r1193|%p490, %r1191, %r1192, %r1184, %r1186;
mov.b32 	%f1202, %r1193;
max.f32 	%f1203, %f1201, %f1202;
mov.b32 	%r1194, %f1203;
mov.u32 	%r1195, 2;
shfl.sync.bfly.b32 	%r1196|%p491, %r1194, %r1195, %r1184, %r1186;
mov.b32 	%f1204, %r1196;
max.f32 	%f1205, %f1203, %f1204;
mov.b32 	%r1197, %f1205;
mov.u32 	%r1198, 1;
shfl.sync.bfly.b32 	%r1199|%p492, %r1197, %r1198, %r1184, %r1186;
mov.b32 	%f1206, %r1199;
max.f32 	%f1207, %f1205, %f1206;
mov.f32 	%f1208, 0f42FE0000;
div.rn.f32 	%f356, %f1207, %f1208;
setp.eq.f32 	%p493, %f356, 0f00000000;
or.pred  	%p495, %p7, %p493;
mov.u16 	%rs55, 0;
@%p495 bra 	$L__BB3_519;
div.rn.f32 	%f1209, %f355, %f356;
cvt.rni.f32.f32 	%f1210, %f1209;
mov.f32 	%f1211, 0fC2FE0000;
max.f32 	%f1212, %f1210, %f1211;
min.f32 	%f1214, %f1212, %f1208;
cvt.rzi.s32.f32 	%r1200, %f1214;
cvt.u16.u32 	%rs55, %r1200;
$L__BB3_519:
shr.s32 	%r1202, %r68, 5;
cvt.s64.s32 	%rd1048, %r1202;
mul.lo.s64 	%rd59, %rd1048, %rd78;
shl.b64 	%rd1049, %rd59, 5;
and.b32  	%r1203, %r8, -32;
cvt.s64.s32 	%rd1050, %r1203;
cvt.u64.u32 	%rd1051, %r70;
or.b64  	%rd1052, %rd1049, %rd1051;
add.s64 	%rd1053, %rd1052, %rd1050;
cvta.to.global.u64 	%rd1054, %rd74;
add.s64 	%rd1055, %rd1054, %rd1053;
st.global.u8 	[%rd1055], %rs55;
setp.ne.s32 	%p496, %r70, 0;
@%p496 bra 	$L__BB3_521;
shr.s32 	%r1204, %r8, 5;
cvt.s64.s32 	%rd1056, %r1204;
add.s64 	%rd1057, %rd59, %rd1056;
")
    mut r = buf_str(b, "cvta.to.global.u64 	%rd1058, %rd75;
shl.b64 	%rd1059, %rd1057, 2;
add.s64 	%rd1060, %rd1058, %rd1059;
st.global.f32 	[%rd1060], %f356;
$L__BB3_521:
add.s32 	%r78, %r77, %r1;
setp.ge.u32 	%p497, %r78, %r69;
@%p497 bra 	$L__BB3_526;
setp.lt.s32 	%p498, %r9, %r88;
selp.f32 	%f357, %f1484, 0f00000000, %p498;
abs.f32 	%f1215, %f357;
mov.b32 	%r1206, %f1215;
mov.u32 	%r1207, 31;
mov.u32 	%r1208, 16;
mov.u32 	%r1209, -1;
shfl.sync.bfly.b32 	%r1210|%p499, %r1206, %r1208, %r1207, %r1209;
mov.b32 	%f1216, %r1210;
max.f32 	%f1217, %f1215, %f1216;
mov.b32 	%r1211, %f1217;
mov.u32 	%r1212, 8;
shfl.sync.bfly.b32 	%r1213|%p500, %r1211, %r1212, %r1207, %r1209;
mov.b32 	%f1218, %r1213;
max.f32 	%f1219, %f1217, %f1218;
mov.b32 	%r1214, %f1219;
mov.u32 	%r1215, 4;
shfl.sync.bfly.b32 	%r1216|%p501, %r1214, %r1215, %r1207, %r1209;
mov.b32 	%f1220, %r1216;
max.f32 	%f1221, %f1219, %f1220;
mov.b32 	%r1217, %f1221;
mov.u32 	%r1218, 2;
shfl.sync.bfly.b32 	%r1219|%p502, %r1217, %r1218, %r1207, %r1209;
mov.b32 	%f1222, %r1219;
max.f32 	%f1223, %f1221, %f1222;
mov.b32 	%r1220, %f1223;
mov.u32 	%r1221, 1;
shfl.sync.bfly.b32 	%r1222|%p503, %r1220, %r1221, %r1207, %r1209;
mov.b32 	%f1224, %r1222;
max.f32 	%f1225, %f1223, %f1224;
mov.f32 	%f1226, 0f42FE0000;
div.rn.f32 	%f358, %f1225, %f1226;
setp.eq.f32 	%p504, %f358, 0f00000000;
or.pred  	%p506, %p8, %p504;
mov.u16 	%rs56, 0;
@%p506 bra 	$L__BB3_524;
div.rn.f32 	%f1227, %f357, %f358;
cvt.rni.f32.f32 	%f1228, %f1227;
mov.f32 	%f1229, 0fC2FE0000;
max.f32 	%f1230, %f1228, %f1229;
min.f32 	%f1232, %f1230, %f1226;
cvt.rzi.s32.f32 	%r1223, %f1232;
cvt.u16.u32 	%rs56, %r1223;
$L__BB3_524:
shr.s32 	%r1225, %r68, 5;
cvt.s64.s32 	%rd1062, %r1225;
mul.lo.s64 	%rd60, %rd1062, %rd78;
shl.b64 	%rd1063, %rd60, 5;
and.b32  	%r1226, %r9, -32;
cvt.s64.s32 	%rd1064, %r1226;
cvt.u64.u32 	%rd1065, %r70;
or.b64  	%rd1066, %rd1063, %rd1065;
add.s64 	%rd1067, %rd1066, %rd1064;
cvta.to.global.u64 	%rd1068, %rd74;
add.s64 	%rd1069, %rd1068, %rd1067;
st.global.u8 	[%rd1069], %rs56;
")
    mut r = buf_str(b, "setp.ne.s32 	%p507, %r70, 0;
@%p507 bra 	$L__BB3_526;
shr.s32 	%r1227, %r9, 5;
cvt.s64.s32 	%rd1070, %r1227;
add.s64 	%rd1071, %rd60, %rd1070;
cvta.to.global.u64 	%rd1072, %rd75;
shl.b64 	%rd1073, %rd1071, 2;
add.s64 	%rd1074, %rd1072, %rd1073;
st.global.f32 	[%rd1074], %f358;
$L__BB3_526:
add.s32 	%r79, %r78, %r1;
setp.ge.u32 	%p508, %r79, %r69;
@%p508 bra 	$L__BB3_531;
setp.lt.s32 	%p509, %r10, %r88;
selp.f32 	%f359, %f1485, 0f00000000, %p509;
abs.f32 	%f1233, %f359;
mov.b32 	%r1229, %f1233;
mov.u32 	%r1230, 31;
mov.u32 	%r1231, 16;
mov.u32 	%r1232, -1;
shfl.sync.bfly.b32 	%r1233|%p510, %r1229, %r1231, %r1230, %r1232;
mov.b32 	%f1234, %r1233;
max.f32 	%f1235, %f1233, %f1234;
mov.b32 	%r1234, %f1235;
mov.u32 	%r1235, 8;
shfl.sync.bfly.b32 	%r1236|%p511, %r1234, %r1235, %r1230, %r1232;
mov.b32 	%f1236, %r1236;
max.f32 	%f1237, %f1235, %f1236;
mov.b32 	%r1237, %f1237;
mov.u32 	%r1238, 4;
shfl.sync.bfly.b32 	%r1239|%p512, %r1237, %r1238, %r1230, %r1232;
mov.b32 	%f1238, %r1239;
max.f32 	%f1239, %f1237, %f1238;
mov.b32 	%r1240, %f1239;
mov.u32 	%r1241, 2;
shfl.sync.bfly.b32 	%r1242|%p513, %r1240, %r1241, %r1230, %r1232;
mov.b32 	%f1240, %r1242;
max.f32 	%f1241, %f1239, %f1240;
mov.b32 	%r1243, %f1241;
mov.u32 	%r1244, 1;
shfl.sync.bfly.b32 	%r1245|%p514, %r1243, %r1244, %r1230, %r1232;
mov.b32 	%f1242, %r1245;
max.f32 	%f1243, %f1241, %f1242;
mov.f32 	%f1244, 0f42FE0000;
div.rn.f32 	%f360, %f1243, %f1244;
setp.eq.f32 	%p515, %f360, 0f00000000;
or.pred  	%p517, %p9, %p515;
mov.u16 	%rs57, 0;
@%p517 bra 	$L__BB3_529;
div.rn.f32 	%f1245, %f359, %f360;
cvt.rni.f32.f32 	%f1246, %f1245;
mov.f32 	%f1247, 0fC2FE0000;
max.f32 	%f1248, %f1246, %f1247;
min.f32 	%f1250, %f1248, %f1244;
cvt.rzi.s32.f32 	%r1246, %f1250;
cvt.u16.u32 	%rs57, %r1246;
$L__BB3_529:
shr.s32 	%r1248, %r68, 5;
cvt.s64.s32 	%rd1076, %r1248;
mul.lo.s64 	%rd61, %rd1076, %rd78;
shl.b64 	%rd1077, %rd61, 5;
and.b32  	%r1249, %r10, -32;
cvt.s64.s32 	%rd1078, %r1249;
cvt.u64.u32 	%rd1079, %r70;
")
    mut r = buf_str(b, "or.b64  	%rd1080, %rd1077, %rd1079;
add.s64 	%rd1081, %rd1080, %rd1078;
cvta.to.global.u64 	%rd1082, %rd74;
add.s64 	%rd1083, %rd1082, %rd1081;
st.global.u8 	[%rd1083], %rs57;
setp.ne.s32 	%p518, %r70, 0;
@%p518 bra 	$L__BB3_531;
shr.s32 	%r1250, %r10, 5;
cvt.s64.s32 	%rd1084, %r1250;
add.s64 	%rd1085, %rd61, %rd1084;
cvta.to.global.u64 	%rd1086, %rd75;
shl.b64 	%rd1087, %rd1085, 2;
add.s64 	%rd1088, %rd1086, %rd1087;
st.global.f32 	[%rd1088], %f360;
$L__BB3_531:
add.s32 	%r80, %r79, %r1;
setp.ge.u32 	%p519, %r80, %r69;
@%p519 bra 	$L__BB3_536;
add.s32 	%r1421, %r10, %r1;
setp.lt.s32 	%p520, %r1421, %r88;
selp.f32 	%f361, %f1486, 0f00000000, %p520;
abs.f32 	%f1251, %f361;
mov.b32 	%r1252, %f1251;
mov.u32 	%r1253, 31;
mov.u32 	%r1254, 16;
mov.u32 	%r1255, -1;
shfl.sync.bfly.b32 	%r1256|%p521, %r1252, %r1254, %r1253, %r1255;
mov.b32 	%f1252, %r1256;
max.f32 	%f1253, %f1251, %f1252;
mov.b32 	%r1257, %f1253;
mov.u32 	%r1258, 8;
shfl.sync.bfly.b32 	%r1259|%p522, %r1257, %r1258, %r1253, %r1255;
mov.b32 	%f1254, %r1259;
max.f32 	%f1255, %f1253, %f1254;
mov.b32 	%r1260, %f1255;
mov.u32 	%r1261, 4;
shfl.sync.bfly.b32 	%r1262|%p523, %r1260, %r1261, %r1253, %r1255;
mov.b32 	%f1256, %r1262;
max.f32 	%f1257, %f1255, %f1256;
mov.b32 	%r1263, %f1257;
mov.u32 	%r1264, 2;
shfl.sync.bfly.b32 	%r1265|%p524, %r1263, %r1264, %r1253, %r1255;
mov.b32 	%f1258, %r1265;
max.f32 	%f1259, %f1257, %f1258;
mov.b32 	%r1266, %f1259;
mov.u32 	%r1267, 1;
shfl.sync.bfly.b32 	%r1268|%p525, %r1266, %r1267, %r1253, %r1255;
mov.b32 	%f1260, %r1268;
max.f32 	%f1261, %f1259, %f1260;
mov.f32 	%f1262, 0f42FE0000;
div.rn.f32 	%f362, %f1261, %f1262;
setp.eq.f32 	%p526, %f362, 0f00000000;
or.pred  	%p528, %p10, %p526;
mov.u16 	%rs58, 0;
@%p528 bra 	$L__BB3_534;
div.rn.f32 	%f1263, %f361, %f362;
cvt.rni.f32.f32 	%f1264, %f1263;
mov.f32 	%f1265, 0fC2FE0000;
max.f32 	%f1266, %f1264, %f1265;
min.f32 	%f1268, %f1266, %f1262;
cvt.rzi.s32.f32 	%r1269, %f1268;
cvt.u16.u32 	%rs58, %r1269;
$L__BB3_534:
add.s32 	%r1422, %r10, %r1;
")
    mut r = buf_str(b, "shr.s32 	%r1271, %r68, 5;
cvt.s64.s32 	%rd1090, %r1271;
mul.lo.s64 	%rd62, %rd1090, %rd78;
shl.b64 	%rd1091, %rd62, 5;
and.b32  	%r1272, %r1422, -32;
cvt.s64.s32 	%rd1092, %r1272;
cvt.u64.u32 	%rd1093, %r70;
or.b64  	%rd1094, %rd1091, %rd1093;
add.s64 	%rd1095, %rd1094, %rd1092;
cvta.to.global.u64 	%rd1096, %rd74;
add.s64 	%rd1097, %rd1096, %rd1095;
st.global.u8 	[%rd1097], %rs58;
setp.ne.s32 	%p529, %r70, 0;
@%p529 bra 	$L__BB3_536;
add.s32 	%r1423, %r10, %r1;
shr.s32 	%r1273, %r1423, 5;
cvt.s64.s32 	%rd1098, %r1273;
add.s64 	%rd1099, %rd62, %rd1098;
cvta.to.global.u64 	%rd1100, %rd75;
shl.b64 	%rd1101, %rd1099, 2;
add.s64 	%rd1102, %rd1100, %rd1101;
st.global.f32 	[%rd1102], %f362;
$L__BB3_536:
add.s32 	%r81, %r80, %r1;
setp.ge.u32 	%p530, %r81, %r69;
@%p530 bra 	$L__BB3_541;
setp.lt.s32 	%p531, %r12, %r88;
selp.f32 	%f363, %f1487, 0f00000000, %p531;
abs.f32 	%f1269, %f363;
mov.b32 	%r1275, %f1269;
mov.u32 	%r1276, 31;
mov.u32 	%r1277, 16;
mov.u32 	%r1278, -1;
shfl.sync.bfly.b32 	%r1279|%p532, %r1275, %r1277, %r1276, %r1278;
mov.b32 	%f1270, %r1279;
max.f32 	%f1271, %f1269, %f1270;
mov.b32 	%r1280, %f1271;
mov.u32 	%r1281, 8;
shfl.sync.bfly.b32 	%r1282|%p533, %r1280, %r1281, %r1276, %r1278;
mov.b32 	%f1272, %r1282;
max.f32 	%f1273, %f1271, %f1272;
mov.b32 	%r1283, %f1273;
mov.u32 	%r1284, 4;
shfl.sync.bfly.b32 	%r1285|%p534, %r1283, %r1284, %r1276, %r1278;
mov.b32 	%f1274, %r1285;
max.f32 	%f1275, %f1273, %f1274;
mov.b32 	%r1286, %f1275;
mov.u32 	%r1287, 2;
shfl.sync.bfly.b32 	%r1288|%p535, %r1286, %r1287, %r1276, %r1278;
mov.b32 	%f1276, %r1288;
max.f32 	%f1277, %f1275, %f1276;
mov.b32 	%r1289, %f1277;
mov.u32 	%r1290, 1;
shfl.sync.bfly.b32 	%r1291|%p536, %r1289, %r1290, %r1276, %r1278;
mov.b32 	%f1278, %r1291;
max.f32 	%f1279, %f1277, %f1278;
mov.f32 	%f1280, 0f42FE0000;
div.rn.f32 	%f364, %f1279, %f1280;
setp.eq.f32 	%p537, %f364, 0f00000000;
or.pred  	%p539, %p11, %p537;
mov.u16 	%rs59, 0;
@%p539 bra 	$L__BB3_539;
div.rn.f32 	%f1281, %f363, %f364;
cvt.rni.f32.f32 	%f1282, %f1281;
")
    mut r = buf_str(b, "mov.f32 	%f1283, 0fC2FE0000;
max.f32 	%f1284, %f1282, %f1283;
min.f32 	%f1286, %f1284, %f1280;
cvt.rzi.s32.f32 	%r1292, %f1286;
cvt.u16.u32 	%rs59, %r1292;
$L__BB3_539:
shr.s32 	%r1294, %r68, 5;
cvt.s64.s32 	%rd1104, %r1294;
mul.lo.s64 	%rd63, %rd1104, %rd78;
shl.b64 	%rd1105, %rd63, 5;
and.b32  	%r1295, %r12, -32;
cvt.s64.s32 	%rd1106, %r1295;
cvt.u64.u32 	%rd1107, %r70;
or.b64  	%rd1108, %rd1105, %rd1107;
add.s64 	%rd1109, %rd1108, %rd1106;
cvta.to.global.u64 	%rd1110, %rd74;
add.s64 	%rd1111, %rd1110, %rd1109;
st.global.u8 	[%rd1111], %rs59;
setp.ne.s32 	%p540, %r70, 0;
@%p540 bra 	$L__BB3_541;
shr.s32 	%r1296, %r12, 5;
cvt.s64.s32 	%rd1112, %r1296;
add.s64 	%rd1113, %rd63, %rd1112;
cvta.to.global.u64 	%rd1114, %rd75;
shl.b64 	%rd1115, %rd1113, 2;
add.s64 	%rd1116, %rd1114, %rd1115;
st.global.f32 	[%rd1116], %f364;
$L__BB3_541:
add.s32 	%r82, %r81, %r1;
setp.ge.u32 	%p541, %r82, %r69;
@%p541 bra 	$L__BB3_546;
setp.lt.s32 	%p542, %r13, %r88;
selp.f32 	%f365, %f1488, 0f00000000, %p542;
abs.f32 	%f1287, %f365;
mov.b32 	%r1298, %f1287;
mov.u32 	%r1299, 31;
mov.u32 	%r1300, 16;
mov.u32 	%r1301, -1;
shfl.sync.bfly.b32 	%r1302|%p543, %r1298, %r1300, %r1299, %r1301;
mov.b32 	%f1288, %r1302;
max.f32 	%f1289, %f1287, %f1288;
mov.b32 	%r1303, %f1289;
mov.u32 	%r1304, 8;
shfl.sync.bfly.b32 	%r1305|%p544, %r1303, %r1304, %r1299, %r1301;
mov.b32 	%f1290, %r1305;
max.f32 	%f1291, %f1289, %f1290;
mov.b32 	%r1306, %f1291;
mov.u32 	%r1307, 4;
shfl.sync.bfly.b32 	%r1308|%p545, %r1306, %r1307, %r1299, %r1301;
mov.b32 	%f1292, %r1308;
max.f32 	%f1293, %f1291, %f1292;
mov.b32 	%r1309, %f1293;
mov.u32 	%r1310, 2;
shfl.sync.bfly.b32 	%r1311|%p546, %r1309, %r1310, %r1299, %r1301;
mov.b32 	%f1294, %r1311;
max.f32 	%f1295, %f1293, %f1294;
mov.b32 	%r1312, %f1295;
mov.u32 	%r1313, 1;
shfl.sync.bfly.b32 	%r1314|%p547, %r1312, %r1313, %r1299, %r1301;
mov.b32 	%f1296, %r1314;
max.f32 	%f1297, %f1295, %f1296;
mov.f32 	%f1298, 0f42FE0000;
div.rn.f32 	%f366, %f1297, %f1298;
setp.eq.f32 	%p548, %f366, 0f00000000;
")
    mut r = buf_str(b, "or.pred  	%p550, %p12, %p548;
mov.u16 	%rs60, 0;
@%p550 bra 	$L__BB3_544;
div.rn.f32 	%f1299, %f365, %f366;
cvt.rni.f32.f32 	%f1300, %f1299;
mov.f32 	%f1301, 0fC2FE0000;
max.f32 	%f1302, %f1300, %f1301;
min.f32 	%f1304, %f1302, %f1298;
cvt.rzi.s32.f32 	%r1315, %f1304;
cvt.u16.u32 	%rs60, %r1315;
$L__BB3_544:
shr.s32 	%r1317, %r68, 5;
cvt.s64.s32 	%rd1118, %r1317;
mul.lo.s64 	%rd64, %rd1118, %rd78;
shl.b64 	%rd1119, %rd64, 5;
and.b32  	%r1318, %r13, -32;
cvt.s64.s32 	%rd1120, %r1318;
cvt.u64.u32 	%rd1121, %r70;
or.b64  	%rd1122, %rd1119, %rd1121;
add.s64 	%rd1123, %rd1122, %rd1120;
cvta.to.global.u64 	%rd1124, %rd74;
add.s64 	%rd1125, %rd1124, %rd1123;
st.global.u8 	[%rd1125], %rs60;
setp.ne.s32 	%p551, %r70, 0;
@%p551 bra 	$L__BB3_546;
shr.s32 	%r1319, %r13, 5;
cvt.s64.s32 	%rd1126, %r1319;
add.s64 	%rd1127, %rd64, %rd1126;
cvta.to.global.u64 	%rd1128, %rd75;
shl.b64 	%rd1129, %rd1127, 2;
add.s64 	%rd1130, %rd1128, %rd1129;
st.global.f32 	[%rd1130], %f366;
$L__BB3_546:
add.s32 	%r83, %r82, %r1;
setp.ge.u32 	%p552, %r83, %r69;
@%p552 bra 	$L__BB3_551;
setp.lt.s32 	%p553, %r14, %r88;
selp.f32 	%f367, %f1489, 0f00000000, %p553;
abs.f32 	%f1305, %f367;
mov.b32 	%r1321, %f1305;
mov.u32 	%r1322, 31;
mov.u32 	%r1323, 16;
mov.u32 	%r1324, -1;
shfl.sync.bfly.b32 	%r1325|%p554, %r1321, %r1323, %r1322, %r1324;
mov.b32 	%f1306, %r1325;
max.f32 	%f1307, %f1305, %f1306;
mov.b32 	%r1326, %f1307;
mov.u32 	%r1327, 8;
shfl.sync.bfly.b32 	%r1328|%p555, %r1326, %r1327, %r1322, %r1324;
mov.b32 	%f1308, %r1328;
max.f32 	%f1309, %f1307, %f1308;
mov.b32 	%r1329, %f1309;
mov.u32 	%r1330, 4;
shfl.sync.bfly.b32 	%r1331|%p556, %r1329, %r1330, %r1322, %r1324;
mov.b32 	%f1310, %r1331;
max.f32 	%f1311, %f1309, %f1310;
mov.b32 	%r1332, %f1311;
mov.u32 	%r1333, 2;
shfl.sync.bfly.b32 	%r1334|%p557, %r1332, %r1333, %r1322, %r1324;
mov.b32 	%f1312, %r1334;
max.f32 	%f1313, %f1311, %f1312;
mov.b32 	%r1335, %f1313;
mov.u32 	%r1336, 1;
shfl.sync.bfly.b32 	%r1337|%p558, %r1335, %r1336, %r1322, %r1324;
")
    mut r = buf_str(b, "mov.b32 	%f1314, %r1337;
max.f32 	%f1315, %f1313, %f1314;
mov.f32 	%f1316, 0f42FE0000;
div.rn.f32 	%f368, %f1315, %f1316;
setp.eq.f32 	%p559, %f368, 0f00000000;
or.pred  	%p561, %p13, %p559;
mov.u16 	%rs61, 0;
@%p561 bra 	$L__BB3_549;
div.rn.f32 	%f1317, %f367, %f368;
cvt.rni.f32.f32 	%f1318, %f1317;
mov.f32 	%f1319, 0fC2FE0000;
max.f32 	%f1320, %f1318, %f1319;
min.f32 	%f1322, %f1320, %f1316;
cvt.rzi.s32.f32 	%r1338, %f1322;
cvt.u16.u32 	%rs61, %r1338;
$L__BB3_549:
shr.s32 	%r1340, %r68, 5;
cvt.s64.s32 	%rd1132, %r1340;
mul.lo.s64 	%rd65, %rd1132, %rd78;
shl.b64 	%rd1133, %rd65, 5;
and.b32  	%r1341, %r14, -32;
cvt.s64.s32 	%rd1134, %r1341;
cvt.u64.u32 	%rd1135, %r70;
or.b64  	%rd1136, %rd1133, %rd1135;
add.s64 	%rd1137, %rd1136, %rd1134;
cvta.to.global.u64 	%rd1138, %rd74;
add.s64 	%rd1139, %rd1138, %rd1137;
st.global.u8 	[%rd1139], %rs61;
setp.ne.s32 	%p562, %r70, 0;
@%p562 bra 	$L__BB3_551;
shr.s32 	%r1342, %r14, 5;
cvt.s64.s32 	%rd1140, %r1342;
add.s64 	%rd1141, %rd65, %rd1140;
cvta.to.global.u64 	%rd1142, %rd75;
shl.b64 	%rd1143, %rd1141, 2;
add.s64 	%rd1144, %rd1142, %rd1143;
st.global.f32 	[%rd1144], %f368;
$L__BB3_551:
add.s32 	%r84, %r83, %r1;
setp.ge.u32 	%p563, %r84, %r69;
@%p563 bra 	$L__BB3_556;
setp.lt.s32 	%p564, %r15, %r88;
selp.f32 	%f369, %f1490, 0f00000000, %p564;
abs.f32 	%f1323, %f369;
mov.b32 	%r1344, %f1323;
mov.u32 	%r1345, 31;
mov.u32 	%r1346, 16;
mov.u32 	%r1347, -1;
shfl.sync.bfly.b32 	%r1348|%p565, %r1344, %r1346, %r1345, %r1347;
mov.b32 	%f1324, %r1348;
max.f32 	%f1325, %f1323, %f1324;
mov.b32 	%r1349, %f1325;
mov.u32 	%r1350, 8;
shfl.sync.bfly.b32 	%r1351|%p566, %r1349, %r1350, %r1345, %r1347;
mov.b32 	%f1326, %r1351;
max.f32 	%f1327, %f1325, %f1326;
mov.b32 	%r1352, %f1327;
mov.u32 	%r1353, 4;
shfl.sync.bfly.b32 	%r1354|%p567, %r1352, %r1353, %r1345, %r1347;
mov.b32 	%f1328, %r1354;
max.f32 	%f1329, %f1327, %f1328;
mov.b32 	%r1355, %f1329;
mov.u32 	%r1356, 2;
shfl.sync.bfly.b32 	%r1357|%p568, %r1355, %r1356, %r1345, %r1347;
")
    mut r = buf_str(b, "mov.b32 	%f1330, %r1357;
max.f32 	%f1331, %f1329, %f1330;
mov.b32 	%r1358, %f1331;
mov.u32 	%r1359, 1;
shfl.sync.bfly.b32 	%r1360|%p569, %r1358, %r1359, %r1345, %r1347;
mov.b32 	%f1332, %r1360;
max.f32 	%f1333, %f1331, %f1332;
mov.f32 	%f1334, 0f42FE0000;
div.rn.f32 	%f370, %f1333, %f1334;
setp.eq.f32 	%p570, %f370, 0f00000000;
or.pred  	%p572, %p14, %p570;
mov.u16 	%rs62, 0;
@%p572 bra 	$L__BB3_554;
div.rn.f32 	%f1335, %f369, %f370;
cvt.rni.f32.f32 	%f1336, %f1335;
mov.f32 	%f1337, 0fC2FE0000;
max.f32 	%f1338, %f1336, %f1337;
min.f32 	%f1340, %f1338, %f1334;
cvt.rzi.s32.f32 	%r1361, %f1340;
cvt.u16.u32 	%rs62, %r1361;
$L__BB3_554:
shr.s32 	%r1363, %r68, 5;
cvt.s64.s32 	%rd1146, %r1363;
mul.lo.s64 	%rd66, %rd1146, %rd78;
shl.b64 	%rd1147, %rd66, 5;
and.b32  	%r1364, %r15, -32;
cvt.s64.s32 	%rd1148, %r1364;
cvt.u64.u32 	%rd1149, %r70;
or.b64  	%rd1150, %rd1147, %rd1149;
add.s64 	%rd1151, %rd1150, %rd1148;
cvta.to.global.u64 	%rd1152, %rd74;
add.s64 	%rd1153, %rd1152, %rd1151;
st.global.u8 	[%rd1153], %rs62;
setp.ne.s32 	%p573, %r70, 0;
@%p573 bra 	$L__BB3_556;
shr.s32 	%r1365, %r15, 5;
cvt.s64.s32 	%rd1154, %r1365;
add.s64 	%rd1155, %rd66, %rd1154;
cvta.to.global.u64 	%rd1156, %rd75;
shl.b64 	%rd1157, %rd1155, 2;
add.s64 	%rd1158, %rd1156, %rd1157;
st.global.f32 	[%rd1158], %f370;
$L__BB3_556:
add.s32 	%r85, %r84, %r1;
setp.ge.u32 	%p574, %r85, %r69;
@%p574 bra 	$L__BB3_561;
setp.lt.s32 	%p575, %r16, %r88;
selp.f32 	%f371, %f1491, 0f00000000, %p575;
abs.f32 	%f1341, %f371;
mov.b32 	%r1367, %f1341;
mov.u32 	%r1368, 31;
mov.u32 	%r1369, 16;
mov.u32 	%r1370, -1;
shfl.sync.bfly.b32 	%r1371|%p576, %r1367, %r1369, %r1368, %r1370;
mov.b32 	%f1342, %r1371;
max.f32 	%f1343, %f1341, %f1342;
mov.b32 	%r1372, %f1343;
mov.u32 	%r1373, 8;
shfl.sync.bfly.b32 	%r1374|%p577, %r1372, %r1373, %r1368, %r1370;
mov.b32 	%f1344, %r1374;
max.f32 	%f1345, %f1343, %f1344;
mov.b32 	%r1375, %f1345;
mov.u32 	%r1376, 4;
shfl.sync.bfly.b32 	%r1377|%p578, %r1375, %r1376, %r1368, %r1370;
")
    mut r = buf_str(b, "mov.b32 	%f1346, %r1377;
max.f32 	%f1347, %f1345, %f1346;
mov.b32 	%r1378, %f1347;
mov.u32 	%r1379, 2;
shfl.sync.bfly.b32 	%r1380|%p579, %r1378, %r1379, %r1368, %r1370;
mov.b32 	%f1348, %r1380;
max.f32 	%f1349, %f1347, %f1348;
mov.b32 	%r1381, %f1349;
mov.u32 	%r1382, 1;
shfl.sync.bfly.b32 	%r1383|%p580, %r1381, %r1382, %r1368, %r1370;
mov.b32 	%f1350, %r1383;
max.f32 	%f1351, %f1349, %f1350;
mov.f32 	%f1352, 0f42FE0000;
div.rn.f32 	%f372, %f1351, %f1352;
setp.eq.f32 	%p581, %f372, 0f00000000;
or.pred  	%p583, %p15, %p581;
mov.u16 	%rs63, 0;
@%p583 bra 	$L__BB3_559;
div.rn.f32 	%f1353, %f371, %f372;
cvt.rni.f32.f32 	%f1354, %f1353;
mov.f32 	%f1355, 0fC2FE0000;
max.f32 	%f1356, %f1354, %f1355;
min.f32 	%f1358, %f1356, %f1352;
cvt.rzi.s32.f32 	%r1384, %f1358;
cvt.u16.u32 	%rs63, %r1384;
$L__BB3_559:
shr.s32 	%r1386, %r68, 5;
cvt.s64.s32 	%rd1160, %r1386;
mul.lo.s64 	%rd67, %rd1160, %rd78;
shl.b64 	%rd1161, %rd67, 5;
and.b32  	%r1387, %r16, -32;
cvt.s64.s32 	%rd1162, %r1387;
cvt.u64.u32 	%rd1163, %r70;
or.b64  	%rd1164, %rd1161, %rd1163;
add.s64 	%rd1165, %rd1164, %rd1162;
cvta.to.global.u64 	%rd1166, %rd74;
add.s64 	%rd1167, %rd1166, %rd1165;
st.global.u8 	[%rd1167], %rs63;
setp.ne.s32 	%p584, %r70, 0;
@%p584 bra 	$L__BB3_561;
shr.s32 	%r1388, %r16, 5;
cvt.s64.s32 	%rd1168, %r1388;
add.s64 	%rd1169, %rd67, %rd1168;
cvta.to.global.u64 	%rd1170, %rd75;
shl.b64 	%rd1171, %rd1169, 2;
add.s64 	%rd1172, %rd1170, %rd1171;
st.global.f32 	[%rd1172], %f372;
$L__BB3_561:
add.s32 	%r1390, %r85, %r1;
setp.ge.u32 	%p585, %r1390, %r69;
@%p585 bra 	$L__BB3_566;
setp.lt.s32 	%p586, %r17, %r88;
selp.f32 	%f373, %f1492, 0f00000000, %p586;
abs.f32 	%f1359, %f373;
mov.b32 	%r1391, %f1359;
mov.u32 	%r1392, 31;
mov.u32 	%r1393, 16;
mov.u32 	%r1394, -1;
shfl.sync.bfly.b32 	%r1395|%p587, %r1391, %r1393, %r1392, %r1394;
mov.b32 	%f1360, %r1395;
max.f32 	%f1361, %f1359, %f1360;
mov.b32 	%r1396, %f1361;
mov.u32 	%r1397, 8;
shfl.sync.bfly.b32 	%r1398|%p588, %r1396, %r1397, %r1392, %r1394;
")
    mut r = buf_str(b, "mov.b32 	%f1362, %r1398;
max.f32 	%f1363, %f1361, %f1362;
mov.b32 	%r1399, %f1363;
mov.u32 	%r1400, 4;
shfl.sync.bfly.b32 	%r1401|%p589, %r1399, %r1400, %r1392, %r1394;
mov.b32 	%f1364, %r1401;
max.f32 	%f1365, %f1363, %f1364;
mov.b32 	%r1402, %f1365;
mov.u32 	%r1403, 2;
shfl.sync.bfly.b32 	%r1404|%p590, %r1402, %r1403, %r1392, %r1394;
mov.b32 	%f1366, %r1404;
max.f32 	%f1367, %f1365, %f1366;
mov.b32 	%r1405, %f1367;
mov.u32 	%r1406, 1;
shfl.sync.bfly.b32 	%r1407|%p591, %r1405, %r1406, %r1392, %r1394;
mov.b32 	%f1368, %r1407;
max.f32 	%f1369, %f1367, %f1368;
mov.f32 	%f1370, 0f42FE0000;
div.rn.f32 	%f374, %f1369, %f1370;
setp.eq.f32 	%p592, %f374, 0f00000000;
or.pred  	%p594, %p16, %p592;
mov.u16 	%rs64, 0;
@%p594 bra 	$L__BB3_564;
div.rn.f32 	%f1371, %f373, %f374;
cvt.rni.f32.f32 	%f1372, %f1371;
mov.f32 	%f1373, 0fC2FE0000;
max.f32 	%f1374, %f1372, %f1373;
min.f32 	%f1376, %f1374, %f1370;
cvt.rzi.s32.f32 	%r1408, %f1376;
cvt.u16.u32 	%rs64, %r1408;
$L__BB3_564:
shr.s32 	%r1410, %r68, 5;
cvt.s64.s32 	%rd1174, %r1410;
mul.lo.s64 	%rd68, %rd1174, %rd78;
shl.b64 	%rd1175, %rd68, 5;
and.b32  	%r1411, %r17, -32;
cvt.s64.s32 	%rd1176, %r1411;
cvt.u64.u32 	%rd1177, %r70;
or.b64  	%rd1178, %rd1175, %rd1177;
add.s64 	%rd1179, %rd1178, %rd1176;
cvta.to.global.u64 	%rd1180, %rd74;
add.s64 	%rd1181, %rd1180, %rd1179;
st.global.u8 	[%rd1181], %rs64;
setp.ne.s32 	%p595, %r70, 0;
@%p595 bra 	$L__BB3_566;
shr.s32 	%r1412, %r17, 5;
cvt.s64.s32 	%rd1182, %r1412;
add.s64 	%rd1183, %rd68, %rd1182;
cvta.to.global.u64 	%rd1184, %rd75;
shl.b64 	%rd1185, %rd1183, 2;
add.s64 	%rd1186, %rd1184, %rd1185;
st.global.f32 	[%rd1186], %f374;
$L__BB3_566:
ret;
}
.visible .entry k_mm_q8(
.param .u64 k_mm_q8_param_0,
.param .u64 k_mm_q8_param_1,
.param .u64 k_mm_q8_param_2,
.param .u64 k_mm_q8_param_3,
.param .u64 k_mm_q8_param_4,
.param .u32 k_mm_q8_param_5,
.param .u32 k_mm_q8_param_6,
.param .u32 k_mm_q8_param_7,
")
    mut r = buf_str(b, ".param .u64 k_mm_q8_param_8
)
{
.reg .pred 	%p<171>;
.reg .b16 	%rs<2>;
.reg .f32 	%f<297>;
.reg .b32 	%r<769>;
.reg .b64 	%rd<156>;
ld.param.u64 	%rd46, [k_mm_q8_param_0];
ld.param.u64 	%rd47, [k_mm_q8_param_1];
ld.param.u64 	%rd48, [k_mm_q8_param_2];
ld.param.u64 	%rd50, [k_mm_q8_param_3];
ld.param.u64 	%rd51, [k_mm_q8_param_4];
ld.param.s32 	%rd52, [k_mm_q8_param_5];
ld.param.u32 	%r239, [k_mm_q8_param_6];
ld.param.u32 	%r240, [k_mm_q8_param_7];
cvta.to.global.u64 	%rd1, %rd51;
cvta.to.global.u64 	%rd2, %rd50;
mov.u32 	%r1, %tid.x;
and.b32  	%r2, %r1, 31;
mov.u32 	%r241, %ctaid.x;
mov.u32 	%r242, %ntid.x;
shr.u32 	%r243, %r242, 5;
mul.wide.u32 	%rd53, %r243, %r241;
shr.u32 	%r244, %r1, 5;
cvt.u64.u32 	%rd54, %r244;
add.s64 	%rd3, %rd53, %rd54;
setp.ge.s64 	%p27, %rd3, %rd52;
@%p27 bra 	$L__BB4_124;
add.s32 	%r245, %r239, 31;
shr.s32 	%r246, %r245, 5;
shr.s32 	%r3, %r239, 8;
shl.b32 	%r4, %r3, 3;
sub.s32 	%r5, %r246, %r4;
shr.u32 	%r6, %r2, 1;
cvt.s64.s32 	%rd4, %r246;
mul.wide.s32 	%rd5, %r246, 32;
mov.u32 	%r247, %ctaid.y;
shl.b32 	%r677, %r247, 2;
setp.ge.s32 	%p28, %r677, %r240;
@%p28 bra 	$L__BB4_124;
cvta.to.global.u64 	%rd55, %rd48;
cvta.to.global.u64 	%rd56, %rd47;
and.b32  	%r248, %r1, 1;
mul.lo.s64 	%rd57, %rd3, %rd4;
cvt.u32.u64 	%r249, %rd4;
shl.b32 	%r250, %r1, 4;
and.b32  	%r251, %r250, 16;
cvt.u64.u32 	%rd58, %r251;
setp.eq.s32 	%p29, %r248, 0;
setp.lt.u32 	%p30, %r2, 16;
and.pred  	%p1, %p30, %p29;
add.s32 	%r252, %r4, %r6;
cvt.s64.s32 	%rd6, %r252;
mul.wide.s32 	%rd59, %r252, 32;
or.b64  	%rd7, %rd59, %rd58;
mul.lo.s64 	%rd60, %rd5, %rd3;
add.s64 	%rd61, %rd7, %rd60;
add.s64 	%rd8, %rd56, %rd61;
add.s64 	%rd62, %rd57, %rd6;
shl.b64 	%rd63, %rd62, 2;
add.s64 	%rd9, %rd55, %rd63;
not.b32 	%r254, %r4;
add.s32 	%r9, %r249, %r254;
")
    mut r = buf_str(b, "and.b32  	%r10, %r5, 3;
sub.s32 	%r11, %r5, %r10;
cvt.u64.u32 	%rd64, %r1;
and.b64  	%rd65, %rd64, 31;
shr.u64 	%rd10, %rd65, 1;
add.s64 	%rd66, %rd10, %rd57;
shl.b64 	%rd67, %rd66, 2;
add.s64 	%rd68, %rd55, %rd67;
add.s64 	%rd11, %rd68, 64;
shl.b64 	%rd69, %rd57, 5;
add.s64 	%rd12, %rd56, %rd69;
shl.b64 	%rd70, %rd10, 5;
or.b64  	%rd13, %rd70, %rd58;
cvta.to.global.u64 	%rd15, %rd46;
cvt.u16.u32 	%rs1, %r2;
$L__BB4_3:
ld.param.u32 	%r670, [k_mm_q8_param_6];
sub.s32 	%r14, %r240, %r677;
min.s32 	%r15, %r14, 4;
setp.lt.s32 	%p31, %r670, 256;
mov.f32 	%f251, 0f00000000;
mov.f32 	%f255, %f251;
mov.f32 	%f259, %f251;
mov.f32 	%f263, %f251;
@%p31 bra 	$L__BB4_54;
shr.u32 	%r672, %r2, 1;
or.b32  	%r678, %r672, 16;
add.s64 	%rd134, %rd1, 64;
cvt.s64.s32 	%rd71, %r677;
add.s32 	%r256, %r677, 1;
cvt.s64.s32 	%rd72, %r256;
add.s32 	%r257, %r677, 2;
cvt.s64.s32 	%rd73, %r257;
add.s32 	%r258, %r677, 3;
mov.u32 	%r679, 3;
cvt.s64.s32 	%rd74, %r258;
mul.lo.s64 	%rd76, %rd4, %rd71;
add.s64 	%rd77, %rd10, %rd76;
shl.b64 	%rd78, %rd77, 2;
add.s64 	%rd153, %rd134, %rd78;
mul.lo.s64 	%rd80, %rd4, %rd72;
add.s64 	%rd81, %rd10, %rd80;
shl.b64 	%rd82, %rd81, 2;
add.s64 	%rd152, %rd134, %rd82;
mul.lo.s64 	%rd84, %rd4, %rd73;
add.s64 	%rd85, %rd10, %rd84;
shl.b64 	%rd86, %rd85, 2;
add.s64 	%rd151, %rd134, %rd86;
mul.lo.s64 	%rd88, %rd4, %rd74;
add.s64 	%rd89, %rd10, %rd88;
shl.b64 	%rd90, %rd89, 2;
add.s64 	%rd150, %rd134, %rd90;
mov.f32 	%f251, 0f00000000;
mov.u64 	%rd154, %rd13;
mov.u64 	%rd155, %rd11;
$L__BB4_5:
add.s32 	%r263, %r678, -16;
setp.ge.s32 	%p32, %r263, %r4;
add.s64 	%rd30, %rd12, %rd154;
mov.u32 	%r680, 0;
mov.u32 	%r681, %r680;
mov.u32 	%r682, %r680;
mov.u32 	%r683, %r680;
@%p32 bra 	$L__BB4_7;
")
    mut r = buf_str(b, "ld.global.v4.u32 	{%r683, %r682, %r681, %r680}, [%rd30];
$L__BB4_7:
add.s64 	%rd31, %rd155, -64;
mov.f32 	%f246, 0f00000000;
@%p32 bra 	$L__BB4_9;
ld.global.f32 	%f246, [%rd31];
$L__BB4_9:
setp.ge.s32 	%p34, %r678, %r4;
mov.u32 	%r684, 0;
mov.u32 	%r685, %r684;
mov.u32 	%r686, %r684;
mov.u32 	%r687, %r684;
@%p34 bra 	$L__BB4_11;
ld.global.v4.u32 	{%r687, %r686, %r685, %r684}, [%rd30+512];
$L__BB4_11:
mov.f32 	%f248, 0f00000000;
mov.f32 	%f247, %f248;
@%p34 bra 	$L__BB4_13;
ld.global.f32 	%f247, [%rd31+64];
$L__BB4_13:
cvt.s64.s32 	%rd138, %r677;
mul.lo.s64 	%rd137, %rd5, %rd138;
add.s64 	%rd136, %rd2, %rd137;
sub.s32 	%r675, %r240, %r677;
setp.lt.s32 	%p37, %r675, 1;
add.s64 	%rd32, %rd136, %rd154;
mov.u32 	%r692, 0;
or.pred  	%p38, %p37, %p32;
mov.u32 	%r688, %r692;
mov.u32 	%r689, %r692;
mov.u32 	%r690, %r692;
mov.u32 	%r691, %r692;
@%p38 bra 	$L__BB4_15;
add.s64 	%rd146, %rd153, -64;
ld.global.v4.u32 	{%r688, %r689, %r690, %r691}, [%rd32];
ld.global.f32 	%f248, [%rd146];
$L__BB4_15:
dp4a.s32.s32 	%r290, %r683, %r688, %r692;
dp4a.s32.s32 	%r291, %r682, %r689, %r290;
dp4a.s32.s32 	%r292, %r681, %r690, %r291;
dp4a.s32.s32 	%r293, %r680, %r691, %r292;
mov.u32 	%r294, 31;
mov.u32 	%r295, 1;
mov.u32 	%r296, -1;
shfl.sync.bfly.b32 	%r297|%p39, %r293, %r295, %r294, %r296;
add.s32 	%r298, %r293, %r297;
cvt.rn.f32.s32 	%f135, %r298;
mul.rn.f32 	%f136, %f246, %f248;
mul.rn.f32 	%f11, %f135, %f136;
mov.f32 	%f249, 0f00000000;
or.pred  	%p42, %p37, %p34;
mov.u32 	%r693, %r692;
mov.u32 	%r694, %r692;
mov.u32 	%r695, %r692;
@%p42 bra 	$L__BB4_17;
add.s64 	%rd145, %rd153, -64;
ld.global.v4.u32 	{%r692, %r693, %r694, %r695}, [%rd32+512];
ld.global.f32 	%f249, [%rd145+64];
$L__BB4_17:
mov.u32 	%r303, 0;
dp4a.s32.s32 	%r304, %r687, %r692, %r303;
dp4a.s32.s32 	%r305, %r686, %r693, %r304;
dp4a.s32.s32 	%r306, %r685, %r694, %r305;
dp4a.s32.s32 	%r307, %r684, %r695, %r306;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r311|%p43, %r307, %r295, %r294, %r296;
add.s32 	%r312, %r307, %r311;
cvt.rn.f32.s32 	%f137, %r312;
mul.rn.f32 	%f138, %f247, %f249;
mul.rn.f32 	%f14, %f137, %f138;
mov.b32 	%r313, %f11;
mov.u32 	%r314, 16;
shfl.sync.down.b32 	%r50|%p2, %r313, %r314, %r294, %r296;
add.s32 	%r315, %r679, -3;
setp.lt.s32 	%p44, %r315, %r3;
and.pred  	%p3, %p1, %p44;
not.pred 	%p45, %p3;
@%p45 bra 	$L__BB4_20;
add.rn.f32 	%f251, %f251, %f11;
add.s32 	%r316, %r679, -2;
setp.ge.s32 	%p46, %r316, %r3;
@%p46 bra 	$L__BB4_20;
mov.b32 	%f139, %r50;
add.rn.f32 	%f251, %f251, %f139;
$L__BB4_20:
mov.b32 	%r317, %f14;
mov.u32 	%r318, 31;
mov.u32 	%r320, -1;
shfl.sync.down.b32 	%r51|%p4, %r317, %r314, %r318, %r320;
add.s32 	%r52, %r679, -1;
setp.lt.s32 	%p47, %r52, %r3;
and.pred  	%p5, %p1, %p47;
not.pred 	%p48, %p5;
@%p48 bra 	$L__BB4_23;
add.rn.f32 	%f251, %f251, %f14;
setp.ge.s32 	%p49, %r679, %r3;
@%p49 bra 	$L__BB4_23;
mov.b32 	%f140, %r51;
add.rn.f32 	%f251, %f251, %f140;
$L__BB4_23:
add.s32 	%r676, %r677, 1;
cvt.s64.s32 	%rd141, %r676;
mul.lo.s64 	%rd140, %rd5, %rd141;
add.s64 	%rd139, %rd2, %rd140;
setp.lt.s32 	%p51, %r15, 2;
add.s64 	%rd34, %rd139, %rd154;
mov.u32 	%r700, 0;
mov.f32 	%f253, 0f00000000;
or.pred  	%p52, %p51, %p32;
mov.u32 	%r696, %r700;
mov.u32 	%r697, %r700;
mov.u32 	%r698, %r700;
mov.u32 	%r699, %r700;
mov.f32 	%f252, %f253;
@%p52 bra 	$L__BB4_25;
add.s64 	%rd142, %rd152, -64;
ld.global.v4.u32 	{%r696, %r697, %r698, %r699}, [%rd34];
ld.global.f32 	%f252, [%rd142];
$L__BB4_25:
dp4a.s32.s32 	%r334, %r683, %r696, %r700;
dp4a.s32.s32 	%r335, %r682, %r697, %r334;
dp4a.s32.s32 	%r336, %r681, %r698, %r335;
dp4a.s32.s32 	%r337, %r680, %r699, %r336;
mov.u32 	%r338, 31;
mov.u32 	%r339, 1;
mov.u32 	%r340, -1;
shfl.sync.bfly.b32 	%r341|%p53, %r337, %r339, %r338, %r340;
add.s32 	%r342, %r337, %r341;
cvt.rn.f32.s32 	%f143, %r342;
")
    mut r = buf_str(b, "mul.rn.f32 	%f144, %f246, %f252;
mul.rn.f32 	%f23, %f143, %f144;
or.pred  	%p56, %p51, %p34;
mov.u32 	%r701, %r700;
mov.u32 	%r702, %r700;
mov.u32 	%r703, %r700;
@%p56 bra 	$L__BB4_27;
add.s64 	%rd143, %rd152, -64;
ld.global.v4.u32 	{%r700, %r701, %r702, %r703}, [%rd34+512];
ld.global.f32 	%f253, [%rd143+64];
$L__BB4_27:
mov.u32 	%r347, 0;
dp4a.s32.s32 	%r348, %r687, %r700, %r347;
dp4a.s32.s32 	%r349, %r686, %r701, %r348;
dp4a.s32.s32 	%r350, %r685, %r702, %r349;
dp4a.s32.s32 	%r351, %r684, %r703, %r350;
shfl.sync.bfly.b32 	%r355|%p57, %r351, %r339, %r338, %r340;
add.s32 	%r356, %r351, %r355;
cvt.rn.f32.s32 	%f145, %r356;
mul.rn.f32 	%f146, %f247, %f253;
mul.rn.f32 	%f26, %f145, %f146;
mov.b32 	%r357, %f23;
mov.u32 	%r358, 16;
shfl.sync.down.b32 	%r69|%p6, %r357, %r358, %r338, %r340;
@%p45 bra 	$L__BB4_30;
add.rn.f32 	%f255, %f255, %f23;
add.s32 	%r359, %r679, -2;
setp.ge.s32 	%p59, %r359, %r3;
@%p59 bra 	$L__BB4_30;
mov.b32 	%f147, %r69;
add.rn.f32 	%f255, %f255, %f147;
$L__BB4_30:
mov.b32 	%r360, %f26;
mov.u32 	%r361, 31;
mov.u32 	%r363, -1;
shfl.sync.down.b32 	%r70|%p7, %r360, %r358, %r361, %r363;
@%p48 bra 	$L__BB4_33;
add.rn.f32 	%f255, %f255, %f26;
setp.ge.s32 	%p61, %r679, %r3;
@%p61 bra 	$L__BB4_33;
mov.b32 	%f148, %r70;
add.rn.f32 	%f255, %f255, %f148;
$L__BB4_33:
add.s32 	%r665, %r677, 2;
cvt.s64.s32 	%rd130, %r665;
mul.lo.s64 	%rd129, %rd5, %rd130;
add.s64 	%rd128, %rd2, %rd129;
setp.lt.s32 	%p63, %r15, 3;
add.s64 	%rd36, %rd128, %rd154;
mov.u32 	%r708, 0;
mov.f32 	%f257, 0f00000000;
or.pred  	%p64, %p63, %p32;
mov.u32 	%r704, %r708;
mov.u32 	%r705, %r708;
mov.u32 	%r706, %r708;
mov.u32 	%r707, %r708;
mov.f32 	%f256, %f257;
@%p64 bra 	$L__BB4_35;
add.s64 	%rd147, %rd151, -64;
ld.global.v4.u32 	{%r704, %r705, %r706, %r707}, [%rd36];
ld.global.f32 	%f256, [%rd147];
$L__BB4_35:
dp4a.s32.s32 	%r377, %r683, %r704, %r708;
dp4a.s32.s32 	%r378, %r682, %r705, %r377;
")
    mut r = buf_str(b, "dp4a.s32.s32 	%r379, %r681, %r706, %r378;
dp4a.s32.s32 	%r380, %r680, %r707, %r379;
mov.u32 	%r381, 31;
mov.u32 	%r382, 1;
mov.u32 	%r383, -1;
shfl.sync.bfly.b32 	%r384|%p65, %r380, %r382, %r381, %r383;
add.s32 	%r385, %r380, %r384;
cvt.rn.f32.s32 	%f151, %r385;
mul.rn.f32 	%f152, %f246, %f256;
mul.rn.f32 	%f35, %f151, %f152;
or.pred  	%p68, %p63, %p34;
mov.u32 	%r709, %r708;
mov.u32 	%r710, %r708;
mov.u32 	%r711, %r708;
@%p68 bra 	$L__BB4_37;
add.s64 	%rd144, %rd151, -64;
ld.global.v4.u32 	{%r708, %r709, %r710, %r711}, [%rd36+512];
ld.global.f32 	%f257, [%rd144+64];
$L__BB4_37:
mov.u32 	%r390, 0;
dp4a.s32.s32 	%r391, %r687, %r708, %r390;
dp4a.s32.s32 	%r392, %r686, %r709, %r391;
dp4a.s32.s32 	%r393, %r685, %r710, %r392;
dp4a.s32.s32 	%r394, %r684, %r711, %r393;
shfl.sync.bfly.b32 	%r398|%p69, %r394, %r382, %r381, %r383;
add.s32 	%r399, %r394, %r398;
cvt.rn.f32.s32 	%f153, %r399;
mul.rn.f32 	%f154, %f247, %f257;
mul.rn.f32 	%f38, %f153, %f154;
mov.b32 	%r400, %f35;
mov.u32 	%r401, 16;
shfl.sync.down.b32 	%r87|%p8, %r400, %r401, %r381, %r383;
@%p45 bra 	$L__BB4_40;
add.rn.f32 	%f259, %f259, %f35;
add.s32 	%r402, %r679, -2;
setp.ge.s32 	%p71, %r402, %r3;
@%p71 bra 	$L__BB4_40;
mov.b32 	%f155, %r87;
add.rn.f32 	%f259, %f259, %f155;
$L__BB4_40:
mov.b32 	%r403, %f38;
mov.u32 	%r404, 31;
mov.u32 	%r406, -1;
shfl.sync.down.b32 	%r88|%p9, %r403, %r401, %r404, %r406;
@%p48 bra 	$L__BB4_43;
add.rn.f32 	%f259, %f259, %f38;
setp.ge.s32 	%p73, %r679, %r3;
@%p73 bra 	$L__BB4_43;
mov.b32 	%f156, %r88;
add.rn.f32 	%f259, %f259, %f156;
$L__BB4_43:
add.s32 	%r666, %r677, 3;
cvt.s64.s32 	%rd133, %r666;
mul.lo.s64 	%rd132, %rd5, %rd133;
add.s64 	%rd131, %rd2, %rd132;
setp.lt.s32 	%p75, %r15, 4;
add.s64 	%rd38, %rd131, %rd154;
mov.u32 	%r716, 0;
mov.f32 	%f261, 0f00000000;
or.pred  	%p76, %p75, %p32;
mov.u32 	%r712, %r716;
mov.u32 	%r713, %r716;
mov.u32 	%r714, %r716;
mov.u32 	%r715, %r716;
")
    mut r = buf_str(b, "mov.f32 	%f260, %f261;
@%p76 bra 	$L__BB4_45;
add.s64 	%rd149, %rd150, -64;
ld.global.v4.u32 	{%r712, %r713, %r714, %r715}, [%rd38];
ld.global.f32 	%f260, [%rd149];
$L__BB4_45:
dp4a.s32.s32 	%r420, %r683, %r712, %r716;
dp4a.s32.s32 	%r421, %r682, %r713, %r420;
dp4a.s32.s32 	%r422, %r681, %r714, %r421;
dp4a.s32.s32 	%r423, %r680, %r715, %r422;
mov.u32 	%r424, 31;
mov.u32 	%r425, 1;
mov.u32 	%r426, -1;
shfl.sync.bfly.b32 	%r427|%p77, %r423, %r425, %r424, %r426;
add.s32 	%r428, %r423, %r427;
cvt.rn.f32.s32 	%f159, %r428;
mul.rn.f32 	%f160, %f246, %f260;
mul.rn.f32 	%f47, %f159, %f160;
or.pred  	%p80, %p75, %p34;
mov.u32 	%r717, %r716;
mov.u32 	%r718, %r716;
mov.u32 	%r719, %r716;
@%p80 bra 	$L__BB4_47;
add.s64 	%rd148, %rd150, -64;
ld.global.v4.u32 	{%r716, %r717, %r718, %r719}, [%rd38+512];
ld.global.f32 	%f261, [%rd148+64];
$L__BB4_47:
mov.u32 	%r433, 0;
dp4a.s32.s32 	%r434, %r687, %r716, %r433;
dp4a.s32.s32 	%r435, %r686, %r717, %r434;
dp4a.s32.s32 	%r436, %r685, %r718, %r435;
dp4a.s32.s32 	%r437, %r684, %r719, %r436;
shfl.sync.bfly.b32 	%r441|%p81, %r437, %r425, %r424, %r426;
add.s32 	%r442, %r437, %r441;
cvt.rn.f32.s32 	%f161, %r442;
mul.rn.f32 	%f162, %f247, %f261;
mul.rn.f32 	%f50, %f161, %f162;
mov.b32 	%r443, %f47;
mov.u32 	%r444, 16;
shfl.sync.down.b32 	%r105|%p10, %r443, %r444, %r424, %r426;
@%p45 bra 	$L__BB4_50;
add.rn.f32 	%f263, %f263, %f47;
add.s32 	%r445, %r679, -2;
setp.ge.s32 	%p83, %r445, %r3;
@%p83 bra 	$L__BB4_50;
mov.b32 	%f163, %r105;
add.rn.f32 	%f263, %f263, %f163;
$L__BB4_50:
mov.b32 	%r446, %f50;
mov.u32 	%r447, 31;
mov.u32 	%r449, -1;
shfl.sync.down.b32 	%r106|%p11, %r446, %r444, %r447, %r449;
@%p48 bra 	$L__BB4_53;
add.rn.f32 	%f263, %f263, %f50;
setp.ge.s32 	%p85, %r679, %r3;
@%p85 bra 	$L__BB4_53;
mov.b32 	%f164, %r106;
add.rn.f32 	%f263, %f263, %f164;
$L__BB4_53:
add.s32 	%r667, %r679, -1;
add.s32 	%r679, %r679, 4;
add.s32 	%r678, %r678, 32;
add.s64 	%rd155, %rd155, 128;
add.s64 	%rd154, %rd154, 1024;
")
    mut r = buf_str(b, "add.s64 	%rd153, %rd153, 128;
add.s64 	%rd152, %rd152, 128;
add.s64 	%rd151, %rd151, 128;
add.s64 	%rd150, %rd150, 128;
add.s32 	%r450, %r667, 2;
setp.lt.s32 	%p86, %r450, %r3;
@%p86 bra 	$L__BB4_5;
$L__BB4_54:
mov.b32 	%r721, %f251;
mov.u32 	%r451, 31;
mov.u32 	%r452, 8;
mov.u32 	%r453, -1;
shfl.sync.down.b32 	%r110|%p12, %r721, %r452, %r451, %r453;
setp.gt.u32 	%p87, %r2, 7;
@%p87 bra 	$L__BB4_56;
mov.b32 	%f165, %r110;
add.rn.f32 	%f251, %f251, %f165;
mov.b32 	%r721, %f251;
$L__BB4_56:
mov.u32 	%r455, 4;
shfl.sync.down.b32 	%r113|%p13, %r721, %r455, %r451, %r453;
setp.gt.u32 	%p88, %r2, 3;
@%p88 bra 	$L__BB4_58;
mov.b32 	%f166, %r113;
add.rn.f32 	%f251, %f251, %f166;
mov.b32 	%r721, %f251;
$L__BB4_58:
mov.u32 	%r457, 31;
mov.u32 	%r458, 2;
mov.u32 	%r459, -1;
shfl.sync.down.b32 	%r116|%p14, %r721, %r458, %r457, %r459;
setp.gt.u32 	%p89, %r2, 1;
@%p89 bra 	$L__BB4_60;
mov.b32 	%f167, %r116;
add.rn.f32 	%f168, %f251, %f167;
mov.b32 	%r721, %f168;
$L__BB4_60:
mov.u32 	%r461, 0;
shfl.sync.idx.b32 	%r768|%p15, %r721, %r461, %r457, %r459;
mov.b32 	%r724, %f255;
mov.u32 	%r463, 8;
shfl.sync.down.b32 	%r121|%p16, %r724, %r463, %r457, %r459;
@%p87 bra 	$L__BB4_62;
mov.b32 	%f169, %r121;
add.rn.f32 	%f255, %f255, %f169;
mov.b32 	%r724, %f255;
$L__BB4_62:
mov.u32 	%r464, 31;
mov.u32 	%r465, 4;
mov.u32 	%r466, -1;
shfl.sync.down.b32 	%r124|%p17, %r724, %r465, %r464, %r466;
@%p88 bra 	$L__BB4_64;
mov.b32 	%f170, %r124;
add.rn.f32 	%f255, %f255, %f170;
mov.b32 	%r724, %f255;
$L__BB4_64:
mov.u32 	%r468, 2;
shfl.sync.down.b32 	%r127|%p18, %r724, %r468, %r464, %r466;
@%p89 bra 	$L__BB4_66;
mov.b32 	%f171, %r127;
add.rn.f32 	%f172, %f255, %f171;
mov.b32 	%r724, %f172;
$L__BB4_66:
mov.u32 	%r470, 31;
")
    mut r = buf_str(b, "mov.u32 	%r471, 0;
mov.u32 	%r472, -1;
shfl.sync.idx.b32 	%r765|%p19, %r724, %r471, %r470, %r472;
mov.b32 	%r727, %f259;
mov.u32 	%r473, 8;
shfl.sync.down.b32 	%r132|%p20, %r727, %r473, %r470, %r472;
@%p87 bra 	$L__BB4_68;
mov.b32 	%f173, %r132;
add.rn.f32 	%f259, %f259, %f173;
mov.b32 	%r727, %f259;
$L__BB4_68:
mov.u32 	%r475, 4;
shfl.sync.down.b32 	%r135|%p21, %r727, %r475, %r470, %r472;
@%p88 bra 	$L__BB4_70;
mov.b32 	%f174, %r135;
add.rn.f32 	%f259, %f259, %f174;
mov.b32 	%r727, %f259;
$L__BB4_70:
mov.u32 	%r477, 31;
mov.u32 	%r478, 2;
mov.u32 	%r479, -1;
shfl.sync.down.b32 	%r138|%p22, %r727, %r478, %r477, %r479;
@%p89 bra 	$L__BB4_72;
mov.b32 	%f175, %r138;
add.rn.f32 	%f176, %f259, %f175;
mov.b32 	%r727, %f176;
$L__BB4_72:
mov.u32 	%r481, 0;
shfl.sync.idx.b32 	%r766|%p23, %r727, %r481, %r477, %r479;
mov.b32 	%r730, %f263;
mov.u32 	%r483, 8;
shfl.sync.down.b32 	%r143|%p24, %r730, %r483, %r477, %r479;
@%p87 bra 	$L__BB4_74;
mov.b32 	%f177, %r143;
add.rn.f32 	%f263, %f263, %f177;
mov.b32 	%r730, %f263;
$L__BB4_74:
mov.u32 	%r484, 31;
mov.u32 	%r485, 4;
mov.u32 	%r486, -1;
shfl.sync.down.b32 	%r146|%p25, %r730, %r485, %r484, %r486;
@%p88 bra 	$L__BB4_76;
mov.b32 	%f178, %r146;
add.rn.f32 	%f263, %f263, %f178;
mov.b32 	%r730, %f263;
$L__BB4_76:
mov.u32 	%r488, 2;
shfl.sync.down.b32 	%r149|%p26, %r730, %r488, %r484, %r486;
@%p89 bra 	$L__BB4_78;
mov.b32 	%f179, %r149;
add.rn.f32 	%f180, %f263, %f179;
mov.b32 	%r730, %f180;
$L__BB4_78:
mov.u32 	%r490, 31;
mov.u32 	%r732, 0;
mov.u32 	%r492, -1;
shfl.sync.idx.b32 	%r767|%p99, %r730, %r732, %r490, %r492;
setp.lt.s32 	%p100, %r5, 1;
@%p100 bra 	$L__BB4_118;
shr.u32 	%r673, %r2, 1;
setp.ge.s32 	%p101, %r673, %r5;
mov.f32 	%f277, 0f00000000;
mov.u32 	%r733, %r732;
mov.u32 	%r734, %r732;
")
    mut r = buf_str(b, "mov.u32 	%r735, %r732;
mov.f32 	%f276, %f277;
@%p101 bra 	$L__BB4_81;
ld.global.v4.u32 	{%r732, %r733, %r734, %r735}, [%rd8];
ld.global.f32 	%f276, [%rd9];
$L__BB4_81:
sub.s32 	%r674, %r240, %r677;
setp.lt.s32 	%p102, %r674, 1;
mov.u32 	%r742, 0;
or.pred  	%p104, %p101, %p102;
mov.u32 	%r736, %r742;
mov.u32 	%r737, %r742;
mov.u32 	%r738, %r742;
mov.u32 	%r739, %r742;
@%p104 bra 	$L__BB4_83;
cvt.s64.s32 	%rd91, %r677;
mul.lo.s64 	%rd92, %rd5, %rd91;
add.s64 	%rd93, %rd7, %rd92;
add.s64 	%rd94, %rd2, %rd93;
ld.global.v4.u32 	{%r736, %r737, %r738, %r739}, [%rd94];
mul.lo.s64 	%rd95, %rd91, %rd4;
add.s64 	%rd96, %rd95, %rd6;
shl.b64 	%rd97, %rd96, 2;
add.s64 	%rd98, %rd1, %rd97;
ld.global.f32 	%f277, [%rd98];
$L__BB4_83:
dp4a.s32.s32 	%r510, %r732, %r736, %r742;
dp4a.s32.s32 	%r511, %r733, %r737, %r510;
dp4a.s32.s32 	%r512, %r734, %r738, %r511;
dp4a.s32.s32 	%r513, %r735, %r739, %r512;
mov.u32 	%r514, 31;
mov.u32 	%r515, 1;
mov.u32 	%r516, -1;
shfl.sync.bfly.b32 	%r517|%p105, %r513, %r515, %r514, %r516;
add.s32 	%r518, %r513, %r517;
cvt.rn.f32.s32 	%f184, %r518;
mul.rn.f32 	%f185, %f276, %f277;
mul.rn.f32 	%f186, %f184, %f185;
mov.b32 	%r176, %f186;
mov.b32 	%f281, %r768;
setp.lt.u32 	%p106, %r9, 3;
@%p106 bra 	$L__BB4_86;
mov.u32 	%r742, 0;
mov.u32 	%r741, %r11;
$L__BB4_85:
shl.b32 	%r520, %r742, 1;
mov.u32 	%r521, 31;
mov.u32 	%r522, -1;
shfl.sync.idx.b32 	%r523|%p107, %r176, %r520, %r521, %r522;
mov.b32 	%f187, %r523;
add.rn.f32 	%f188, %f281, %f187;
add.s32 	%r524, %r520, 2;
shfl.sync.idx.b32 	%r525|%p108, %r176, %r524, %r521, %r522;
mov.b32 	%f189, %r525;
add.rn.f32 	%f190, %f188, %f189;
add.s32 	%r526, %r520, 4;
shfl.sync.idx.b32 	%r527|%p109, %r176, %r526, %r521, %r522;
mov.b32 	%f191, %r527;
add.rn.f32 	%f192, %f190, %f191;
add.s32 	%r528, %r520, 6;
shfl.sync.idx.b32 	%r529|%p110, %r176, %r528, %r521, %r522;
mov.b32 	%f193, %r529;
add.rn.f32 	%f281, %f192, %f193;
add.s32 	%r742, %r742, 4;
")
    mut r = buf_str(b, "add.s32 	%r741, %r741, -4;
setp.ne.s32 	%p111, %r741, 0;
@%p111 bra 	$L__BB4_85;
$L__BB4_86:
setp.eq.s32 	%p112, %r10, 0;
@%p112 bra 	$L__BB4_90;
setp.eq.s32 	%p113, %r10, 1;
shl.b32 	%r182, %r742, 1;
mov.u32 	%r530, 31;
mov.u32 	%r531, -1;
shfl.sync.idx.b32 	%r532|%p114, %r176, %r182, %r530, %r531;
mov.b32 	%f194, %r532;
add.rn.f32 	%f281, %f281, %f194;
@%p113 bra 	$L__BB4_90;
setp.eq.s32 	%p115, %r10, 2;
add.s32 	%r533, %r182, 2;
shfl.sync.idx.b32 	%r536|%p116, %r176, %r533, %r530, %r531;
mov.b32 	%f195, %r536;
add.rn.f32 	%f281, %f281, %f195;
@%p115 bra 	$L__BB4_90;
add.s32 	%r537, %r182, 4;
mov.u32 	%r538, 31;
mov.u32 	%r539, -1;
shfl.sync.idx.b32 	%r540|%p117, %r176, %r537, %r538, %r539;
mov.b32 	%f196, %r540;
add.rn.f32 	%f281, %f281, %f196;
$L__BB4_90:
setp.lt.s32 	%p118, %r15, 2;
mov.u32 	%r749, 0;
mov.f32 	%f282, 0f00000000;
or.pred  	%p120, %p101, %p118;
mov.u32 	%r743, %r749;
mov.u32 	%r744, %r749;
mov.u32 	%r745, %r749;
mov.u32 	%r746, %r749;
@%p120 bra 	$L__BB4_92;
add.s32 	%r545, %r677, 1;
cvt.s64.s32 	%rd99, %r545;
mul.lo.s64 	%rd100, %rd5, %rd99;
add.s64 	%rd101, %rd7, %rd100;
add.s64 	%rd102, %rd2, %rd101;
ld.global.v4.u32 	{%r743, %r744, %r745, %r746}, [%rd102];
mul.lo.s64 	%rd103, %rd99, %rd4;
add.s64 	%rd104, %rd103, %rd6;
shl.b64 	%rd105, %rd104, 2;
add.s64 	%rd106, %rd1, %rd105;
ld.global.f32 	%f282, [%rd106];
$L__BB4_92:
dp4a.s32.s32 	%r551, %r732, %r743, %r749;
dp4a.s32.s32 	%r552, %r733, %r744, %r551;
dp4a.s32.s32 	%r553, %r734, %r745, %r552;
dp4a.s32.s32 	%r554, %r735, %r746, %r553;
mov.u32 	%r555, 31;
mov.u32 	%r556, 1;
mov.u32 	%r557, -1;
shfl.sync.bfly.b32 	%r558|%p121, %r554, %r556, %r555, %r557;
add.s32 	%r559, %r554, %r558;
cvt.rn.f32.s32 	%f199, %r559;
mul.rn.f32 	%f200, %f276, %f282;
mul.rn.f32 	%f201, %f199, %f200;
mov.b32 	%r191, %f201;
mov.b32 	%f286, %r765;
@%p106 bra 	$L__BB4_95;
mov.u32 	%r749, 0;
")
    mut r = buf_str(b, "mov.u32 	%r748, %r11;
$L__BB4_94:
shl.b32 	%r561, %r749, 1;
mov.u32 	%r562, 31;
mov.u32 	%r563, -1;
shfl.sync.idx.b32 	%r564|%p123, %r191, %r561, %r562, %r563;
mov.b32 	%f202, %r564;
add.rn.f32 	%f203, %f286, %f202;
add.s32 	%r565, %r561, 2;
shfl.sync.idx.b32 	%r566|%p124, %r191, %r565, %r562, %r563;
mov.b32 	%f204, %r566;
add.rn.f32 	%f205, %f203, %f204;
add.s32 	%r567, %r561, 4;
shfl.sync.idx.b32 	%r568|%p125, %r191, %r567, %r562, %r563;
mov.b32 	%f206, %r568;
add.rn.f32 	%f207, %f205, %f206;
add.s32 	%r569, %r561, 6;
shfl.sync.idx.b32 	%r570|%p126, %r191, %r569, %r562, %r563;
mov.b32 	%f208, %r570;
add.rn.f32 	%f286, %f207, %f208;
add.s32 	%r749, %r749, 4;
add.s32 	%r748, %r748, -4;
setp.ne.s32 	%p127, %r748, 0;
@%p127 bra 	$L__BB4_94;
$L__BB4_95:
@%p112 bra 	$L__BB4_99;
setp.eq.s32 	%p129, %r10, 1;
shl.b32 	%r197, %r749, 1;
mov.u32 	%r571, 31;
mov.u32 	%r572, -1;
shfl.sync.idx.b32 	%r573|%p130, %r191, %r197, %r571, %r572;
mov.b32 	%f209, %r573;
add.rn.f32 	%f286, %f286, %f209;
@%p129 bra 	$L__BB4_99;
setp.eq.s32 	%p131, %r10, 2;
add.s32 	%r574, %r197, 2;
shfl.sync.idx.b32 	%r577|%p132, %r191, %r574, %r571, %r572;
mov.b32 	%f210, %r577;
add.rn.f32 	%f286, %f286, %f210;
@%p131 bra 	$L__BB4_99;
add.s32 	%r578, %r197, 4;
mov.u32 	%r579, 31;
mov.u32 	%r580, -1;
shfl.sync.idx.b32 	%r581|%p133, %r191, %r578, %r579, %r580;
mov.b32 	%f211, %r581;
add.rn.f32 	%f286, %f286, %f211;
$L__BB4_99:
setp.lt.s32 	%p134, %r15, 3;
mov.u32 	%r756, 0;
mov.f32 	%f287, 0f00000000;
or.pred  	%p136, %p101, %p134;
mov.u32 	%r750, %r756;
mov.u32 	%r751, %r756;
mov.u32 	%r752, %r756;
mov.u32 	%r753, %r756;
@%p136 bra 	$L__BB4_101;
add.s32 	%r586, %r677, 2;
cvt.s64.s32 	%rd107, %r586;
mul.lo.s64 	%rd108, %rd5, %rd107;
add.s64 	%rd109, %rd7, %rd108;
add.s64 	%rd110, %rd2, %rd109;
ld.global.v4.u32 	{%r750, %r751, %r752, %r753}, [%rd110];
mul.lo.s64 	%rd111, %rd107, %rd4;
add.s64 	%rd112, %rd111, %rd6;
")
    mut r = buf_str(b, "shl.b64 	%rd113, %rd112, 2;
add.s64 	%rd114, %rd1, %rd113;
ld.global.f32 	%f287, [%rd114];
$L__BB4_101:
dp4a.s32.s32 	%r592, %r732, %r750, %r756;
dp4a.s32.s32 	%r593, %r733, %r751, %r592;
dp4a.s32.s32 	%r594, %r734, %r752, %r593;
dp4a.s32.s32 	%r595, %r735, %r753, %r594;
mov.u32 	%r596, 31;
mov.u32 	%r597, 1;
mov.u32 	%r598, -1;
shfl.sync.bfly.b32 	%r599|%p137, %r595, %r597, %r596, %r598;
add.s32 	%r600, %r595, %r599;
cvt.rn.f32.s32 	%f214, %r600;
mul.rn.f32 	%f215, %f276, %f287;
mul.rn.f32 	%f216, %f214, %f215;
mov.b32 	%r206, %f216;
mov.b32 	%f291, %r766;
@%p106 bra 	$L__BB4_104;
mov.u32 	%r756, 0;
mov.u32 	%r755, %r11;
$L__BB4_103:
shl.b32 	%r602, %r756, 1;
mov.u32 	%r603, 31;
mov.u32 	%r604, -1;
shfl.sync.idx.b32 	%r605|%p139, %r206, %r602, %r603, %r604;
mov.b32 	%f217, %r605;
add.rn.f32 	%f218, %f291, %f217;
add.s32 	%r606, %r602, 2;
shfl.sync.idx.b32 	%r607|%p140, %r206, %r606, %r603, %r604;
mov.b32 	%f219, %r607;
add.rn.f32 	%f220, %f218, %f219;
add.s32 	%r608, %r602, 4;
shfl.sync.idx.b32 	%r609|%p141, %r206, %r608, %r603, %r604;
mov.b32 	%f221, %r609;
add.rn.f32 	%f222, %f220, %f221;
add.s32 	%r610, %r602, 6;
shfl.sync.idx.b32 	%r611|%p142, %r206, %r610, %r603, %r604;
mov.b32 	%f223, %r611;
add.rn.f32 	%f291, %f222, %f223;
add.s32 	%r756, %r756, 4;
add.s32 	%r755, %r755, -4;
setp.ne.s32 	%p143, %r755, 0;
@%p143 bra 	$L__BB4_103;
$L__BB4_104:
@%p112 bra 	$L__BB4_108;
setp.eq.s32 	%p145, %r10, 1;
shl.b32 	%r212, %r756, 1;
mov.u32 	%r612, 31;
mov.u32 	%r613, -1;
shfl.sync.idx.b32 	%r614|%p146, %r206, %r212, %r612, %r613;
mov.b32 	%f224, %r614;
add.rn.f32 	%f291, %f291, %f224;
@%p145 bra 	$L__BB4_108;
setp.eq.s32 	%p147, %r10, 2;
add.s32 	%r615, %r212, 2;
shfl.sync.idx.b32 	%r618|%p148, %r206, %r615, %r612, %r613;
mov.b32 	%f225, %r618;
add.rn.f32 	%f291, %f291, %f225;
@%p147 bra 	$L__BB4_108;
add.s32 	%r619, %r212, 4;
mov.u32 	%r620, 31;
mov.u32 	%r621, -1;
shfl.sync.idx.b32 	%r622|%p149, %r206, %r619, %r620, %r621;
")
    mut r = buf_str(b, "mov.b32 	%f226, %r622;
add.rn.f32 	%f291, %f291, %f226;
$L__BB4_108:
setp.lt.s32 	%p150, %r15, 4;
mov.u32 	%r763, 0;
mov.f32 	%f292, 0f00000000;
or.pred  	%p152, %p101, %p150;
mov.u32 	%r757, %r763;
mov.u32 	%r758, %r763;
mov.u32 	%r759, %r763;
mov.u32 	%r760, %r763;
@%p152 bra 	$L__BB4_110;
add.s32 	%r627, %r677, 3;
cvt.s64.s32 	%rd115, %r627;
mul.lo.s64 	%rd116, %rd5, %rd115;
add.s64 	%rd117, %rd7, %rd116;
add.s64 	%rd118, %rd2, %rd117;
ld.global.v4.u32 	{%r757, %r758, %r759, %r760}, [%rd118];
mul.lo.s64 	%rd119, %rd115, %rd4;
add.s64 	%rd120, %rd119, %rd6;
shl.b64 	%rd121, %rd120, 2;
add.s64 	%rd122, %rd1, %rd121;
ld.global.f32 	%f292, [%rd122];
$L__BB4_110:
dp4a.s32.s32 	%r633, %r732, %r757, %r763;
dp4a.s32.s32 	%r634, %r733, %r758, %r633;
dp4a.s32.s32 	%r635, %r734, %r759, %r634;
dp4a.s32.s32 	%r636, %r735, %r760, %r635;
mov.u32 	%r637, 31;
mov.u32 	%r638, 1;
mov.u32 	%r639, -1;
shfl.sync.bfly.b32 	%r640|%p153, %r636, %r638, %r637, %r639;
add.s32 	%r641, %r636, %r640;
cvt.rn.f32.s32 	%f229, %r641;
mul.rn.f32 	%f230, %f276, %f292;
mul.rn.f32 	%f231, %f229, %f230;
mov.b32 	%r221, %f231;
mov.b32 	%f296, %r767;
@%p106 bra 	$L__BB4_113;
mov.u32 	%r763, 0;
mov.u32 	%r762, %r11;
$L__BB4_112:
shl.b32 	%r643, %r763, 1;
mov.u32 	%r644, 31;
mov.u32 	%r645, -1;
shfl.sync.idx.b32 	%r646|%p155, %r221, %r643, %r644, %r645;
mov.b32 	%f232, %r646;
add.rn.f32 	%f233, %f296, %f232;
add.s32 	%r647, %r643, 2;
shfl.sync.idx.b32 	%r648|%p156, %r221, %r647, %r644, %r645;
mov.b32 	%f234, %r648;
add.rn.f32 	%f235, %f233, %f234;
add.s32 	%r649, %r643, 4;
shfl.sync.idx.b32 	%r650|%p157, %r221, %r649, %r644, %r645;
mov.b32 	%f236, %r650;
add.rn.f32 	%f237, %f235, %f236;
add.s32 	%r651, %r643, 6;
shfl.sync.idx.b32 	%r652|%p158, %r221, %r651, %r644, %r645;
mov.b32 	%f238, %r652;
add.rn.f32 	%f296, %f237, %f238;
add.s32 	%r763, %r763, 4;
add.s32 	%r762, %r762, -4;
setp.ne.s32 	%p159, %r762, 0;
@%p159 bra 	$L__BB4_112;
")
    mut r = buf_str(b, "$L__BB4_113:
@%p112 bra 	$L__BB4_117;
setp.eq.s32 	%p161, %r10, 1;
shl.b32 	%r227, %r763, 1;
mov.u32 	%r653, 31;
mov.u32 	%r654, -1;
shfl.sync.idx.b32 	%r655|%p162, %r221, %r227, %r653, %r654;
mov.b32 	%f239, %r655;
add.rn.f32 	%f296, %f296, %f239;
@%p161 bra 	$L__BB4_117;
setp.eq.s32 	%p163, %r10, 2;
add.s32 	%r656, %r227, 2;
shfl.sync.idx.b32 	%r659|%p164, %r221, %r656, %r653, %r654;
mov.b32 	%f240, %r659;
add.rn.f32 	%f296, %f296, %f240;
@%p163 bra 	$L__BB4_117;
add.s32 	%r660, %r227, 4;
mov.u32 	%r661, 31;
mov.u32 	%r662, -1;
shfl.sync.idx.b32 	%r663|%p165, %r221, %r660, %r661, %r662;
mov.b32 	%f241, %r663;
add.rn.f32 	%f296, %f296, %f241;
$L__BB4_117:
mov.b32 	%r767, %f296;
mov.b32 	%r765, %f286;
mov.b32 	%r768, %f281;
mov.b32 	%r766, %f291;
$L__BB4_118:
setp.ge.s32 	%p166, %r2, %r15;
@%p166 bra 	$L__BB4_123;
setp.eq.s16 	%p167, %rs1, 0;
@%p167 bra 	$L__BB4_122;
setp.ne.s16 	%p168, %rs1, 1;
mov.u32 	%r768, %r765;
@%p168 bra 	$L__BB4_121;
bra.uni 	$L__BB4_122;
$L__BB4_121:
setp.eq.s32 	%p169, %r2, 2;
selp.b32 	%r768, %r766, %r767, %p169;
$L__BB4_122:
ld.param.u64 	%rd135, [k_mm_q8_param_8];
add.s32 	%r664, %r677, %r2;
cvt.s64.s32 	%rd123, %r664;
mul.lo.s64 	%rd124, %rd123, %rd135;
add.s64 	%rd125, %rd124, %rd3;
shl.b64 	%rd126, %rd125, 2;
add.s64 	%rd127, %rd15, %rd126;
st.global.u32 	[%rd127], %r768;
$L__BB4_123:
mov.u32 	%r669, %nctaid.y;
shl.b32 	%r668, %r669, 2;
add.s32 	%r677, %r677, %r668;
setp.lt.s32 	%p170, %r677, %r240;
@%p170 bra 	$L__BB4_3;
$L__BB4_124:
ret;
}
.visible .entry k_mm_q40(
.param .u64 k_mm_q40_param_0,
.param .u64 k_mm_q40_param_1,
.param .u64 k_mm_q40_param_2,
.param .u64 k_mm_q40_param_3,
.param .u64 k_mm_q40_param_4,
.param .u32 k_mm_q40_param_5,
")
    mut r = buf_str(b, ".param .u32 k_mm_q40_param_6,
.param .u32 k_mm_q40_param_7,
.param .u64 k_mm_q40_param_8
)
{
.reg .pred 	%p<194>;
.reg .b16 	%rs<2>;
.reg .f32 	%f<337>;
.reg .b32 	%r<671>;
.reg .b64 	%rd<90>;
ld.param.u64 	%rd21, [k_mm_q40_param_0];
ld.param.u64 	%rd22, [k_mm_q40_param_1];
ld.param.u64 	%rd23, [k_mm_q40_param_2];
ld.param.u64 	%rd25, [k_mm_q40_param_3];
ld.param.u64 	%rd26, [k_mm_q40_param_4];
ld.param.s32 	%rd27, [k_mm_q40_param_5];
ld.param.u32 	%r203, [k_mm_q40_param_6];
ld.param.u32 	%r204, [k_mm_q40_param_7];
cvta.to.global.u64 	%rd1, %rd26;
cvta.to.global.u64 	%rd2, %rd25;
mov.u32 	%r1, %tid.x;
and.b32  	%r2, %r1, 31;
mov.u32 	%r205, %ctaid.x;
mov.u32 	%r206, %ntid.x;
shr.u32 	%r207, %r206, 5;
mul.wide.u32 	%rd28, %r207, %r205;
shr.u32 	%r208, %r1, 5;
cvt.u64.u32 	%rd29, %r208;
add.s64 	%rd3, %rd28, %rd29;
setp.ge.s64 	%p42, %rd3, %rd27;
@%p42 bra 	$L__BB5_154;
shr.s32 	%r209, %r203, 5;
shr.s32 	%r3, %r203, 8;
shl.b32 	%r4, %r3, 3;
sub.s32 	%r5, %r209, %r4;
shr.u32 	%r6, %r2, 2;
cvt.s64.s32 	%rd4, %r209;
mov.u32 	%r210, %ctaid.y;
shl.b32 	%r598, %r210, 2;
setp.ge.s32 	%p43, %r598, %r204;
@%p43 bra 	$L__BB5_154;
shl.b32 	%r211, %r1, 1;
and.b32  	%r8, %r211, 4;
cvt.u32.u64 	%r212, %rd4;
shl.b32 	%r213, %r1, 3;
and.b32  	%r214, %r213, 8;
setp.gt.s32 	%p44, %r5, 0;
selp.u32 	%r215, 1, 0, %p44;
add.s32 	%r9, %r3, %r215;
cvt.u64.u32 	%rd30, %r214;
shr.s32 	%r216, %r203, 1;
cvt.s64.s32 	%rd31, %r216;
mul.lo.s64 	%rd32, %rd3, %rd31;
add.s64 	%rd5, %rd32, %rd30;
cvt.s64.s32 	%rd6, %r203;
and.b32  	%r10, %r213, 24;
not.b32 	%r218, %r4;
add.s32 	%r12, %r212, %r218;
and.b32  	%r13, %r5, 3;
add.s32 	%r219, %r4, %r13;
sub.s32 	%r14, %r219, %r212;
cvta.to.global.u64 	%rd7, %rd23;
cvta.to.global.u64 	%rd8, %rd22;
cvta.to.global.u64 	%rd9, %rd21;
")
    mut r = buf_str(b, "mul.lo.s64 	%rd10, %rd3, %rd4;
cvt.u16.u32 	%rs1, %r2;
$L__BB5_3:
sub.s32 	%r16, %r204, %r598;
min.s32 	%r17, %r16, 4;
setp.lt.s32 	%p45, %r9, 1;
mov.u32 	%r650, 0;
mov.u32 	%r651, %r650;
mov.u32 	%r652, %r650;
mov.u32 	%r653, %r650;
@%p45 bra 	$L__BB5_122;
cvt.s64.s32 	%rd33, %r598;
mul.lo.s64 	%rd11, %rd33, %rd6;
mul.lo.s64 	%rd12, %rd33, %rd4;
add.s32 	%r229, %r598, 1;
cvt.s64.s32 	%rd34, %r229;
mul.lo.s64 	%rd13, %rd34, %rd6;
mul.lo.s64 	%rd14, %rd34, %rd4;
add.s32 	%r230, %r598, 2;
cvt.s64.s32 	%rd35, %r230;
mul.lo.s64 	%rd15, %rd35, %rd6;
mul.lo.s64 	%rd16, %rd35, %rd4;
add.s32 	%r231, %r598, 3;
cvt.s64.s32 	%rd36, %r231;
mul.lo.s64 	%rd17, %rd36, %rd6;
mul.lo.s64 	%rd18, %rd36, %rd4;
mov.u32 	%r650, 0;
mov.u32 	%r603, %r650;
$L__BB5_5:
setp.lt.s32 	%p46, %r603, %r3;
setp.lt.s32 	%p47, %r6, %r5;
or.pred  	%p1, %p47, %p46;
@%p1 bra 	$L__BB5_7;
bra.uni 	$L__BB5_6;
$L__BB5_7:
shl.b32 	%r597, %r603, 3;
or.b32  	%r596, %r597, %r6;
shl.b32 	%r235, %r596, 4;
cvt.s64.s32 	%rd37, %r235;
add.s64 	%rd38, %rd5, %rd37;
add.s64 	%rd39, %rd8, %rd38;
ld.global.u32 	%r236, [%rd39];
shr.u32 	%r237, %r236, %r8;
and.b32  	%r238, %r237, 252645135;
or.b32  	%r239, %r238, -2139062144;
add.s32 	%r240, %r239, -134744072;
xor.b32  	%r604, %r240, -2139062144;
ld.global.u32 	%r241, [%rd39+4];
shr.u32 	%r242, %r241, %r8;
and.b32  	%r243, %r242, 252645135;
or.b32  	%r244, %r243, -2139062144;
add.s32 	%r245, %r244, -134744072;
xor.b32  	%r605, %r245, -2139062144;
cvt.s64.s32 	%rd40, %r596;
add.s64 	%rd41, %rd10, %rd40;
shl.b64 	%rd42, %rd41, 2;
add.s64 	%rd43, %rd7, %rd42;
ld.global.f32 	%f282, [%rd43];
bra.uni 	$L__BB5_8;
$L__BB5_6:
mov.f32 	%f282, 0f00000000;
mov.u32 	%r604, 0;
mov.u32 	%r605, %r604;
$L__BB5_8:
")
    mut r = buf_str(b, "shl.b32 	%r595, %r603, 3;
or.b32  	%r594, %r595, %r6;
sub.s32 	%r593, %r204, %r598;
cvt.s64.s32 	%rd19, %r594;
shl.b32 	%r246, %r594, 5;
or.b32  	%r247, %r246, %r10;
cvt.s64.s32 	%rd20, %r247;
setp.gt.s32 	%p48, %r593, 0;
and.pred  	%p2, %p1, %p48;
@%p44 bra 	$L__BB5_53;
bra.uni 	$L__BB5_9;
$L__BB5_53:
mov.f32 	%f298, 0f00000000;
mov.u32 	%r622, 0;
not.pred 	%p88, %p2;
@%p88 bra 	$L__BB5_55;
add.s64 	%rd64, %rd11, %rd20;
add.s64 	%rd65, %rd2, %rd64;
ld.global.u32 	%r353, [%rd65];
mov.u32 	%r354, 0;
dp4a.s32.s32 	%r355, %r604, %r353, %r354;
ld.global.u32 	%r356, [%rd65+4];
dp4a.s32.s32 	%r622, %r605, %r356, %r355;
add.s64 	%rd66, %rd12, %rd19;
shl.b64 	%rd67, %rd66, 2;
add.s64 	%rd68, %rd1, %rd67;
ld.global.f32 	%f298, [%rd68];
$L__BB5_55:
mov.u32 	%r357, 31;
mov.u32 	%r358, 1;
mov.u32 	%r359, -1;
shfl.sync.bfly.b32 	%r360|%p89, %r622, %r358, %r357, %r359;
add.s32 	%r361, %r360, %r622;
mov.u32 	%r362, 2;
shfl.sync.bfly.b32 	%r363|%p90, %r361, %r362, %r357, %r359;
add.s32 	%r364, %r361, %r363;
cvt.rn.f32.s32 	%f171, %r364;
mul.rn.f32 	%f172, %f282, %f298;
mul.rn.f32 	%f48, %f171, %f172;
@%p46 bra 	$L__BB5_69;
bra.uni 	$L__BB5_56;
$L__BB5_69:
mov.b32 	%f269, %r653;
add.rn.f32 	%f304, %f269, %f48;
bra.uni 	$L__BB5_70;
$L__BB5_9:
mov.f32 	%f283, 0f00000000;
mov.u32 	%r606, 0;
not.pred 	%p50, %p2;
@%p50 bra 	$L__BB5_11;
add.s64 	%rd44, %rd11, %rd20;
add.s64 	%rd45, %rd2, %rd44;
ld.global.u32 	%r249, [%rd45];
mov.u32 	%r250, 0;
dp4a.s32.s32 	%r251, %r604, %r249, %r250;
ld.global.u32 	%r252, [%rd45+4];
dp4a.s32.s32 	%r606, %r605, %r252, %r251;
add.s64 	%rd46, %rd12, %rd19;
shl.b64 	%rd47, %rd46, 2;
add.s64 	%rd48, %rd1, %rd47;
ld.global.f32 	%f283, [%rd48];
$L__BB5_11:
mov.u32 	%r253, 31;
mov.u32 	%r254, 1;
")
    mut r = buf_str(b, "mov.u32 	%r255, -1;
shfl.sync.bfly.b32 	%r256|%p51, %r606, %r254, %r253, %r255;
add.s32 	%r257, %r256, %r606;
mov.u32 	%r258, 2;
shfl.sync.bfly.b32 	%r259|%p52, %r257, %r258, %r253, %r255;
add.s32 	%r260, %r257, %r259;
cvt.rn.f32.s32 	%f143, %r260;
mul.rn.f32 	%f144, %f282, %f283;
mul.rn.f32 	%f5, %f143, %f144;
@%p46 bra 	$L__BB5_19;
bra.uni 	$L__BB5_12;
$L__BB5_19:
mov.b32 	%f260, %r653;
add.rn.f32 	%f304, %f260, %f5;
bra.uni 	$L__BB5_20;
$L__BB5_56:
mov.b32 	%f300, %r653;
setp.gt.u32 	%p92, %r2, 15;
mov.u32 	%r365, 16;
shfl.sync.down.b32 	%r74|%p15, %r653, %r365, %r357, %r359;
@%p92 bra 	$L__BB5_58;
mov.b32 	%f268, %r653;
mov.b32 	%f173, %r74;
add.rn.f32 	%f300, %f268, %f173;
mov.b32 	%r653, %f300;
$L__BB5_58:
mov.u32 	%r368, 31;
mov.u32 	%r369, 8;
mov.u32 	%r370, -1;
shfl.sync.down.b32 	%r77|%p16, %r653, %r369, %r368, %r370;
setp.gt.u32 	%p93, %r2, 7;
@%p93 bra 	$L__BB5_60;
mov.b32 	%f174, %r77;
add.rn.f32 	%f300, %f300, %f174;
mov.b32 	%r653, %f300;
$L__BB5_60:
mov.u32 	%r372, 4;
shfl.sync.down.b32 	%r80|%p17, %r653, %r372, %r368, %r370;
setp.ne.s32 	%p94, %r6, 0;
@%p94 bra 	$L__BB5_62;
mov.b32 	%f175, %r80;
add.rn.f32 	%f176, %f300, %f175;
mov.b32 	%r653, %f176;
$L__BB5_62:
mov.u32 	%r375, 31;
mov.u32 	%r628, 0;
mov.u32 	%r376, -1;
shfl.sync.idx.b32 	%r377|%p95, %r653, %r628, %r375, %r376;
mov.b32 	%f304, %r377;
mov.b32 	%r83, %f48;
setp.lt.u32 	%p96, %r12, 3;
@%p96 bra 	$L__BB5_65;
mov.u32 	%r628, 0;
mov.u32 	%r626, 12;
$L__BB5_64:
add.s32 	%r380, %r626, -12;
mov.u32 	%r381, 31;
mov.u32 	%r382, -1;
shfl.sync.idx.b32 	%r383|%p97, %r83, %r380, %r381, %r382;
mov.b32 	%f178, %r383;
add.rn.f32 	%f179, %f304, %f178;
add.s32 	%r384, %r626, -8;
shfl.sync.idx.b32 	%r385|%p98, %r83, %r384, %r381, %r382;
mov.b32 	%f180, %r385;
")
    mut r = buf_str(b, "add.rn.f32 	%f181, %f179, %f180;
add.s32 	%r386, %r626, -4;
shfl.sync.idx.b32 	%r387|%p99, %r83, %r386, %r381, %r382;
mov.b32 	%f182, %r387;
add.rn.f32 	%f183, %f181, %f182;
shfl.sync.idx.b32 	%r388|%p100, %r83, %r626, %r381, %r382;
mov.b32 	%f184, %r388;
add.rn.f32 	%f304, %f183, %f184;
add.s32 	%r626, %r626, 16;
add.s32 	%r628, %r628, 4;
add.s32 	%r389, %r14, %r628;
setp.ne.s32 	%p101, %r389, 0;
@%p101 bra 	$L__BB5_64;
$L__BB5_65:
setp.eq.s32 	%p102, %r13, 0;
@%p102 bra 	$L__BB5_70;
setp.eq.s32 	%p103, %r13, 1;
shl.b32 	%r89, %r628, 2;
mov.u32 	%r390, 31;
mov.u32 	%r391, -1;
shfl.sync.idx.b32 	%r392|%p104, %r83, %r89, %r390, %r391;
mov.b32 	%f185, %r392;
add.rn.f32 	%f304, %f304, %f185;
@%p103 bra 	$L__BB5_70;
setp.eq.s32 	%p105, %r13, 2;
add.s32 	%r393, %r89, 4;
shfl.sync.idx.b32 	%r396|%p106, %r83, %r393, %r390, %r391;
mov.b32 	%f186, %r396;
add.rn.f32 	%f304, %f304, %f186;
@%p105 bra 	$L__BB5_70;
add.s32 	%r397, %r89, 8;
mov.u32 	%r398, 31;
mov.u32 	%r399, -1;
shfl.sync.idx.b32 	%r400|%p107, %r83, %r397, %r398, %r399;
mov.b32 	%f187, %r400;
add.rn.f32 	%f304, %f304, %f187;
$L__BB5_70:
setp.lt.s32 	%p108, %r17, 2;
not.pred 	%p109, %p1;
mov.f32 	%f305, 0f00000000;
mov.u32 	%r629, 0;
or.pred  	%p110, %p109, %p108;
@%p110 bra 	$L__BB5_72;
add.s64 	%rd69, %rd13, %rd20;
add.s64 	%rd70, %rd2, %rd69;
ld.global.u32 	%r402, [%rd70];
mov.u32 	%r403, 0;
dp4a.s32.s32 	%r404, %r604, %r402, %r403;
ld.global.u32 	%r405, [%rd70+4];
dp4a.s32.s32 	%r629, %r605, %r405, %r404;
add.s64 	%rd71, %rd14, %rd19;
shl.b64 	%rd72, %rd71, 2;
add.s64 	%rd73, %rd1, %rd72;
ld.global.f32 	%f305, [%rd73];
$L__BB5_72:
mov.u32 	%r406, 31;
mov.u32 	%r407, 1;
mov.u32 	%r408, -1;
shfl.sync.bfly.b32 	%r409|%p111, %r629, %r407, %r406, %r408;
add.s32 	%r410, %r409, %r629;
mov.u32 	%r411, 2;
shfl.sync.bfly.b32 	%r412|%p112, %r410, %r411, %r406, %r408;
add.s32 	%r413, %r410, %r412;
cvt.rn.f32.s32 	%f189, %r413;
")
    mut r = buf_str(b, "mul.rn.f32 	%f190, %f282, %f305;
mul.rn.f32 	%f66, %f189, %f190;
@%p46 bra 	$L__BB5_86;
bra.uni 	$L__BB5_73;
$L__BB5_86:
mov.b32 	%f272, %r652;
add.rn.f32 	%f311, %f272, %f66;
bra.uni 	$L__BB5_87;
$L__BB5_73:
mov.b32 	%f307, %r652;
setp.gt.u32 	%p114, %r2, 15;
mov.u32 	%r414, 16;
shfl.sync.down.b32 	%r92|%p18, %r652, %r414, %r406, %r408;
@%p114 bra 	$L__BB5_75;
mov.b32 	%f271, %r652;
mov.b32 	%f191, %r92;
add.rn.f32 	%f307, %f271, %f191;
mov.b32 	%r652, %f307;
$L__BB5_75:
mov.u32 	%r417, 31;
mov.u32 	%r418, 8;
mov.u32 	%r419, -1;
shfl.sync.down.b32 	%r95|%p19, %r652, %r418, %r417, %r419;
setp.gt.u32 	%p115, %r2, 7;
@%p115 bra 	$L__BB5_77;
mov.b32 	%f192, %r95;
add.rn.f32 	%f307, %f307, %f192;
mov.b32 	%r652, %f307;
$L__BB5_77:
mov.u32 	%r421, 4;
shfl.sync.down.b32 	%r98|%p20, %r652, %r421, %r417, %r419;
setp.ne.s32 	%p116, %r6, 0;
@%p116 bra 	$L__BB5_79;
mov.b32 	%f193, %r98;
add.rn.f32 	%f194, %f307, %f193;
mov.b32 	%r652, %f194;
$L__BB5_79:
mov.u32 	%r424, 31;
mov.u32 	%r635, 0;
mov.u32 	%r425, -1;
shfl.sync.idx.b32 	%r426|%p117, %r652, %r635, %r424, %r425;
mov.b32 	%f311, %r426;
mov.b32 	%r101, %f66;
setp.lt.u32 	%p118, %r12, 3;
@%p118 bra 	$L__BB5_82;
mov.u32 	%r635, 0;
mov.u32 	%r633, 12;
$L__BB5_81:
add.s32 	%r429, %r633, -12;
mov.u32 	%r430, 31;
mov.u32 	%r431, -1;
shfl.sync.idx.b32 	%r432|%p119, %r101, %r429, %r430, %r431;
mov.b32 	%f196, %r432;
add.rn.f32 	%f197, %f311, %f196;
add.s32 	%r433, %r633, -8;
shfl.sync.idx.b32 	%r434|%p120, %r101, %r433, %r430, %r431;
mov.b32 	%f198, %r434;
add.rn.f32 	%f199, %f197, %f198;
add.s32 	%r435, %r633, -4;
shfl.sync.idx.b32 	%r436|%p121, %r101, %r435, %r430, %r431;
mov.b32 	%f200, %r436;
add.rn.f32 	%f201, %f199, %f200;
shfl.sync.idx.b32 	%r437|%p122, %r101, %r633, %r430, %r431;
mov.b32 	%f202, %r437;
")
    mut r = buf_str(b, "add.rn.f32 	%f311, %f201, %f202;
add.s32 	%r633, %r633, 16;
add.s32 	%r635, %r635, 4;
add.s32 	%r438, %r14, %r635;
setp.ne.s32 	%p123, %r438, 0;
@%p123 bra 	$L__BB5_81;
$L__BB5_82:
setp.eq.s32 	%p124, %r13, 0;
@%p124 bra 	$L__BB5_87;
setp.eq.s32 	%p125, %r13, 1;
shl.b32 	%r107, %r635, 2;
mov.u32 	%r439, 31;
mov.u32 	%r440, -1;
shfl.sync.idx.b32 	%r441|%p126, %r101, %r107, %r439, %r440;
mov.b32 	%f203, %r441;
add.rn.f32 	%f311, %f311, %f203;
@%p125 bra 	$L__BB5_87;
setp.eq.s32 	%p127, %r13, 2;
add.s32 	%r442, %r107, 4;
shfl.sync.idx.b32 	%r445|%p128, %r101, %r442, %r439, %r440;
mov.b32 	%f204, %r445;
add.rn.f32 	%f311, %f311, %f204;
@%p127 bra 	$L__BB5_87;
add.s32 	%r446, %r107, 8;
mov.u32 	%r447, 31;
mov.u32 	%r448, -1;
shfl.sync.idx.b32 	%r449|%p129, %r101, %r446, %r447, %r448;
mov.b32 	%f205, %r449;
add.rn.f32 	%f311, %f311, %f205;
$L__BB5_87:
setp.lt.s32 	%p130, %r17, 3;
mov.f32 	%f312, 0f00000000;
mov.u32 	%r636, 0;
or.pred  	%p132, %p109, %p130;
@%p132 bra 	$L__BB5_89;
add.s64 	%rd74, %rd15, %rd20;
add.s64 	%rd75, %rd2, %rd74;
ld.global.u32 	%r451, [%rd75];
mov.u32 	%r452, 0;
dp4a.s32.s32 	%r453, %r604, %r451, %r452;
ld.global.u32 	%r454, [%rd75+4];
dp4a.s32.s32 	%r636, %r605, %r454, %r453;
add.s64 	%rd76, %rd16, %rd19;
shl.b64 	%rd77, %rd76, 2;
add.s64 	%rd78, %rd1, %rd77;
ld.global.f32 	%f312, [%rd78];
$L__BB5_89:
mov.u32 	%r455, 31;
mov.u32 	%r456, 1;
mov.u32 	%r457, -1;
shfl.sync.bfly.b32 	%r458|%p133, %r636, %r456, %r455, %r457;
add.s32 	%r459, %r458, %r636;
mov.u32 	%r460, 2;
shfl.sync.bfly.b32 	%r461|%p134, %r459, %r460, %r455, %r457;
add.s32 	%r462, %r459, %r461;
cvt.rn.f32.s32 	%f207, %r462;
mul.rn.f32 	%f208, %f282, %f312;
mul.rn.f32 	%f84, %f207, %f208;
@%p46 bra 	$L__BB5_103;
bra.uni 	$L__BB5_90;
$L__BB5_103:
mov.b32 	%f275, %r651;
add.rn.f32 	%f318, %f275, %f84;
bra.uni 	$L__BB5_104;
")
    mut r = buf_str(b, "$L__BB5_90:
mov.b32 	%f314, %r651;
setp.gt.u32 	%p136, %r2, 15;
mov.u32 	%r463, 16;
shfl.sync.down.b32 	%r110|%p21, %r651, %r463, %r455, %r457;
@%p136 bra 	$L__BB5_92;
mov.b32 	%f274, %r651;
mov.b32 	%f209, %r110;
add.rn.f32 	%f314, %f274, %f209;
mov.b32 	%r651, %f314;
$L__BB5_92:
mov.u32 	%r466, 31;
mov.u32 	%r467, 8;
mov.u32 	%r468, -1;
shfl.sync.down.b32 	%r113|%p22, %r651, %r467, %r466, %r468;
setp.gt.u32 	%p137, %r2, 7;
@%p137 bra 	$L__BB5_94;
mov.b32 	%f210, %r113;
add.rn.f32 	%f314, %f314, %f210;
mov.b32 	%r651, %f314;
$L__BB5_94:
mov.u32 	%r470, 4;
shfl.sync.down.b32 	%r116|%p23, %r651, %r470, %r466, %r468;
setp.ne.s32 	%p138, %r6, 0;
@%p138 bra 	$L__BB5_96;
mov.b32 	%f211, %r116;
add.rn.f32 	%f212, %f314, %f211;
mov.b32 	%r651, %f212;
$L__BB5_96:
mov.u32 	%r473, 31;
mov.u32 	%r642, 0;
mov.u32 	%r474, -1;
shfl.sync.idx.b32 	%r475|%p139, %r651, %r642, %r473, %r474;
mov.b32 	%f318, %r475;
mov.b32 	%r119, %f84;
setp.lt.u32 	%p140, %r12, 3;
@%p140 bra 	$L__BB5_99;
mov.u32 	%r642, 0;
mov.u32 	%r640, 12;
$L__BB5_98:
add.s32 	%r478, %r640, -12;
mov.u32 	%r479, 31;
mov.u32 	%r480, -1;
shfl.sync.idx.b32 	%r481|%p141, %r119, %r478, %r479, %r480;
mov.b32 	%f214, %r481;
add.rn.f32 	%f215, %f318, %f214;
add.s32 	%r482, %r640, -8;
shfl.sync.idx.b32 	%r483|%p142, %r119, %r482, %r479, %r480;
mov.b32 	%f216, %r483;
add.rn.f32 	%f217, %f215, %f216;
add.s32 	%r484, %r640, -4;
shfl.sync.idx.b32 	%r485|%p143, %r119, %r484, %r479, %r480;
mov.b32 	%f218, %r485;
add.rn.f32 	%f219, %f217, %f218;
shfl.sync.idx.b32 	%r486|%p144, %r119, %r640, %r479, %r480;
mov.b32 	%f220, %r486;
add.rn.f32 	%f318, %f219, %f220;
add.s32 	%r640, %r640, 16;
add.s32 	%r642, %r642, 4;
add.s32 	%r487, %r14, %r642;
setp.ne.s32 	%p145, %r487, 0;
@%p145 bra 	$L__BB5_98;
$L__BB5_99:
setp.eq.s32 	%p146, %r13, 0;
")
    mut r = buf_str(b, "@%p146 bra 	$L__BB5_104;
setp.eq.s32 	%p147, %r13, 1;
shl.b32 	%r125, %r642, 2;
mov.u32 	%r488, 31;
mov.u32 	%r489, -1;
shfl.sync.idx.b32 	%r490|%p148, %r119, %r125, %r488, %r489;
mov.b32 	%f221, %r490;
add.rn.f32 	%f318, %f318, %f221;
@%p147 bra 	$L__BB5_104;
setp.eq.s32 	%p149, %r13, 2;
add.s32 	%r491, %r125, 4;
shfl.sync.idx.b32 	%r494|%p150, %r119, %r491, %r488, %r489;
mov.b32 	%f222, %r494;
add.rn.f32 	%f318, %f318, %f222;
@%p149 bra 	$L__BB5_104;
add.s32 	%r495, %r125, 8;
mov.u32 	%r496, 31;
mov.u32 	%r497, -1;
shfl.sync.idx.b32 	%r498|%p151, %r119, %r495, %r496, %r497;
mov.b32 	%f223, %r498;
add.rn.f32 	%f318, %f318, %f223;
$L__BB5_104:
setp.lt.s32 	%p152, %r17, 4;
mov.f32 	%f319, 0f00000000;
mov.u32 	%r643, 0;
or.pred  	%p154, %p109, %p152;
@%p154 bra 	$L__BB5_106;
add.s64 	%rd79, %rd17, %rd20;
add.s64 	%rd80, %rd2, %rd79;
ld.global.u32 	%r500, [%rd80];
mov.u32 	%r501, 0;
dp4a.s32.s32 	%r502, %r604, %r500, %r501;
ld.global.u32 	%r503, [%rd80+4];
dp4a.s32.s32 	%r643, %r605, %r503, %r502;
add.s64 	%rd81, %rd18, %rd19;
shl.b64 	%rd82, %rd81, 2;
add.s64 	%rd83, %rd1, %rd82;
ld.global.f32 	%f319, [%rd83];
$L__BB5_106:
mov.u32 	%r504, 31;
mov.u32 	%r505, 1;
mov.u32 	%r506, -1;
shfl.sync.bfly.b32 	%r507|%p155, %r643, %r505, %r504, %r506;
add.s32 	%r508, %r507, %r643;
mov.u32 	%r509, 2;
shfl.sync.bfly.b32 	%r510|%p156, %r508, %r509, %r504, %r506;
add.s32 	%r511, %r508, %r510;
cvt.rn.f32.s32 	%f225, %r511;
mul.rn.f32 	%f226, %f282, %f319;
mul.rn.f32 	%f102, %f225, %f226;
@%p46 bra 	$L__BB5_120;
bra.uni 	$L__BB5_107;
$L__BB5_120:
mov.b32 	%f281, %r650;
add.rn.f32 	%f325, %f281, %f102;
bra.uni 	$L__BB5_121;
$L__BB5_107:
mov.b32 	%f321, %r650;
setp.gt.u32 	%p158, %r2, 15;
mov.u32 	%r512, 16;
shfl.sync.down.b32 	%r128|%p24, %r650, %r512, %r504, %r506;
@%p158 bra 	$L__BB5_109;
mov.b32 	%f280, %r650;
mov.b32 	%f227, %r128;
")
    mut r = buf_str(b, "add.rn.f32 	%f321, %f280, %f227;
mov.b32 	%r650, %f321;
$L__BB5_109:
mov.u32 	%r515, 31;
mov.u32 	%r516, 8;
mov.u32 	%r517, -1;
shfl.sync.down.b32 	%r131|%p25, %r650, %r516, %r515, %r517;
setp.gt.u32 	%p159, %r2, 7;
@%p159 bra 	$L__BB5_111;
mov.b32 	%f228, %r131;
add.rn.f32 	%f321, %f321, %f228;
mov.b32 	%r650, %f321;
$L__BB5_111:
mov.u32 	%r519, 4;
shfl.sync.down.b32 	%r134|%p26, %r650, %r519, %r515, %r517;
setp.ne.s32 	%p160, %r6, 0;
@%p160 bra 	$L__BB5_113;
mov.b32 	%f229, %r134;
add.rn.f32 	%f230, %f321, %f229;
mov.b32 	%r650, %f230;
$L__BB5_113:
mov.u32 	%r522, 31;
mov.u32 	%r649, 0;
mov.u32 	%r523, -1;
shfl.sync.idx.b32 	%r524|%p161, %r650, %r649, %r522, %r523;
mov.b32 	%f325, %r524;
mov.b32 	%r137, %f102;
setp.lt.u32 	%p162, %r12, 3;
@%p162 bra 	$L__BB5_116;
mov.u32 	%r649, 0;
mov.u32 	%r647, 12;
$L__BB5_115:
add.s32 	%r527, %r647, -12;
mov.u32 	%r528, 31;
mov.u32 	%r529, -1;
shfl.sync.idx.b32 	%r530|%p163, %r137, %r527, %r528, %r529;
mov.b32 	%f232, %r530;
add.rn.f32 	%f233, %f325, %f232;
add.s32 	%r531, %r647, -8;
shfl.sync.idx.b32 	%r532|%p164, %r137, %r531, %r528, %r529;
mov.b32 	%f234, %r532;
add.rn.f32 	%f235, %f233, %f234;
add.s32 	%r533, %r647, -4;
shfl.sync.idx.b32 	%r534|%p165, %r137, %r533, %r528, %r529;
mov.b32 	%f236, %r534;
add.rn.f32 	%f237, %f235, %f236;
shfl.sync.idx.b32 	%r535|%p166, %r137, %r647, %r528, %r529;
mov.b32 	%f238, %r535;
add.rn.f32 	%f325, %f237, %f238;
add.s32 	%r647, %r647, 16;
add.s32 	%r649, %r649, 4;
add.s32 	%r536, %r14, %r649;
setp.ne.s32 	%p167, %r536, 0;
@%p167 bra 	$L__BB5_115;
$L__BB5_116:
setp.eq.s32 	%p168, %r13, 0;
@%p168 bra 	$L__BB5_121;
setp.eq.s32 	%p169, %r13, 1;
shl.b32 	%r143, %r649, 2;
mov.u32 	%r537, 31;
mov.u32 	%r538, -1;
shfl.sync.idx.b32 	%r539|%p170, %r137, %r143, %r537, %r538;
mov.b32 	%f239, %r539;
add.rn.f32 	%f325, %f325, %f239;
")
    mut r = buf_str(b, "@%p169 bra 	$L__BB5_121;
setp.eq.s32 	%p171, %r13, 2;
add.s32 	%r540, %r143, 4;
shfl.sync.idx.b32 	%r543|%p172, %r137, %r540, %r537, %r538;
mov.b32 	%f240, %r543;
add.rn.f32 	%f325, %f325, %f240;
@%p171 bra 	$L__BB5_121;
add.s32 	%r544, %r143, 8;
mov.u32 	%r545, 31;
mov.u32 	%r546, -1;
shfl.sync.idx.b32 	%r547|%p173, %r137, %r544, %r545, %r546;
mov.b32 	%f241, %r547;
add.rn.f32 	%f325, %f325, %f241;
bra.uni 	$L__BB5_121;
$L__BB5_12:
mov.b32 	%f285, %r653;
setp.gt.u32 	%p54, %r2, 15;
mov.u32 	%r261, 16;
shfl.sync.down.b32 	%r30|%p3, %r653, %r261, %r253, %r255;
@%p54 bra 	$L__BB5_14;
mov.b32 	%f259, %r653;
mov.b32 	%f145, %r30;
add.rn.f32 	%f285, %f259, %f145;
mov.b32 	%r653, %f285;
$L__BB5_14:
mov.u32 	%r264, 31;
mov.u32 	%r265, 8;
mov.u32 	%r266, -1;
shfl.sync.down.b32 	%r33|%p4, %r653, %r265, %r264, %r266;
setp.gt.u32 	%p55, %r2, 7;
@%p55 bra 	$L__BB5_16;
mov.b32 	%f146, %r33;
add.rn.f32 	%f285, %f285, %f146;
mov.b32 	%r653, %f285;
$L__BB5_16:
mov.u32 	%r268, 4;
shfl.sync.down.b32 	%r36|%p5, %r653, %r268, %r264, %r266;
setp.ne.s32 	%p56, %r6, 0;
@%p56 bra 	$L__BB5_18;
mov.b32 	%f147, %r36;
add.rn.f32 	%f148, %f285, %f147;
mov.b32 	%r653, %f148;
$L__BB5_18:
mov.u32 	%r270, 31;
mov.u32 	%r271, 0;
mov.u32 	%r272, -1;
shfl.sync.idx.b32 	%r273|%p57, %r653, %r271, %r270, %r272;
mov.b32 	%f304, %r273;
$L__BB5_20:
setp.lt.s32 	%p58, %r17, 2;
not.pred 	%p59, %p1;
mov.f32 	%f287, 0f00000000;
mov.u32 	%r610, 0;
or.pred  	%p60, %p59, %p58;
@%p60 bra 	$L__BB5_22;
add.s64 	%rd49, %rd13, %rd20;
add.s64 	%rd50, %rd2, %rd49;
ld.global.u32 	%r275, [%rd50];
mov.u32 	%r276, 0;
dp4a.s32.s32 	%r277, %r604, %r275, %r276;
ld.global.u32 	%r278, [%rd50+4];
dp4a.s32.s32 	%r610, %r605, %r278, %r277;
add.s64 	%rd51, %rd14, %rd19;
shl.b64 	%rd52, %rd51, 2;
")
    mut r = buf_str(b, "add.s64 	%rd53, %rd1, %rd52;
ld.global.f32 	%f287, [%rd53];
$L__BB5_22:
mov.u32 	%r279, 31;
mov.u32 	%r280, 1;
mov.u32 	%r281, -1;
shfl.sync.bfly.b32 	%r282|%p61, %r610, %r280, %r279, %r281;
add.s32 	%r283, %r282, %r610;
mov.u32 	%r284, 2;
shfl.sync.bfly.b32 	%r285|%p62, %r283, %r284, %r279, %r281;
add.s32 	%r286, %r283, %r285;
cvt.rn.f32.s32 	%f150, %r286;
mul.rn.f32 	%f151, %f282, %f287;
mul.rn.f32 	%f16, %f150, %f151;
@%p46 bra 	$L__BB5_30;
bra.uni 	$L__BB5_23;
$L__BB5_30:
mov.b32 	%f263, %r652;
add.rn.f32 	%f311, %f263, %f16;
bra.uni 	$L__BB5_31;
$L__BB5_23:
mov.b32 	%f289, %r652;
setp.gt.u32 	%p64, %r2, 15;
mov.u32 	%r287, 16;
shfl.sync.down.b32 	%r41|%p6, %r652, %r287, %r279, %r281;
@%p64 bra 	$L__BB5_25;
mov.b32 	%f262, %r652;
mov.b32 	%f152, %r41;
add.rn.f32 	%f289, %f262, %f152;
mov.b32 	%r652, %f289;
$L__BB5_25:
mov.u32 	%r290, 31;
mov.u32 	%r291, 8;
mov.u32 	%r292, -1;
shfl.sync.down.b32 	%r44|%p7, %r652, %r291, %r290, %r292;
setp.gt.u32 	%p65, %r2, 7;
@%p65 bra 	$L__BB5_27;
mov.b32 	%f153, %r44;
add.rn.f32 	%f289, %f289, %f153;
mov.b32 	%r652, %f289;
$L__BB5_27:
mov.u32 	%r294, 4;
shfl.sync.down.b32 	%r47|%p8, %r652, %r294, %r290, %r292;
setp.ne.s32 	%p66, %r6, 0;
@%p66 bra 	$L__BB5_29;
mov.b32 	%f154, %r47;
add.rn.f32 	%f155, %f289, %f154;
mov.b32 	%r652, %f155;
$L__BB5_29:
mov.u32 	%r296, 31;
mov.u32 	%r297, 0;
mov.u32 	%r298, -1;
shfl.sync.idx.b32 	%r299|%p67, %r652, %r297, %r296, %r298;
mov.b32 	%f311, %r299;
$L__BB5_31:
setp.lt.s32 	%p68, %r17, 3;
mov.f32 	%f291, 0f00000000;
mov.u32 	%r614, 0;
or.pred  	%p70, %p59, %p68;
@%p70 bra 	$L__BB5_33;
add.s64 	%rd54, %rd15, %rd20;
add.s64 	%rd55, %rd2, %rd54;
ld.global.u32 	%r301, [%rd55];
mov.u32 	%r302, 0;
")
    mut r = buf_str(b, "dp4a.s32.s32 	%r303, %r604, %r301, %r302;
ld.global.u32 	%r304, [%rd55+4];
dp4a.s32.s32 	%r614, %r605, %r304, %r303;
add.s64 	%rd56, %rd16, %rd19;
shl.b64 	%rd57, %rd56, 2;
add.s64 	%rd58, %rd1, %rd57;
ld.global.f32 	%f291, [%rd58];
$L__BB5_33:
mov.u32 	%r305, 31;
mov.u32 	%r306, 1;
mov.u32 	%r307, -1;
shfl.sync.bfly.b32 	%r308|%p71, %r614, %r306, %r305, %r307;
add.s32 	%r309, %r308, %r614;
mov.u32 	%r310, 2;
shfl.sync.bfly.b32 	%r311|%p72, %r309, %r310, %r305, %r307;
add.s32 	%r312, %r309, %r311;
cvt.rn.f32.s32 	%f157, %r312;
mul.rn.f32 	%f158, %f282, %f291;
mul.rn.f32 	%f27, %f157, %f158;
@%p46 bra 	$L__BB5_41;
bra.uni 	$L__BB5_34;
$L__BB5_41:
mov.b32 	%f266, %r651;
add.rn.f32 	%f318, %f266, %f27;
bra.uni 	$L__BB5_42;
$L__BB5_34:
mov.b32 	%f293, %r651;
setp.gt.u32 	%p74, %r2, 15;
mov.u32 	%r313, 16;
shfl.sync.down.b32 	%r52|%p9, %r651, %r313, %r305, %r307;
@%p74 bra 	$L__BB5_36;
mov.b32 	%f265, %r651;
mov.b32 	%f159, %r52;
add.rn.f32 	%f293, %f265, %f159;
mov.b32 	%r651, %f293;
$L__BB5_36:
mov.u32 	%r316, 31;
mov.u32 	%r317, 8;
mov.u32 	%r318, -1;
shfl.sync.down.b32 	%r55|%p10, %r651, %r317, %r316, %r318;
setp.gt.u32 	%p75, %r2, 7;
@%p75 bra 	$L__BB5_38;
mov.b32 	%f160, %r55;
add.rn.f32 	%f293, %f293, %f160;
mov.b32 	%r651, %f293;
$L__BB5_38:
mov.u32 	%r320, 4;
shfl.sync.down.b32 	%r58|%p11, %r651, %r320, %r316, %r318;
setp.ne.s32 	%p76, %r6, 0;
@%p76 bra 	$L__BB5_40;
mov.b32 	%f161, %r58;
add.rn.f32 	%f162, %f293, %f161;
mov.b32 	%r651, %f162;
$L__BB5_40:
mov.u32 	%r322, 31;
mov.u32 	%r323, 0;
mov.u32 	%r324, -1;
shfl.sync.idx.b32 	%r325|%p77, %r651, %r323, %r322, %r324;
mov.b32 	%f318, %r325;
$L__BB5_42:
setp.lt.s32 	%p78, %r17, 4;
mov.f32 	%f295, 0f00000000;
mov.u32 	%r618, 0;
or.pred  	%p80, %p59, %p78;
")
    mut r = buf_str(b, "@%p80 bra 	$L__BB5_44;
add.s64 	%rd59, %rd17, %rd20;
add.s64 	%rd60, %rd2, %rd59;
ld.global.u32 	%r327, [%rd60];
mov.u32 	%r328, 0;
dp4a.s32.s32 	%r329, %r604, %r327, %r328;
ld.global.u32 	%r330, [%rd60+4];
dp4a.s32.s32 	%r618, %r605, %r330, %r329;
add.s64 	%rd61, %rd18, %rd19;
shl.b64 	%rd62, %rd61, 2;
add.s64 	%rd63, %rd1, %rd62;
ld.global.f32 	%f295, [%rd63];
$L__BB5_44:
mov.u32 	%r331, 31;
mov.u32 	%r332, 1;
mov.u32 	%r333, -1;
shfl.sync.bfly.b32 	%r334|%p81, %r618, %r332, %r331, %r333;
add.s32 	%r335, %r334, %r618;
mov.u32 	%r336, 2;
shfl.sync.bfly.b32 	%r337|%p82, %r335, %r336, %r331, %r333;
add.s32 	%r338, %r335, %r337;
cvt.rn.f32.s32 	%f164, %r338;
mul.rn.f32 	%f165, %f282, %f295;
mul.rn.f32 	%f38, %f164, %f165;
@%p46 bra 	$L__BB5_52;
bra.uni 	$L__BB5_45;
$L__BB5_52:
mov.b32 	%f278, %r650;
add.rn.f32 	%f325, %f278, %f38;
bra.uni 	$L__BB5_121;
$L__BB5_45:
mov.b32 	%f297, %r650;
setp.gt.u32 	%p84, %r2, 15;
mov.u32 	%r339, 16;
shfl.sync.down.b32 	%r63|%p12, %r650, %r339, %r331, %r333;
@%p84 bra 	$L__BB5_47;
mov.b32 	%f277, %r650;
mov.b32 	%f166, %r63;
add.rn.f32 	%f297, %f277, %f166;
mov.b32 	%r650, %f297;
$L__BB5_47:
mov.u32 	%r342, 31;
mov.u32 	%r343, 8;
mov.u32 	%r344, -1;
shfl.sync.down.b32 	%r66|%p13, %r650, %r343, %r342, %r344;
setp.gt.u32 	%p85, %r2, 7;
@%p85 bra 	$L__BB5_49;
mov.b32 	%f167, %r66;
add.rn.f32 	%f297, %f297, %f167;
mov.b32 	%r650, %f297;
$L__BB5_49:
mov.u32 	%r346, 4;
shfl.sync.down.b32 	%r69|%p14, %r650, %r346, %r342, %r344;
setp.ne.s32 	%p86, %r6, 0;
@%p86 bra 	$L__BB5_51;
mov.b32 	%f168, %r69;
add.rn.f32 	%f169, %f297, %f168;
mov.b32 	%r650, %f169;
$L__BB5_51:
mov.u32 	%r348, 31;
mov.u32 	%r349, 0;
mov.u32 	%r350, -1;
shfl.sync.idx.b32 	%r351|%p87, %r650, %r349, %r348, %r350;
mov.b32 	%f325, %r351;
")
    mut r = buf_str(b, "$L__BB5_121:
mov.b32 	%r653, %f304;
mov.b32 	%r652, %f311;
mov.b32 	%r651, %f318;
mov.b32 	%r650, %f325;
add.s32 	%r603, %r603, 1;
setp.lt.s32 	%p174, %r603, %r9;
@%p174 bra 	$L__BB5_5;
$L__BB5_122:
setp.ne.s32 	%p175, %r5, 0;
@%p175 bra 	$L__BB5_148;
setp.gt.u32 	%p176, %r2, 15;
mov.u32 	%r548, 16;
mov.b32 	%f330, %r653;
mov.u32 	%r549, 31;
mov.u32 	%r550, -1;
shfl.sync.down.b32 	%r153|%p27, %r653, %r548, %r549, %r550;
@%p176 bra 	$L__BB5_125;
mov.b32 	%f242, %r153;
add.rn.f32 	%f330, %f330, %f242;
mov.b32 	%r653, %f330;
$L__BB5_125:
mov.u32 	%r552, 8;
shfl.sync.down.b32 	%r156|%p28, %r653, %r552, %r549, %r550;
setp.gt.u32 	%p177, %r2, 7;
@%p177 bra 	$L__BB5_127;
mov.b32 	%f243, %r156;
add.rn.f32 	%f330, %f330, %f243;
mov.b32 	%r653, %f330;
$L__BB5_127:
mov.u32 	%r554, 31;
mov.u32 	%r555, 4;
mov.u32 	%r556, -1;
shfl.sync.down.b32 	%r159|%p29, %r653, %r555, %r554, %r556;
setp.ne.s32 	%p178, %r6, 0;
@%p178 bra 	$L__BB5_129;
mov.b32 	%f244, %r159;
add.rn.f32 	%f245, %f330, %f244;
mov.b32 	%r653, %f245;
$L__BB5_129:
mov.u32 	%r558, 0;
shfl.sync.idx.b32 	%r653|%p30, %r653, %r558, %r554, %r556;
mov.b32 	%f332, %r652;
mov.u32 	%r560, 16;
shfl.sync.down.b32 	%r163|%p31, %r652, %r560, %r554, %r556;
@%p176 bra 	$L__BB5_131;
mov.b32 	%f246, %r163;
add.rn.f32 	%f332, %f332, %f246;
mov.b32 	%r652, %f332;
$L__BB5_131:
mov.u32 	%r561, 31;
mov.u32 	%r562, 8;
mov.u32 	%r563, -1;
shfl.sync.down.b32 	%r166|%p32, %r652, %r562, %r561, %r563;
@%p177 bra 	$L__BB5_133;
mov.b32 	%f247, %r166;
add.rn.f32 	%f332, %f332, %f247;
mov.b32 	%r652, %f332;
$L__BB5_133:
mov.u32 	%r565, 4;
shfl.sync.down.b32 	%r169|%p33, %r652, %r565, %r561, %r563;
@%p178 bra 	$L__BB5_135;
mov.b32 	%f248, %r169;
add.rn.f32 	%f249, %f332, %f248;
")
    mut r = buf_str(b, "mov.b32 	%r652, %f249;
$L__BB5_135:
mov.u32 	%r567, 31;
mov.u32 	%r568, 0;
mov.u32 	%r569, -1;
shfl.sync.idx.b32 	%r652|%p34, %r652, %r568, %r567, %r569;
mov.b32 	%f334, %r651;
mov.u32 	%r570, 16;
shfl.sync.down.b32 	%r173|%p35, %r651, %r570, %r567, %r569;
@%p176 bra 	$L__BB5_137;
mov.b32 	%f250, %r173;
add.rn.f32 	%f334, %f334, %f250;
mov.b32 	%r651, %f334;
$L__BB5_137:
mov.u32 	%r572, 8;
shfl.sync.down.b32 	%r176|%p36, %r651, %r572, %r567, %r569;
@%p177 bra 	$L__BB5_139;
mov.b32 	%f251, %r176;
add.rn.f32 	%f334, %f334, %f251;
mov.b32 	%r651, %f334;
$L__BB5_139:
mov.u32 	%r574, 31;
mov.u32 	%r575, 4;
mov.u32 	%r576, -1;
shfl.sync.down.b32 	%r179|%p37, %r651, %r575, %r574, %r576;
@%p178 bra 	$L__BB5_141;
mov.b32 	%f252, %r179;
add.rn.f32 	%f253, %f334, %f252;
mov.b32 	%r651, %f253;
$L__BB5_141:
mov.u32 	%r578, 0;
shfl.sync.idx.b32 	%r651|%p38, %r651, %r578, %r574, %r576;
mov.b32 	%f336, %r650;
mov.u32 	%r580, 16;
shfl.sync.down.b32 	%r183|%p39, %r650, %r580, %r574, %r576;
@%p176 bra 	$L__BB5_143;
mov.b32 	%f254, %r183;
add.rn.f32 	%f336, %f336, %f254;
mov.b32 	%r650, %f336;
$L__BB5_143:
mov.u32 	%r581, 31;
mov.u32 	%r582, 8;
mov.u32 	%r583, -1;
shfl.sync.down.b32 	%r186|%p40, %r650, %r582, %r581, %r583;
@%p177 bra 	$L__BB5_145;
mov.b32 	%f255, %r186;
add.rn.f32 	%f336, %f336, %f255;
mov.b32 	%r650, %f336;
$L__BB5_145:
mov.u32 	%r585, 4;
shfl.sync.down.b32 	%r189|%p41, %r650, %r585, %r581, %r583;
@%p178 bra 	$L__BB5_147;
mov.b32 	%f256, %r189;
add.rn.f32 	%f257, %f336, %f256;
mov.b32 	%r650, %f257;
$L__BB5_147:
mov.u32 	%r587, 31;
mov.u32 	%r588, 0;
mov.u32 	%r589, -1;
shfl.sync.idx.b32 	%r650|%p188, %r650, %r588, %r587, %r589;
$L__BB5_148:
setp.ge.s32 	%p189, %r2, %r17;
@%p189 bra 	$L__BB5_153;
setp.eq.s16 	%p190, %rs1, 0;
")
    mut r = buf_str(b, "@%p190 bra 	$L__BB5_152;
setp.ne.s16 	%p191, %rs1, 1;
mov.u32 	%r653, %r652;
@%p191 bra 	$L__BB5_151;
bra.uni 	$L__BB5_152;
$L__BB5_151:
setp.eq.s32 	%p192, %r2, 2;
selp.b32 	%r653, %r651, %r650, %p192;
$L__BB5_152:
ld.param.u64 	%rd89, [k_mm_q40_param_8];
add.s32 	%r590, %r598, %r2;
cvt.s64.s32 	%rd84, %r590;
mul.lo.s64 	%rd85, %rd84, %rd89;
add.s64 	%rd86, %rd85, %rd3;
shl.b64 	%rd87, %rd86, 2;
add.s64 	%rd88, %rd9, %rd87;
st.global.u32 	[%rd88], %r653;
$L__BB5_153:
mov.u32 	%r592, %nctaid.y;
shl.b32 	%r591, %r592, 2;
add.s32 	%r598, %r598, %r591;
setp.lt.s32 	%p193, %r598, %r204;
@%p193 bra 	$L__BB5_3;
$L__BB5_154:
ret;
}
.visible .entry k_mm_q4k(
.param .u64 k_mm_q4k_param_0,
.param .u64 k_mm_q4k_param_1,
.param .u64 k_mm_q4k_param_2,
.param .u32 k_mm_q4k_param_3,
.param .u32 k_mm_q4k_param_4,
.param .u32 k_mm_q4k_param_5,
.param .u64 k_mm_q4k_param_6
)
{
.reg .pred 	%p<101>;
.reg .b16 	%rs<23>;
.reg .f32 	%f<175>;
.reg .b32 	%r<527>;
.reg .b64 	%rd<80>;
ld.param.u64 	%rd18, [k_mm_q4k_param_0];
ld.param.u64 	%rd19, [k_mm_q4k_param_1];
ld.param.u64 	%rd21, [k_mm_q4k_param_2];
ld.param.s32 	%rd22, [k_mm_q4k_param_3];
ld.param.u32 	%r106, [k_mm_q4k_param_4];
ld.param.u32 	%r107, [k_mm_q4k_param_5];
cvta.to.global.u64 	%rd1, %rd21;
mov.u32 	%r1, %tid.x;
and.b32  	%r2, %r1, 31;
mov.u32 	%r108, %ctaid.x;
mov.u32 	%r109, %ntid.x;
shr.u32 	%r110, %r109, 5;
mul.wide.u32 	%rd23, %r110, %r108;
shr.u32 	%r111, %r1, 5;
cvt.u64.u32 	%rd24, %r111;
add.s64 	%rd2, %rd23, %rd24;
setp.ge.s64 	%p1, %rd2, %rd22;
@%p1 bra 	$L__BB6_57;
shr.s32 	%r112, %r106, 8;
and.b32  	%r3, %r1, 7;
cvt.s64.s32 	%rd3, %r112;
mov.u32 	%r113, %ctaid.y;
shl.b32 	%r495, %r113, 2;
")
    mut r = buf_str(b, "setp.ge.s32 	%p2, %r495, %r107;
@%p2 bra 	$L__BB6_57;
cvta.to.global.u64 	%rd4, %rd19;
cvt.u32.u64 	%r114, %rd3;
shl.b32 	%r115, %r3, 4;
or.b32  	%r116, %r115, 16;
cvt.u64.u32 	%rd5, %r116;
shl.b32 	%r117, %r1, 2;
and.b32  	%r5, %r117, 4;
shl.b32 	%r118, %r3, 5;
cvt.u64.u32 	%rd6, %r118;
shl.b32 	%r119, %r3, 1;
cvt.u64.u32 	%rd7, %r119;
add.s32 	%r120, %r3, -4;
cvt.s64.s32 	%rd8, %r120;
mov.u32 	%r122, -3;
sub.s32 	%r7, %r122, %r114;
add.s32 	%r8, %r114, -1;
cvta.to.global.u64 	%rd9, %rd18;
mul.lo.s64 	%rd10, %rd2, %rd3;
$L__BB6_3:
ld.param.u32 	%r478, [k_mm_q4k_param_4];
setp.lt.s32 	%p3, %r478, 256;
mov.f32 	%f169, 0f00000000;
mov.f32 	%f164, %f169;
mov.f32 	%f159, %f169;
mov.f32 	%f154, %f169;
@%p3 bra 	$L__BB6_51;
mov.u32 	%r496, 0;
mov.f32 	%f169, 0f00000000;
$L__BB6_5:
mov.f32 	%f148, 0f00000000;
mov.u32 	%r497, 0;
shr.u32 	%r479, %r2, 3;
sub.s32 	%r14, %r496, %r114;
setp.gt.u32 	%p4, %r14, -4;
neg.s32 	%r138, %r14;
selp.b32 	%r15, %r138, 4, %p4;
add.s32 	%r139, %r496, %r479;
setp.ge.s32 	%p5, %r139, %r114;
cvt.s64.s32 	%rd15, %r139;
mov.u32 	%r498, %r497;
mov.u32 	%r499, %r497;
mov.u32 	%r500, %r497;
mov.u32 	%r501, %r497;
mov.u32 	%r502, %r497;
mov.u32 	%r503, %r497;
mov.u32 	%r504, %r497;
mov.u32 	%r505, %r497;
mov.u32 	%r506, %r497;
mov.f32 	%f149, %f148;
@%p5 bra 	$L__BB6_10;
add.s64 	%rd29, %rd10, %rd15;
mul.lo.s64 	%rd30, %rd29, 144;
add.s64 	%rd16, %rd4, %rd30;
setp.lt.u32 	%p6, %r3, 4;
add.s64 	%rd31, %rd16, %rd5;
ld.global.v4.u32 	{%r503, %r504, %r505, %r506}, [%rd31];
ld.global.v4.u32 	{%r499, %r500, %r501, %r502}, [%rd31+16];
add.s64 	%rd32, %rd30, %rd8;
add.s64 	%rd33, %rd4, %rd32;
add.s64 	%rd17, %rd33, 4;
@%p6 bra 	$L__BB6_8;
bra.uni 	$L__BB6_7;
")
    mut r = buf_str(b, "$L__BB6_8:
ld.global.u8 	%rs16, [%rd17+4];
and.b16  	%rs21, %rs16, 63;
ld.global.u8 	%rs17, [%rd17+8];
and.b16  	%rs22, %rs17, 63;
bra.uni 	$L__BB6_9;
$L__BB6_7:
ld.global.u8 	%rs7, [%rd17+8];
and.b16  	%rs8, %rs7, 15;
ld.global.u8 	%rs9, [%rd17];
shr.u16 	%rs10, %rs9, 2;
and.b16  	%rs11, %rs10, 48;
or.b16  	%rs21, %rs11, %rs8;
shr.u16 	%rs12, %rs7, 4;
ld.global.u8 	%rs13, [%rd17+4];
shr.u16 	%rs14, %rs13, 2;
and.b16  	%rs15, %rs14, 48;
or.b16  	%rs22, %rs15, %rs12;
$L__BB6_9:
cvt.u32.u16 	%r497, %rs21;
cvt.u32.u16 	%r498, %rs22;
ld.global.u16 	%rs18, [%rd16];
{  cvt.f32.f16 %f148, %rs18;}
ld.global.u16 	%rs19, [%rd16+2];
{  cvt.f32.f16 %f149, %rs19;}
$L__BB6_10:
sub.s32 	%r481, %r107, %r495;
cvt.u32.u64 	%r150, %rd15;
setp.ge.s32 	%p7, %r150, %r114;
shr.u32 	%r152, %r503, %r5;
and.b32  	%r44, %r152, 252645135;
shr.u32 	%r153, %r504, %r5;
and.b32  	%r45, %r153, 252645135;
shr.u32 	%r154, %r505, %r5;
and.b32  	%r46, %r154, 252645135;
shr.u32 	%r155, %r506, %r5;
and.b32  	%r47, %r155, 252645135;
shr.u32 	%r156, %r499, %r5;
and.b32  	%r48, %r156, 252645135;
shr.u32 	%r157, %r500, %r5;
and.b32  	%r49, %r157, 252645135;
shr.u32 	%r158, %r501, %r5;
and.b32  	%r50, %r158, 252645135;
shr.u32 	%r159, %r502, %r5;
and.b32  	%r51, %r159, 252645135;
setp.lt.s32 	%p8, %r481, 1;
mov.u32 	%r507, 0;
mov.f32 	%f150, 0f00000000;
or.pred  	%p9, %p7, %p8;
mov.u32 	%r508, %r507;
@%p9 bra 	$L__BB6_12;
ld.param.u32 	%r488, [k_mm_q4k_param_4];
shr.s32 	%r487, %r488, 8;
cvt.s64.s32 	%rd73, %r487;
cvt.s64.s32 	%rd72, %r495;
mul.lo.s64 	%rd71, %rd72, %rd73;
add.s64 	%rd34, %rd71, %rd15;
mul.lo.s64 	%rd35, %rd34, 304;
add.s64 	%rd36, %rd35, %rd6;
add.s64 	%rd37, %rd1, %rd36;
ld.global.v4.u32 	{%r160, %r161, %r162, %r163}, [%rd37];
mov.u32 	%r165, 0;
ld.global.v4.u32 	{%r169, %r170, %r171, %r172}, [%rd37+16];
dp4a.s32.s32 	%r177, %r44, %r160, %r165;
")
    mut r = buf_str(b, "dp4a.s32.s32 	%r178, %r45, %r161, %r177;
dp4a.s32.s32 	%r179, %r46, %r162, %r178;
dp4a.s32.s32 	%r180, %r47, %r163, %r179;
dp4a.s32.s32 	%r181, %r48, %r169, %r180;
dp4a.s32.s32 	%r182, %r49, %r170, %r181;
dp4a.s32.s32 	%r183, %r50, %r171, %r182;
dp4a.s32.s32 	%r184, %r51, %r172, %r183;
shl.b64 	%rd38, %rd7, 1;
add.s64 	%rd39, %rd1, %rd35;
add.s64 	%rd40, %rd39, %rd38;
mul.lo.s32 	%r507, %r184, %r497;
ld.global.s16 	%r185, [%rd40+256];
ld.global.s16 	%r186, [%rd40+258];
add.s32 	%r187, %r186, %r185;
mul.lo.s32 	%r508, %r187, %r498;
ld.global.f32 	%f150, [%rd39+288];
$L__BB6_12:
setp.ge.s32 	%p10, %r496, %r114;
mov.u32 	%r189, 31;
mov.u32 	%r190, 1;
mov.u32 	%r191, -1;
shfl.sync.bfly.b32 	%r192|%p11, %r507, %r190, %r189, %r191;
add.s32 	%r193, %r192, %r507;
mov.u32 	%r194, 2;
shfl.sync.bfly.b32 	%r195|%p12, %r193, %r194, %r189, %r191;
add.s32 	%r196, %r193, %r195;
mov.u32 	%r197, 4;
shfl.sync.bfly.b32 	%r198|%p13, %r196, %r197, %r189, %r191;
add.s32 	%r199, %r196, %r198;
shfl.sync.bfly.b32 	%r200|%p14, %r508, %r190, %r189, %r191;
add.s32 	%r201, %r200, %r508;
shfl.sync.bfly.b32 	%r202|%p15, %r201, %r194, %r189, %r191;
add.s32 	%r203, %r201, %r202;
shfl.sync.bfly.b32 	%r204|%p16, %r203, %r197, %r189, %r191;
add.s32 	%r205, %r203, %r204;
cvt.rn.f32.s32 	%f72, %r199;
mul.rn.f32 	%f73, %f148, %f150;
mul.rn.f32 	%f74, %f73, %f72;
cvt.rn.f32.s32 	%f75, %r205;
mul.rn.f32 	%f76, %f149, %f150;
mul.rn.f32 	%f77, %f76, %f75;
sub.rn.f32 	%f11, %f74, %f77;
@%p10 bra 	$L__BB6_20;
mov.b32 	%r56, %f11;
and.b32  	%r57, %r15, 3;
mov.u32 	%r511, 0;
@%p4 bra 	$L__BB6_16;
sub.s32 	%r209, %r8, %r496;
max.u32 	%r210, %r209, 3;
add.s32 	%r211, %r7, %r210;
add.s32 	%r212, %r211, %r496;
add.s32 	%r58, %r212, %r57;
mov.u32 	%r511, 0;
mov.u32 	%r509, 24;
$L__BB6_15:
add.s32 	%r213, %r509, -24;
mov.u32 	%r214, 31;
mov.u32 	%r215, -1;
shfl.sync.idx.b32 	%r216|%p18, %r56, %r213, %r214, %r215;
mov.b32 	%f79, %r216;
add.rn.f32 	%f80, %f154, %f79;
add.s32 	%r217, %r509, -16;
shfl.sync.idx.b32 	%r218|%p19, %r56, %r217, %r214, %r215;
mov.b32 	%f81, %r218;
")
    mut r = buf_str(b, "add.rn.f32 	%f82, %f80, %f81;
add.s32 	%r219, %r509, -8;
shfl.sync.idx.b32 	%r220|%p20, %r56, %r219, %r214, %r215;
mov.b32 	%f83, %r220;
add.rn.f32 	%f84, %f82, %f83;
shfl.sync.idx.b32 	%r221|%p21, %r56, %r509, %r214, %r215;
mov.b32 	%f85, %r221;
add.rn.f32 	%f154, %f84, %f85;
add.s32 	%r509, %r509, 32;
add.s32 	%r511, %r511, 4;
add.s32 	%r222, %r58, %r511;
setp.ne.s32 	%p22, %r222, 0;
@%p22 bra 	$L__BB6_15;
$L__BB6_16:
setp.eq.s32 	%p23, %r57, 0;
@%p23 bra 	$L__BB6_20;
shl.b32 	%r64, %r511, 3;
mov.u32 	%r223, 31;
mov.u32 	%r224, -1;
shfl.sync.idx.b32 	%r225|%p24, %r56, %r64, %r223, %r224;
mov.b32 	%f86, %r225;
add.rn.f32 	%f154, %f154, %f86;
setp.eq.s32 	%p25, %r57, 1;
@%p25 bra 	$L__BB6_20;
add.s32 	%r226, %r64, 8;
shfl.sync.idx.b32 	%r229|%p26, %r56, %r226, %r223, %r224;
mov.b32 	%f87, %r229;
add.rn.f32 	%f154, %f154, %f87;
setp.eq.s32 	%p27, %r57, 2;
@%p27 bra 	$L__BB6_20;
add.s32 	%r230, %r64, 16;
mov.u32 	%r231, 31;
mov.u32 	%r232, -1;
shfl.sync.idx.b32 	%r233|%p28, %r56, %r230, %r231, %r232;
mov.b32 	%f88, %r233;
add.rn.f32 	%f154, %f154, %f88;
$L__BB6_20:
sub.s32 	%r483, %r107, %r495;
min.s32 	%r482, %r483, 4;
setp.lt.s32 	%p30, %r482, 2;
mov.f32 	%f155, 0f00000000;
mov.u32 	%r512, 0;
or.pred  	%p31, %p7, %p30;
mov.u32 	%r513, %r512;
@%p31 bra 	$L__BB6_22;
add.s32 	%r486, %r495, 1;
ld.param.u32 	%r485, [k_mm_q4k_param_4];
shr.s32 	%r484, %r485, 8;
cvt.s64.s32 	%rd70, %r484;
cvt.s64.s32 	%rd69, %r486;
mul.lo.s64 	%rd68, %rd69, %rd70;
add.s64 	%rd41, %rd68, %rd15;
mul.lo.s64 	%rd42, %rd41, 304;
add.s64 	%rd43, %rd42, %rd6;
add.s64 	%rd44, %rd1, %rd43;
ld.global.v4.u32 	{%r238, %r239, %r240, %r241}, [%rd44];
mov.u32 	%r243, 0;
ld.global.v4.u32 	{%r247, %r248, %r249, %r250}, [%rd44+16];
dp4a.s32.s32 	%r255, %r44, %r238, %r243;
dp4a.s32.s32 	%r256, %r45, %r239, %r255;
dp4a.s32.s32 	%r257, %r46, %r240, %r256;
dp4a.s32.s32 	%r258, %r47, %r241, %r257;
dp4a.s32.s32 	%r259, %r48, %r247, %r258;
dp4a.s32.s32 	%r260, %r49, %r248, %r259;
")
    mut r = buf_str(b, "dp4a.s32.s32 	%r261, %r50, %r249, %r260;
dp4a.s32.s32 	%r262, %r51, %r250, %r261;
shl.b64 	%rd45, %rd7, 1;
add.s64 	%rd46, %rd1, %rd42;
add.s64 	%rd47, %rd46, %rd45;
mul.lo.s32 	%r512, %r262, %r497;
ld.global.s16 	%r263, [%rd47+256];
ld.global.s16 	%r264, [%rd47+258];
add.s32 	%r265, %r264, %r263;
mul.lo.s32 	%r513, %r265, %r498;
ld.global.f32 	%f155, [%rd46+288];
$L__BB6_22:
mov.u32 	%r267, 31;
mov.u32 	%r268, 1;
mov.u32 	%r269, -1;
shfl.sync.bfly.b32 	%r270|%p33, %r512, %r268, %r267, %r269;
add.s32 	%r271, %r270, %r512;
mov.u32 	%r272, 2;
shfl.sync.bfly.b32 	%r273|%p34, %r271, %r272, %r267, %r269;
add.s32 	%r274, %r271, %r273;
mov.u32 	%r275, 4;
shfl.sync.bfly.b32 	%r276|%p35, %r274, %r275, %r267, %r269;
add.s32 	%r277, %r274, %r276;
shfl.sync.bfly.b32 	%r278|%p36, %r513, %r268, %r267, %r269;
add.s32 	%r279, %r278, %r513;
shfl.sync.bfly.b32 	%r280|%p37, %r279, %r272, %r267, %r269;
add.s32 	%r281, %r279, %r280;
shfl.sync.bfly.b32 	%r282|%p38, %r281, %r275, %r267, %r269;
add.s32 	%r283, %r281, %r282;
cvt.rn.f32.s32 	%f90, %r277;
mul.rn.f32 	%f91, %f148, %f155;
mul.rn.f32 	%f92, %f91, %f90;
cvt.rn.f32.s32 	%f93, %r283;
mul.rn.f32 	%f94, %f149, %f155;
mul.rn.f32 	%f95, %f94, %f93;
sub.rn.f32 	%f22, %f92, %f95;
@%p10 bra 	$L__BB6_30;
mov.b32 	%r69, %f22;
and.b32  	%r70, %r15, 3;
mov.u32 	%r516, 0;
@%p4 bra 	$L__BB6_26;
sub.s32 	%r287, %r8, %r496;
max.u32 	%r288, %r287, 3;
add.s32 	%r289, %r7, %r288;
add.s32 	%r290, %r289, %r496;
add.s32 	%r71, %r290, %r70;
mov.u32 	%r516, 0;
mov.u32 	%r514, 24;
$L__BB6_25:
add.s32 	%r291, %r514, -24;
mov.u32 	%r292, 31;
mov.u32 	%r293, -1;
shfl.sync.idx.b32 	%r294|%p40, %r69, %r291, %r292, %r293;
mov.b32 	%f97, %r294;
add.rn.f32 	%f98, %f159, %f97;
add.s32 	%r295, %r514, -16;
shfl.sync.idx.b32 	%r296|%p41, %r69, %r295, %r292, %r293;
mov.b32 	%f99, %r296;
add.rn.f32 	%f100, %f98, %f99;
add.s32 	%r297, %r514, -8;
shfl.sync.idx.b32 	%r298|%p42, %r69, %r297, %r292, %r293;
mov.b32 	%f101, %r298;
add.rn.f32 	%f102, %f100, %f101;
shfl.sync.idx.b32 	%r299|%p43, %r69, %r514, %r292, %r293;
")
    mut r = buf_str(b, "mov.b32 	%f103, %r299;
add.rn.f32 	%f159, %f102, %f103;
add.s32 	%r514, %r514, 32;
add.s32 	%r516, %r516, 4;
add.s32 	%r300, %r71, %r516;
setp.ne.s32 	%p44, %r300, 0;
@%p44 bra 	$L__BB6_25;
$L__BB6_26:
setp.eq.s32 	%p45, %r70, 0;
@%p45 bra 	$L__BB6_30;
shl.b32 	%r77, %r516, 3;
mov.u32 	%r301, 31;
mov.u32 	%r302, -1;
shfl.sync.idx.b32 	%r303|%p46, %r69, %r77, %r301, %r302;
mov.b32 	%f104, %r303;
add.rn.f32 	%f159, %f159, %f104;
setp.eq.s32 	%p47, %r70, 1;
@%p47 bra 	$L__BB6_30;
add.s32 	%r304, %r77, 8;
shfl.sync.idx.b32 	%r307|%p48, %r69, %r304, %r301, %r302;
mov.b32 	%f105, %r307;
add.rn.f32 	%f159, %f159, %f105;
setp.eq.s32 	%p49, %r70, 2;
@%p49 bra 	$L__BB6_30;
add.s32 	%r308, %r77, 16;
mov.u32 	%r309, 31;
mov.u32 	%r310, -1;
shfl.sync.idx.b32 	%r311|%p50, %r69, %r308, %r309, %r310;
mov.b32 	%f106, %r311;
add.rn.f32 	%f159, %f159, %f106;
$L__BB6_30:
sub.s32 	%r471, %r107, %r495;
min.s32 	%r470, %r471, 4;
setp.lt.s32 	%p52, %r470, 3;
mov.f32 	%f160, 0f00000000;
mov.u32 	%r517, 0;
or.pred  	%p53, %p7, %p52;
mov.u32 	%r518, %r517;
@%p53 bra 	$L__BB6_32;
add.s32 	%r494, %r495, 2;
ld.param.u32 	%r493, [k_mm_q4k_param_4];
shr.s32 	%r492, %r493, 8;
cvt.s64.s32 	%rd79, %r492;
cvt.s64.s32 	%rd78, %r494;
mul.lo.s64 	%rd77, %rd78, %rd79;
add.s64 	%rd48, %rd77, %rd15;
mul.lo.s64 	%rd49, %rd48, 304;
add.s64 	%rd50, %rd49, %rd6;
add.s64 	%rd51, %rd1, %rd50;
ld.global.v4.u32 	{%r316, %r317, %r318, %r319}, [%rd51];
mov.u32 	%r321, 0;
ld.global.v4.u32 	{%r325, %r326, %r327, %r328}, [%rd51+16];
dp4a.s32.s32 	%r333, %r44, %r316, %r321;
dp4a.s32.s32 	%r334, %r45, %r317, %r333;
dp4a.s32.s32 	%r335, %r46, %r318, %r334;
dp4a.s32.s32 	%r336, %r47, %r319, %r335;
dp4a.s32.s32 	%r337, %r48, %r325, %r336;
dp4a.s32.s32 	%r338, %r49, %r326, %r337;
dp4a.s32.s32 	%r339, %r50, %r327, %r338;
dp4a.s32.s32 	%r340, %r51, %r328, %r339;
shl.b64 	%rd52, %rd7, 1;
add.s64 	%rd53, %rd1, %rd49;
add.s64 	%rd54, %rd53, %rd52;
mul.lo.s32 	%r517, %r340, %r497;
")
    mut r = buf_str(b, "ld.global.s16 	%r341, [%rd54+256];
ld.global.s16 	%r342, [%rd54+258];
add.s32 	%r343, %r342, %r341;
mul.lo.s32 	%r518, %r343, %r498;
ld.global.f32 	%f160, [%rd53+288];
$L__BB6_32:
mov.u32 	%r345, 31;
mov.u32 	%r346, 1;
mov.u32 	%r347, -1;
shfl.sync.bfly.b32 	%r348|%p55, %r517, %r346, %r345, %r347;
add.s32 	%r349, %r348, %r517;
mov.u32 	%r350, 2;
shfl.sync.bfly.b32 	%r351|%p56, %r349, %r350, %r345, %r347;
add.s32 	%r352, %r349, %r351;
mov.u32 	%r353, 4;
shfl.sync.bfly.b32 	%r354|%p57, %r352, %r353, %r345, %r347;
add.s32 	%r355, %r352, %r354;
shfl.sync.bfly.b32 	%r356|%p58, %r518, %r346, %r345, %r347;
add.s32 	%r357, %r356, %r518;
shfl.sync.bfly.b32 	%r358|%p59, %r357, %r350, %r345, %r347;
add.s32 	%r359, %r357, %r358;
shfl.sync.bfly.b32 	%r360|%p60, %r359, %r353, %r345, %r347;
add.s32 	%r361, %r359, %r360;
cvt.rn.f32.s32 	%f108, %r355;
mul.rn.f32 	%f109, %f148, %f160;
mul.rn.f32 	%f110, %f109, %f108;
cvt.rn.f32.s32 	%f111, %r361;
mul.rn.f32 	%f112, %f149, %f160;
mul.rn.f32 	%f113, %f112, %f111;
sub.rn.f32 	%f33, %f110, %f113;
@%p10 bra 	$L__BB6_40;
mov.b32 	%r82, %f33;
and.b32  	%r83, %r15, 3;
mov.u32 	%r521, 0;
@%p4 bra 	$L__BB6_36;
sub.s32 	%r365, %r8, %r496;
max.u32 	%r366, %r365, 3;
add.s32 	%r367, %r7, %r366;
add.s32 	%r368, %r367, %r496;
add.s32 	%r84, %r368, %r83;
mov.u32 	%r521, 0;
mov.u32 	%r519, 24;
$L__BB6_35:
add.s32 	%r369, %r519, -24;
mov.u32 	%r370, 31;
mov.u32 	%r371, -1;
shfl.sync.idx.b32 	%r372|%p62, %r82, %r369, %r370, %r371;
mov.b32 	%f115, %r372;
add.rn.f32 	%f116, %f164, %f115;
add.s32 	%r373, %r519, -16;
shfl.sync.idx.b32 	%r374|%p63, %r82, %r373, %r370, %r371;
mov.b32 	%f117, %r374;
add.rn.f32 	%f118, %f116, %f117;
add.s32 	%r375, %r519, -8;
shfl.sync.idx.b32 	%r376|%p64, %r82, %r375, %r370, %r371;
mov.b32 	%f119, %r376;
add.rn.f32 	%f120, %f118, %f119;
shfl.sync.idx.b32 	%r377|%p65, %r82, %r519, %r370, %r371;
mov.b32 	%f121, %r377;
add.rn.f32 	%f164, %f120, %f121;
add.s32 	%r519, %r519, 32;
add.s32 	%r521, %r521, 4;
add.s32 	%r378, %r84, %r521;
setp.ne.s32 	%p66, %r378, 0;
")
    mut r = buf_str(b, "@%p66 bra 	$L__BB6_35;
$L__BB6_36:
setp.eq.s32 	%p67, %r83, 0;
@%p67 bra 	$L__BB6_40;
shl.b32 	%r90, %r521, 3;
mov.u32 	%r379, 31;
mov.u32 	%r380, -1;
shfl.sync.idx.b32 	%r381|%p68, %r82, %r90, %r379, %r380;
mov.b32 	%f122, %r381;
add.rn.f32 	%f164, %f164, %f122;
setp.eq.s32 	%p69, %r83, 1;
@%p69 bra 	$L__BB6_40;
add.s32 	%r382, %r90, 8;
shfl.sync.idx.b32 	%r385|%p70, %r82, %r382, %r379, %r380;
mov.b32 	%f123, %r385;
add.rn.f32 	%f164, %f164, %f123;
setp.eq.s32 	%p71, %r83, 2;
@%p71 bra 	$L__BB6_40;
add.s32 	%r386, %r90, 16;
mov.u32 	%r387, 31;
mov.u32 	%r388, -1;
shfl.sync.idx.b32 	%r389|%p72, %r82, %r386, %r387, %r388;
mov.b32 	%f124, %r389;
add.rn.f32 	%f164, %f164, %f124;
$L__BB6_40:
sub.s32 	%r473, %r107, %r495;
min.s32 	%r472, %r473, 4;
setp.lt.s32 	%p74, %r472, 4;
mov.f32 	%f165, 0f00000000;
mov.u32 	%r522, 0;
or.pred  	%p75, %p7, %p74;
mov.u32 	%r523, %r522;
@%p75 bra 	$L__BB6_42;
add.s32 	%r491, %r495, 3;
ld.param.u32 	%r490, [k_mm_q4k_param_4];
shr.s32 	%r489, %r490, 8;
cvt.s64.s32 	%rd76, %r489;
cvt.s64.s32 	%rd75, %r491;
mul.lo.s64 	%rd74, %rd75, %rd76;
add.s64 	%rd55, %rd74, %rd15;
mul.lo.s64 	%rd56, %rd55, 304;
add.s64 	%rd57, %rd56, %rd6;
add.s64 	%rd58, %rd1, %rd57;
ld.global.v4.u32 	{%r394, %r395, %r396, %r397}, [%rd58];
mov.u32 	%r399, 0;
ld.global.v4.u32 	{%r403, %r404, %r405, %r406}, [%rd58+16];
dp4a.s32.s32 	%r411, %r44, %r394, %r399;
dp4a.s32.s32 	%r412, %r45, %r395, %r411;
dp4a.s32.s32 	%r413, %r46, %r396, %r412;
dp4a.s32.s32 	%r414, %r47, %r397, %r413;
dp4a.s32.s32 	%r415, %r48, %r403, %r414;
dp4a.s32.s32 	%r416, %r49, %r404, %r415;
dp4a.s32.s32 	%r417, %r50, %r405, %r416;
dp4a.s32.s32 	%r418, %r51, %r406, %r417;
shl.b64 	%rd59, %rd7, 1;
add.s64 	%rd60, %rd1, %rd56;
add.s64 	%rd61, %rd60, %rd59;
mul.lo.s32 	%r522, %r418, %r497;
ld.global.s16 	%r419, [%rd61+256];
ld.global.s16 	%r420, [%rd61+258];
add.s32 	%r421, %r420, %r419;
mul.lo.s32 	%r523, %r421, %r498;
ld.global.f32 	%f165, [%rd60+288];
$L__BB6_42:
")
    mut r = buf_str(b, "mov.u32 	%r423, 31;
mov.u32 	%r424, 1;
mov.u32 	%r425, -1;
shfl.sync.bfly.b32 	%r426|%p77, %r522, %r424, %r423, %r425;
add.s32 	%r427, %r426, %r522;
mov.u32 	%r428, 2;
shfl.sync.bfly.b32 	%r429|%p78, %r427, %r428, %r423, %r425;
add.s32 	%r430, %r427, %r429;
mov.u32 	%r431, 4;
shfl.sync.bfly.b32 	%r432|%p79, %r430, %r431, %r423, %r425;
add.s32 	%r433, %r430, %r432;
shfl.sync.bfly.b32 	%r434|%p80, %r523, %r424, %r423, %r425;
add.s32 	%r435, %r434, %r523;
shfl.sync.bfly.b32 	%r436|%p81, %r435, %r428, %r423, %r425;
add.s32 	%r437, %r435, %r436;
shfl.sync.bfly.b32 	%r438|%p82, %r437, %r431, %r423, %r425;
add.s32 	%r439, %r437, %r438;
cvt.rn.f32.s32 	%f126, %r433;
mul.rn.f32 	%f127, %f148, %f165;
mul.rn.f32 	%f128, %f127, %f126;
cvt.rn.f32.s32 	%f129, %r439;
mul.rn.f32 	%f130, %f149, %f165;
mul.rn.f32 	%f131, %f130, %f129;
sub.rn.f32 	%f44, %f128, %f131;
@%p10 bra 	$L__BB6_50;
mov.b32 	%r95, %f44;
and.b32  	%r96, %r15, 3;
mov.u32 	%r526, 0;
@%p4 bra 	$L__BB6_46;
sub.s32 	%r443, %r8, %r496;
max.u32 	%r444, %r443, 3;
add.s32 	%r445, %r7, %r444;
add.s32 	%r446, %r445, %r496;
add.s32 	%r97, %r446, %r96;
mov.u32 	%r526, 0;
mov.u32 	%r524, 24;
$L__BB6_45:
add.s32 	%r447, %r524, -24;
mov.u32 	%r448, 31;
mov.u32 	%r449, -1;
shfl.sync.idx.b32 	%r450|%p84, %r95, %r447, %r448, %r449;
mov.b32 	%f133, %r450;
add.rn.f32 	%f134, %f169, %f133;
add.s32 	%r451, %r524, -16;
shfl.sync.idx.b32 	%r452|%p85, %r95, %r451, %r448, %r449;
mov.b32 	%f135, %r452;
add.rn.f32 	%f136, %f134, %f135;
add.s32 	%r453, %r524, -8;
shfl.sync.idx.b32 	%r454|%p86, %r95, %r453, %r448, %r449;
mov.b32 	%f137, %r454;
add.rn.f32 	%f138, %f136, %f137;
shfl.sync.idx.b32 	%r455|%p87, %r95, %r524, %r448, %r449;
mov.b32 	%f139, %r455;
add.rn.f32 	%f169, %f138, %f139;
add.s32 	%r524, %r524, 32;
add.s32 	%r526, %r526, 4;
add.s32 	%r456, %r97, %r526;
setp.ne.s32 	%p88, %r456, 0;
@%p88 bra 	$L__BB6_45;
$L__BB6_46:
setp.eq.s32 	%p89, %r96, 0;
@%p89 bra 	$L__BB6_50;
shl.b32 	%r103, %r526, 3;
mov.u32 	%r457, 31;
")
    mut r = buf_str(b, "mov.u32 	%r458, -1;
shfl.sync.idx.b32 	%r459|%p90, %r95, %r103, %r457, %r458;
mov.b32 	%f140, %r459;
add.rn.f32 	%f169, %f169, %f140;
setp.eq.s32 	%p91, %r96, 1;
@%p91 bra 	$L__BB6_50;
add.s32 	%r460, %r103, 8;
shfl.sync.idx.b32 	%r463|%p92, %r95, %r460, %r457, %r458;
mov.b32 	%f141, %r463;
add.rn.f32 	%f169, %f169, %f141;
setp.eq.s32 	%p93, %r96, 2;
@%p93 bra 	$L__BB6_50;
add.s32 	%r464, %r103, 16;
mov.u32 	%r465, 31;
mov.u32 	%r466, -1;
shfl.sync.idx.b32 	%r467|%p94, %r95, %r464, %r465, %r466;
mov.b32 	%f142, %r467;
add.rn.f32 	%f169, %f169, %f142;
$L__BB6_50:
add.s32 	%r496, %r496, 4;
setp.lt.s32 	%p95, %r496, %r114;
@%p95 bra 	$L__BB6_5;
$L__BB6_51:
sub.s32 	%r475, %r107, %r495;
min.s32 	%r474, %r475, 4;
setp.ge.s32 	%p96, %r2, %r474;
@%p96 bra 	$L__BB6_56;
cvt.u16.u32 	%rs20, %r2;
setp.eq.s16 	%p97, %rs20, 0;
@%p97 bra 	$L__BB6_55;
setp.ne.s16 	%p98, %rs20, 1;
mov.f32 	%f154, %f159;
@%p98 bra 	$L__BB6_54;
bra.uni 	$L__BB6_55;
$L__BB6_54:
setp.eq.s32 	%p99, %r2, 2;
selp.f32 	%f154, %f164, %f169, %p99;
$L__BB6_55:
ld.param.u64 	%rd67, [k_mm_q4k_param_6];
add.s32 	%r469, %r495, %r2;
cvt.s64.s32 	%rd62, %r469;
mul.lo.s64 	%rd63, %rd62, %rd67;
add.s64 	%rd64, %rd63, %rd2;
shl.b64 	%rd65, %rd64, 2;
add.s64 	%rd66, %rd9, %rd65;
st.global.f32 	[%rd66], %f154;
$L__BB6_56:
mov.u32 	%r477, %nctaid.y;
shl.b32 	%r476, %r477, 2;
add.s32 	%r495, %r495, %r476;
setp.lt.s32 	%p100, %r495, %r107;
@%p100 bra 	$L__BB6_3;
$L__BB6_57:
ret;
}
.visible .entry k_mm_q6k(
.param .u64 k_mm_q6k_param_0,
.param .u64 k_mm_q6k_param_1,
.param .u64 k_mm_q6k_param_2,
.param .u32 k_mm_q6k_param_3,
.param .u32 k_mm_q6k_param_4,
.param .u32 k_mm_q6k_param_5,
.param .u64 k_mm_q6k_param_6
)
")
    mut r = buf_str(b, "{
.reg .pred 	%p<89>;
.reg .b16 	%rs<11>;
.reg .f32 	%f<153>;
.reg .b32 	%r<537>;
.reg .b64 	%rd<84>;
ld.param.u64 	%rd17, [k_mm_q6k_param_0];
ld.param.u64 	%rd18, [k_mm_q6k_param_1];
ld.param.u64 	%rd20, [k_mm_q6k_param_2];
ld.param.s32 	%rd21, [k_mm_q6k_param_3];
ld.param.u32 	%r83, [k_mm_q6k_param_4];
ld.param.u32 	%r84, [k_mm_q6k_param_5];
cvta.to.global.u64 	%rd1, %rd20;
mov.u32 	%r1, %tid.x;
and.b32  	%r2, %r1, 31;
mov.u32 	%r85, %ctaid.x;
mov.u32 	%r86, %ntid.x;
shr.u32 	%r87, %r86, 5;
mul.wide.u32 	%rd22, %r87, %r85;
shr.u32 	%r88, %r1, 5;
cvt.u64.u32 	%rd23, %r88;
add.s64 	%rd2, %rd22, %rd23;
setp.ge.s64 	%p1, %rd2, %rd21;
@%p1 bra 	$L__BB7_55;
shr.s32 	%r89, %r83, 8;
cvt.s64.s32 	%rd3, %r89;
mov.u32 	%r90, %ctaid.y;
shl.b32 	%r509, %r90, 2;
setp.ge.s32 	%p2, %r509, %r84;
@%p2 bra 	$L__BB7_55;
cvta.to.global.u64 	%rd4, %rd18;
and.b32  	%r91, %r1, 3;
cvt.u32.u64 	%r92, %rd3;
shl.b32 	%r93, %r1, 5;
and.b32  	%r94, %r93, 32;
shl.b32 	%r95, %r1, 4;
and.b32  	%r96, %r95, 64;
or.b32  	%r97, %r96, %r94;
cvt.u64.u32 	%rd5, %r97;
shl.b32 	%r98, %r1, 3;
and.b32  	%r99, %r98, 32;
or.b32  	%r100, %r99, 128;
cvt.u64.u32 	%rd6, %r100;
setp.lt.u32 	%p3, %r91, 2;
selp.b32 	%r4, 0, 4, %p3;
shl.b32 	%r101, %r1, 1;
and.b32  	%r5, %r101, 6;
and.b32  	%r102, %r93, 224;
cvt.u64.u32 	%rd7, %r102;
and.b32  	%r103, %r101, 14;
cvt.u64.u32 	%rd8, %r103;
or.b32  	%r104, %r103, 192;
cvt.u64.u32 	%rd9, %r104;
mov.u32 	%r106, -3;
sub.s32 	%r7, %r106, %r92;
add.s32 	%r8, %r92, -1;
cvta.to.global.u64 	%rd10, %rd17;
mul.lo.s64 	%rd11, %rd2, %rd3;
cvt.u16.u32 	%rs10, %r2;
$L__BB7_3:
ld.param.u32 	%r493, [k_mm_q6k_param_4];
setp.lt.s32 	%p4, %r493, 256;
mov.f32 	%f132, 0f00000000;
mov.f32 	%f137, %f132;
")
    mut r = buf_str(b, "mov.f32 	%f142, %f132;
mov.f32 	%f147, %f132;
@%p4 bra 	$L__BB7_49;
mov.u32 	%r510, 0;
mov.f32 	%f132, 0f00000000;
$L__BB7_5:
shr.u32 	%r494, %r2, 3;
sub.s32 	%r14, %r510, %r92;
setp.gt.u32 	%p5, %r14, -4;
neg.s32 	%r112, %r14;
selp.b32 	%r15, %r112, 4, %p5;
add.s32 	%r16, %r510, %r494;
setp.lt.s32 	%p6, %r16, %r92;
@%p6 bra 	$L__BB7_7;
bra.uni 	$L__BB7_6;
$L__BB7_7:
cvt.s64.s32 	%rd28, %r16;
add.s64 	%rd29, %rd11, %rd28;
mul.lo.s64 	%rd30, %rd29, 224;
add.s64 	%rd31, %rd30, %rd5;
add.s64 	%rd32, %rd4, %rd31;
add.s64 	%rd33, %rd30, %rd6;
add.s64 	%rd34, %rd4, %rd33;
ld.global.v4.u32 	{%r123, %r124, %r125, %r126}, [%rd32];
ld.global.v4.u32 	{%r131, %r132, %r133, %r134}, [%rd32+16];
ld.global.v4.u32 	{%r139, %r140, %r141, %r142}, [%rd34];
ld.global.v4.u32 	{%r147, %r148, %r149, %r150}, [%rd34+16];
shr.u32 	%r155, %r123, %r4;
and.b32  	%r156, %r155, 252645135;
shr.u32 	%r157, %r139, %r5;
shl.b32 	%r158, %r157, 4;
and.b32  	%r159, %r158, 808464432;
or.b32  	%r511, %r159, %r156;
shr.u32 	%r160, %r124, %r4;
and.b32  	%r161, %r160, 252645135;
shr.u32 	%r162, %r140, %r5;
shl.b32 	%r163, %r162, 4;
and.b32  	%r164, %r163, 808464432;
or.b32  	%r512, %r164, %r161;
shr.u32 	%r165, %r125, %r4;
and.b32  	%r166, %r165, 252645135;
shr.u32 	%r167, %r141, %r5;
shl.b32 	%r168, %r167, 4;
and.b32  	%r169, %r168, 808464432;
or.b32  	%r513, %r169, %r166;
shr.u32 	%r170, %r126, %r4;
and.b32  	%r171, %r170, 252645135;
shr.u32 	%r172, %r142, %r5;
shl.b32 	%r173, %r172, 4;
and.b32  	%r174, %r173, 808464432;
or.b32  	%r514, %r174, %r171;
shr.u32 	%r175, %r131, %r4;
and.b32  	%r176, %r175, 252645135;
shr.u32 	%r177, %r147, %r5;
shl.b32 	%r178, %r177, 4;
and.b32  	%r179, %r178, 808464432;
or.b32  	%r515, %r179, %r176;
shr.u32 	%r180, %r132, %r4;
and.b32  	%r181, %r180, 252645135;
shr.u32 	%r182, %r148, %r5;
shl.b32 	%r183, %r182, 4;
and.b32  	%r184, %r183, 808464432;
or.b32  	%r516, %r184, %r181;
shr.u32 	%r185, %r133, %r4;
")
    mut r = buf_str(b, "and.b32  	%r186, %r185, 252645135;
shr.u32 	%r187, %r149, %r5;
shl.b32 	%r188, %r187, 4;
and.b32  	%r189, %r188, 808464432;
or.b32  	%r517, %r189, %r186;
shr.u32 	%r190, %r134, %r4;
and.b32  	%r191, %r190, 252645135;
shr.u32 	%r192, %r150, %r5;
shl.b32 	%r193, %r192, 4;
and.b32  	%r194, %r193, 808464432;
or.b32  	%r518, %r194, %r191;
add.s64 	%rd35, %rd30, %rd9;
add.s64 	%rd36, %rd4, %rd35;
ld.global.s8 	%r519, [%rd36];
ld.global.s8 	%r520, [%rd36+1];
add.s64 	%rd37, %rd4, %rd30;
ld.global.u16 	%rs1, [%rd37+208];
{  cvt.f32.f16 %f127, %rs1;}
bra.uni 	$L__BB7_8;
$L__BB7_6:
mov.f32 	%f127, 0f00000000;
mov.u32 	%r511, 0;
mov.u32 	%r512, %r511;
mov.u32 	%r513, %r511;
mov.u32 	%r514, %r511;
mov.u32 	%r515, %r511;
mov.u32 	%r516, %r511;
mov.u32 	%r517, %r511;
mov.u32 	%r518, %r511;
mov.u32 	%r519, %r511;
mov.u32 	%r520, %r511;
$L__BB7_8:
sub.s32 	%r495, %r84, %r509;
setp.ge.s32 	%p7, %r16, %r92;
cvt.s64.s32 	%rd16, %r16;
setp.lt.s32 	%p8, %r495, 1;
mov.u32 	%r521, 0;
mov.f32 	%f128, 0f00000000;
or.pred  	%p9, %p7, %p8;
@%p9 bra 	$L__BB7_10;
ld.param.u32 	%r502, [k_mm_q6k_param_4];
shr.s32 	%r501, %r502, 8;
cvt.s64.s32 	%rd77, %r501;
cvt.s64.s32 	%rd76, %r509;
mul.lo.s64 	%rd75, %rd76, %rd77;
add.s64 	%rd38, %rd75, %rd16;
mul.lo.s64 	%rd39, %rd38, 304;
add.s64 	%rd40, %rd39, %rd7;
add.s64 	%rd41, %rd1, %rd40;
ld.global.v4.u32 	{%r197, %r198, %r199, %r200}, [%rd41];
mov.u32 	%r202, 0;
ld.global.v4.u32 	{%r206, %r207, %r208, %r209}, [%rd41+16];
dp4a.s32.s32 	%r214, %r511, %r197, %r202;
dp4a.s32.s32 	%r215, %r512, %r198, %r214;
dp4a.s32.s32 	%r216, %r513, %r199, %r215;
dp4a.s32.s32 	%r217, %r514, %r200, %r216;
dp4a.s32.s32 	%r218, %r515, %r206, %r202;
dp4a.s32.s32 	%r219, %r516, %r207, %r218;
dp4a.s32.s32 	%r220, %r517, %r208, %r219;
dp4a.s32.s32 	%r221, %r518, %r209, %r220;
shl.b64 	%rd42, %rd8, 1;
add.s64 	%rd43, %rd1, %rd39;
add.s64 	%rd44, %rd43, %rd42;
ld.global.u16 	%rs2, [%rd44+256];
")
    mut r = buf_str(b, "mul.wide.s16 	%r222, %rs2, 32;
sub.s32 	%r223, %r217, %r222;
mul.lo.s32 	%r224, %r223, %r519;
ld.global.u16 	%rs3, [%rd44+258];
mul.wide.s16 	%r225, %rs3, 32;
sub.s32 	%r226, %r221, %r225;
mad.lo.s32 	%r521, %r226, %r520, %r224;
ld.global.f32 	%f128, [%rd43+288];
$L__BB7_10:
setp.ge.s32 	%p10, %r510, %r92;
mov.u32 	%r228, 31;
mov.u32 	%r229, 1;
mov.u32 	%r230, -1;
shfl.sync.bfly.b32 	%r231|%p11, %r521, %r229, %r228, %r230;
add.s32 	%r232, %r231, %r521;
mov.u32 	%r233, 2;
shfl.sync.bfly.b32 	%r234|%p12, %r232, %r233, %r228, %r230;
add.s32 	%r235, %r232, %r234;
mov.u32 	%r236, 4;
shfl.sync.bfly.b32 	%r237|%p13, %r235, %r236, %r228, %r230;
add.s32 	%r238, %r235, %r237;
cvt.rn.f32.s32 	%f68, %r238;
mul.rn.f32 	%f69, %f127, %f128;
mul.rn.f32 	%f9, %f69, %f68;
@%p10 bra 	$L__BB7_18;
mov.b32 	%r39, %f9;
and.b32  	%r40, %r15, 3;
mov.u32 	%r524, 0;
@%p5 bra 	$L__BB7_14;
sub.s32 	%r242, %r8, %r510;
max.u32 	%r243, %r242, 3;
add.s32 	%r244, %r7, %r243;
add.s32 	%r245, %r244, %r510;
add.s32 	%r41, %r245, %r40;
mov.u32 	%r524, 0;
mov.u32 	%r522, 24;
$L__BB7_13:
add.s32 	%r246, %r522, -24;
mov.u32 	%r247, 31;
mov.u32 	%r248, -1;
shfl.sync.idx.b32 	%r249|%p15, %r39, %r246, %r247, %r248;
mov.b32 	%f71, %r249;
add.rn.f32 	%f72, %f132, %f71;
add.s32 	%r250, %r522, -16;
shfl.sync.idx.b32 	%r251|%p16, %r39, %r250, %r247, %r248;
mov.b32 	%f73, %r251;
add.rn.f32 	%f74, %f72, %f73;
add.s32 	%r252, %r522, -8;
shfl.sync.idx.b32 	%r253|%p17, %r39, %r252, %r247, %r248;
mov.b32 	%f75, %r253;
add.rn.f32 	%f76, %f74, %f75;
shfl.sync.idx.b32 	%r254|%p18, %r39, %r522, %r247, %r248;
mov.b32 	%f77, %r254;
add.rn.f32 	%f132, %f76, %f77;
add.s32 	%r522, %r522, 32;
add.s32 	%r524, %r524, 4;
add.s32 	%r255, %r41, %r524;
setp.ne.s32 	%p19, %r255, 0;
@%p19 bra 	$L__BB7_13;
$L__BB7_14:
setp.eq.s32 	%p20, %r40, 0;
@%p20 bra 	$L__BB7_18;
shl.b32 	%r47, %r524, 3;
mov.u32 	%r256, 31;
")
    mut r = buf_str(b, "mov.u32 	%r257, -1;
shfl.sync.idx.b32 	%r258|%p21, %r39, %r47, %r256, %r257;
mov.b32 	%f78, %r258;
add.rn.f32 	%f132, %f132, %f78;
setp.eq.s32 	%p22, %r40, 1;
@%p22 bra 	$L__BB7_18;
add.s32 	%r259, %r47, 8;
shfl.sync.idx.b32 	%r262|%p23, %r39, %r259, %r256, %r257;
mov.b32 	%f79, %r262;
add.rn.f32 	%f132, %f132, %f79;
setp.eq.s32 	%p24, %r40, 2;
@%p24 bra 	$L__BB7_18;
add.s32 	%r263, %r47, 16;
mov.u32 	%r264, 31;
mov.u32 	%r265, -1;
shfl.sync.idx.b32 	%r266|%p25, %r39, %r263, %r264, %r265;
mov.b32 	%f80, %r266;
add.rn.f32 	%f132, %f132, %f80;
$L__BB7_18:
sub.s32 	%r497, %r84, %r509;
min.s32 	%r496, %r497, 4;
setp.lt.s32 	%p27, %r496, 2;
mov.f32 	%f133, 0f00000000;
mov.u32 	%r525, 0;
or.pred  	%p28, %p7, %p27;
@%p28 bra 	$L__BB7_20;
add.s32 	%r500, %r509, 1;
ld.param.u32 	%r499, [k_mm_q6k_param_4];
shr.s32 	%r498, %r499, 8;
cvt.s64.s32 	%rd74, %r498;
cvt.s64.s32 	%rd73, %r500;
mul.lo.s64 	%rd72, %rd73, %rd74;
add.s64 	%rd45, %rd72, %rd16;
mul.lo.s64 	%rd46, %rd45, 304;
add.s64 	%rd47, %rd46, %rd7;
add.s64 	%rd48, %rd1, %rd47;
ld.global.v4.u32 	{%r269, %r270, %r271, %r272}, [%rd48];
mov.u32 	%r274, 0;
ld.global.v4.u32 	{%r278, %r279, %r280, %r281}, [%rd48+16];
dp4a.s32.s32 	%r286, %r511, %r269, %r274;
dp4a.s32.s32 	%r287, %r512, %r270, %r286;
dp4a.s32.s32 	%r288, %r513, %r271, %r287;
dp4a.s32.s32 	%r289, %r514, %r272, %r288;
dp4a.s32.s32 	%r290, %r515, %r278, %r274;
dp4a.s32.s32 	%r291, %r516, %r279, %r290;
dp4a.s32.s32 	%r292, %r517, %r280, %r291;
dp4a.s32.s32 	%r293, %r518, %r281, %r292;
shl.b64 	%rd49, %rd8, 1;
add.s64 	%rd50, %rd1, %rd46;
add.s64 	%rd51, %rd50, %rd49;
ld.global.u16 	%rs4, [%rd51+256];
mul.wide.s16 	%r294, %rs4, 32;
sub.s32 	%r295, %r289, %r294;
mul.lo.s32 	%r296, %r295, %r519;
ld.global.u16 	%rs5, [%rd51+258];
mul.wide.s16 	%r297, %rs5, 32;
sub.s32 	%r298, %r293, %r297;
mad.lo.s32 	%r525, %r298, %r520, %r296;
ld.global.f32 	%f133, [%rd50+288];
$L__BB7_20:
mov.u32 	%r300, 31;
mov.u32 	%r301, 1;
mov.u32 	%r302, -1;
shfl.sync.bfly.b32 	%r303|%p30, %r525, %r301, %r300, %r302;
")
    mut r = buf_str(b, "add.s32 	%r304, %r303, %r525;
mov.u32 	%r305, 2;
shfl.sync.bfly.b32 	%r306|%p31, %r304, %r305, %r300, %r302;
add.s32 	%r307, %r304, %r306;
mov.u32 	%r308, 4;
shfl.sync.bfly.b32 	%r309|%p32, %r307, %r308, %r300, %r302;
add.s32 	%r310, %r307, %r309;
cvt.rn.f32.s32 	%f82, %r310;
mul.rn.f32 	%f83, %f127, %f133;
mul.rn.f32 	%f20, %f83, %f82;
@%p10 bra 	$L__BB7_28;
mov.b32 	%r50, %f20;
and.b32  	%r51, %r15, 3;
mov.u32 	%r528, 0;
@%p5 bra 	$L__BB7_24;
sub.s32 	%r314, %r8, %r510;
max.u32 	%r315, %r314, 3;
add.s32 	%r316, %r7, %r315;
add.s32 	%r317, %r316, %r510;
add.s32 	%r52, %r317, %r51;
mov.u32 	%r528, 0;
mov.u32 	%r526, 24;
$L__BB7_23:
add.s32 	%r318, %r526, -24;
mov.u32 	%r319, 31;
mov.u32 	%r320, -1;
shfl.sync.idx.b32 	%r321|%p34, %r50, %r318, %r319, %r320;
mov.b32 	%f85, %r321;
add.rn.f32 	%f86, %f137, %f85;
add.s32 	%r322, %r526, -16;
shfl.sync.idx.b32 	%r323|%p35, %r50, %r322, %r319, %r320;
mov.b32 	%f87, %r323;
add.rn.f32 	%f88, %f86, %f87;
add.s32 	%r324, %r526, -8;
shfl.sync.idx.b32 	%r325|%p36, %r50, %r324, %r319, %r320;
mov.b32 	%f89, %r325;
add.rn.f32 	%f90, %f88, %f89;
shfl.sync.idx.b32 	%r326|%p37, %r50, %r526, %r319, %r320;
mov.b32 	%f91, %r326;
add.rn.f32 	%f137, %f90, %f91;
add.s32 	%r526, %r526, 32;
add.s32 	%r528, %r528, 4;
add.s32 	%r327, %r52, %r528;
setp.ne.s32 	%p38, %r327, 0;
@%p38 bra 	$L__BB7_23;
$L__BB7_24:
setp.eq.s32 	%p39, %r51, 0;
@%p39 bra 	$L__BB7_28;
shl.b32 	%r58, %r528, 3;
mov.u32 	%r328, 31;
mov.u32 	%r329, -1;
shfl.sync.idx.b32 	%r330|%p40, %r50, %r58, %r328, %r329;
mov.b32 	%f92, %r330;
add.rn.f32 	%f137, %f137, %f92;
setp.eq.s32 	%p41, %r51, 1;
@%p41 bra 	$L__BB7_28;
add.s32 	%r331, %r58, 8;
shfl.sync.idx.b32 	%r334|%p42, %r50, %r331, %r328, %r329;
mov.b32 	%f93, %r334;
add.rn.f32 	%f137, %f137, %f93;
setp.eq.s32 	%p43, %r51, 2;
@%p43 bra 	$L__BB7_28;
add.s32 	%r335, %r58, 16;
mov.u32 	%r336, 31;
")
    mut r = buf_str(b, "mov.u32 	%r337, -1;
shfl.sync.idx.b32 	%r338|%p44, %r50, %r335, %r336, %r337;
mov.b32 	%f94, %r338;
add.rn.f32 	%f137, %f137, %f94;
$L__BB7_28:
sub.s32 	%r486, %r84, %r509;
min.s32 	%r485, %r486, 4;
setp.lt.s32 	%p46, %r485, 3;
mov.f32 	%f138, 0f00000000;
mov.u32 	%r529, 0;
or.pred  	%p47, %p7, %p46;
@%p47 bra 	$L__BB7_30;
add.s32 	%r508, %r509, 2;
ld.param.u32 	%r507, [k_mm_q6k_param_4];
shr.s32 	%r506, %r507, 8;
cvt.s64.s32 	%rd83, %r506;
cvt.s64.s32 	%rd82, %r508;
mul.lo.s64 	%rd81, %rd82, %rd83;
add.s64 	%rd52, %rd81, %rd16;
mul.lo.s64 	%rd53, %rd52, 304;
add.s64 	%rd54, %rd53, %rd7;
add.s64 	%rd55, %rd1, %rd54;
ld.global.v4.u32 	{%r341, %r342, %r343, %r344}, [%rd55];
mov.u32 	%r346, 0;
ld.global.v4.u32 	{%r350, %r351, %r352, %r353}, [%rd55+16];
dp4a.s32.s32 	%r358, %r511, %r341, %r346;
dp4a.s32.s32 	%r359, %r512, %r342, %r358;
dp4a.s32.s32 	%r360, %r513, %r343, %r359;
dp4a.s32.s32 	%r361, %r514, %r344, %r360;
dp4a.s32.s32 	%r362, %r515, %r350, %r346;
dp4a.s32.s32 	%r363, %r516, %r351, %r362;
dp4a.s32.s32 	%r364, %r517, %r352, %r363;
dp4a.s32.s32 	%r365, %r518, %r353, %r364;
shl.b64 	%rd56, %rd8, 1;
add.s64 	%rd57, %rd1, %rd53;
add.s64 	%rd58, %rd57, %rd56;
ld.global.u16 	%rs6, [%rd58+256];
mul.wide.s16 	%r366, %rs6, 32;
sub.s32 	%r367, %r361, %r366;
mul.lo.s32 	%r368, %r367, %r519;
ld.global.u16 	%rs7, [%rd58+258];
mul.wide.s16 	%r369, %rs7, 32;
sub.s32 	%r370, %r365, %r369;
mad.lo.s32 	%r529, %r370, %r520, %r368;
ld.global.f32 	%f138, [%rd57+288];
$L__BB7_30:
mov.u32 	%r372, 31;
mov.u32 	%r373, 1;
mov.u32 	%r374, -1;
shfl.sync.bfly.b32 	%r375|%p49, %r529, %r373, %r372, %r374;
add.s32 	%r376, %r375, %r529;
mov.u32 	%r377, 2;
shfl.sync.bfly.b32 	%r378|%p50, %r376, %r377, %r372, %r374;
add.s32 	%r379, %r376, %r378;
mov.u32 	%r380, 4;
shfl.sync.bfly.b32 	%r381|%p51, %r379, %r380, %r372, %r374;
add.s32 	%r382, %r379, %r381;
cvt.rn.f32.s32 	%f96, %r382;
mul.rn.f32 	%f97, %f127, %f138;
mul.rn.f32 	%f31, %f97, %f96;
@%p10 bra 	$L__BB7_38;
mov.b32 	%r61, %f31;
and.b32  	%r62, %r15, 3;
mov.u32 	%r532, 0;
")
    mut r = buf_str(b, "@%p5 bra 	$L__BB7_34;
sub.s32 	%r386, %r8, %r510;
max.u32 	%r387, %r386, 3;
add.s32 	%r388, %r7, %r387;
add.s32 	%r389, %r388, %r510;
add.s32 	%r63, %r389, %r62;
mov.u32 	%r532, 0;
mov.u32 	%r530, 24;
$L__BB7_33:
add.s32 	%r390, %r530, -24;
mov.u32 	%r391, 31;
mov.u32 	%r392, -1;
shfl.sync.idx.b32 	%r393|%p53, %r61, %r390, %r391, %r392;
mov.b32 	%f99, %r393;
add.rn.f32 	%f100, %f142, %f99;
add.s32 	%r394, %r530, -16;
shfl.sync.idx.b32 	%r395|%p54, %r61, %r394, %r391, %r392;
mov.b32 	%f101, %r395;
add.rn.f32 	%f102, %f100, %f101;
add.s32 	%r396, %r530, -8;
shfl.sync.idx.b32 	%r397|%p55, %r61, %r396, %r391, %r392;
mov.b32 	%f103, %r397;
add.rn.f32 	%f104, %f102, %f103;
shfl.sync.idx.b32 	%r398|%p56, %r61, %r530, %r391, %r392;
mov.b32 	%f105, %r398;
add.rn.f32 	%f142, %f104, %f105;
add.s32 	%r530, %r530, 32;
add.s32 	%r532, %r532, 4;
add.s32 	%r399, %r63, %r532;
setp.ne.s32 	%p57, %r399, 0;
@%p57 bra 	$L__BB7_33;
$L__BB7_34:
setp.eq.s32 	%p58, %r62, 0;
@%p58 bra 	$L__BB7_38;
shl.b32 	%r69, %r532, 3;
mov.u32 	%r400, 31;
mov.u32 	%r401, -1;
shfl.sync.idx.b32 	%r402|%p59, %r61, %r69, %r400, %r401;
mov.b32 	%f106, %r402;
add.rn.f32 	%f142, %f142, %f106;
setp.eq.s32 	%p60, %r62, 1;
@%p60 bra 	$L__BB7_38;
add.s32 	%r403, %r69, 8;
shfl.sync.idx.b32 	%r406|%p61, %r61, %r403, %r400, %r401;
mov.b32 	%f107, %r406;
add.rn.f32 	%f142, %f142, %f107;
setp.eq.s32 	%p62, %r62, 2;
@%p62 bra 	$L__BB7_38;
add.s32 	%r407, %r69, 16;
mov.u32 	%r408, 31;
mov.u32 	%r409, -1;
shfl.sync.idx.b32 	%r410|%p63, %r61, %r407, %r408, %r409;
mov.b32 	%f108, %r410;
add.rn.f32 	%f142, %f142, %f108;
$L__BB7_38:
sub.s32 	%r488, %r84, %r509;
min.s32 	%r487, %r488, 4;
setp.lt.s32 	%p65, %r487, 4;
mov.f32 	%f143, 0f00000000;
mov.u32 	%r533, 0;
or.pred  	%p66, %p7, %p65;
@%p66 bra 	$L__BB7_40;
add.s32 	%r505, %r509, 3;
ld.param.u32 	%r504, [k_mm_q6k_param_4];
")
    mut r = buf_str(b, "shr.s32 	%r503, %r504, 8;
cvt.s64.s32 	%rd80, %r503;
cvt.s64.s32 	%rd79, %r505;
mul.lo.s64 	%rd78, %rd79, %rd80;
add.s64 	%rd59, %rd78, %rd16;
mul.lo.s64 	%rd60, %rd59, 304;
add.s64 	%rd61, %rd60, %rd7;
add.s64 	%rd62, %rd1, %rd61;
ld.global.v4.u32 	{%r413, %r414, %r415, %r416}, [%rd62];
mov.u32 	%r418, 0;
ld.global.v4.u32 	{%r422, %r423, %r424, %r425}, [%rd62+16];
dp4a.s32.s32 	%r430, %r511, %r413, %r418;
dp4a.s32.s32 	%r431, %r512, %r414, %r430;
dp4a.s32.s32 	%r432, %r513, %r415, %r431;
dp4a.s32.s32 	%r433, %r514, %r416, %r432;
dp4a.s32.s32 	%r434, %r515, %r422, %r418;
dp4a.s32.s32 	%r435, %r516, %r423, %r434;
dp4a.s32.s32 	%r436, %r517, %r424, %r435;
dp4a.s32.s32 	%r437, %r518, %r425, %r436;
shl.b64 	%rd63, %rd8, 1;
add.s64 	%rd64, %rd1, %rd60;
add.s64 	%rd65, %rd64, %rd63;
ld.global.u16 	%rs8, [%rd65+256];
mul.wide.s16 	%r438, %rs8, 32;
sub.s32 	%r439, %r433, %r438;
mul.lo.s32 	%r440, %r439, %r519;
ld.global.u16 	%rs9, [%rd65+258];
mul.wide.s16 	%r441, %rs9, 32;
sub.s32 	%r442, %r437, %r441;
mad.lo.s32 	%r533, %r442, %r520, %r440;
ld.global.f32 	%f143, [%rd64+288];
$L__BB7_40:
mov.u32 	%r444, 31;
mov.u32 	%r445, 1;
mov.u32 	%r446, -1;
shfl.sync.bfly.b32 	%r447|%p68, %r533, %r445, %r444, %r446;
add.s32 	%r448, %r447, %r533;
mov.u32 	%r449, 2;
shfl.sync.bfly.b32 	%r450|%p69, %r448, %r449, %r444, %r446;
add.s32 	%r451, %r448, %r450;
mov.u32 	%r452, 4;
shfl.sync.bfly.b32 	%r453|%p70, %r451, %r452, %r444, %r446;
add.s32 	%r454, %r451, %r453;
cvt.rn.f32.s32 	%f110, %r454;
mul.rn.f32 	%f111, %f127, %f143;
mul.rn.f32 	%f42, %f111, %f110;
@%p10 bra 	$L__BB7_48;
mov.b32 	%r72, %f42;
and.b32  	%r73, %r15, 3;
mov.u32 	%r536, 0;
@%p5 bra 	$L__BB7_44;
sub.s32 	%r458, %r8, %r510;
max.u32 	%r459, %r458, 3;
add.s32 	%r460, %r7, %r459;
add.s32 	%r461, %r460, %r510;
add.s32 	%r74, %r461, %r73;
mov.u32 	%r536, 0;
mov.u32 	%r534, 24;
$L__BB7_43:
add.s32 	%r462, %r534, -24;
mov.u32 	%r463, 31;
mov.u32 	%r464, -1;
shfl.sync.idx.b32 	%r465|%p72, %r72, %r462, %r463, %r464;
mov.b32 	%f113, %r465;
")
    mut r = buf_str(b, "add.rn.f32 	%f114, %f147, %f113;
add.s32 	%r466, %r534, -16;
shfl.sync.idx.b32 	%r467|%p73, %r72, %r466, %r463, %r464;
mov.b32 	%f115, %r467;
add.rn.f32 	%f116, %f114, %f115;
add.s32 	%r468, %r534, -8;
shfl.sync.idx.b32 	%r469|%p74, %r72, %r468, %r463, %r464;
mov.b32 	%f117, %r469;
add.rn.f32 	%f118, %f116, %f117;
shfl.sync.idx.b32 	%r470|%p75, %r72, %r534, %r463, %r464;
mov.b32 	%f119, %r470;
add.rn.f32 	%f147, %f118, %f119;
add.s32 	%r534, %r534, 32;
add.s32 	%r536, %r536, 4;
add.s32 	%r471, %r74, %r536;
setp.ne.s32 	%p76, %r471, 0;
@%p76 bra 	$L__BB7_43;
$L__BB7_44:
setp.eq.s32 	%p77, %r73, 0;
@%p77 bra 	$L__BB7_48;
shl.b32 	%r80, %r536, 3;
mov.u32 	%r472, 31;
mov.u32 	%r473, -1;
shfl.sync.idx.b32 	%r474|%p78, %r72, %r80, %r472, %r473;
mov.b32 	%f120, %r474;
add.rn.f32 	%f147, %f147, %f120;
setp.eq.s32 	%p79, %r73, 1;
@%p79 bra 	$L__BB7_48;
add.s32 	%r475, %r80, 8;
shfl.sync.idx.b32 	%r478|%p80, %r72, %r475, %r472, %r473;
mov.b32 	%f121, %r478;
add.rn.f32 	%f147, %f147, %f121;
setp.eq.s32 	%p81, %r73, 2;
@%p81 bra 	$L__BB7_48;
add.s32 	%r479, %r80, 16;
mov.u32 	%r480, 31;
mov.u32 	%r481, -1;
shfl.sync.idx.b32 	%r482|%p82, %r72, %r479, %r480, %r481;
mov.b32 	%f122, %r482;
add.rn.f32 	%f147, %f147, %f122;
$L__BB7_48:
add.s32 	%r510, %r510, 4;
setp.lt.s32 	%p83, %r510, %r92;
@%p83 bra 	$L__BB7_5;
$L__BB7_49:
sub.s32 	%r490, %r84, %r509;
min.s32 	%r489, %r490, 4;
setp.ge.s32 	%p84, %r2, %r489;
@%p84 bra 	$L__BB7_54;
setp.eq.s16 	%p85, %rs10, 0;
@%p85 bra 	$L__BB7_53;
setp.ne.s16 	%p86, %rs10, 1;
mov.f32 	%f132, %f137;
@%p86 bra 	$L__BB7_52;
bra.uni 	$L__BB7_53;
$L__BB7_52:
setp.eq.s32 	%p87, %r2, 2;
selp.f32 	%f132, %f142, %f147, %p87;
$L__BB7_53:
ld.param.u64 	%rd71, [k_mm_q6k_param_6];
add.s32 	%r484, %r509, %r2;
cvt.s64.s32 	%rd66, %r484;
mul.lo.s64 	%rd67, %rd66, %rd71;
add.s64 	%rd68, %rd67, %rd2;
")
    mut r = buf_str(b, "shl.b64 	%rd69, %rd68, 2;
add.s64 	%rd70, %rd10, %rd69;
st.global.f32 	[%rd70], %f132;
$L__BB7_54:
mov.u32 	%r492, %nctaid.y;
shl.b32 	%r491, %r492, 2;
add.s32 	%r509, %r509, %r491;
setp.lt.s32 	%p88, %r509, %r84;
@%p88 bra 	$L__BB7_3;
$L__BB7_55:
ret;
}
.visible .entry k_q6k_pad(
.param .u64 k_q6k_pad_param_0,
.param .u64 k_q6k_pad_param_1,
.param .u64 k_q6k_pad_param_2
)
{
.reg .pred 	%p<19>;
.reg .b16 	%rs<62>;
.reg .b32 	%r<28>;
.reg .b64 	%rd<21>;
ld.param.u64 	%rd4, [k_q6k_pad_param_0];
ld.param.u64 	%rd5, [k_q6k_pad_param_1];
ld.param.u64 	%rd6, [k_q6k_pad_param_2];
mov.u32 	%r3, %ctaid.x;
mov.u32 	%r4, %ntid.x;
shr.u32 	%r5, %r4, 1;
mul.wide.u32 	%rd7, %r5, -1840700269;
shr.u64 	%rd8, %rd7, 34;
cvt.u32.u64 	%r6, %rd8;
mul.wide.u32 	%rd9, %r6, %r3;
mov.u32 	%r1, %tid.x;
shr.u32 	%r7, %r1, 1;
mul.wide.u32 	%rd10, %r7, -1840700269;
shr.u64 	%rd11, %rd10, 34;
add.s64 	%rd1, %rd9, %rd11;
mul.lo.s32 	%r8, %r6, 14;
setp.ge.u32 	%p1, %r1, %r8;
setp.ge.s64 	%p2, %rd1, %rd6;
or.pred  	%p3, %p1, %p2;
@%p3 bra 	$L__BB8_47;
cvt.u32.u64 	%r10, %rd11;
mul.lo.s32 	%r11, %r10, 14;
sub.s32 	%r12, %r1, %r11;
shl.b32 	%r2, %r12, 4;
cvt.u64.u32 	%rd14, %r2;
mul.lo.s64 	%rd15, %rd1, 210;
add.s64 	%rd16, %rd15, %rd14;
cvta.to.global.u64 	%rd17, %rd5;
add.s64 	%rd2, %rd17, %rd16;
ld.global.u8 	%rs31, [%rd2];
mul.lo.s64 	%rd18, %rd1, 14;
add.s64 	%rd19, %rd16, %rd18;
cvta.to.global.u64 	%rd20, %rd4;
add.s64 	%rd3, %rd20, %rd19;
st.global.u8 	[%rd3], %rs31;
or.b32  	%r13, %r2, 1;
setp.lt.u32 	%p4, %r13, 210;
@%p4 bra 	$L__BB8_3;
bra.uni 	$L__BB8_2;
$L__BB8_3:
ld.global.u8 	%rs47, [%rd2+1];
bra.uni 	$L__BB8_4;
")
    mut r = buf_str(b, "$L__BB8_2:
mov.u16 	%rs47, 0;
$L__BB8_4:
st.global.u8 	[%rd3+1], %rs47;
add.s32 	%r14, %r2, 2;
setp.lt.u32 	%p5, %r14, 210;
@%p5 bra 	$L__BB8_6;
bra.uni 	$L__BB8_5;
$L__BB8_6:
ld.global.u8 	%rs48, [%rd2+2];
bra.uni 	$L__BB8_7;
$L__BB8_5:
mov.u16 	%rs48, 0;
$L__BB8_7:
st.global.u8 	[%rd3+2], %rs48;
add.s32 	%r15, %r2, 3;
setp.lt.u32 	%p6, %r15, 210;
@%p6 bra 	$L__BB8_9;
bra.uni 	$L__BB8_8;
$L__BB8_9:
ld.global.u8 	%rs49, [%rd2+3];
bra.uni 	$L__BB8_10;
$L__BB8_8:
mov.u16 	%rs49, 0;
$L__BB8_10:
st.global.u8 	[%rd3+3], %rs49;
add.s32 	%r16, %r2, 4;
setp.lt.u32 	%p7, %r16, 210;
@%p7 bra 	$L__BB8_12;
bra.uni 	$L__BB8_11;
$L__BB8_12:
ld.global.u8 	%rs50, [%rd2+4];
bra.uni 	$L__BB8_13;
$L__BB8_11:
mov.u16 	%rs50, 0;
$L__BB8_13:
st.global.u8 	[%rd3+4], %rs50;
add.s32 	%r17, %r2, 5;
setp.lt.u32 	%p8, %r17, 210;
@%p8 bra 	$L__BB8_15;
bra.uni 	$L__BB8_14;
$L__BB8_15:
ld.global.u8 	%rs51, [%rd2+5];
bra.uni 	$L__BB8_16;
$L__BB8_14:
mov.u16 	%rs51, 0;
$L__BB8_16:
st.global.u8 	[%rd3+5], %rs51;
add.s32 	%r18, %r2, 6;
setp.lt.u32 	%p9, %r18, 210;
@%p9 bra 	$L__BB8_18;
bra.uni 	$L__BB8_17;
$L__BB8_18:
ld.global.u8 	%rs52, [%rd2+6];
bra.uni 	$L__BB8_19;
$L__BB8_17:
mov.u16 	%rs52, 0;
$L__BB8_19:
st.global.u8 	[%rd3+6], %rs52;
add.s32 	%r19, %r2, 7;
setp.lt.u32 	%p10, %r19, 210;
@%p10 bra 	$L__BB8_21;
bra.uni 	$L__BB8_20;
$L__BB8_21:
")
    mut r = buf_str(b, "ld.global.u8 	%rs53, [%rd2+7];
bra.uni 	$L__BB8_22;
$L__BB8_20:
mov.u16 	%rs53, 0;
$L__BB8_22:
st.global.u8 	[%rd3+7], %rs53;
add.s32 	%r20, %r2, 8;
setp.lt.u32 	%p11, %r20, 210;
@%p11 bra 	$L__BB8_24;
bra.uni 	$L__BB8_23;
$L__BB8_24:
ld.global.u8 	%rs54, [%rd2+8];
bra.uni 	$L__BB8_25;
$L__BB8_23:
mov.u16 	%rs54, 0;
$L__BB8_25:
st.global.u8 	[%rd3+8], %rs54;
add.s32 	%r21, %r2, 9;
setp.lt.u32 	%p12, %r21, 210;
@%p12 bra 	$L__BB8_27;
bra.uni 	$L__BB8_26;
$L__BB8_27:
ld.global.u8 	%rs55, [%rd2+9];
bra.uni 	$L__BB8_28;
$L__BB8_26:
mov.u16 	%rs55, 0;
$L__BB8_28:
st.global.u8 	[%rd3+9], %rs55;
add.s32 	%r22, %r2, 10;
setp.lt.u32 	%p13, %r22, 210;
@%p13 bra 	$L__BB8_30;
bra.uni 	$L__BB8_29;
$L__BB8_30:
ld.global.u8 	%rs56, [%rd2+10];
bra.uni 	$L__BB8_31;
$L__BB8_29:
mov.u16 	%rs56, 0;
$L__BB8_31:
st.global.u8 	[%rd3+10], %rs56;
add.s32 	%r23, %r2, 11;
setp.lt.u32 	%p14, %r23, 210;
@%p14 bra 	$L__BB8_33;
bra.uni 	$L__BB8_32;
$L__BB8_33:
ld.global.u8 	%rs57, [%rd2+11];
bra.uni 	$L__BB8_34;
$L__BB8_32:
mov.u16 	%rs57, 0;
$L__BB8_34:
st.global.u8 	[%rd3+11], %rs57;
add.s32 	%r24, %r2, 12;
setp.lt.u32 	%p15, %r24, 210;
@%p15 bra 	$L__BB8_36;
bra.uni 	$L__BB8_35;
$L__BB8_36:
ld.global.u8 	%rs58, [%rd2+12];
bra.uni 	$L__BB8_37;
$L__BB8_35:
mov.u16 	%rs58, 0;
$L__BB8_37:
st.global.u8 	[%rd3+12], %rs58;
add.s32 	%r25, %r2, 13;
setp.lt.u32 	%p16, %r25, 210;
@%p16 bra 	$L__BB8_39;
")
    mut r = buf_str(b, "bra.uni 	$L__BB8_38;
$L__BB8_39:
ld.global.u8 	%rs59, [%rd2+13];
bra.uni 	$L__BB8_40;
$L__BB8_38:
mov.u16 	%rs59, 0;
$L__BB8_40:
st.global.u8 	[%rd3+13], %rs59;
add.s32 	%r26, %r2, 14;
setp.lt.u32 	%p17, %r26, 210;
@%p17 bra 	$L__BB8_42;
bra.uni 	$L__BB8_41;
$L__BB8_42:
ld.global.u8 	%rs60, [%rd2+14];
bra.uni 	$L__BB8_43;
$L__BB8_41:
mov.u16 	%rs60, 0;
$L__BB8_43:
st.global.u8 	[%rd3+14], %rs60;
add.s32 	%r27, %r2, 15;
setp.lt.u32 	%p18, %r27, 210;
@%p18 bra 	$L__BB8_45;
bra.uni 	$L__BB8_44;
$L__BB8_45:
ld.global.u8 	%rs61, [%rd2+15];
bra.uni 	$L__BB8_46;
$L__BB8_44:
mov.u16 	%rs61, 0;
$L__BB8_46:
st.global.u8 	[%rd3+15], %rs61;
$L__BB8_47:
ret;
}
.visible .entry k_q40_split(
.param .u64 k_q40_split_param_0,
.param .u64 k_q40_split_param_1,
.param .u64 k_q40_split_param_2,
.param .u64 k_q40_split_param_3
)
{
.reg .pred 	%p<2>;
.reg .b16 	%rs<18>;
.reg .f32 	%f<2>;
.reg .b32 	%r<7>;
.reg .b64 	%rd<17>;
ld.param.u64 	%rd2, [k_q40_split_param_0];
ld.param.u64 	%rd3, [k_q40_split_param_1];
ld.param.u64 	%rd4, [k_q40_split_param_2];
ld.param.u64 	%rd5, [k_q40_split_param_3];
mov.u32 	%r1, %ctaid.x;
mov.u32 	%r2, %ntid.x;
mul.wide.u32 	%rd6, %r1, %r2;
mov.u32 	%r3, %tid.x;
cvt.u64.u32 	%rd7, %r3;
add.s64 	%rd1, %rd6, %rd7;
setp.ge.s64 	%p1, %rd1, %rd5;
@%p1 bra 	$L__BB9_2;
cvta.to.global.u64 	%rd8, %rd3;
mul.lo.s64 	%rd9, %rd1, 18;
cvta.to.global.u64 	%rd10, %rd4;
add.s64 	%rd11, %rd10, %rd9;
ld.global.u8 	%r4, [%rd11];
ld.global.u8 	%r5, [%rd11+1];
prmt.b32 	%r6, %r5, %r4, 30212;
")
    mut r = buf_str(b, "cvt.u16.u32 	%rs1, %r6;
{  cvt.f32.f16 %f1, %rs1;}
shl.b64 	%rd12, %rd1, 2;
add.s64 	%rd13, %rd8, %rd12;
st.global.f32 	[%rd13], %f1;
ld.global.u8 	%rs2, [%rd11+2];
shl.b64 	%rd14, %rd1, 4;
cvta.to.global.u64 	%rd15, %rd2;
add.s64 	%rd16, %rd15, %rd14;
st.global.u8 	[%rd16], %rs2;
ld.global.u8 	%rs3, [%rd11+3];
st.global.u8 	[%rd16+1], %rs3;
ld.global.u8 	%rs4, [%rd11+4];
st.global.u8 	[%rd16+2], %rs4;
ld.global.u8 	%rs5, [%rd11+5];
st.global.u8 	[%rd16+3], %rs5;
ld.global.u8 	%rs6, [%rd11+6];
st.global.u8 	[%rd16+4], %rs6;
ld.global.u8 	%rs7, [%rd11+7];
st.global.u8 	[%rd16+5], %rs7;
ld.global.u8 	%rs8, [%rd11+8];
st.global.u8 	[%rd16+6], %rs8;
ld.global.u8 	%rs9, [%rd11+9];
st.global.u8 	[%rd16+7], %rs9;
ld.global.u8 	%rs10, [%rd11+10];
st.global.u8 	[%rd16+8], %rs10;
ld.global.u8 	%rs11, [%rd11+11];
st.global.u8 	[%rd16+9], %rs11;
ld.global.u8 	%rs12, [%rd11+12];
st.global.u8 	[%rd16+10], %rs12;
ld.global.u8 	%rs13, [%rd11+13];
st.global.u8 	[%rd16+11], %rs13;
ld.global.u8 	%rs14, [%rd11+14];
st.global.u8 	[%rd16+12], %rs14;
ld.global.u8 	%rs15, [%rd11+15];
st.global.u8 	[%rd16+13], %rs15;
ld.global.u8 	%rs16, [%rd11+16];
st.global.u8 	[%rd16+14], %rs16;
ld.global.u8 	%rs17, [%rd11+17];
st.global.u8 	[%rd16+15], %rs17;
$L__BB9_2:
ret;
}
.visible .entry k_q80_split(
.param .u64 k_q80_split_param_0,
.param .u64 k_q80_split_param_1,
.param .u64 k_q80_split_param_2,
.param .u64 k_q80_split_param_3,
.param .u64 k_q80_split_param_4
)
{
.reg .pred 	%p<2>;
.reg .b16 	%rs<34>;
.reg .f32 	%f<2>;
.reg .b32 	%r<7>;
.reg .b64 	%rd<19>;
ld.param.u64 	%rd2, [k_q80_split_param_0];
ld.param.u64 	%rd3, [k_q80_split_param_1];
ld.param.u64 	%rd4, [k_q80_split_param_2];
ld.param.u64 	%rd6, [k_q80_split_param_3];
ld.param.u64 	%rd5, [k_q80_split_param_4];
mov.u32 	%r1, %ctaid.x;
mov.u32 	%r2, %ntid.x;
mul.wide.u32 	%rd7, %r1, %r2;
")
    mut r = buf_str(b, "mov.u32 	%r3, %tid.x;
cvt.u64.u32 	%rd8, %r3;
add.s64 	%rd1, %rd7, %rd8;
setp.ge.s64 	%p1, %rd1, %rd6;
@%p1 bra 	$L__BB10_2;
cvta.to.global.u64 	%rd9, %rd3;
mul.lo.s64 	%rd10, %rd1, 34;
cvta.to.global.u64 	%rd11, %rd4;
add.s64 	%rd12, %rd11, %rd10;
ld.global.u8 	%r4, [%rd12];
ld.global.u8 	%r5, [%rd12+1];
prmt.b32 	%r6, %r5, %r4, 30212;
cvt.u16.u32 	%rs1, %r6;
{  cvt.f32.f16 %f1, %rs1;}
add.s64 	%rd13, %rd1, %rd5;
shl.b64 	%rd14, %rd13, 2;
add.s64 	%rd15, %rd9, %rd14;
st.global.f32 	[%rd15], %f1;
shl.b64 	%rd16, %rd13, 5;
ld.global.u8 	%rs2, [%rd12+2];
cvta.to.global.u64 	%rd17, %rd2;
add.s64 	%rd18, %rd17, %rd16;
st.global.u8 	[%rd18], %rs2;
ld.global.u8 	%rs3, [%rd12+3];
st.global.u8 	[%rd18+1], %rs3;
ld.global.u8 	%rs4, [%rd12+4];
st.global.u8 	[%rd18+2], %rs4;
ld.global.u8 	%rs5, [%rd12+5];
st.global.u8 	[%rd18+3], %rs5;
ld.global.u8 	%rs6, [%rd12+6];
st.global.u8 	[%rd18+4], %rs6;
ld.global.u8 	%rs7, [%rd12+7];
st.global.u8 	[%rd18+5], %rs7;
ld.global.u8 	%rs8, [%rd12+8];
st.global.u8 	[%rd18+6], %rs8;
ld.global.u8 	%rs9, [%rd12+9];
st.global.u8 	[%rd18+7], %rs9;
ld.global.u8 	%rs10, [%rd12+10];
st.global.u8 	[%rd18+8], %rs10;
ld.global.u8 	%rs11, [%rd12+11];
st.global.u8 	[%rd18+9], %rs11;
ld.global.u8 	%rs12, [%rd12+12];
st.global.u8 	[%rd18+10], %rs12;
ld.global.u8 	%rs13, [%rd12+13];
st.global.u8 	[%rd18+11], %rs13;
ld.global.u8 	%rs14, [%rd12+14];
st.global.u8 	[%rd18+12], %rs14;
ld.global.u8 	%rs15, [%rd12+15];
st.global.u8 	[%rd18+13], %rs15;
ld.global.u8 	%rs16, [%rd12+16];
st.global.u8 	[%rd18+14], %rs16;
ld.global.u8 	%rs17, [%rd12+17];
st.global.u8 	[%rd18+15], %rs17;
ld.global.u8 	%rs18, [%rd12+18];
st.global.u8 	[%rd18+16], %rs18;
ld.global.u8 	%rs19, [%rd12+19];
st.global.u8 	[%rd18+17], %rs19;
ld.global.u8 	%rs20, [%rd12+20];
st.global.u8 	[%rd18+18], %rs20;
ld.global.u8 	%rs21, [%rd12+21];
st.global.u8 	[%rd18+19], %rs21;
ld.global.u8 	%rs22, [%rd12+22];
st.global.u8 	[%rd18+20], %rs22;
ld.global.u8 	%rs23, [%rd12+23];
")
    mut r = buf_str(b, "st.global.u8 	[%rd18+21], %rs23;
ld.global.u8 	%rs24, [%rd12+24];
st.global.u8 	[%rd18+22], %rs24;
ld.global.u8 	%rs25, [%rd12+25];
st.global.u8 	[%rd18+23], %rs25;
ld.global.u8 	%rs26, [%rd12+26];
st.global.u8 	[%rd18+24], %rs26;
ld.global.u8 	%rs27, [%rd12+27];
st.global.u8 	[%rd18+25], %rs27;
ld.global.u8 	%rs28, [%rd12+28];
st.global.u8 	[%rd18+26], %rs28;
ld.global.u8 	%rs29, [%rd12+29];
st.global.u8 	[%rd18+27], %rs29;
ld.global.u8 	%rs30, [%rd12+30];
st.global.u8 	[%rd18+28], %rs30;
ld.global.u8 	%rs31, [%rd12+31];
st.global.u8 	[%rd18+29], %rs31;
ld.global.u8 	%rs32, [%rd12+32];
st.global.u8 	[%rd18+30], %rs32;
ld.global.u8 	%rs33, [%rd12+33];
st.global.u8 	[%rd18+31], %rs33;
$L__BB10_2:
ret;
}
.visible .entry k_mm_bf16(
.param .u64 k_mm_bf16_param_0,
.param .u64 k_mm_bf16_param_1,
.param .u64 k_mm_bf16_param_2,
.param .u32 k_mm_bf16_param_3,
.param .u32 k_mm_bf16_param_4,
.param .u32 k_mm_bf16_param_5,
.param .u64 k_mm_bf16_param_6,
.param .u64 k_mm_bf16_param_7
)
{
.reg .pred 	%p<18>;
.reg .b16 	%rs<8>;
.reg .f32 	%f<47>;
.reg .b32 	%r<64>;
.reg .b64 	%rd<49>;
ld.param.u64 	%rd18, [k_mm_bf16_param_0];
ld.param.u64 	%rd21, [k_mm_bf16_param_1];
ld.param.u64 	%rd22, [k_mm_bf16_param_2];
ld.param.s32 	%rd23, [k_mm_bf16_param_3];
ld.param.u32 	%r23, [k_mm_bf16_param_4];
ld.param.u32 	%r24, [k_mm_bf16_param_5];
ld.param.u64 	%rd19, [k_mm_bf16_param_6];
ld.param.u64 	%rd20, [k_mm_bf16_param_7];
cvta.to.global.u64 	%rd1, %rd22;
cvta.to.global.u64 	%rd2, %rd21;
mov.u32 	%r25, %tid.x;
and.b32  	%r1, %r25, 31;
mov.u32 	%r26, %ctaid.x;
mov.u32 	%r27, %ntid.x;
shr.u32 	%r28, %r27, 5;
mul.wide.u32 	%rd24, %r28, %r26;
shr.u32 	%r29, %r25, 5;
cvt.u64.u32 	%rd25, %r29;
add.s64 	%rd3, %rd24, %rd25;
setp.ge.s64 	%p1, %rd3, %rd23;
@%p1 bra 	$L__BB11_17;
cvt.s64.s32 	%rd26, %r23;
mul.lo.s64 	%rd4, %rd3, %rd26;
mov.u32 	%r56, %ctaid.y;
")
    mut r = buf_str(b, "setp.ge.s32 	%p2, %r56, %r24;
@%p2 bra 	$L__BB11_17;
shl.b32 	%r3, %r1, 3;
mov.u32 	%r4, %nctaid.y;
sub.s32 	%r5, %r3, %r23;
shl.b64 	%rd27, %rd4, 1;
add.s64 	%rd5, %rd2, %rd27;
cvta.to.global.u64 	%rd6, %rd18;
$L__BB11_3:
cvt.s64.s32 	%rd7, %r56;
mul.lo.s64 	%rd8, %rd7, %rd20;
setp.ge.s32 	%p3, %r3, %r23;
mov.f32 	%f45, 0f00000000;
@%p3 bra 	$L__BB11_14;
shl.b64 	%rd28, %rd8, 2;
add.s64 	%rd9, %rd1, %rd28;
mov.f32 	%f45, 0f00000000;
mov.u32 	%r57, 0;
mov.u32 	%r58, %r3;
$L__BB11_5:
add.s32 	%r31, %r5, %r57;
max.u32 	%r9, %r31, -8;
setp.ge.s32 	%p4, %r58, %r23;
@%p4 bra 	$L__BB11_13;
neg.s32 	%r33, %r9;
mov.u32 	%r63, 0;
and.b32  	%r10, %r33, 3;
setp.gt.u32 	%p5, %r9, -4;
mov.u32 	%r62, %r58;
@%p5 bra 	$L__BB11_9;
mul.wide.s32 	%rd10, %r58, 4;
mul.wide.s32 	%rd29, %r58, 2;
add.s64 	%rd47, %rd5, %rd29;
add.s32 	%r35, %r9, %r10;
neg.s32 	%r59, %r35;
mov.u32 	%r63, 0;
mov.u32 	%r62, %r58;
mov.u64 	%rd48, %rd9;
$L__BB11_8:
ld.global.u16 	%rs1, [%rd47];
{ mov.b32 %f15, {0,%rs1};}
add.s64 	%rd30, %rd48, %rd10;
ld.global.f32 	%f19, [%rd30];
fma.rn.f32 	%f20, %f15, %f19, %f45;
ld.global.u16 	%rs2, [%rd47+2];
{ mov.b32 %f16, {0,%rs2};}
ld.global.f32 	%f21, [%rd30+4];
fma.rn.f32 	%f22, %f16, %f21, %f20;
ld.global.u16 	%rs3, [%rd47+4];
{ mov.b32 %f17, {0,%rs3};}
ld.global.f32 	%f23, [%rd30+8];
fma.rn.f32 	%f24, %f17, %f23, %f22;
ld.global.u16 	%rs4, [%rd47+6];
{ mov.b32 %f18, {0,%rs4};}
ld.global.f32 	%f25, [%rd30+12];
fma.rn.f32 	%f45, %f18, %f25, %f24;
add.s32 	%r63, %r63, 4;
add.s64 	%rd48, %rd48, 16;
add.s64 	%rd47, %rd47, 8;
add.s32 	%r62, %r62, 4;
add.s32 	%r59, %r59, -4;
setp.ne.s32 	%p6, %r59, 0;
@%p6 bra 	$L__BB11_8;
$L__BB11_9:
")
    mut r = buf_str(b, "setp.eq.s32 	%p7, %r10, 0;
@%p7 bra 	$L__BB11_13;
cvt.s64.s32 	%rd31, %r62;
add.s64 	%rd32, %rd4, %rd31;
shl.b64 	%rd33, %rd32, 1;
add.s64 	%rd34, %rd2, %rd33;
ld.global.u16 	%rs5, [%rd34];
{ mov.b32 %f26, {0,%rs5};}
add.s64 	%rd35, %rd8, %rd31;
shl.b64 	%rd36, %rd35, 2;
add.s64 	%rd37, %rd1, %rd36;
ld.global.f32 	%f27, [%rd37];
fma.rn.f32 	%f45, %f26, %f27, %f45;
setp.eq.s32 	%p8, %r10, 1;
@%p8 bra 	$L__BB11_13;
add.s32 	%r36, %r63, %r58;
add.s32 	%r37, %r36, 1;
cvt.s64.s32 	%rd38, %r37;
add.s64 	%rd39, %rd4, %rd38;
shl.b64 	%rd40, %rd39, 1;
add.s64 	%rd16, %rd2, %rd40;
ld.global.u16 	%rs6, [%rd16];
{ mov.b32 %f28, {0,%rs6};}
add.s64 	%rd41, %rd8, %rd38;
shl.b64 	%rd42, %rd41, 2;
add.s64 	%rd17, %rd1, %rd42;
ld.global.f32 	%f29, [%rd17];
fma.rn.f32 	%f45, %f28, %f29, %f45;
setp.eq.s32 	%p9, %r10, 2;
@%p9 bra 	$L__BB11_13;
ld.global.u16 	%rs7, [%rd16+2];
{ mov.b32 %f30, {0,%rs7};}
ld.global.f32 	%f31, [%rd17+4];
fma.rn.f32 	%f45, %f30, %f31, %f45;
$L__BB11_13:
add.s32 	%r58, %r58, 256;
setp.lt.s32 	%p10, %r58, %r23;
add.s32 	%r57, %r57, 256;
@%p10 bra 	$L__BB11_5;
$L__BB11_14:
mov.b32 	%r38, %f45;
mov.u32 	%r39, 31;
mov.u32 	%r40, 16;
mov.u32 	%r41, -1;
shfl.sync.bfly.b32 	%r42|%p11, %r38, %r40, %r39, %r41;
mov.b32 	%f32, %r42;
add.f32 	%f33, %f45, %f32;
mov.b32 	%r43, %f33;
mov.u32 	%r44, 8;
shfl.sync.bfly.b32 	%r45|%p12, %r43, %r44, %r39, %r41;
mov.b32 	%f34, %r45;
add.f32 	%f35, %f33, %f34;
mov.b32 	%r46, %f35;
mov.u32 	%r47, 4;
shfl.sync.bfly.b32 	%r48|%p13, %r46, %r47, %r39, %r41;
mov.b32 	%f36, %r48;
add.f32 	%f37, %f35, %f36;
mov.b32 	%r49, %f37;
mov.u32 	%r50, 2;
shfl.sync.bfly.b32 	%r51|%p14, %r49, %r50, %r39, %r41;
mov.b32 	%f38, %r51;
add.f32 	%f39, %f37, %f38;
mov.b32 	%r52, %f39;
mov.u32 	%r53, 1;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r54|%p15, %r52, %r53, %r39, %r41;
mov.b32 	%f40, %r54;
add.f32 	%f11, %f39, %f40;
setp.ne.s32 	%p16, %r1, 0;
@%p16 bra 	$L__BB11_16;
mul.lo.s64 	%rd43, %rd7, %rd19;
add.s64 	%rd44, %rd43, %rd3;
shl.b64 	%rd45, %rd44, 2;
add.s64 	%rd46, %rd6, %rd45;
st.global.f32 	[%rd46], %f11;
$L__BB11_16:
cvt.u32.u64 	%r55, %rd7;
add.s32 	%r56, %r55, %r4;
setp.lt.s32 	%p17, %r56, %r24;
@%p17 bra 	$L__BB11_3;
$L__BB11_17:
ret;
}
.visible .entry k_mm_f32(
.param .u64 k_mm_f32_param_0,
.param .u64 k_mm_f32_param_1,
.param .u64 k_mm_f32_param_2,
.param .u32 k_mm_f32_param_3,
.param .u32 k_mm_f32_param_4,
.param .u32 k_mm_f32_param_5,
.param .u64 k_mm_f32_param_6,
.param .u64 k_mm_f32_param_7
)
{
.reg .pred 	%p<18>;
.reg .f32 	%f<47>;
.reg .b32 	%r<64>;
.reg .b64 	%rd<48>;
ld.param.u64 	%rd17, [k_mm_f32_param_0];
ld.param.u64 	%rd20, [k_mm_f32_param_1];
ld.param.u64 	%rd21, [k_mm_f32_param_2];
ld.param.s32 	%rd22, [k_mm_f32_param_3];
ld.param.u32 	%r23, [k_mm_f32_param_4];
ld.param.u32 	%r24, [k_mm_f32_param_5];
ld.param.u64 	%rd18, [k_mm_f32_param_6];
ld.param.u64 	%rd19, [k_mm_f32_param_7];
cvta.to.global.u64 	%rd1, %rd21;
cvta.to.global.u64 	%rd2, %rd20;
mov.u32 	%r25, %tid.x;
and.b32  	%r1, %r25, 31;
mov.u32 	%r26, %ctaid.x;
mov.u32 	%r27, %ntid.x;
shr.u32 	%r28, %r27, 5;
mul.wide.u32 	%rd23, %r28, %r26;
shr.u32 	%r29, %r25, 5;
cvt.u64.u32 	%rd24, %r29;
add.s64 	%rd3, %rd23, %rd24;
setp.ge.s64 	%p1, %rd3, %rd22;
@%p1 bra 	$L__BB12_17;
cvt.s64.s32 	%rd25, %r23;
mul.lo.s64 	%rd4, %rd3, %rd25;
mov.u32 	%r56, %ctaid.y;
setp.ge.s32 	%p2, %r56, %r24;
@%p2 bra 	$L__BB12_17;
shl.b32 	%r3, %r1, 3;
mov.u32 	%r4, %nctaid.y;
sub.s32 	%r5, %r3, %r23;
shl.b64 	%rd26, %rd4, 2;
add.s64 	%rd5, %rd2, %rd26;
")
    mut r = buf_str(b, "cvta.to.global.u64 	%rd6, %rd17;
$L__BB12_3:
cvt.s64.s32 	%rd7, %r56;
mul.lo.s64 	%rd8, %rd7, %rd19;
setp.ge.s32 	%p3, %r3, %r23;
mov.f32 	%f45, 0f00000000;
@%p3 bra 	$L__BB12_14;
shl.b64 	%rd27, %rd8, 2;
add.s64 	%rd9, %rd1, %rd27;
mov.f32 	%f45, 0f00000000;
mov.u32 	%r57, 0;
mov.u32 	%r58, %r3;
$L__BB12_5:
add.s32 	%r31, %r5, %r57;
max.u32 	%r9, %r31, -8;
setp.ge.s32 	%p4, %r58, %r23;
@%p4 bra 	$L__BB12_13;
neg.s32 	%r33, %r9;
mov.u32 	%r63, 0;
and.b32  	%r10, %r33, 3;
setp.gt.u32 	%p5, %r9, -4;
mov.u32 	%r62, %r58;
@%p5 bra 	$L__BB12_9;
mul.wide.s32 	%rd10, %r58, 4;
add.s32 	%r35, %r9, %r10;
neg.s32 	%r59, %r35;
mov.u32 	%r63, 0;
mov.u32 	%r62, %r58;
mov.u64 	%rd46, %rd5;
mov.u64 	%rd47, %rd9;
$L__BB12_8:
add.s64 	%rd28, %rd46, %rd10;
add.s64 	%rd29, %rd47, %rd10;
ld.global.f32 	%f15, [%rd29];
ld.global.f32 	%f16, [%rd28];
fma.rn.f32 	%f17, %f16, %f15, %f45;
ld.global.f32 	%f18, [%rd29+4];
ld.global.f32 	%f19, [%rd28+4];
fma.rn.f32 	%f20, %f19, %f18, %f17;
ld.global.f32 	%f21, [%rd29+8];
ld.global.f32 	%f22, [%rd28+8];
fma.rn.f32 	%f23, %f22, %f21, %f20;
ld.global.f32 	%f24, [%rd29+12];
ld.global.f32 	%f25, [%rd28+12];
fma.rn.f32 	%f45, %f25, %f24, %f23;
add.s32 	%r63, %r63, 4;
add.s64 	%rd47, %rd47, 16;
add.s64 	%rd46, %rd46, 16;
add.s32 	%r62, %r62, 4;
add.s32 	%r59, %r59, -4;
setp.ne.s32 	%p6, %r59, 0;
@%p6 bra 	$L__BB12_8;
$L__BB12_9:
setp.eq.s32 	%p7, %r10, 0;
@%p7 bra 	$L__BB12_13;
cvt.s64.s32 	%rd30, %r62;
add.s64 	%rd31, %rd4, %rd30;
shl.b64 	%rd32, %rd31, 2;
add.s64 	%rd33, %rd2, %rd32;
add.s64 	%rd34, %rd8, %rd30;
shl.b64 	%rd35, %rd34, 2;
add.s64 	%rd36, %rd1, %rd35;
ld.global.f32 	%f26, [%rd36];
ld.global.f32 	%f27, [%rd33];
")
    mut r = buf_str(b, "fma.rn.f32 	%f45, %f27, %f26, %f45;
setp.eq.s32 	%p8, %r10, 1;
@%p8 bra 	$L__BB12_13;
add.s32 	%r36, %r63, %r58;
add.s32 	%r37, %r36, 1;
cvt.s64.s32 	%rd37, %r37;
add.s64 	%rd38, %rd4, %rd37;
shl.b64 	%rd39, %rd38, 2;
add.s64 	%rd15, %rd2, %rd39;
add.s64 	%rd40, %rd8, %rd37;
shl.b64 	%rd41, %rd40, 2;
add.s64 	%rd16, %rd1, %rd41;
ld.global.f32 	%f28, [%rd16];
ld.global.f32 	%f29, [%rd15];
fma.rn.f32 	%f45, %f29, %f28, %f45;
setp.eq.s32 	%p9, %r10, 2;
@%p9 bra 	$L__BB12_13;
ld.global.f32 	%f30, [%rd16+4];
ld.global.f32 	%f31, [%rd15+4];
fma.rn.f32 	%f45, %f31, %f30, %f45;
$L__BB12_13:
add.s32 	%r58, %r58, 256;
setp.lt.s32 	%p10, %r58, %r23;
add.s32 	%r57, %r57, 256;
@%p10 bra 	$L__BB12_5;
$L__BB12_14:
mov.b32 	%r38, %f45;
mov.u32 	%r39, 31;
mov.u32 	%r40, 16;
mov.u32 	%r41, -1;
shfl.sync.bfly.b32 	%r42|%p11, %r38, %r40, %r39, %r41;
mov.b32 	%f32, %r42;
add.f32 	%f33, %f45, %f32;
mov.b32 	%r43, %f33;
mov.u32 	%r44, 8;
shfl.sync.bfly.b32 	%r45|%p12, %r43, %r44, %r39, %r41;
mov.b32 	%f34, %r45;
add.f32 	%f35, %f33, %f34;
mov.b32 	%r46, %f35;
mov.u32 	%r47, 4;
shfl.sync.bfly.b32 	%r48|%p13, %r46, %r47, %r39, %r41;
mov.b32 	%f36, %r48;
add.f32 	%f37, %f35, %f36;
mov.b32 	%r49, %f37;
mov.u32 	%r50, 2;
shfl.sync.bfly.b32 	%r51|%p14, %r49, %r50, %r39, %r41;
mov.b32 	%f38, %r51;
add.f32 	%f39, %f37, %f38;
mov.b32 	%r52, %f39;
mov.u32 	%r53, 1;
shfl.sync.bfly.b32 	%r54|%p15, %r52, %r53, %r39, %r41;
mov.b32 	%f40, %r54;
add.f32 	%f11, %f39, %f40;
setp.ne.s32 	%p16, %r1, 0;
@%p16 bra 	$L__BB12_16;
mul.lo.s64 	%rd42, %rd7, %rd18;
add.s64 	%rd43, %rd42, %rd3;
shl.b64 	%rd44, %rd43, 2;
add.s64 	%rd45, %rd6, %rd44;
st.global.f32 	[%rd45], %f11;
$L__BB12_16:
cvt.u32.u64 	%r55, %rd7;
add.s32 	%r56, %r55, %r4;
setp.lt.s32 	%p17, %r56, %r24;
")
    mut r = buf_str(b, "@%p17 bra 	$L__BB12_3;
$L__BB12_17:
ret;
}
.visible .entry k_heads(
.param .u64 k_heads_param_0,
.param .u64 k_heads_param_1,
.param .u64 k_heads_param_2,
.param .u64 k_heads_param_3,
.param .u64 k_heads_param_4,
.param .u64 k_heads_param_5,
.param .u64 k_heads_param_6,
.param .u64 k_heads_param_7,
.param .u64 k_heads_param_8,
.param .u64 k_heads_param_9,
.param .u32 k_heads_param_10,
.param .u32 k_heads_param_11,
.param .u32 k_heads_param_12,
.param .u32 k_heads_param_13,
.param .u64 k_heads_param_14,
.param .u64 k_heads_param_15,
.param .u64 k_heads_param_16,
.param .u32 k_heads_param_17,
.param .u32 k_heads_param_18,
.param .u32 k_heads_param_19,
.param .u64 k_heads_param_20,
.param .u64 k_heads_param_21,
.param .u64 k_heads_param_22,
.param .u64 k_heads_param_23,
.param .f64 k_heads_param_24
)
{
.reg .pred 	%p<74>;
.reg .b16 	%rs<3>;
.reg .f32 	%f<157>;
.reg .b32 	%r<225>;
.reg .f64 	%fd<14>;
.reg .b64 	%rd<107>;
.shared .align 4 .b8 _ZZ7k_headsE2xs[4096];
.shared .align 4 .b8 _ZZ7k_headsE2vs[4096];
.shared .align 4 .b8 _ZZ7k_headsE4part[128];
ld.param.u64 	%rd26, [k_heads_param_0];
ld.param.u64 	%rd27, [k_heads_param_1];
ld.param.u64 	%rd28, [k_heads_param_2];
ld.param.u64 	%rd29, [k_heads_param_3];
ld.param.u64 	%rd30, [k_heads_param_4];
ld.param.u64 	%rd31, [k_heads_param_5];
ld.param.u64 	%rd32, [k_heads_param_6];
ld.param.u64 	%rd33, [k_heads_param_7];
ld.param.u64 	%rd37, [k_heads_param_8];
ld.param.u64 	%rd38, [k_heads_param_9];
ld.param.u32 	%r59, [k_heads_param_10];
ld.param.u32 	%r60, [k_heads_param_11];
ld.param.u32 	%r61, [k_heads_param_13];
ld.param.u64 	%rd39, [k_heads_param_14];
ld.param.u64 	%rd40, [k_heads_param_15];
ld.param.u64 	%rd34, [k_heads_param_16];
ld.param.u32 	%r62, [k_heads_param_17];
ld.param.u32 	%r63, [k_heads_param_18];
ld.param.u32 	%r64, [k_heads_param_19];
ld.param.u64 	%rd41, [k_heads_param_20];
ld.param.u64 	%rd42, [k_heads_param_21];
ld.param.u64 	%rd35, [k_heads_param_22];
ld.param.u64 	%rd36, [k_heads_param_23];
")
    mut r = buf_str(b, "ld.param.f64 	%fd1, [k_heads_param_24];
cvta.to.global.u64 	%rd1, %rd42;
cvta.to.global.u64 	%rd2, %rd41;
cvta.to.global.u64 	%rd3, %rd40;
cvta.to.global.u64 	%rd4, %rd39;
mov.u32 	%r65, %ctaid.y;
cvt.u64.u32 	%rd5, %r65;
mov.u32 	%r1, %ctaid.x;
setp.lt.s32 	%p1, %r1, %r60;
selp.b64 	%rd6, %rd37, %rd38, %p1;
@%p1 bra 	$L__BB13_2;
bra.uni 	$L__BB13_1;
$L__BB13_2:
cvta.to.global.u64 	%rd48, %rd26;
setp.ne.s64 	%p2, %rd30, 0;
selp.u32 	%r68, 1, 0, %p2;
shl.b32 	%r69, %r1, %r68;
mul.lo.s32 	%r70, %r69, %r61;
cvt.s64.s32 	%rd49, %r70;
mul.lo.s64 	%rd50, %rd5, %rd27;
add.s64 	%rd51, %rd50, %rd49;
shl.b64 	%rd52, %rd51, 2;
add.s64 	%rd106, %rd48, %rd52;
bra.uni 	$L__BB13_3;
$L__BB13_1:
cvta.to.global.u64 	%rd43, %rd31;
sub.s32 	%r66, %r1, %r60;
mul.lo.s32 	%r67, %r66, %r61;
cvt.s64.s32 	%rd44, %r67;
mul.lo.s64 	%rd45, %rd5, %rd33;
add.s64 	%rd46, %rd45, %rd44;
shl.b64 	%rd47, %rd46, 2;
add.s64 	%rd106, %rd43, %rd47;
$L__BB13_3:
mov.u32 	%r222, %tid.x;
setp.ge.s32 	%p3, %r222, %r61;
@%p3 bra 	$L__BB13_12;
mov.u32 	%r3, %ntid.x;
@%p1 bra 	$L__BB13_10;
bra.uni 	$L__BB13_5;
$L__BB13_10:
mov.u32 	%r85, _ZZ7k_headsE2xs;
mov.u32 	%r214, %r222;
$L__BB13_11:
mul.wide.s32 	%rd63, %r214, 4;
add.s64 	%rd64, %rd106, %rd63;
ld.global.f32 	%f36, [%rd64];
shl.b32 	%r84, %r214, 2;
add.s32 	%r86, %r85, %r84;
st.shared.f32 	[%r86], %f36;
add.s32 	%r214, %r214, %r3;
setp.lt.s32 	%p8, %r214, %r61;
@%p8 bra 	$L__BB13_11;
bra.uni 	$L__BB13_12;
$L__BB13_5:
and.b32  	%r71, %r59, 2;
setp.eq.s32 	%p5, %r71, 0;
@%p5 bra 	$L__BB13_8;
bra.uni 	$L__BB13_6;
$L__BB13_8:
sub.s32 	%r77, %r1, %r60;
mul.lo.s32 	%r78, %r77, %r61;
cvt.s64.s32 	%rd55, %r78;
mul.lo.s64 	%rd56, %rd5, %rd33;
")
    mut r = buf_str(b, "add.s64 	%rd10, %rd56, %rd55;
cvta.to.global.u64 	%rd11, %rd32;
mov.u32 	%r213, %r222;
$L__BB13_9:
cvt.s64.s32 	%rd57, %r213;
mul.wide.s32 	%rd58, %r213, 4;
add.s64 	%rd59, %rd106, %rd58;
ld.global.f32 	%f34, [%rd59];
shl.b32 	%r79, %r213, 2;
mov.u32 	%r80, _ZZ7k_headsE2xs;
add.s32 	%r81, %r80, %r79;
st.shared.f32 	[%r81], %f34;
add.s64 	%rd60, %rd10, %rd57;
shl.b64 	%rd61, %rd60, 2;
add.s64 	%rd62, %rd11, %rd61;
ld.global.f32 	%f35, [%rd62];
mov.u32 	%r82, _ZZ7k_headsE2vs;
add.s32 	%r83, %r82, %r79;
st.shared.f32 	[%r83], %f35;
add.s32 	%r213, %r213, %r3;
setp.lt.s32 	%p7, %r213, %r61;
@%p7 bra 	$L__BB13_9;
bra.uni 	$L__BB13_12;
$L__BB13_6:
mov.u32 	%r73, _ZZ7k_headsE2xs;
mov.u32 	%r75, _ZZ7k_headsE2vs;
mov.u32 	%r212, %r222;
$L__BB13_7:
mul.wide.s32 	%rd53, %r212, 4;
add.s64 	%rd54, %rd106, %rd53;
ld.global.f32 	%f33, [%rd54];
shl.b32 	%r72, %r212, 2;
add.s32 	%r74, %r73, %r72;
st.shared.f32 	[%r74], %f33;
add.s32 	%r76, %r75, %r72;
st.shared.f32 	[%r76], %f33;
add.s32 	%r212, %r212, %r3;
setp.lt.s32 	%p6, %r212, %r61;
@%p6 bra 	$L__BB13_7;
$L__BB13_12:
bar.sync 	0;
setp.eq.s64 	%p10, %rd30, 0;
setp.ge.s32 	%p11, %r1, %r60;
or.pred  	%p12, %p10, %p11;
or.pred  	%p13, %p12, %p3;
@%p13 bra 	$L__BB13_15;
mul.lo.s64 	%rd65, %rd5, %rd29;
mul.lo.s32 	%r87, %r1, %r61;
cvt.s64.s32 	%rd66, %r87;
add.s64 	%rd12, %rd65, %rd66;
mov.u32 	%r10, %ntid.x;
cvta.to.global.u64 	%rd13, %rd30;
mov.u32 	%r215, %r222;
$L__BB13_14:
add.s32 	%r88, %r215, %r61;
mul.wide.s32 	%rd67, %r88, 4;
add.s64 	%rd68, %rd106, %rd67;
ld.global.f32 	%f37, [%rd68];
cvt.s64.s32 	%rd69, %r215;
add.s64 	%rd70, %rd12, %rd69;
shl.b64 	%rd71, %rd70, 2;
add.s64 	%rd72, %rd13, %rd71;
st.global.f32 	[%rd72], %f37;
add.s32 	%r215, %r215, %r10;
")
    mut r = buf_str(b, "setp.lt.s32 	%p14, %r215, %r61;
@%p14 bra 	$L__BB13_14;
$L__BB13_15:
and.b32  	%r89, %r59, 1;
setp.eq.b32 	%p15, %r89, 1;
mov.pred 	%p16, 0;
xor.pred  	%p17, %p15, %p16;
not.pred 	%p18, %p17;
shr.u32 	%r90, %r222, 3;
and.b32  	%r91, %r90, 536870908;
mov.u32 	%r92, _ZZ7k_headsE4part;
add.s32 	%r13, %r92, %r91;
and.b32  	%r14, %r222, 31;
shl.b32 	%r93, %r222, 2;
and.b32  	%r94, %r93, 124;
add.s32 	%r15, %r92, %r94;
@%p18 bra 	$L__BB13_32;
mov.f32 	%f144, 0f00000000;
setp.lt.s32 	%p19, %r222, %r61;
@%p19 bra 	$L__BB13_17;
bra.uni 	$L__BB13_19;
$L__BB13_17:
mov.u32 	%r16, %ntid.x;
mov.u32 	%r96, _ZZ7k_headsE2xs;
mov.u32 	%r216, %r222;
$L__BB13_18:
shl.b32 	%r95, %r216, 2;
add.s32 	%r97, %r96, %r95;
ld.shared.f32 	%f40, [%r97];
fma.rn.f32 	%f144, %f40, %f40, %f144;
add.s32 	%r216, %r216, %r16;
setp.lt.s32 	%p20, %r216, %r61;
@%p20 bra 	$L__BB13_18;
$L__BB13_19:
mov.b32 	%r98, %f144;
mov.u32 	%r99, 31;
mov.u32 	%r100, 16;
mov.u32 	%r101, -1;
shfl.sync.bfly.b32 	%r102|%p21, %r98, %r100, %r99, %r101;
mov.b32 	%f41, %r102;
add.f32 	%f42, %f144, %f41;
mov.b32 	%r103, %f42;
mov.u32 	%r104, 8;
shfl.sync.bfly.b32 	%r105|%p22, %r103, %r104, %r99, %r101;
mov.b32 	%f43, %r105;
add.f32 	%f44, %f42, %f43;
mov.b32 	%r106, %f44;
mov.u32 	%r107, 4;
shfl.sync.bfly.b32 	%r108|%p23, %r106, %r107, %r99, %r101;
mov.b32 	%f45, %r108;
add.f32 	%f46, %f44, %f45;
mov.b32 	%r109, %f46;
mov.u32 	%r110, 2;
shfl.sync.bfly.b32 	%r111|%p24, %r109, %r110, %r99, %r101;
mov.b32 	%f47, %r111;
add.f32 	%f48, %f46, %f47;
mov.b32 	%r112, %f48;
mov.u32 	%r113, 1;
shfl.sync.bfly.b32 	%r114|%p25, %r112, %r113, %r99, %r101;
mov.b32 	%f49, %r114;
add.f32 	%f4, %f48, %f49;
mov.u32 	%r19, %ntid.x;
bar.sync 	0;
setp.ne.s32 	%p26, %r14, 0;
")
    mut r = buf_str(b, "@%p26 bra 	$L__BB13_21;
st.shared.f32 	[%r13], %f4;
$L__BB13_21:
bar.sync 	0;
shr.u32 	%r115, %r19, 5;
setp.ge.u32 	%p27, %r14, %r115;
mov.f32 	%f145, 0f00000000;
@%p27 bra 	$L__BB13_23;
ld.shared.f32 	%f145, [%r15];
$L__BB13_23:
mov.b32 	%r116, %f145;
mov.u32 	%r117, 31;
mov.u32 	%r118, 16;
mov.u32 	%r119, -1;
shfl.sync.bfly.b32 	%r120|%p28, %r116, %r118, %r117, %r119;
mov.b32 	%f51, %r120;
add.f32 	%f52, %f145, %f51;
mov.b32 	%r121, %f52;
mov.u32 	%r122, 8;
shfl.sync.bfly.b32 	%r123|%p29, %r121, %r122, %r117, %r119;
mov.b32 	%f53, %r123;
add.f32 	%f54, %f52, %f53;
mov.b32 	%r124, %f54;
mov.u32 	%r125, 4;
shfl.sync.bfly.b32 	%r126|%p30, %r124, %r125, %r117, %r119;
mov.b32 	%f55, %r126;
add.f32 	%f56, %f54, %f55;
mov.b32 	%r127, %f56;
mov.u32 	%r128, 2;
shfl.sync.bfly.b32 	%r129|%p31, %r127, %r128, %r117, %r119;
mov.b32 	%f57, %r129;
add.f32 	%f58, %f56, %f57;
mov.b32 	%r130, %f58;
mov.u32 	%r131, 1;
shfl.sync.bfly.b32 	%r132|%p32, %r130, %r131, %r117, %r119;
mov.b32 	%f59, %r132;
add.f32 	%f7, %f58, %f59;
bar.sync 	0;
setp.ne.s32 	%p33, %r222, 0;
@%p33 bra 	$L__BB13_25;
cvt.f64.f32 	%fd2, %f7;
cvt.rn.f64.s32 	%fd3, %r61;
div.rn.f64 	%fd4, %fd2, %fd3;
add.f64 	%fd5, %fd4, %fd1;
sqrt.rn.f64 	%fd6, %fd5;
rcp.rn.f64 	%fd7, %fd6;
cvt.rn.f32.f64 	%f60, %fd7;
st.shared.f32 	[_ZZ7k_headsE4part], %f60;
$L__BB13_25:
bar.sync 	0;
ld.shared.f32 	%f8, [_ZZ7k_headsE4part];
@%p3 bra 	$L__BB13_31;
setp.eq.s64 	%p35, %rd6, 0;
@%p35 bra 	$L__BB13_29;
cvta.to.global.u64 	%rd14, %rd6;
mov.u32 	%r134, _ZZ7k_headsE2xs;
mov.u32 	%r217, %r222;
$L__BB13_28:
shl.b32 	%r133, %r217, 2;
add.s32 	%r135, %r134, %r133;
ld.shared.f32 	%f61, [%r135];
mul.rn.f32 	%f62, %f61, %f8;
mul.wide.s32 	%rd73, %r217, 4;
add.s64 	%rd74, %rd14, %rd73;
")
    mut r = buf_str(b, "ld.global.f32 	%f63, [%rd74];
mul.rn.f32 	%f64, %f62, %f63;
st.shared.f32 	[%r135], %f64;
add.s32 	%r217, %r217, %r19;
setp.lt.s32 	%p36, %r217, %r61;
@%p36 bra 	$L__BB13_28;
bra.uni 	$L__BB13_31;
$L__BB13_29:
mov.u32 	%r137, _ZZ7k_headsE2xs;
mov.u32 	%r218, %r222;
$L__BB13_30:
shl.b32 	%r136, %r218, 2;
add.s32 	%r138, %r137, %r136;
ld.shared.f32 	%f65, [%r138];
mul.rn.f32 	%f66, %f65, %f8;
st.shared.f32 	[%r138], %f66;
add.s32 	%r218, %r218, %r19;
setp.lt.s32 	%p37, %r218, %r61;
@%p37 bra 	$L__BB13_30;
$L__BB13_31:
bar.sync 	0;
$L__BB13_32:
mul.lo.s64 	%rd15, %rd5, %rd34;
setp.eq.s32 	%p38, %r62, 0;
@%p38 bra 	$L__BB13_44;
setp.ge.s32 	%p39, %r222, %r63;
@%p39 bra 	$L__BB13_38;
mov.u32 	%r25, %ntid.x;
shl.b32 	%r139, %r222, 3;
mov.u32 	%r140, _ZZ7k_headsE2xs;
add.s32 	%r26, %r140, %r139;
ld.shared.f32 	%f149, [%r26];
ld.shared.f32 	%f153, [%r26+4];
add.s32 	%r27, %r222, %r25;
setp.ge.s32 	%p40, %r27, %r63;
@%p40 bra 	$L__BB13_38;
shl.b32 	%r28, %r25, 3;
add.s32 	%r29, %r26, %r28;
ld.shared.f32 	%f148, [%r29];
ld.shared.f32 	%f152, [%r29+4];
add.s32 	%r30, %r27, %r25;
setp.ge.s32 	%p41, %r30, %r63;
@%p41 bra 	$L__BB13_38;
add.s32 	%r31, %r29, %r28;
ld.shared.f32 	%f147, [%r31];
ld.shared.f32 	%f151, [%r31+4];
add.s32 	%r141, %r30, %r25;
setp.ge.s32 	%p42, %r141, %r63;
@%p42 bra 	$L__BB13_38;
add.s32 	%r142, %r31, %r28;
ld.shared.f32 	%f146, [%r142];
ld.shared.f32 	%f150, [%r142+4];
$L__BB13_38:
bar.sync 	0;
@%p39 bra 	$L__BB13_43;
mov.u32 	%r32, %ntid.x;
cvt.s64.s32 	%rd75, %r222;
add.s64 	%rd76, %rd15, %rd75;
shl.b64 	%rd77, %rd76, 2;
add.s64 	%rd16, %rd4, %rd77;
ld.global.f32 	%f71, [%rd16];
mul.rn.f32 	%f72, %f149, %f71;
add.s64 	%rd17, %rd3, %rd77;
ld.global.f32 	%f73, [%rd17];
")
    mut r = buf_str(b, "mul.rn.f32 	%f74, %f153, %f73;
sub.rn.f32 	%f75, %f72, %f74;
mov.u32 	%r144, _ZZ7k_headsE2xs;
add.s32 	%r33, %r144, %r93;
st.shared.f32 	[%r33], %f75;
mul.rn.f32 	%f76, %f149, %f73;
mul.rn.f32 	%f77, %f153, %f71;
add.rn.f32 	%f78, %f76, %f77;
shl.b32 	%r145, %r63, 2;
add.s32 	%r34, %r33, %r145;
st.shared.f32 	[%r34], %f78;
add.s32 	%r35, %r222, %r32;
setp.ge.s32 	%p44, %r35, %r63;
@%p44 bra 	$L__BB13_43;
mul.wide.s32 	%rd18, %r32, 4;
add.s64 	%rd19, %rd16, %rd18;
ld.global.f32 	%f79, [%rd19];
mul.rn.f32 	%f80, %f148, %f79;
add.s64 	%rd20, %rd17, %rd18;
ld.global.f32 	%f81, [%rd20];
mul.rn.f32 	%f82, %f152, %f81;
sub.rn.f32 	%f83, %f80, %f82;
shl.b32 	%r36, %r32, 2;
add.s32 	%r37, %r33, %r36;
st.shared.f32 	[%r37], %f83;
mul.rn.f32 	%f84, %f148, %f81;
mul.rn.f32 	%f85, %f152, %f79;
add.rn.f32 	%f86, %f84, %f85;
add.s32 	%r38, %r34, %r36;
st.shared.f32 	[%r38], %f86;
add.s32 	%r39, %r35, %r32;
setp.ge.s32 	%p45, %r39, %r63;
@%p45 bra 	$L__BB13_43;
add.s64 	%rd21, %rd19, %rd18;
ld.global.f32 	%f87, [%rd21];
mul.rn.f32 	%f88, %f147, %f87;
add.s64 	%rd22, %rd20, %rd18;
ld.global.f32 	%f89, [%rd22];
mul.rn.f32 	%f90, %f151, %f89;
sub.rn.f32 	%f91, %f88, %f90;
add.s32 	%r40, %r37, %r36;
st.shared.f32 	[%r40], %f91;
mul.rn.f32 	%f92, %f147, %f89;
mul.rn.f32 	%f93, %f151, %f87;
add.rn.f32 	%f94, %f92, %f93;
add.s32 	%r41, %r38, %r36;
st.shared.f32 	[%r41], %f94;
add.s32 	%r146, %r39, %r32;
setp.ge.s32 	%p46, %r146, %r63;
@%p46 bra 	$L__BB13_43;
add.s64 	%rd78, %rd21, %rd18;
ld.global.f32 	%f95, [%rd78];
mul.rn.f32 	%f96, %f146, %f95;
add.s64 	%rd79, %rd22, %rd18;
ld.global.f32 	%f97, [%rd79];
mul.rn.f32 	%f98, %f150, %f97;
sub.rn.f32 	%f99, %f96, %f98;
add.s32 	%r147, %r40, %r36;
st.shared.f32 	[%r147], %f99;
mul.rn.f32 	%f100, %f146, %f97;
mul.rn.f32 	%f101, %f150, %f95;
add.rn.f32 	%f102, %f100, %f101;
add.s32 	%r148, %r41, %r36;
st.shared.f32 	[%r148], %f102;
")
    mut r = buf_str(b, "$L__BB13_43:
bar.sync 	0;
bra.uni 	$L__BB13_48;
$L__BB13_44:
setp.ge.s32 	%p47, %r222, %r63;
@%p47 bra 	$L__BB13_47;
mov.u32 	%r42, %ntid.x;
mov.u32 	%r150, _ZZ7k_headsE2xs;
shl.b32 	%r152, %r64, 2;
mov.u32 	%r219, %r222;
$L__BB13_46:
shl.b32 	%r149, %r219, 2;
add.s32 	%r151, %r150, %r149;
add.s32 	%r153, %r151, %r152;
cvt.s64.s32 	%rd80, %r219;
add.s64 	%rd81, %rd15, %rd80;
shl.b64 	%rd82, %rd81, 2;
add.s64 	%rd83, %rd4, %rd82;
ld.global.f32 	%f103, [%rd83];
ld.shared.f32 	%f104, [%r151];
mul.rn.f32 	%f105, %f104, %f103;
add.s64 	%rd84, %rd3, %rd82;
ld.global.f32 	%f106, [%rd84];
ld.shared.f32 	%f107, [%r153];
mul.rn.f32 	%f108, %f107, %f106;
sub.rn.f32 	%f109, %f105, %f108;
st.shared.f32 	[%r151], %f109;
mul.rn.f32 	%f110, %f104, %f106;
mul.rn.f32 	%f111, %f107, %f103;
add.rn.f32 	%f112, %f110, %f111;
st.shared.f32 	[%r153], %f112;
add.s32 	%r219, %r219, %r42;
setp.lt.s32 	%p48, %r219, %r63;
@%p48 bra 	$L__BB13_46;
$L__BB13_47:
bar.sync 	0;
$L__BB13_48:
@%p1 bra 	$L__BB13_68;
bra.uni 	$L__BB13_49;
$L__BB13_68:
mul.lo.s32 	%r208, %r1, %r61;
cvt.s64.s32 	%rd100, %r208;
mul.lo.s64 	%rd101, %rd5, %rd29;
add.s64 	%rd24, %rd101, %rd100;
@%p3 bra 	$L__BB13_71;
mov.u32 	%r56, %ntid.x;
cvta.to.global.u64 	%rd25, %rd28;
$L__BB13_70:
shl.b32 	%r209, %r222, 2;
mov.u32 	%r210, _ZZ7k_headsE2xs;
add.s32 	%r211, %r210, %r209;
ld.shared.f32 	%f142, [%r211];
cvt.s64.s32 	%rd102, %r222;
add.s64 	%rd103, %rd24, %rd102;
shl.b64 	%rd104, %rd103, 2;
add.s64 	%rd105, %rd25, %rd104;
st.global.f32 	[%rd105], %f142;
add.s32 	%r222, %r222, %r56;
setp.lt.s32 	%p73, %r222, %r61;
@%p73 bra 	$L__BB13_70;
bra.uni 	$L__BB13_71;
$L__BB13_49:
and.b32  	%r154, %r59, 4;
setp.eq.s32 	%p50, %r154, 0;
")
    mut r = buf_str(b, "@%p50 bra 	$L__BB13_62;
mov.f32 	%f155, 0f00000000;
setp.lt.s32 	%p51, %r222, %r61;
@%p51 bra 	$L__BB13_51;
bra.uni 	$L__BB13_53;
$L__BB13_51:
mov.u32 	%r45, %ntid.x;
mov.u32 	%r156, _ZZ7k_headsE2vs;
mov.u32 	%r220, %r222;
$L__BB13_52:
shl.b32 	%r155, %r220, 2;
add.s32 	%r157, %r156, %r155;
ld.shared.f32 	%f115, [%r157];
fma.rn.f32 	%f155, %f115, %f115, %f155;
add.s32 	%r220, %r220, %r45;
setp.lt.s32 	%p52, %r220, %r61;
@%p52 bra 	$L__BB13_52;
$L__BB13_53:
mov.b32 	%r158, %f155;
mov.u32 	%r159, 31;
mov.u32 	%r160, 16;
mov.u32 	%r161, -1;
shfl.sync.bfly.b32 	%r162|%p53, %r158, %r160, %r159, %r161;
mov.b32 	%f116, %r162;
add.f32 	%f117, %f155, %f116;
mov.b32 	%r163, %f117;
mov.u32 	%r164, 8;
shfl.sync.bfly.b32 	%r165|%p54, %r163, %r164, %r159, %r161;
mov.b32 	%f118, %r165;
add.f32 	%f119, %f117, %f118;
mov.b32 	%r166, %f119;
mov.u32 	%r167, 4;
shfl.sync.bfly.b32 	%r168|%p55, %r166, %r167, %r159, %r161;
mov.b32 	%f120, %r168;
add.f32 	%f121, %f119, %f120;
mov.b32 	%r169, %f121;
mov.u32 	%r170, 2;
shfl.sync.bfly.b32 	%r171|%p56, %r169, %r170, %r159, %r161;
mov.b32 	%f122, %r171;
add.f32 	%f123, %f121, %f122;
mov.b32 	%r172, %f123;
mov.u32 	%r173, 1;
shfl.sync.bfly.b32 	%r174|%p57, %r172, %r173, %r159, %r161;
mov.b32 	%f124, %r174;
add.f32 	%f28, %f123, %f124;
mov.u32 	%r48, %ntid.x;
bar.sync 	0;
setp.ne.s32 	%p58, %r14, 0;
@%p58 bra 	$L__BB13_55;
st.shared.f32 	[%r13], %f28;
$L__BB13_55:
bar.sync 	0;
shr.u32 	%r175, %r48, 5;
setp.ge.u32 	%p59, %r14, %r175;
mov.f32 	%f156, 0f00000000;
@%p59 bra 	$L__BB13_57;
ld.shared.f32 	%f156, [%r15];
$L__BB13_57:
mov.b32 	%r176, %f156;
mov.u32 	%r177, 31;
mov.u32 	%r178, 16;
mov.u32 	%r179, -1;
shfl.sync.bfly.b32 	%r180|%p60, %r176, %r178, %r177, %r179;
mov.b32 	%f126, %r180;
")
    mut r = buf_str(b, "add.f32 	%f127, %f156, %f126;
mov.b32 	%r181, %f127;
mov.u32 	%r182, 8;
shfl.sync.bfly.b32 	%r183|%p61, %r181, %r182, %r177, %r179;
mov.b32 	%f128, %r183;
add.f32 	%f129, %f127, %f128;
mov.b32 	%r184, %f129;
mov.u32 	%r185, 4;
shfl.sync.bfly.b32 	%r186|%p62, %r184, %r185, %r177, %r179;
mov.b32 	%f130, %r186;
add.f32 	%f131, %f129, %f130;
mov.b32 	%r187, %f131;
mov.u32 	%r188, 2;
shfl.sync.bfly.b32 	%r189|%p63, %r187, %r188, %r177, %r179;
mov.b32 	%f132, %r189;
add.f32 	%f133, %f131, %f132;
mov.b32 	%r190, %f133;
mov.u32 	%r191, 1;
shfl.sync.bfly.b32 	%r192|%p64, %r190, %r191, %r177, %r179;
mov.b32 	%f134, %r192;
add.f32 	%f31, %f133, %f134;
bar.sync 	0;
setp.ne.s32 	%p65, %r222, 0;
@%p65 bra 	$L__BB13_59;
cvt.f64.f32 	%fd8, %f31;
cvt.rn.f64.s32 	%fd9, %r61;
div.rn.f64 	%fd10, %fd8, %fd9;
add.f64 	%fd11, %fd10, %fd1;
sqrt.rn.f64 	%fd12, %fd11;
rcp.rn.f64 	%fd13, %fd12;
cvt.rn.f32.f64 	%f135, %fd13;
st.shared.f32 	[_ZZ7k_headsE4part], %f135;
$L__BB13_59:
bar.sync 	0;
@%p3 bra 	$L__BB13_62;
ld.shared.f32 	%f32, [_ZZ7k_headsE4part];
mov.u32 	%r194, _ZZ7k_headsE2vs;
mov.u32 	%r221, %r222;
$L__BB13_61:
shl.b32 	%r193, %r221, 2;
add.s32 	%r195, %r194, %r193;
ld.shared.f32 	%f136, [%r195];
mul.rn.f32 	%f137, %f136, %f32;
st.shared.f32 	[%r195], %f137;
add.s32 	%r221, %r221, %r48;
setp.lt.s32 	%p67, %r221, %r61;
@%p67 bra 	$L__BB13_61;
$L__BB13_62:
sub.s32 	%r196, %r1, %r60;
cvt.s64.s32 	%rd85, %r196;
mul.lo.s64 	%rd86, %rd85, %rd35;
add.s64 	%rd87, %rd5, %rd36;
add.s64 	%rd88, %rd87, %rd86;
cvt.s64.s32 	%rd89, %r61;
mul.lo.s64 	%rd23, %rd88, %rd89;
@%p3 bra 	$L__BB13_71;
and.b32  	%r197, %r59, 8;
setp.eq.s32 	%p69, %r197, 0;
mov.u32 	%r51, %ntid.x;
@%p69 bra 	$L__BB13_66;
bra.uni 	$L__BB13_64;
$L__BB13_66:
mov.u32 	%r204, _ZZ7k_headsE2xs;
mov.u32 	%r206, _ZZ7k_headsE2vs;
")
    mut r = buf_str(b, "$L__BB13_67:
shl.b32 	%r203, %r222, 2;
add.s32 	%r205, %r204, %r203;
ld.shared.f32 	%f140, [%r205];
{  cvt.rn.bf16.f32 %rs1, %f140;}
cvt.s64.s32 	%rd95, %r222;
add.s64 	%rd96, %rd23, %rd95;
shl.b64 	%rd97, %rd96, 1;
add.s64 	%rd98, %rd2, %rd97;
st.global.u16 	[%rd98], %rs1;
add.s32 	%r207, %r206, %r203;
ld.shared.f32 	%f141, [%r207];
{  cvt.rn.bf16.f32 %rs2, %f141;}
add.s64 	%rd99, %rd1, %rd97;
st.global.u16 	[%rd99], %rs2;
add.s32 	%r222, %r222, %r51;
setp.lt.s32 	%p71, %r222, %r61;
@%p71 bra 	$L__BB13_67;
bra.uni 	$L__BB13_71;
$L__BB13_64:
mov.u32 	%r199, _ZZ7k_headsE2xs;
mov.u32 	%r201, _ZZ7k_headsE2vs;
$L__BB13_65:
shl.b32 	%r198, %r222, 2;
add.s32 	%r200, %r199, %r198;
ld.shared.f32 	%f138, [%r200];
cvt.s64.s32 	%rd90, %r222;
add.s64 	%rd91, %rd23, %rd90;
shl.b64 	%rd92, %rd91, 2;
add.s64 	%rd93, %rd2, %rd92;
st.global.f32 	[%rd93], %f138;
add.s32 	%r202, %r201, %r198;
ld.shared.f32 	%f139, [%r202];
add.s64 	%rd94, %rd1, %rd92;
st.global.f32 	[%rd94], %f139;
add.s32 	%r222, %r222, %r51;
setp.lt.s32 	%p70, %r222, %r61;
@%p70 bra 	$L__BB13_65;
$L__BB13_71:
ret;
}
.visible .entry k_att_part(
.param .u64 k_att_part_param_0,
.param .u64 k_att_part_param_1,
.param .u64 k_att_part_param_2,
.param .u64 k_att_part_param_3,
.param .u64 k_att_part_param_4,
.param .u32 k_att_part_param_5,
.param .u64 k_att_part_param_6,
.param .u64 k_att_part_param_7,
.param .u32 k_att_part_param_8,
.param .u32 k_att_part_param_9,
.param .u32 k_att_part_param_10,
.param .u64 k_att_part_param_11,
.param .u32 k_att_part_param_12,
.param .u32 k_att_part_param_13,
.param .f32 k_att_part_param_14,
.param .u32 k_att_part_param_15
)
{
.reg .pred 	%p<98>;
.reg .b16 	%rs<15>;
.reg .f32 	%f<281>;
.reg .b32 	%r<314>;
")
    mut r = buf_str(b, ".reg .b64 	%rd<185>;
.shared .align 4 .b8 _ZZ10k_att_partE2qs[4096];
.shared .align 4 .b8 _ZZ10k_att_partE2sc[1024];
.shared .align 4 .b8 _ZZ10k_att_partE3red[128];
ld.param.u64 	%rd54, [k_att_part_param_0];
ld.param.u64 	%rd50, [k_att_part_param_1];
ld.param.u64 	%rd51, [k_att_part_param_2];
ld.param.u64 	%rd55, [k_att_part_param_3];
ld.param.u64 	%rd56, [k_att_part_param_4];
ld.param.u32 	%r79, [k_att_part_param_5];
ld.param.u64 	%rd52, [k_att_part_param_6];
ld.param.u64 	%rd53, [k_att_part_param_7];
ld.param.u32 	%r80, [k_att_part_param_8];
ld.param.u32 	%r81, [k_att_part_param_9];
ld.param.u32 	%r82, [k_att_part_param_10];
ld.param.u64 	%rd57, [k_att_part_param_11];
ld.param.u32 	%r83, [k_att_part_param_12];
ld.param.s32 	%rd58, [k_att_part_param_13];
ld.param.f32 	%f60, [k_att_part_param_14];
ld.param.s32 	%rd59, [k_att_part_param_15];
cvta.to.global.u64 	%rd1, %rd55;
cvta.to.global.u64 	%rd2, %rd56;
mov.u32 	%r84, %ctaid.z;
add.s32 	%r85, %r84, %r83;
cvt.u64.u32 	%rd3, %r85;
add.s64 	%rd60, %rd3, %rd57;
setp.ge.s64 	%p1, %rd60, %rd58;
setp.gt.s64 	%p2, %rd58, 0;
and.pred  	%p3, %p2, %p1;
mov.u64 	%rd61, 1;
sub.s64 	%rd62, %rd61, %rd58;
add.s64 	%rd63, %rd62, %rd60;
selp.b64 	%rd64, %rd63, 0, %p3;
shr.s64 	%rd65, %rd64, 63;
shr.u64 	%rd66, %rd65, 56;
add.s64 	%rd67, %rd64, %rd66;
shr.u64 	%rd68, %rd67, 8;
mov.u32 	%r86, %ctaid.x;
cvt.u64.u32 	%rd69, %r86;
add.s64 	%rd70, %rd68, %rd69;
cvt.u64.u32 	%rd71, %r84;
cvt.s64.s32 	%rd72, %r80;
mul.lo.s64 	%rd73, %rd72, %rd71;
mov.u32 	%r1, %ctaid.y;
cvt.s64.s32 	%rd74, %r1;
add.s64 	%rd75, %rd73, %rd74;
mul.lo.s64 	%rd76, %rd75, %rd59;
add.s64 	%rd77, %rd76, %rd69;
add.s32 	%r87, %r82, 2;
cvt.s64.s32 	%rd78, %r87;
mul.lo.s64 	%rd79, %rd77, %rd78;
cvta.to.global.u64 	%rd80, %rd54;
shl.b64 	%rd81, %rd79, 2;
add.s64 	%rd4, %rd80, %rd81;
shl.b64 	%rd82, %rd70, 8;
or.b64  	%rd83, %rd82, 255;
max.s64 	%rd5, %rd82, %rd64;
min.s64 	%rd6, %rd83, %rd60;
setp.lt.s64 	%p4, %rd6, %rd5;
@%p4 bra 	$L__BB14_87;
bra.uni 	$L__BB14_1;
$L__BB14_87:
mov.u32 	%r284, %tid.x;
setp.ne.s32 	%p97, %r284, 0;
")
    mut r = buf_str(b, "@%p97 bra 	$L__BB14_89;
mov.u32 	%r285, -8388608;
st.global.u32 	[%rd4], %r285;
mov.u32 	%r286, 0;
st.global.u32 	[%rd4+4], %r286;
bra.uni 	$L__BB14_89;
$L__BB14_1:
sub.s64 	%rd84, %rd6, %rd5;
cvt.u32.u64 	%r2, %rd84;
add.s32 	%r3, %r2, 1;
mul.lo.s32 	%r88, %r1, %r82;
cvt.s64.s32 	%rd85, %r88;
mul.lo.s64 	%rd86, %rd3, %rd51;
add.s64 	%rd7, %rd86, %rd85;
mov.u32 	%r4, %tid.x;
setp.lt.s32 	%p5, %r4, %r82;
@%p5 bra 	$L__BB14_2;
bra.uni 	$L__BB14_4;
$L__BB14_2:
mov.u32 	%r5, %ntid.x;
cvta.to.global.u64 	%rd8, %rd50;
mov.u32 	%r287, %r4;
$L__BB14_3:
cvt.s64.s32 	%rd87, %r287;
add.s64 	%rd88, %rd7, %rd87;
shl.b64 	%rd89, %rd88, 2;
add.s64 	%rd90, %rd8, %rd89;
ld.global.f32 	%f61, [%rd90];
shl.b32 	%r89, %r287, 2;
mov.u32 	%r90, _ZZ10k_att_partE2qs;
add.s32 	%r91, %r90, %r89;
st.shared.f32 	[%r91], %f61;
add.s32 	%r287, %r287, %r5;
setp.lt.s32 	%p6, %r287, %r82;
@%p6 bra 	$L__BB14_3;
$L__BB14_4:
mov.u32 	%r8, %ntid.x;
bar.sync 	0;
and.b32  	%r9, %r4, 31;
shr.u32 	%r10, %r8, 5;
div.s32 	%r92, %r80, %r81;
div.s32 	%r93, %r1, %r92;
cvt.s64.s32 	%rd91, %r93;
mul.lo.s64 	%rd9, %rd91, %rd52;
sub.s64 	%rd92, %rd5, %rd53;
add.s64 	%rd10, %rd9, %rd92;
shr.u32 	%r11, %r4, 5;
setp.ge.s32 	%p7, %r11, %r3;
@%p7 bra 	$L__BB14_45;
setp.eq.s32 	%p8, %r79, 0;
cvt.s64.s32 	%rd11, %r82;
not.b32 	%r94, %r9;
add.s32 	%r12, %r94, %r82;
shr.u32 	%r95, %r12, 5;
add.s32 	%r96, %r95, 1;
and.b32  	%r13, %r96, 3;
shl.b32 	%r97, %r9, 2;
mov.u32 	%r98, _ZZ10k_att_partE2qs;
add.s32 	%r14, %r98, %r97;
cvt.u64.u32 	%rd12, %r9;
or.b32  	%r15, %r9, 32;
or.b32  	%r16, %r9, 64;
or.b32  	%r17, %r9, 96;
@%p8 bra 	$L__BB14_31;
")
    mut r = buf_str(b, "setp.neu.f32 	%p9, %f60, 0f3F800000;
@%p9 bra 	$L__BB14_19;
bra.uni 	$L__BB14_7;
$L__BB14_19:
add.s64 	%rd21, %rd1, 256;
shl.b64 	%rd22, %rd11, 2;
add.s64 	%rd102, %rd5, %rd9;
sub.s64 	%rd23, %rd102, %rd53;
mov.u32 	%r292, %r11;
$L__BB14_20:
cvt.s64.s32 	%rd24, %r292;
setp.ge.s32 	%p23, %r9, %r82;
mov.f32 	%f261, 0f00000000;
@%p23 bra 	$L__BB14_28;
setp.eq.s32 	%p24, %r13, 0;
mov.f32 	%f261, 0f00000000;
mov.u32 	%r293, %r9;
@%p24 bra 	$L__BB14_25;
setp.eq.s32 	%p25, %r13, 1;
add.s64 	%rd103, %rd10, %rd24;
mul.lo.s64 	%rd104, %rd103, %rd11;
add.s64 	%rd105, %rd104, %rd12;
shl.b64 	%rd106, %rd105, 2;
add.s64 	%rd25, %rd1, %rd106;
ld.global.f32 	%f95, [%rd25];
ld.shared.f32 	%f96, [%r14];
mov.f32 	%f97, 0f00000000;
fma.rn.f32 	%f261, %f96, %f95, %f97;
mov.u32 	%r293, %r15;
@%p25 bra 	$L__BB14_25;
setp.eq.s32 	%p26, %r13, 2;
ld.global.f32 	%f98, [%rd25+128];
ld.shared.f32 	%f99, [%r14+128];
fma.rn.f32 	%f261, %f99, %f98, %f261;
mov.u32 	%r293, %r16;
@%p26 bra 	$L__BB14_25;
ld.global.f32 	%f100, [%rd25+256];
ld.shared.f32 	%f101, [%r14+256];
fma.rn.f32 	%f261, %f101, %f100, %f261;
mov.u32 	%r293, %r17;
$L__BB14_25:
setp.lt.u32 	%p27, %r12, 96;
@%p27 bra 	$L__BB14_28;
shl.b32 	%r124, %r293, 2;
add.s32 	%r126, %r98, %r124;
add.s32 	%r294, %r126, 256;
add.s64 	%rd107, %rd23, %rd24;
mul.lo.s64 	%rd108, %rd22, %rd107;
mul.wide.u32 	%rd109, %r293, 4;
add.s64 	%rd110, %rd108, %rd109;
add.s64 	%rd181, %rd21, %rd110;
$L__BB14_27:
ld.global.f32 	%f102, [%rd181+-256];
ld.shared.f32 	%f103, [%r294+-256];
fma.rn.f32 	%f104, %f103, %f102, %f261;
ld.global.f32 	%f105, [%rd181+-128];
ld.shared.f32 	%f106, [%r294+-128];
fma.rn.f32 	%f107, %f106, %f105, %f104;
ld.global.f32 	%f108, [%rd181];
ld.shared.f32 	%f109, [%r294];
fma.rn.f32 	%f110, %f109, %f108, %f107;
ld.global.f32 	%f111, [%rd181+128];
ld.shared.f32 	%f112, [%r294+128];
fma.rn.f32 	%f261, %f112, %f111, %f110;
")
    mut r = buf_str(b, "add.s32 	%r294, %r294, 512;
add.s64 	%rd181, %rd181, 512;
add.s32 	%r293, %r293, 128;
setp.lt.s32 	%p28, %r293, %r82;
@%p28 bra 	$L__BB14_27;
$L__BB14_28:
mov.b32 	%r127, %f261;
mov.u32 	%r128, 31;
mov.u32 	%r129, 16;
mov.u32 	%r130, -1;
shfl.sync.bfly.b32 	%r131|%p29, %r127, %r129, %r128, %r130;
mov.b32 	%f113, %r131;
add.f32 	%f114, %f261, %f113;
mov.b32 	%r132, %f114;
mov.u32 	%r133, 8;
shfl.sync.bfly.b32 	%r134|%p30, %r132, %r133, %r128, %r130;
mov.b32 	%f115, %r134;
add.f32 	%f116, %f114, %f115;
mov.b32 	%r135, %f116;
mov.u32 	%r136, 4;
shfl.sync.bfly.b32 	%r137|%p31, %r135, %r136, %r128, %r130;
mov.b32 	%f117, %r137;
add.f32 	%f118, %f116, %f117;
mov.b32 	%r138, %f118;
mov.u32 	%r139, 2;
shfl.sync.bfly.b32 	%r140|%p32, %r138, %r139, %r128, %r130;
mov.b32 	%f119, %r140;
add.f32 	%f120, %f118, %f119;
mov.b32 	%r141, %f120;
mov.u32 	%r142, 1;
shfl.sync.bfly.b32 	%r143|%p33, %r141, %r142, %r128, %r130;
mov.b32 	%f121, %r143;
add.f32 	%f18, %f120, %f121;
setp.ne.s32 	%p34, %r9, 0;
@%p34 bra 	$L__BB14_30;
cvt.u32.u64 	%r144, %rd24;
shl.b32 	%r145, %r144, 2;
mov.u32 	%r146, _ZZ10k_att_partE2sc;
add.s32 	%r147, %r146, %r145;
mul.rn.f32 	%f122, %f18, %f60;
st.shared.f32 	[%r147], %f122;
$L__BB14_30:
cvt.u32.u64 	%r148, %rd24;
add.s32 	%r292, %r148, %r10;
setp.lt.s32 	%p35, %r292, %r3;
@%p35 bra 	$L__BB14_20;
bra.uni 	$L__BB14_45;
$L__BB14_31:
add.s64 	%rd29, %rd1, 128;
shl.b64 	%rd30, %rd11, 1;
add.s64 	%rd111, %rd5, %rd9;
sub.s64 	%rd31, %rd111, %rd53;
mov.u32 	%r296, %r11;
$L__BB14_32:
cvt.s64.s32 	%rd32, %r296;
setp.ge.s32 	%p36, %r9, %r82;
mov.f32 	%f265, 0f00000000;
@%p36 bra 	$L__BB14_40;
setp.eq.s32 	%p37, %r13, 0;
mov.f32 	%f265, 0f00000000;
mov.u32 	%r297, %r9;
@%p37 bra 	$L__BB14_37;
setp.eq.s32 	%p38, %r13, 1;
ld.shared.f32 	%f127, [%r14];
")
    mut r = buf_str(b, "add.s64 	%rd112, %rd10, %rd32;
mul.lo.s64 	%rd113, %rd112, %rd11;
add.s64 	%rd114, %rd113, %rd12;
shl.b64 	%rd115, %rd114, 1;
add.s64 	%rd33, %rd1, %rd115;
ld.global.u16 	%rs1, [%rd33];
{ mov.b32 %f126, {0,%rs1};}
mov.f32 	%f128, 0f00000000;
fma.rn.f32 	%f265, %f127, %f126, %f128;
mov.u32 	%r297, %r15;
@%p38 bra 	$L__BB14_37;
setp.eq.s32 	%p39, %r13, 2;
ld.shared.f32 	%f130, [%r14+128];
ld.global.u16 	%rs2, [%rd33+64];
{ mov.b32 %f129, {0,%rs2};}
fma.rn.f32 	%f265, %f130, %f129, %f265;
mov.u32 	%r297, %r16;
@%p39 bra 	$L__BB14_37;
ld.shared.f32 	%f132, [%r14+256];
ld.global.u16 	%rs3, [%rd33+128];
{ mov.b32 %f131, {0,%rs3};}
fma.rn.f32 	%f265, %f132, %f131, %f265;
mov.u32 	%r297, %r17;
$L__BB14_37:
setp.lt.u32 	%p40, %r12, 96;
@%p40 bra 	$L__BB14_40;
shl.b32 	%r149, %r297, 2;
add.s32 	%r151, %r98, %r149;
add.s32 	%r298, %r151, 256;
add.s64 	%rd116, %rd31, %rd32;
mul.lo.s64 	%rd117, %rd30, %rd116;
mul.wide.u32 	%rd118, %r297, 2;
add.s64 	%rd119, %rd117, %rd118;
add.s64 	%rd182, %rd29, %rd119;
$L__BB14_39:
ld.shared.f32 	%f137, [%r298+-256];
ld.global.u16 	%rs4, [%rd182+-128];
{ mov.b32 %f133, {0,%rs4};}
fma.rn.f32 	%f138, %f137, %f133, %f265;
ld.shared.f32 	%f139, [%r298+-128];
ld.global.u16 	%rs5, [%rd182+-64];
{ mov.b32 %f134, {0,%rs5};}
fma.rn.f32 	%f140, %f139, %f134, %f138;
ld.shared.f32 	%f141, [%r298];
ld.global.u16 	%rs6, [%rd182];
{ mov.b32 %f135, {0,%rs6};}
fma.rn.f32 	%f142, %f141, %f135, %f140;
ld.shared.f32 	%f143, [%r298+128];
ld.global.u16 	%rs7, [%rd182+64];
{ mov.b32 %f136, {0,%rs7};}
fma.rn.f32 	%f265, %f143, %f136, %f142;
add.s32 	%r298, %r298, 512;
add.s64 	%rd182, %rd182, 256;
add.s32 	%r297, %r297, 128;
setp.lt.s32 	%p41, %r297, %r82;
@%p41 bra 	$L__BB14_39;
$L__BB14_40:
mov.b32 	%r152, %f265;
mov.u32 	%r153, 31;
mov.u32 	%r154, 16;
mov.u32 	%r155, -1;
shfl.sync.bfly.b32 	%r156|%p42, %r152, %r154, %r153, %r155;
mov.b32 	%f144, %r156;
add.f32 	%f145, %f265, %f144;
")
    mut r = buf_str(b, "mov.b32 	%r157, %f145;
mov.u32 	%r158, 8;
shfl.sync.bfly.b32 	%r159|%p43, %r157, %r158, %r153, %r155;
mov.b32 	%f146, %r159;
add.f32 	%f147, %f145, %f146;
mov.b32 	%r160, %f147;
mov.u32 	%r161, 4;
shfl.sync.bfly.b32 	%r162|%p44, %r160, %r161, %r153, %r155;
mov.b32 	%f148, %r162;
add.f32 	%f149, %f147, %f148;
mov.b32 	%r163, %f149;
mov.u32 	%r164, 2;
shfl.sync.bfly.b32 	%r165|%p45, %r163, %r164, %r153, %r155;
mov.b32 	%f150, %r165;
add.f32 	%f151, %f149, %f150;
mov.b32 	%r166, %f151;
mov.u32 	%r167, 1;
shfl.sync.bfly.b32 	%r168|%p46, %r166, %r167, %r153, %r155;
mov.b32 	%f152, %r168;
add.f32 	%f266, %f151, %f152;
setp.ne.s32 	%p47, %r9, 0;
@%p47 bra 	$L__BB14_44;
setp.eq.f32 	%p48, %f60, 0f3F800000;
@%p48 bra 	$L__BB14_43;
mul.rn.f32 	%f266, %f266, %f60;
$L__BB14_43:
cvt.u32.u64 	%r169, %rd32;
shl.b32 	%r170, %r169, 2;
mov.u32 	%r171, _ZZ10k_att_partE2sc;
add.s32 	%r172, %r171, %r170;
st.shared.f32 	[%r172], %f266;
$L__BB14_44:
cvt.u32.u64 	%r173, %rd32;
add.s32 	%r296, %r173, %r10;
setp.lt.s32 	%p49, %r296, %r3;
@%p49 bra 	$L__BB14_32;
bra.uni 	$L__BB14_45;
$L__BB14_7:
add.s64 	%rd13, %rd1, 256;
shl.b64 	%rd14, %rd11, 2;
add.s64 	%rd93, %rd5, %rd9;
sub.s64 	%rd15, %rd93, %rd53;
mov.u32 	%r288, %r11;
$L__BB14_8:
cvt.s64.s32 	%rd16, %r288;
setp.ge.s32 	%p10, %r9, %r82;
mov.f32 	%f257, 0f00000000;
@%p10 bra 	$L__BB14_16;
setp.eq.s32 	%p11, %r13, 0;
mov.f32 	%f257, 0f00000000;
mov.u32 	%r289, %r9;
@%p11 bra 	$L__BB14_13;
setp.eq.s32 	%p12, %r13, 1;
add.s64 	%rd94, %rd10, %rd16;
mul.lo.s64 	%rd95, %rd94, %rd11;
add.s64 	%rd96, %rd95, %rd12;
shl.b64 	%rd97, %rd96, 2;
add.s64 	%rd17, %rd1, %rd97;
ld.global.f32 	%f65, [%rd17];
ld.shared.f32 	%f66, [%r14];
mov.f32 	%f67, 0f00000000;
fma.rn.f32 	%f257, %f66, %f65, %f67;
mov.u32 	%r289, %r15;
@%p12 bra 	$L__BB14_13;
")
    mut r = buf_str(b, "setp.eq.s32 	%p13, %r13, 2;
ld.global.f32 	%f68, [%rd17+128];
ld.shared.f32 	%f69, [%r14+128];
fma.rn.f32 	%f257, %f69, %f68, %f257;
mov.u32 	%r289, %r16;
@%p13 bra 	$L__BB14_13;
ld.global.f32 	%f70, [%rd17+256];
ld.shared.f32 	%f71, [%r14+256];
fma.rn.f32 	%f257, %f71, %f70, %f257;
mov.u32 	%r289, %r17;
$L__BB14_13:
setp.lt.u32 	%p14, %r12, 96;
@%p14 bra 	$L__BB14_16;
shl.b32 	%r99, %r289, 2;
add.s32 	%r101, %r98, %r99;
add.s32 	%r290, %r101, 256;
add.s64 	%rd98, %rd15, %rd16;
mul.lo.s64 	%rd99, %rd14, %rd98;
mul.wide.u32 	%rd100, %r289, 4;
add.s64 	%rd101, %rd99, %rd100;
add.s64 	%rd180, %rd13, %rd101;
$L__BB14_15:
ld.global.f32 	%f72, [%rd180+-256];
ld.shared.f32 	%f73, [%r290+-256];
fma.rn.f32 	%f74, %f73, %f72, %f257;
ld.global.f32 	%f75, [%rd180+-128];
ld.shared.f32 	%f76, [%r290+-128];
fma.rn.f32 	%f77, %f76, %f75, %f74;
ld.global.f32 	%f78, [%rd180];
ld.shared.f32 	%f79, [%r290];
fma.rn.f32 	%f80, %f79, %f78, %f77;
ld.global.f32 	%f81, [%rd180+128];
ld.shared.f32 	%f82, [%r290+128];
fma.rn.f32 	%f257, %f82, %f81, %f80;
add.s32 	%r290, %r290, 512;
add.s64 	%rd180, %rd180, 512;
add.s32 	%r289, %r289, 128;
setp.lt.s32 	%p15, %r289, %r82;
@%p15 bra 	$L__BB14_15;
$L__BB14_16:
mov.b32 	%r102, %f257;
mov.u32 	%r103, 31;
mov.u32 	%r104, 16;
mov.u32 	%r105, -1;
shfl.sync.bfly.b32 	%r106|%p16, %r102, %r104, %r103, %r105;
mov.b32 	%f83, %r106;
add.f32 	%f84, %f257, %f83;
mov.b32 	%r107, %f84;
mov.u32 	%r108, 8;
shfl.sync.bfly.b32 	%r109|%p17, %r107, %r108, %r103, %r105;
mov.b32 	%f85, %r109;
add.f32 	%f86, %f84, %f85;
mov.b32 	%r110, %f86;
mov.u32 	%r111, 4;
shfl.sync.bfly.b32 	%r112|%p18, %r110, %r111, %r103, %r105;
mov.b32 	%f87, %r112;
add.f32 	%f88, %f86, %f87;
mov.b32 	%r113, %f88;
mov.u32 	%r114, 2;
shfl.sync.bfly.b32 	%r115|%p19, %r113, %r114, %r103, %r105;
mov.b32 	%f89, %r115;
add.f32 	%f90, %f88, %f89;
mov.b32 	%r116, %f90;
mov.u32 	%r117, 1;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r118|%p20, %r116, %r117, %r103, %r105;
mov.b32 	%f91, %r118;
add.f32 	%f9, %f90, %f91;
setp.ne.s32 	%p21, %r9, 0;
@%p21 bra 	$L__BB14_18;
cvt.u32.u64 	%r119, %rd16;
shl.b32 	%r120, %r119, 2;
mov.u32 	%r121, _ZZ10k_att_partE2sc;
add.s32 	%r122, %r121, %r120;
st.shared.f32 	[%r122], %f9;
$L__BB14_18:
cvt.u32.u64 	%r123, %rd16;
add.s32 	%r288, %r123, %r10;
setp.lt.s32 	%p22, %r288, %r3;
@%p22 bra 	$L__BB14_8;
$L__BB14_45:
bar.sync 	0;
setp.ge.s32 	%p50, %r4, %r3;
mov.f32 	%f268, 0fFF800000;
@%p50 bra 	$L__BB14_48;
mov.f32 	%f268, 0fFF800000;
mov.u32 	%r175, _ZZ10k_att_partE2sc;
mov.u32 	%r300, %r4;
$L__BB14_47:
shl.b32 	%r174, %r300, 2;
add.s32 	%r176, %r175, %r174;
ld.shared.f32 	%f155, [%r176];
max.f32 	%f268, %f268, %f155;
add.s32 	%r300, %r300, %r8;
setp.lt.s32 	%p51, %r300, %r3;
@%p51 bra 	$L__BB14_47;
$L__BB14_48:
mov.b32 	%r177, %f268;
mov.u32 	%r178, 31;
mov.u32 	%r179, 16;
mov.u32 	%r180, -1;
shfl.sync.bfly.b32 	%r181|%p52, %r177, %r179, %r178, %r180;
mov.b32 	%f156, %r181;
max.f32 	%f157, %f268, %f156;
mov.b32 	%r182, %f157;
mov.u32 	%r183, 8;
shfl.sync.bfly.b32 	%r184|%p53, %r182, %r183, %r178, %r180;
mov.b32 	%f158, %r184;
max.f32 	%f159, %f157, %f158;
mov.b32 	%r185, %f159;
mov.u32 	%r186, 4;
shfl.sync.bfly.b32 	%r187|%p54, %r185, %r186, %r178, %r180;
mov.b32 	%f160, %r187;
max.f32 	%f161, %f159, %f160;
mov.b32 	%r188, %f161;
mov.u32 	%r189, 2;
shfl.sync.bfly.b32 	%r190|%p55, %r188, %r189, %r178, %r180;
mov.b32 	%f162, %r190;
max.f32 	%f163, %f161, %f162;
mov.b32 	%r191, %f163;
mov.u32 	%r192, 1;
shfl.sync.bfly.b32 	%r193|%p56, %r191, %r192, %r178, %r180;
mov.b32 	%f164, %r193;
max.f32 	%f33, %f163, %f164;
bar.sync 	0;
shl.b32 	%r194, %r11, 2;
mov.u32 	%r195, _ZZ10k_att_partE3red;
add.s32 	%r47, %r195, %r194;
setp.ne.s32 	%p57, %r9, 0;
")
    mut r = buf_str(b, "@%p57 bra 	$L__BB14_50;
st.shared.f32 	[%r47], %f33;
$L__BB14_50:
bar.sync 	0;
shl.b32 	%r196, %r9, 2;
add.s32 	%r48, %r195, %r196;
setp.ge.u32 	%p58, %r9, %r10;
mov.f32 	%f269, 0fFF800000;
@%p58 bra 	$L__BB14_52;
ld.shared.f32 	%f269, [%r48];
$L__BB14_52:
mov.b32 	%r198, %f269;
mov.u32 	%r199, 31;
mov.u32 	%r200, 16;
mov.u32 	%r201, -1;
shfl.sync.bfly.b32 	%r202|%p59, %r198, %r200, %r199, %r201;
mov.b32 	%f167, %r202;
max.f32 	%f168, %f269, %f167;
mov.b32 	%r203, %f168;
mov.u32 	%r204, 8;
shfl.sync.bfly.b32 	%r205|%p60, %r203, %r204, %r199, %r201;
mov.b32 	%f169, %r205;
max.f32 	%f170, %f168, %f169;
mov.b32 	%r206, %f170;
mov.u32 	%r207, 4;
shfl.sync.bfly.b32 	%r208|%p61, %r206, %r207, %r199, %r201;
mov.b32 	%f171, %r208;
max.f32 	%f172, %f170, %f171;
mov.b32 	%r209, %f172;
mov.u32 	%r210, 2;
shfl.sync.bfly.b32 	%r211|%p62, %r209, %r210, %r199, %r201;
mov.b32 	%f173, %r211;
max.f32 	%f174, %f172, %f173;
mov.b32 	%r212, %f174;
mov.u32 	%r213, 1;
shfl.sync.bfly.b32 	%r214|%p63, %r212, %r213, %r199, %r201;
mov.b32 	%f175, %r214;
max.f32 	%f36, %f174, %f175;
mov.f32 	%f271, 0f00000000;
@%p50 bra 	$L__BB14_55;
mov.f32 	%f271, 0f00000000;
mov.u32 	%r301, %r4;
$L__BB14_54:
shl.b32 	%r215, %r301, 2;
mov.u32 	%r216, _ZZ10k_att_partE2sc;
add.s32 	%r217, %r216, %r215;
ld.shared.f32 	%f177, [%r217];
sub.f32 	%f178, %f177, %f36;
mov.f32 	%f179, 0f3F000000;
mov.f32 	%f180, 0f3BBB989D;
fma.rn.f32 	%f181, %f178, %f180, %f179;
cvt.sat.f32.f32 	%f182, %f181;
mov.f32 	%f183, 0f4B400001;
mov.f32 	%f184, 0f437C0000;
fma.rm.f32 	%f185, %f182, %f184, %f183;
add.f32 	%f186, %f185, 0fCB40007F;
neg.f32 	%f187, %f186;
mov.f32 	%f188, 0f3FB8AA3B;
fma.rn.f32 	%f189, %f178, %f188, %f187;
mov.f32 	%f190, 0f32A57060;
fma.rn.f32 	%f191, %f178, %f190, %f189;
mov.b32 	%r218, %f185;
shl.b32 	%r219, %r218, 23;
mov.b32 	%f192, %r219;
")
    mut r = buf_str(b, "ex2.approx.ftz.f32 	%f193, %f191;
mul.f32 	%f194, %f193, %f192;
st.shared.f32 	[%r217], %f194;
add.f32 	%f271, %f271, %f194;
add.s32 	%r301, %r301, %r8;
setp.lt.s32 	%p65, %r301, %r3;
@%p65 bra 	$L__BB14_54;
$L__BB14_55:
mov.b32 	%r220, %f271;
shfl.sync.bfly.b32 	%r224|%p66, %r220, %r200, %r199, %r201;
mov.b32 	%f195, %r224;
add.f32 	%f196, %f271, %f195;
mov.b32 	%r225, %f196;
shfl.sync.bfly.b32 	%r227|%p67, %r225, %r204, %r199, %r201;
mov.b32 	%f197, %r227;
add.f32 	%f198, %f196, %f197;
mov.b32 	%r228, %f198;
shfl.sync.bfly.b32 	%r230|%p68, %r228, %r207, %r199, %r201;
mov.b32 	%f199, %r230;
add.f32 	%f200, %f198, %f199;
mov.b32 	%r231, %f200;
shfl.sync.bfly.b32 	%r233|%p69, %r231, %r210, %r199, %r201;
mov.b32 	%f201, %r233;
add.f32 	%f202, %f200, %f201;
mov.b32 	%r234, %f202;
shfl.sync.bfly.b32 	%r236|%p70, %r234, %r213, %r199, %r201;
mov.b32 	%f203, %r236;
add.f32 	%f40, %f202, %f203;
bar.sync 	0;
@%p57 bra 	$L__BB14_57;
st.shared.f32 	[%r47], %f40;
$L__BB14_57:
bar.sync 	0;
mov.f32 	%f272, 0f00000000;
@%p58 bra 	$L__BB14_59;
ld.shared.f32 	%f272, [%r48];
$L__BB14_59:
mov.b32 	%r237, %f272;
mov.u32 	%r238, 31;
mov.u32 	%r239, 16;
mov.u32 	%r240, -1;
shfl.sync.bfly.b32 	%r241|%p73, %r237, %r239, %r238, %r240;
mov.b32 	%f205, %r241;
add.f32 	%f206, %f272, %f205;
mov.b32 	%r242, %f206;
mov.u32 	%r243, 8;
shfl.sync.bfly.b32 	%r244|%p74, %r242, %r243, %r238, %r240;
mov.b32 	%f207, %r244;
add.f32 	%f208, %f206, %f207;
mov.b32 	%r245, %f208;
mov.u32 	%r246, 4;
shfl.sync.bfly.b32 	%r247|%p75, %r245, %r246, %r238, %r240;
mov.b32 	%f209, %r247;
add.f32 	%f210, %f208, %f209;
mov.b32 	%r248, %f210;
mov.u32 	%r249, 2;
shfl.sync.bfly.b32 	%r250|%p76, %r248, %r249, %r238, %r240;
mov.b32 	%f211, %r250;
add.f32 	%f212, %f210, %f211;
mov.b32 	%r251, %f212;
mov.u32 	%r252, 1;
shfl.sync.bfly.b32 	%r253|%p77, %r251, %r252, %r238, %r240;
mov.b32 	%f213, %r253;
add.f32 	%f43, %f212, %f213;
")
    mut r = buf_str(b, "bar.sync 	0;
setp.ge.s32 	%p78, %r4, %r82;
@%p78 bra 	$L__BB14_85;
setp.eq.s32 	%p79, %r79, 0;
cvt.s64.s32 	%rd37, %r82;
@%p79 bra 	$L__BB14_73;
setp.gt.s32 	%p80, %r3, 0;
@%p80 bra 	$L__BB14_64;
bra.uni 	$L__BB14_62;
$L__BB14_64:
and.b32  	%r53, %r3, 3;
sub.s32 	%r54, %r3, %r53;
add.s64 	%rd122, %rd5, %rd9;
sub.s64 	%rd123, %rd122, %rd53;
mul.lo.s64 	%rd124, %rd123, %rd37;
shl.b64 	%rd125, %rd124, 2;
add.s64 	%rd38, %rd2, %rd125;
shl.b64 	%rd39, %rd37, 2;
mov.u32 	%r256, 0;
mov.u32 	%r303, %r256;
mov.u32 	%r304, %r4;
$L__BB14_65:
cvt.s64.s32 	%rd40, %r304;
setp.lt.u32 	%p82, %r2, 3;
mov.f32 	%f276, 0f00000000;
mov.u32 	%r307, %r256;
@%p82 bra 	$L__BB14_68;
mad.lo.s32 	%r259, %r8, %r303, %r4;
mul.wide.s32 	%rd126, %r259, 4;
add.s64 	%rd183, %rd38, %rd126;
mov.f32 	%f276, 0f00000000;
mov.u32 	%r307, 0;
mov.u32 	%r306, %r54;
$L__BB14_67:
ld.global.f32 	%f217, [%rd183];
shl.b32 	%r260, %r307, 2;
mov.u32 	%r261, _ZZ10k_att_partE2sc;
add.s32 	%r262, %r261, %r260;
ld.shared.f32 	%f218, [%r262];
fma.rn.f32 	%f219, %f218, %f217, %f276;
add.s64 	%rd127, %rd183, %rd39;
ld.global.f32 	%f220, [%rd127];
ld.shared.f32 	%f221, [%r262+4];
fma.rn.f32 	%f222, %f221, %f220, %f219;
add.s64 	%rd128, %rd127, %rd39;
ld.global.f32 	%f223, [%rd128];
ld.shared.f32 	%f224, [%r262+8];
fma.rn.f32 	%f225, %f224, %f223, %f222;
add.s64 	%rd129, %rd128, %rd39;
add.s64 	%rd183, %rd129, %rd39;
ld.global.f32 	%f226, [%rd129];
ld.shared.f32 	%f227, [%r262+12];
fma.rn.f32 	%f276, %f227, %f226, %f225;
add.s32 	%r307, %r307, 4;
add.s32 	%r306, %r306, -4;
setp.ne.s32 	%p83, %r306, 0;
@%p83 bra 	$L__BB14_67;
$L__BB14_68:
setp.eq.s32 	%p84, %r53, 0;
@%p84 bra 	$L__BB14_72;
setp.eq.s32 	%p85, %r53, 1;
cvt.s64.s32 	%rd130, %r307;
add.s64 	%rd131, %rd10, %rd130;
mul.lo.s64 	%rd132, %rd131, %rd37;
")
    mut r = buf_str(b, "add.s64 	%rd133, %rd132, %rd40;
shl.b64 	%rd134, %rd133, 2;
add.s64 	%rd135, %rd2, %rd134;
ld.global.f32 	%f228, [%rd135];
shl.b32 	%r263, %r307, 2;
mov.u32 	%r264, _ZZ10k_att_partE2sc;
add.s32 	%r62, %r264, %r263;
ld.shared.f32 	%f229, [%r62];
fma.rn.f32 	%f276, %f229, %f228, %f276;
@%p85 bra 	$L__BB14_72;
setp.eq.s32 	%p86, %r53, 2;
add.s32 	%r265, %r307, 1;
cvt.s64.s32 	%rd136, %r265;
add.s64 	%rd137, %rd10, %rd136;
mul.lo.s64 	%rd138, %rd137, %rd37;
add.s64 	%rd139, %rd138, %rd40;
shl.b64 	%rd140, %rd139, 2;
add.s64 	%rd141, %rd2, %rd140;
ld.global.f32 	%f230, [%rd141];
ld.shared.f32 	%f231, [%r62+4];
fma.rn.f32 	%f276, %f231, %f230, %f276;
@%p86 bra 	$L__BB14_72;
add.s32 	%r266, %r307, 2;
cvt.s64.s32 	%rd142, %r266;
add.s64 	%rd143, %rd10, %rd142;
mul.lo.s64 	%rd144, %rd143, %rd37;
add.s64 	%rd145, %rd144, %rd40;
shl.b64 	%rd146, %rd145, 2;
add.s64 	%rd147, %rd2, %rd146;
ld.global.f32 	%f232, [%rd147];
ld.shared.f32 	%f233, [%r62+8];
fma.rn.f32 	%f276, %f233, %f232, %f276;
$L__BB14_72:
cvt.u32.u64 	%r267, %rd40;
add.s32 	%r268, %r267, 2;
mul.wide.s32 	%rd148, %r268, 4;
add.s64 	%rd149, %rd4, %rd148;
st.global.f32 	[%rd149], %f276;
add.s32 	%r304, %r267, %r8;
setp.lt.s32 	%p87, %r304, %r82;
add.s32 	%r303, %r303, 1;
@%p87 bra 	$L__BB14_65;
bra.uni 	$L__BB14_85;
$L__BB14_73:
setp.gt.s32 	%p88, %r3, 0;
@%p88 bra 	$L__BB14_76;
bra.uni 	$L__BB14_74;
$L__BB14_76:
and.b32  	%r67, %r3, 3;
sub.s32 	%r68, %r3, %r67;
add.s64 	%rd152, %rd5, %rd9;
sub.s64 	%rd153, %rd152, %rd53;
mul.lo.s64 	%rd154, %rd153, %rd37;
shl.b64 	%rd155, %rd154, 1;
add.s64 	%rd44, %rd2, %rd155;
shl.b64 	%rd45, %rd37, 1;
mov.u32 	%r271, 0;
mov.u32 	%r309, %r271;
mov.u32 	%r310, %r4;
$L__BB14_77:
cvt.s64.s32 	%rd46, %r310;
setp.lt.u32 	%p90, %r2, 3;
mov.f32 	%f280, 0f00000000;
mov.u32 	%r313, %r271;
")
    mut r = buf_str(b, "@%p90 bra 	$L__BB14_80;
mad.lo.s32 	%r274, %r8, %r309, %r4;
mul.wide.s32 	%rd156, %r274, 2;
add.s64 	%rd184, %rd44, %rd156;
mov.f32 	%f280, 0f00000000;
mov.u32 	%r313, 0;
mov.u32 	%r312, %r68;
$L__BB14_79:
shl.b32 	%r275, %r313, 2;
mov.u32 	%r276, _ZZ10k_att_partE2sc;
add.s32 	%r277, %r276, %r275;
ld.shared.f32 	%f241, [%r277];
ld.global.u16 	%rs8, [%rd184];
{ mov.b32 %f237, {0,%rs8};}
fma.rn.f32 	%f242, %f241, %f237, %f280;
ld.shared.f32 	%f243, [%r277+4];
add.s64 	%rd157, %rd184, %rd45;
ld.global.u16 	%rs9, [%rd157];
{ mov.b32 %f238, {0,%rs9};}
fma.rn.f32 	%f244, %f243, %f238, %f242;
ld.shared.f32 	%f245, [%r277+8];
add.s64 	%rd158, %rd157, %rd45;
ld.global.u16 	%rs10, [%rd158];
{ mov.b32 %f239, {0,%rs10};}
fma.rn.f32 	%f246, %f245, %f239, %f244;
ld.shared.f32 	%f247, [%r277+12];
add.s64 	%rd159, %rd158, %rd45;
add.s64 	%rd184, %rd159, %rd45;
ld.global.u16 	%rs11, [%rd159];
{ mov.b32 %f240, {0,%rs11};}
fma.rn.f32 	%f280, %f247, %f240, %f246;
add.s32 	%r313, %r313, 4;
add.s32 	%r312, %r312, -4;
setp.ne.s32 	%p91, %r312, 0;
@%p91 bra 	$L__BB14_79;
$L__BB14_80:
setp.eq.s32 	%p92, %r67, 0;
@%p92 bra 	$L__BB14_84;
setp.eq.s32 	%p93, %r67, 1;
shl.b32 	%r278, %r313, 2;
mov.u32 	%r279, _ZZ10k_att_partE2sc;
add.s32 	%r76, %r279, %r278;
ld.shared.f32 	%f249, [%r76];
cvt.s64.s32 	%rd160, %r313;
add.s64 	%rd161, %rd10, %rd160;
mul.lo.s64 	%rd162, %rd161, %rd37;
add.s64 	%rd163, %rd162, %rd46;
shl.b64 	%rd164, %rd163, 1;
add.s64 	%rd165, %rd2, %rd164;
ld.global.u16 	%rs12, [%rd165];
{ mov.b32 %f248, {0,%rs12};}
fma.rn.f32 	%f280, %f249, %f248, %f280;
@%p93 bra 	$L__BB14_84;
setp.eq.s32 	%p94, %r67, 2;
ld.shared.f32 	%f251, [%r76+4];
add.s32 	%r280, %r313, 1;
cvt.s64.s32 	%rd166, %r280;
add.s64 	%rd167, %rd10, %rd166;
mul.lo.s64 	%rd168, %rd167, %rd37;
add.s64 	%rd169, %rd168, %rd46;
shl.b64 	%rd170, %rd169, 1;
add.s64 	%rd171, %rd2, %rd170;
ld.global.u16 	%rs13, [%rd171];
{ mov.b32 %f250, {0,%rs13};}
")
    mut r = buf_str(b, "fma.rn.f32 	%f280, %f251, %f250, %f280;
@%p94 bra 	$L__BB14_84;
ld.shared.f32 	%f253, [%r76+8];
add.s32 	%r281, %r313, 2;
cvt.s64.s32 	%rd172, %r281;
add.s64 	%rd173, %rd10, %rd172;
mul.lo.s64 	%rd174, %rd173, %rd37;
add.s64 	%rd175, %rd174, %rd46;
shl.b64 	%rd176, %rd175, 1;
add.s64 	%rd177, %rd2, %rd176;
ld.global.u16 	%rs14, [%rd177];
{ mov.b32 %f252, {0,%rs14};}
fma.rn.f32 	%f280, %f253, %f252, %f280;
$L__BB14_84:
cvt.u32.u64 	%r282, %rd46;
add.s32 	%r283, %r282, 2;
mul.wide.s32 	%rd178, %r283, 4;
add.s64 	%rd179, %rd4, %rd178;
st.global.f32 	[%rd179], %f280;
add.s32 	%r310, %r282, %r8;
setp.lt.s32 	%p95, %r310, %r82;
add.s32 	%r309, %r309, 1;
@%p95 bra 	$L__BB14_77;
bra.uni 	$L__BB14_85;
$L__BB14_62:
mov.u32 	%r302, %r4;
$L__BB14_63:
add.s32 	%r254, %r302, 2;
mul.wide.s32 	%rd120, %r254, 4;
add.s64 	%rd121, %rd4, %rd120;
mov.u32 	%r255, 0;
st.global.u32 	[%rd121], %r255;
add.s32 	%r302, %r302, %r8;
setp.lt.s32 	%p81, %r302, %r82;
@%p81 bra 	$L__BB14_63;
bra.uni 	$L__BB14_85;
$L__BB14_74:
mov.u32 	%r308, %r4;
$L__BB14_75:
add.s32 	%r269, %r308, 2;
mul.wide.s32 	%rd150, %r269, 4;
add.s64 	%rd151, %rd4, %rd150;
mov.u32 	%r270, 0;
st.global.u32 	[%rd151], %r270;
add.s32 	%r308, %r308, %r8;
setp.lt.s32 	%p89, %r308, %r82;
@%p89 bra 	$L__BB14_75;
$L__BB14_85:
setp.ne.s32 	%p96, %r4, 0;
@%p96 bra 	$L__BB14_89;
st.global.f32 	[%rd4], %f36;
st.global.f32 	[%rd4+4], %f43;
$L__BB14_89:
ret;
}
.visible .entry k_att_join(
.param .u64 k_att_join_param_0,
.param .u64 k_att_join_param_1,
.param .u64 k_att_join_param_2,
.param .u64 k_att_join_param_3,
.param .u64 k_att_join_param_4,
.param .u32 k_att_join_param_5,
.param .u32 k_att_join_param_6,
.param .u32 k_att_join_param_7,
")
    mut r = buf_str(b, ".param .u32 k_att_join_param_8,
.param .u32 k_att_join_param_9,
.param .u64 k_att_join_param_10,
.param .u64 k_att_join_param_11,
.param .u32 k_att_join_param_12
)
{
.reg .pred 	%p<38>;
.reg .b16 	%rs<9>;
.reg .f32 	%f<246>;
.reg .b32 	%r<112>;
.reg .b64 	%rd<85>;
ld.param.u64 	%rd22, [k_att_join_param_0];
ld.param.u64 	%rd19, [k_att_join_param_1];
ld.param.u64 	%rd23, [k_att_join_param_2];
ld.param.u64 	%rd20, [k_att_join_param_3];
ld.param.u64 	%rd21, [k_att_join_param_4];
ld.param.s32 	%rd24, [k_att_join_param_5];
ld.param.u32 	%r23, [k_att_join_param_6];
ld.param.u32 	%r24, [k_att_join_param_7];
ld.param.u32 	%r25, [k_att_join_param_8];
ld.param.u32 	%r26, [k_att_join_param_9];
ld.param.u64 	%rd25, [k_att_join_param_10];
ld.param.u64 	%rd26, [k_att_join_param_11];
ld.param.u32 	%r27, [k_att_join_param_12];
cvta.to.global.u64 	%rd1, %rd23;
cvta.to.global.u64 	%rd2, %rd26;
cvta.to.global.u64 	%rd3, %rd25;
cvta.to.global.u64 	%rd4, %rd22;
cvta.to.global.u64 	%rd5, %rd20;
mov.u32 	%r1, %ctaid.y;
cvt.u64.u32 	%rd27, %r1;
mul.lo.s64 	%rd28, %rd24, %rd27;
mov.u32 	%r2, %ctaid.x;
cvt.s64.s32 	%rd29, %r2;
add.s64 	%rd30, %rd28, %rd29;
cvt.s64.s32 	%rd31, %r24;
mul.lo.s64 	%rd6, %rd30, %rd31;
add.s32 	%r28, %r23, 2;
cvt.s64.s32 	%rd7, %r28;
setp.lt.s32 	%p1, %r23, 1;
@%p1 bra 	$L__BB15_40;
add.s32 	%r29, %r1, %r25;
cvt.u64.u32 	%rd32, %r29;
mov.u32 	%r3, %tid.x;
and.b32  	%r4, %r3, -32;
and.b32  	%r5, %r3, 31;
add.s32 	%r30, %r27, 31;
shr.s32 	%r31, %r30, 5;
mov.u32 	%r6, %ntid.x;
mul.lo.s32 	%r7, %r2, %r23;
cvt.s64.s32 	%rd33, %r7;
mul.lo.s64 	%rd34, %rd32, %rd19;
add.s64 	%rd8, %rd34, %rd33;
mul.lo.s64 	%rd35, %rd32, %rd21;
add.s64 	%rd9, %rd35, %rd33;
cvt.s64.s32 	%rd36, %r31;
mul.lo.s64 	%rd10, %rd36, %rd32;
shl.b64 	%rd37, %rd10, 5;
cvt.u64.u32 	%rd38, %r5;
or.b64  	%rd11, %rd37, %rd38;
setp.gt.s32 	%p2, %r24, 0;
@%p2 bra 	$L__BB15_13;
bra.uni 	$L__BB15_2;
")
    mut r = buf_str(b, "$L__BB15_13:
and.b32  	%r12, %r24, 1;
sub.s32 	%r13, %r24, %r12;
mov.u32 	%r108, 0;
$L__BB15_14:
mov.u32 	%r99, %tid.x;
add.s32 	%r15, %r108, %r99;
setp.ge.s32 	%p16, %r15, %r23;
mov.f32 	%f245, 0f00000000;
@%p16 bra 	$L__BB15_34;
mov.u32 	%r102, %tid.x;
add.s32 	%r101, %r108, %r99;
setp.eq.s32 	%p17, %r24, 1;
add.s32 	%r58, %r101, 2;
cvt.s64.s32 	%rd12, %r58;
mov.f32 	%f234, 0fFF800000;
mov.f32 	%f236, 0f00000000;
mov.u32 	%r111, 0;
mov.f32 	%f235, %f236;
@%p17 bra 	$L__BB15_26;
mov.f32 	%f234, 0fFF800000;
mov.f32 	%f236, 0f00000000;
mov.u32 	%r111, 0;
mov.u32 	%r110, %r13;
$L__BB15_17:
cvt.s64.s32 	%rd54, %r111;
add.s64 	%rd55, %rd6, %rd54;
mul.lo.s64 	%rd56, %rd55, %rd7;
shl.b64 	%rd57, %rd56, 2;
add.s64 	%rd13, %rd1, %rd57;
ld.global.f32 	%f9, [%rd13+4];
setp.eq.f32 	%p18, %f9, 0f00000000;
@%p18 bra 	$L__BB15_21;
ld.global.f32 	%f10, [%rd13];
shl.b64 	%rd58, %rd12, 2;
add.s64 	%rd14, %rd13, %rd58;
setp.eq.f32 	%p19, %f235, 0f00000000;
@%p19 bra 	$L__BB15_20;
bra.uni 	$L__BB15_19;
$L__BB15_20:
ld.global.f32 	%f236, [%rd14];
mov.f32 	%f234, %f10;
mov.f32 	%f235, %f9;
bra.uni 	$L__BB15_21;
$L__BB15_19:
max.f32 	%f11, %f234, %f10;
sub.f32 	%f89, %f234, %f11;
mov.f32 	%f90, 0f3F000000;
mov.f32 	%f91, 0f3BBB989D;
fma.rn.f32 	%f92, %f89, %f91, %f90;
cvt.sat.f32.f32 	%f93, %f92;
mov.f32 	%f94, 0f4B400001;
mov.f32 	%f95, 0f437C0000;
fma.rm.f32 	%f96, %f93, %f95, %f94;
add.f32 	%f97, %f96, 0fCB40007F;
neg.f32 	%f98, %f97;
mov.f32 	%f99, 0f3FB8AA3B;
fma.rn.f32 	%f100, %f89, %f99, %f98;
mov.f32 	%f101, 0f32A57060;
fma.rn.f32 	%f102, %f89, %f101, %f100;
mov.b32 	%r60, %f96;
shl.b32 	%r61, %r60, 23;
mov.b32 	%f103, %r61;
ex2.approx.ftz.f32 	%f104, %f102;
")
    mut r = buf_str(b, "mul.f32 	%f105, %f104, %f103;
sub.f32 	%f106, %f10, %f11;
fma.rn.f32 	%f107, %f106, %f91, %f90;
cvt.sat.f32.f32 	%f108, %f107;
fma.rm.f32 	%f109, %f108, %f95, %f94;
add.f32 	%f110, %f109, 0fCB40007F;
neg.f32 	%f111, %f110;
fma.rn.f32 	%f112, %f106, %f99, %f111;
fma.rn.f32 	%f113, %f106, %f101, %f112;
mov.b32 	%r62, %f109;
shl.b32 	%r63, %r62, 23;
mov.b32 	%f114, %r63;
ex2.approx.ftz.f32 	%f115, %f113;
mul.f32 	%f116, %f115, %f114;
mul.rn.f32 	%f117, %f235, %f105;
mul.rn.f32 	%f118, %f9, %f116;
add.rn.f32 	%f235, %f117, %f118;
mul.rn.f32 	%f119, %f236, %f105;
ld.global.f32 	%f120, [%rd14];
mul.rn.f32 	%f121, %f120, %f116;
add.rn.f32 	%f236, %f119, %f121;
mov.f32 	%f234, %f11;
$L__BB15_21:
add.s32 	%r64, %r111, 1;
cvt.s64.s32 	%rd59, %r64;
add.s64 	%rd60, %rd6, %rd59;
mul.lo.s64 	%rd61, %rd60, %rd7;
shl.b64 	%rd62, %rd61, 2;
add.s64 	%rd15, %rd1, %rd62;
ld.global.f32 	%f18, [%rd15+4];
setp.eq.f32 	%p20, %f18, 0f00000000;
@%p20 bra 	$L__BB15_25;
ld.global.f32 	%f19, [%rd15];
shl.b64 	%rd63, %rd12, 2;
add.s64 	%rd16, %rd15, %rd63;
setp.eq.f32 	%p21, %f235, 0f00000000;
@%p21 bra 	$L__BB15_24;
bra.uni 	$L__BB15_23;
$L__BB15_24:
ld.global.f32 	%f236, [%rd16];
mov.f32 	%f234, %f19;
mov.f32 	%f235, %f18;
bra.uni 	$L__BB15_25;
$L__BB15_23:
max.f32 	%f20, %f234, %f19;
sub.f32 	%f122, %f234, %f20;
mov.f32 	%f123, 0f3F000000;
mov.f32 	%f124, 0f3BBB989D;
fma.rn.f32 	%f125, %f122, %f124, %f123;
cvt.sat.f32.f32 	%f126, %f125;
mov.f32 	%f127, 0f4B400001;
mov.f32 	%f128, 0f437C0000;
fma.rm.f32 	%f129, %f126, %f128, %f127;
add.f32 	%f130, %f129, 0fCB40007F;
neg.f32 	%f131, %f130;
mov.f32 	%f132, 0f3FB8AA3B;
fma.rn.f32 	%f133, %f122, %f132, %f131;
mov.f32 	%f134, 0f32A57060;
fma.rn.f32 	%f135, %f122, %f134, %f133;
mov.b32 	%r65, %f129;
shl.b32 	%r66, %r65, 23;
mov.b32 	%f136, %r66;
ex2.approx.ftz.f32 	%f137, %f135;
mul.f32 	%f138, %f137, %f136;
")
    mut r = buf_str(b, "sub.f32 	%f139, %f19, %f20;
fma.rn.f32 	%f140, %f139, %f124, %f123;
cvt.sat.f32.f32 	%f141, %f140;
fma.rm.f32 	%f142, %f141, %f128, %f127;
add.f32 	%f143, %f142, 0fCB40007F;
neg.f32 	%f144, %f143;
fma.rn.f32 	%f145, %f139, %f132, %f144;
fma.rn.f32 	%f146, %f139, %f134, %f145;
mov.b32 	%r67, %f142;
shl.b32 	%r68, %r67, 23;
mov.b32 	%f147, %r68;
ex2.approx.ftz.f32 	%f148, %f146;
mul.f32 	%f149, %f148, %f147;
mul.rn.f32 	%f150, %f235, %f138;
mul.rn.f32 	%f151, %f18, %f149;
add.rn.f32 	%f235, %f150, %f151;
mul.rn.f32 	%f152, %f236, %f138;
ld.global.f32 	%f153, [%rd16];
mul.rn.f32 	%f154, %f153, %f149;
add.rn.f32 	%f236, %f152, %f154;
mov.f32 	%f234, %f20;
$L__BB15_25:
add.s32 	%r111, %r111, 2;
add.s32 	%r110, %r110, -2;
setp.ne.s32 	%p22, %r110, 0;
@%p22 bra 	$L__BB15_17;
$L__BB15_26:
setp.eq.s32 	%p23, %r12, 0;
@%p23 bra 	$L__BB15_31;
cvt.s64.s32 	%rd64, %r111;
add.s64 	%rd65, %rd6, %rd64;
mul.lo.s64 	%rd66, %rd65, %rd7;
shl.b64 	%rd67, %rd66, 2;
add.s64 	%rd17, %rd1, %rd67;
ld.global.f32 	%f32, [%rd17+4];
setp.eq.f32 	%p24, %f32, 0f00000000;
@%p24 bra 	$L__BB15_31;
shl.b64 	%rd68, %rd12, 2;
add.s64 	%rd18, %rd17, %rd68;
setp.eq.f32 	%p25, %f235, 0f00000000;
@%p25 bra 	$L__BB15_30;
bra.uni 	$L__BB15_29;
$L__BB15_30:
ld.global.f32 	%f236, [%rd18];
mov.f32 	%f235, %f32;
bra.uni 	$L__BB15_31;
$L__BB15_29:
ld.global.f32 	%f155, [%rd17];
max.f32 	%f156, %f234, %f155;
sub.f32 	%f157, %f234, %f156;
mov.f32 	%f158, 0f3F000000;
mov.f32 	%f159, 0f3BBB989D;
fma.rn.f32 	%f160, %f157, %f159, %f158;
cvt.sat.f32.f32 	%f161, %f160;
mov.f32 	%f162, 0f4B400001;
mov.f32 	%f163, 0f437C0000;
fma.rm.f32 	%f164, %f161, %f163, %f162;
add.f32 	%f165, %f164, 0fCB40007F;
neg.f32 	%f166, %f165;
mov.f32 	%f167, 0f3FB8AA3B;
fma.rn.f32 	%f168, %f157, %f167, %f166;
mov.f32 	%f169, 0f32A57060;
fma.rn.f32 	%f170, %f157, %f169, %f168;
mov.b32 	%r69, %f164;
")
    mut r = buf_str(b, "shl.b32 	%r70, %r69, 23;
mov.b32 	%f171, %r70;
ex2.approx.ftz.f32 	%f172, %f170;
mul.f32 	%f173, %f172, %f171;
sub.f32 	%f174, %f155, %f156;
fma.rn.f32 	%f175, %f174, %f159, %f158;
cvt.sat.f32.f32 	%f176, %f175;
fma.rm.f32 	%f177, %f176, %f163, %f162;
add.f32 	%f178, %f177, 0fCB40007F;
neg.f32 	%f179, %f178;
fma.rn.f32 	%f180, %f174, %f167, %f179;
fma.rn.f32 	%f181, %f174, %f169, %f180;
mov.b32 	%r71, %f177;
shl.b32 	%r72, %r71, 23;
mov.b32 	%f182, %r72;
ex2.approx.ftz.f32 	%f183, %f181;
mul.f32 	%f184, %f183, %f182;
mul.rn.f32 	%f185, %f235, %f173;
mul.rn.f32 	%f186, %f32, %f184;
add.rn.f32 	%f235, %f185, %f186;
mul.rn.f32 	%f187, %f236, %f173;
ld.global.f32 	%f188, [%rd18];
mul.rn.f32 	%f189, %f188, %f184;
add.rn.f32 	%f236, %f187, %f189;
$L__BB15_31:
ld.param.u64 	%rd84, [k_att_join_param_3];
div.rn.f32 	%f245, %f236, %f235;
setp.eq.s64 	%p26, %rd84, 0;
@%p26 bra 	$L__BB15_33;
mov.u32 	%r104, %tid.x;
add.s32 	%r103, %r108, %r99;
cvt.s64.s32 	%rd69, %r103;
add.s64 	%rd70, %rd9, %rd69;
shl.b64 	%rd71, %rd70, 2;
add.s64 	%rd72, %rd5, %rd71;
ld.global.f32 	%f190, [%rd72];
neg.f32 	%f191, %f190;
mov.f32 	%f192, 0f3F000000;
mov.f32 	%f193, 0f3BBB989D;
fma.rn.f32 	%f194, %f191, %f193, %f192;
cvt.sat.f32.f32 	%f195, %f194;
mov.f32 	%f196, 0f4B400001;
mov.f32 	%f197, 0f437C0000;
fma.rm.f32 	%f198, %f195, %f197, %f196;
add.f32 	%f199, %f198, 0fCB40007F;
neg.f32 	%f200, %f199;
mov.f32 	%f201, 0f3FB8AA3B;
fma.rn.f32 	%f202, %f191, %f201, %f200;
mov.f32 	%f203, 0f32A57060;
fma.rn.f32 	%f204, %f191, %f203, %f202;
mov.b32 	%r73, %f198;
shl.b32 	%r74, %r73, 23;
mov.b32 	%f205, %r74;
ex2.approx.ftz.f32 	%f206, %f204;
fma.rn.f32 	%f207, %f206, %f205, 0f3F800000;
div.rn.f32 	%f245, %f245, %f207;
$L__BB15_33:
mov.u32 	%r106, %tid.x;
add.s32 	%r105, %r108, %r99;
cvt.s64.s32 	%rd73, %r105;
add.s64 	%rd74, %rd8, %rd73;
shl.b64 	%rd75, %rd74, 2;
add.s64 	%rd76, %rd4, %rd75;
st.global.f32 	[%rd76], %f245;
")
    mut r = buf_str(b, "$L__BB15_34:
ld.param.u32 	%r100, [k_att_join_param_9];
add.s32 	%r75, %r108, %r4;
setp.ge.u32 	%p27, %r75, %r23;
setp.eq.s32 	%p28, %r100, 0;
or.pred  	%p29, %p28, %p27;
@%p29 bra 	$L__BB15_39;
abs.f32 	%f208, %f245;
mov.b32 	%r76, %f208;
mov.u32 	%r77, 31;
mov.u32 	%r78, 16;
mov.u32 	%r79, -1;
shfl.sync.bfly.b32 	%r80|%p30, %r76, %r78, %r77, %r79;
mov.b32 	%f209, %r80;
max.f32 	%f210, %f208, %f209;
mov.b32 	%r81, %f210;
mov.u32 	%r82, 8;
shfl.sync.bfly.b32 	%r83|%p31, %r81, %r82, %r77, %r79;
mov.b32 	%f211, %r83;
max.f32 	%f212, %f210, %f211;
mov.b32 	%r84, %f212;
mov.u32 	%r85, 4;
shfl.sync.bfly.b32 	%r86|%p32, %r84, %r85, %r77, %r79;
mov.b32 	%f213, %r86;
max.f32 	%f214, %f212, %f213;
mov.b32 	%r87, %f214;
mov.u32 	%r88, 2;
shfl.sync.bfly.b32 	%r89|%p33, %r87, %r88, %r77, %r79;
mov.b32 	%f215, %r89;
max.f32 	%f216, %f214, %f215;
mov.b32 	%r90, %f216;
mov.u32 	%r91, 1;
shfl.sync.bfly.b32 	%r92|%p34, %r90, %r91, %r77, %r79;
mov.b32 	%f217, %r92;
max.f32 	%f218, %f216, %f217;
mov.f32 	%f219, 0f42FE0000;
div.rn.f32 	%f42, %f218, %f219;
setp.eq.f32 	%p35, %f42, 0f00000000;
mov.u16 	%rs8, 0;
@%p35 bra 	$L__BB15_37;
div.rn.f32 	%f220, %f245, %f42;
cvt.rni.f32.f32 	%f221, %f220;
mov.f32 	%f222, 0fC2FE0000;
max.f32 	%f223, %f221, %f222;
min.f32 	%f225, %f223, %f219;
cvt.rzi.s32.f32 	%r93, %f225;
cvt.u16.u32 	%rs8, %r93;
$L__BB15_37:
mov.u32 	%r97, %tid.x;
add.s32 	%r96, %r108, %r97;
add.s32 	%r21, %r96, %r7;
and.b32  	%r94, %r21, -32;
cvt.s64.s32 	%rd77, %r94;
add.s64 	%rd78, %rd11, %rd77;
add.s64 	%rd79, %rd3, %rd78;
st.global.u8 	[%rd79], %rs8;
setp.ne.s32 	%p36, %r5, 0;
@%p36 bra 	$L__BB15_39;
shr.s32 	%r95, %r21, 5;
cvt.s64.s32 	%rd80, %r95;
add.s64 	%rd81, %rd10, %rd80;
shl.b64 	%rd82, %rd81, 2;
add.s64 	%rd83, %rd2, %rd82;
st.global.f32 	[%rd83], %f42;
")
    mut r = buf_str(b, "$L__BB15_39:
mov.u32 	%r98, %ntid.x;
add.s32 	%r108, %r108, %r98;
setp.lt.s32 	%p37, %r108, %r23;
@%p37 bra 	$L__BB15_14;
bra.uni 	$L__BB15_40;
$L__BB15_2:
mov.u32 	%r107, 0;
$L__BB15_3:
add.s32 	%r9, %r107, %r3;
setp.ge.s32 	%p3, %r9, %r23;
mov.f32 	%f227, 0f00000000;
@%p3 bra 	$L__BB15_7;
setp.eq.s64 	%p4, %rd20, 0;
mov.f32 	%f44, 0f00000000;
div.rn.f32 	%f227, %f44, %f44;
@%p4 bra 	$L__BB15_6;
cvt.s64.s32 	%rd39, %r9;
add.s64 	%rd40, %rd9, %rd39;
shl.b64 	%rd41, %rd40, 2;
add.s64 	%rd42, %rd5, %rd41;
ld.global.f32 	%f45, [%rd42];
neg.f32 	%f46, %f45;
mov.f32 	%f47, 0f3F000000;
mov.f32 	%f48, 0f3BBB989D;
fma.rn.f32 	%f49, %f46, %f48, %f47;
cvt.sat.f32.f32 	%f50, %f49;
mov.f32 	%f51, 0f4B400001;
mov.f32 	%f52, 0f437C0000;
fma.rm.f32 	%f53, %f50, %f52, %f51;
add.f32 	%f54, %f53, 0fCB40007F;
neg.f32 	%f55, %f54;
mov.f32 	%f56, 0f3FB8AA3B;
fma.rn.f32 	%f57, %f46, %f56, %f55;
mov.f32 	%f58, 0f32A57060;
fma.rn.f32 	%f59, %f46, %f58, %f57;
mov.b32 	%r33, %f53;
shl.b32 	%r34, %r33, 23;
mov.b32 	%f60, %r34;
ex2.approx.ftz.f32 	%f61, %f59;
fma.rn.f32 	%f62, %f61, %f60, 0f3F800000;
div.rn.f32 	%f227, %f227, %f62;
$L__BB15_6:
cvt.s64.s32 	%rd43, %r9;
add.s64 	%rd44, %rd8, %rd43;
shl.b64 	%rd45, %rd44, 2;
add.s64 	%rd46, %rd4, %rd45;
st.global.f32 	[%rd46], %f227;
$L__BB15_7:
add.s32 	%r35, %r107, %r4;
setp.ge.u32 	%p5, %r35, %r23;
setp.eq.s32 	%p6, %r26, 0;
or.pred  	%p7, %p6, %p5;
@%p7 bra 	$L__BB15_12;
abs.f32 	%f63, %f227;
mov.b32 	%r36, %f63;
mov.u32 	%r37, 31;
mov.u32 	%r38, 16;
mov.u32 	%r39, -1;
shfl.sync.bfly.b32 	%r40|%p8, %r36, %r38, %r37, %r39;
mov.b32 	%f64, %r40;
max.f32 	%f65, %f63, %f64;
mov.b32 	%r41, %f65;
mov.u32 	%r42, 8;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r43|%p9, %r41, %r42, %r37, %r39;
mov.b32 	%f66, %r43;
max.f32 	%f67, %f65, %f66;
mov.b32 	%r44, %f67;
mov.u32 	%r45, 4;
shfl.sync.bfly.b32 	%r46|%p10, %r44, %r45, %r37, %r39;
mov.b32 	%f68, %r46;
max.f32 	%f69, %f67, %f68;
mov.b32 	%r47, %f69;
mov.u32 	%r48, 2;
shfl.sync.bfly.b32 	%r49|%p11, %r47, %r48, %r37, %r39;
mov.b32 	%f70, %r49;
max.f32 	%f71, %f69, %f70;
mov.b32 	%r50, %f71;
mov.u32 	%r51, 1;
shfl.sync.bfly.b32 	%r52|%p12, %r50, %r51, %r37, %r39;
mov.b32 	%f72, %r52;
max.f32 	%f73, %f71, %f72;
mov.f32 	%f74, 0f42FE0000;
div.rn.f32 	%f5, %f73, %f74;
setp.eq.f32 	%p13, %f5, 0f00000000;
mov.u16 	%rs7, 0;
@%p13 bra 	$L__BB15_10;
div.rn.f32 	%f75, %f227, %f5;
cvt.rni.f32.f32 	%f76, %f75;
mov.f32 	%f77, 0fC2FE0000;
max.f32 	%f78, %f76, %f77;
min.f32 	%f80, %f78, %f74;
cvt.rzi.s32.f32 	%r53, %f80;
cvt.u16.u32 	%rs7, %r53;
$L__BB15_10:
add.s32 	%r10, %r9, %r7;
and.b32  	%r54, %r10, -32;
cvt.s64.s32 	%rd47, %r54;
add.s64 	%rd48, %rd11, %rd47;
add.s64 	%rd49, %rd3, %rd48;
st.global.u8 	[%rd49], %rs7;
setp.ne.s32 	%p14, %r5, 0;
@%p14 bra 	$L__BB15_12;
shr.s32 	%r55, %r10, 5;
cvt.s64.s32 	%rd50, %r55;
add.s64 	%rd51, %rd10, %rd50;
shl.b64 	%rd52, %rd51, 2;
add.s64 	%rd53, %rd2, %rd52;
st.global.f32 	[%rd53], %f5;
$L__BB15_12:
add.s32 	%r107, %r107, %r6;
setp.lt.s32 	%p15, %r107, %r23;
@%p15 bra 	$L__BB15_3;
$L__BB15_40:
ret;
}
.visible .entry k_act(
.param .u64 k_act_param_0,
.param .u64 k_act_param_1,
.param .u64 k_act_param_2,
.param .u64 k_act_param_3,
.param .u32 k_act_param_4,
.param .u32 k_act_param_5,
.param .u64 k_act_param_6,
.param .u64 k_act_param_7,
.param .u64 k_act_param_8
)
{
")
    mut r = buf_str(b, ".reg .pred 	%p<31>;
.reg .b16 	%rs<5>;
.reg .f32 	%f<110>;
.reg .b32 	%r<93>;
.reg .b64 	%rd<65>;
.shared .align 4 .b8 _ZZ5k_actE3red[128];
ld.param.u64 	%rd8, [k_act_param_0];
ld.param.u64 	%rd9, [k_act_param_1];
ld.param.u64 	%rd10, [k_act_param_2];
ld.param.u64 	%rd11, [k_act_param_3];
ld.param.u32 	%r5, [k_act_param_4];
ld.param.u32 	%r6, [k_act_param_5];
ld.param.u64 	%rd12, [k_act_param_6];
ld.param.u64 	%rd13, [k_act_param_7];
ld.param.u64 	%rd14, [k_act_param_8];
cvta.to.global.u64 	%rd1, %rd14;
mov.u32 	%r7, %ctaid.y;
cvt.u64.u32 	%rd2, %r7;
mov.u32 	%r8, %ctaid.x;
mov.u32 	%r9, %ntid.x;
mul.wide.u32 	%rd3, %r8, %r9;
mov.u32 	%r10, %tid.x;
cvt.u64.u32 	%rd15, %r10;
add.s64 	%rd4, %rd3, %rd15;
setp.ge.s64 	%p1, %rd4, %rd10;
mov.f32 	%f109, 0f00000000;
@%p1 bra 	$L__BB16_5;
cvta.to.global.u64 	%rd16, %rd8;
mul.lo.s64 	%rd17, %rd2, %rd11;
add.s64 	%rd18, %rd17, %rd4;
shl.b64 	%rd19, %rd18, 2;
add.s64 	%rd20, %rd16, %rd19;
ld.global.f32 	%f1, [%rd20];
setp.eq.s32 	%p2, %r5, 0;
@%p2 bra 	$L__BB16_3;
neg.f32 	%f11, %f1;
mov.f32 	%f12, 0f3F000000;
mov.f32 	%f13, 0f3BBB989D;
fma.rn.f32 	%f14, %f11, %f13, %f12;
cvt.sat.f32.f32 	%f15, %f14;
mov.f32 	%f16, 0f4B400001;
mov.f32 	%f17, 0f437C0000;
fma.rm.f32 	%f18, %f15, %f17, %f16;
add.f32 	%f19, %f18, 0fCB40007F;
neg.f32 	%f20, %f19;
mov.f32 	%f21, 0f3FB8AA3B;
fma.rn.f32 	%f22, %f11, %f21, %f20;
mov.f32 	%f23, 0f32A57060;
fma.rn.f32 	%f24, %f11, %f23, %f22;
mov.b32 	%r11, %f18;
shl.b32 	%r12, %r11, 23;
mov.b32 	%f25, %r12;
ex2.approx.ftz.f32 	%f26, %f24;
fma.rn.f32 	%f27, %f26, %f25, 0f3F800000;
div.rn.f32 	%f108, %f1, %f27;
bra.uni 	$L__BB16_4;
$L__BB16_3:
mul.f32 	%f28, %f1, 0f3F000000;
mul.f32 	%f29, %f1, 0f3D372713;
mul.f32 	%f30, %f1, %f29;
fma.rn.f32 	%f31, %f1, %f30, %f1;
mul.f32 	%f32, %f31, 0f3F4C422A;
abs.f32 	%f33, %f32;
mul.f32 	%f34, %f33, 0f4038AA3B;
")
    mut r = buf_str(b, "ex2.approx.ftz.f32 	%f35, %f34;
add.f32 	%f36, %f35, 0f3F800000;
mov.f32 	%f37, 0f3F800000;
rcp.approx.ftz.f32 	%f38, %f36;
mov.f32 	%f39, 0fC0000000;
fma.rn.f32 	%f40, %f38, %f39, %f37;
setp.ge.f32 	%p3, %f33, 0f41102CB4;
selp.f32 	%f41, 0f3F800000, %f40, %p3;
copysign.f32 	%f42, %f32, %f41;
mul.f32 	%f43, %f32, %f32;
mov.f32 	%f44, 0fBD563CAE;
mov.f32 	%f45, 0f3C80F082;
fma.rn.f32 	%f46, %f45, %f43, %f44;
mov.f32 	%f47, 0f3E085941;
fma.rn.f32 	%f48, %f46, %f43, %f47;
mov.f32 	%f49, 0fBEAAA9ED;
fma.rn.f32 	%f50, %f48, %f43, %f49;
mov.f32 	%f51, 0f00000000;
fma.rn.f32 	%f52, %f50, %f43, %f51;
fma.rn.f32 	%f53, %f52, %f32, %f32;
setp.ge.f32 	%p4, %f33, 0f3F19999A;
selp.f32 	%f54, %f42, %f53, %p4;
add.f32 	%f55, %f54, 0f3F800000;
mul.f32 	%f108, %f28, %f55;
$L__BB16_4:
cvta.to.global.u64 	%rd27, %rd9;
add.s64 	%rd29, %rd27, %rd19;
ld.global.f32 	%f56, [%rd29];
mul.rn.f32 	%f109, %f108, %f56;
st.global.f32 	[%rd20], %f109;
$L__BB16_5:
setp.eq.s32 	%p5, %r6, 1;
@%p5 bra 	$L__BB16_17;
setp.ne.s32 	%p6, %r6, 2;
@%p6 bra 	$L__BB16_22;
shr.u32 	%r1, %r10, 5;
abs.f32 	%f57, %f109;
mov.b32 	%r18, %f57;
mov.u32 	%r19, 31;
mov.u32 	%r20, 16;
mov.u32 	%r21, -1;
shfl.sync.bfly.b32 	%r22|%p7, %r18, %r20, %r19, %r21;
mov.b32 	%f58, %r22;
max.f32 	%f59, %f57, %f58;
mov.b32 	%r23, %f59;
mov.u32 	%r24, 8;
shfl.sync.bfly.b32 	%r25|%p8, %r23, %r24, %r19, %r21;
mov.b32 	%f60, %r25;
max.f32 	%f61, %f59, %f60;
mov.b32 	%r26, %f61;
mov.u32 	%r27, 4;
shfl.sync.bfly.b32 	%r28|%p9, %r26, %r27, %r19, %r21;
mov.b32 	%f62, %r28;
max.f32 	%f63, %f61, %f62;
mov.b32 	%r29, %f63;
mov.u32 	%r30, 2;
shfl.sync.bfly.b32 	%r31|%p10, %r29, %r30, %r19, %r21;
mov.b32 	%f64, %r31;
max.f32 	%f65, %f63, %f64;
mov.b32 	%r32, %f65;
mov.u32 	%r33, 1;
shfl.sync.bfly.b32 	%r34|%p11, %r32, %r33, %r19, %r21;
mov.b32 	%f66, %r34;
max.f32 	%f7, %f65, %f66;
")
    mut r = buf_str(b, "and.b32  	%r35, %r10, 31;
bar.sync 	0;
setp.ne.s32 	%p12, %r35, 0;
@%p12 bra 	$L__BB16_9;
shl.b32 	%r36, %r1, 2;
mov.u32 	%r37, _ZZ5k_actE3red;
add.s32 	%r38, %r37, %r36;
st.shared.f32 	[%r38], %f7;
$L__BB16_9:
bar.sync 	0;
shl.b32 	%r40, %r1, 2;
and.b32  	%r41, %r40, 536870880;
mov.u32 	%r42, _ZZ5k_actE3red;
add.s32 	%r43, %r42, %r41;
ld.shared.f32 	%f67, [%r43];
mov.u32 	%r92, 0;
max.f32 	%f68, %f7, %f67;
ld.shared.f32 	%f69, [%r43+4];
max.f32 	%f70, %f68, %f69;
ld.shared.f32 	%f71, [%r43+8];
max.f32 	%f72, %f70, %f71;
ld.shared.f32 	%f73, [%r43+12];
max.f32 	%f74, %f72, %f73;
ld.shared.f32 	%f75, [%r43+16];
max.f32 	%f76, %f74, %f75;
ld.shared.f32 	%f77, [%r43+20];
max.f32 	%f78, %f76, %f77;
ld.shared.f32 	%f79, [%r43+24];
max.f32 	%f80, %f78, %f79;
ld.shared.f32 	%f81, [%r43+28];
max.f32 	%f82, %f80, %f81;
mov.f32 	%f83, 0f42FE0000;
div.rn.f32 	%f8, %f82, %f83;
setp.eq.f32 	%p13, %f8, 0f00000000;
@%p13 bra 	$L__BB16_11;
div.rn.f32 	%f84, %f109, %f8;
cvt.rni.f32.f32 	%f85, %f84;
mov.f32 	%f86, 0fC2FE0000;
max.f32 	%f87, %f85, %f86;
min.f32 	%f89, %f87, %f83;
cvt.rzi.s32.f32 	%r92, %f89;
$L__BB16_11:
cvt.u32.u64 	%r44, %rd10;
shr.s32 	%r45, %r44, 8;
mov.u32 	%r46, 8;
cvt.s64.s32 	%rd32, %r45;
mul.lo.s64 	%rd33, %rd32, %rd2;
shl.b64 	%rd34, %rd4, 24;
shr.s64 	%rd35, %rd34, 32;
add.s64 	%rd36, %rd33, %rd35;
mul.lo.s64 	%rd5, %rd36, 304;
and.b32  	%r48, %r10, 255;
cvt.u64.u32 	%rd6, %r48;
add.s64 	%rd37, %rd5, %rd6;
add.s64 	%rd38, %rd1, %rd37;
st.global.u8 	[%rd38], %r92;
mov.u32 	%r49, 31;
mov.u32 	%r50, 1;
mov.u32 	%r51, -1;
shfl.sync.bfly.b32 	%r52|%p14, %r92, %r50, %r49, %r51;
add.s32 	%r53, %r52, %r92;
mov.u32 	%r54, 2;
shfl.sync.bfly.b32 	%r55|%p15, %r53, %r54, %r49, %r51;
add.s32 	%r56, %r53, %r55;
")
    mut r = buf_str(b, "mov.u32 	%r57, 4;
shfl.sync.bfly.b32 	%r58|%p16, %r56, %r57, %r49, %r51;
add.s32 	%r59, %r56, %r58;
shfl.sync.bfly.b32 	%r60|%p17, %r59, %r46, %r49, %r51;
add.s32 	%r4, %r59, %r60;
and.b32  	%r61, %r10, 15;
setp.ne.s32 	%p18, %r61, 0;
@%p18 bra 	$L__BB16_13;
cvt.u32.u64 	%r62, %rd6;
add.s64 	%rd39, %rd1, %rd5;
shr.u32 	%r63, %r62, 4;
mul.wide.u32 	%rd40, %r63, 2;
add.s64 	%rd41, %rd39, %rd40;
st.global.u16 	[%rd41+256], %r4;
$L__BB16_13:
cvt.u32.u64 	%r64, %rd6;
setp.ne.s32 	%p19, %r64, 0;
@%p19 bra 	$L__BB16_15;
add.s64 	%rd42, %rd1, %rd5;
st.global.f32 	[%rd42+288], %f8;
$L__BB16_15:
setp.gt.u32 	%p20, %r64, 2;
@%p20 bra 	$L__BB16_22;
add.s64 	%rd43, %rd1, %rd5;
shl.b64 	%rd44, %rd6, 2;
add.s64 	%rd45, %rd43, %rd44;
mov.u32 	%r66, 0;
st.global.u32 	[%rd45+292], %r66;
bra.uni 	$L__BB16_22;
$L__BB16_17:
and.b32  	%r68, %r10, -32;
cvt.u64.u32 	%rd46, %r68;
add.s64 	%rd47, %rd3, %rd46;
add.s64 	%rd48, %rd10, 31;
and.b64  	%rd49, %rd48, -32;
setp.ge.s64 	%p21, %rd47, %rd49;
@%p21 bra 	$L__BB16_22;
abs.f32 	%f90, %f109;
mov.b32 	%r69, %f90;
mov.u32 	%r70, 31;
mov.u32 	%r71, 16;
mov.u32 	%r72, -1;
shfl.sync.bfly.b32 	%r73|%p22, %r69, %r71, %r70, %r72;
mov.b32 	%f91, %r73;
max.f32 	%f92, %f90, %f91;
mov.b32 	%r74, %f92;
mov.u32 	%r75, 8;
shfl.sync.bfly.b32 	%r76|%p23, %r74, %r75, %r70, %r72;
mov.b32 	%f93, %r76;
max.f32 	%f94, %f92, %f93;
mov.b32 	%r77, %f94;
mov.u32 	%r78, 4;
shfl.sync.bfly.b32 	%r79|%p24, %r77, %r78, %r70, %r72;
mov.b32 	%f95, %r79;
max.f32 	%f96, %f94, %f95;
mov.b32 	%r80, %f96;
mov.u32 	%r81, 2;
shfl.sync.bfly.b32 	%r82|%p25, %r80, %r81, %r70, %r72;
mov.b32 	%f97, %r82;
max.f32 	%f98, %f96, %f97;
mov.b32 	%r83, %f98;
mov.u32 	%r84, 1;
shfl.sync.bfly.b32 	%r85|%p26, %r83, %r84, %r70, %r72;
mov.b32 	%f99, %r85;
")
    mut r = buf_str(b, "max.f32 	%f100, %f98, %f99;
mov.f32 	%f101, 0f42FE0000;
div.rn.f32 	%f9, %f100, %f101;
setp.eq.f32 	%p27, %f9, 0f00000000;
or.pred  	%p29, %p1, %p27;
mov.u16 	%rs4, 0;
@%p29 bra 	$L__BB16_20;
div.rn.f32 	%f102, %f109, %f9;
cvt.rni.f32.f32 	%f103, %f102;
mov.f32 	%f104, 0fC2FE0000;
max.f32 	%f105, %f103, %f104;
min.f32 	%f107, %f105, %f101;
cvt.rzi.s32.f32 	%r86, %f107;
cvt.u16.u32 	%rs4, %r86;
$L__BB16_20:
and.b32  	%r88, %r10, 31;
cvt.u32.u64 	%r89, %rd10;
add.s32 	%r90, %r89, 31;
shr.s32 	%r91, %r90, 5;
cvt.s64.s32 	%rd50, %r91;
mul.lo.s64 	%rd7, %rd50, %rd2;
shl.b64 	%rd51, %rd7, 5;
and.b64  	%rd52, %rd4, 4294967264;
cvt.s64.s32 	%rd53, %rd52;
cvt.u64.u32 	%rd54, %r88;
or.b64  	%rd55, %rd53, %rd54;
add.s64 	%rd56, %rd55, %rd51;
cvta.to.global.u64 	%rd57, %rd12;
add.s64 	%rd58, %rd57, %rd56;
st.global.u8 	[%rd58], %rs4;
setp.ne.s32 	%p30, %r88, 0;
@%p30 bra 	$L__BB16_22;
shl.b64 	%rd59, %rd4, 27;
shr.s64 	%rd60, %rd59, 32;
add.s64 	%rd61, %rd7, %rd60;
cvta.to.global.u64 	%rd62, %rd13;
shl.b64 	%rd63, %rd61, 2;
add.s64 	%rd64, %rd62, %rd63;
st.global.f32 	[%rd64], %f9;
$L__BB16_22:
ret;
}
.visible .entry k_bias(
.param .u64 k_bias_param_0,
.param .u64 k_bias_param_1,
.param .u64 k_bias_param_2,
.param .u64 k_bias_param_3
)
{
.reg .pred 	%p<7>;
.reg .f32 	%f<16>;
.reg .b32 	%r<9>;
.reg .b64 	%rd<76>;
ld.param.u64 	%rd39, [k_bias_param_0];
ld.param.u64 	%rd40, [k_bias_param_1];
ld.param.u64 	%rd37, [k_bias_param_2];
ld.param.u64 	%rd38, [k_bias_param_3];
cvta.to.global.u64 	%rd1, %rd40;
cvta.to.global.u64 	%rd2, %rd39;
mov.u32 	%r1, %ctaid.x;
cvt.u64.u32 	%rd3, %r1;
mov.u32 	%r2, %ntid.x;
cvt.u64.u32 	%rd4, %r2;
mul.wide.u32 	%rd5, %r1, %r2;
")
    mut r = buf_str(b, "mov.u32 	%r3, %tid.x;
cvt.u64.u32 	%rd6, %r3;
add.s64 	%rd72, %rd5, %rd6;
setp.ge.s64 	%p1, %rd72, %rd37;
@%p1 bra 	$L__BB17_10;
mov.u32 	%r4, %ctaid.y;
cvt.u64.u32 	%rd41, %r4;
mul.lo.s64 	%rd8, %rd41, %rd38;
mov.u32 	%r5, %nctaid.x;
cvt.u64.u32 	%rd9, %r5;
mul.lo.s64 	%rd10, %rd9, %rd4;
add.s64 	%rd42, %rd10, %rd37;
add.s64 	%rd43, %rd9, %rd3;
mul.lo.s64 	%rd44, %rd43, %rd4;
add.s64 	%rd45, %rd44, %rd6;
not.b64 	%rd46, %rd45;
add.s64 	%rd11, %rd42, %rd46;
or.b64  	%rd47, %rd11, %rd10;
and.b64  	%rd48, %rd47, -4294967296;
setp.eq.s64 	%p2, %rd48, 0;
@%p2 bra 	$L__BB17_3;
div.u64 	%rd67, %rd11, %rd10;
bra.uni 	$L__BB17_4;
$L__BB17_3:
cvt.u32.u64 	%r6, %rd10;
cvt.u32.u64 	%r7, %rd11;
div.u32 	%r8, %r7, %r6;
cvt.u64.u32 	%rd67, %r8;
$L__BB17_4:
add.s64 	%rd49, %rd67, 1;
and.b64  	%rd71, %rd49, 3;
setp.eq.s64 	%p3, %rd71, 0;
@%p3 bra 	$L__BB17_7;
shl.b64 	%rd50, %rd72, 2;
add.s64 	%rd69, %rd1, %rd50;
shl.b64 	%rd17, %rd10, 2;
add.s64 	%rd51, %rd8, %rd5;
add.s64 	%rd52, %rd51, %rd6;
shl.b64 	%rd53, %rd52, 2;
add.s64 	%rd68, %rd2, %rd53;
$L__BB17_6:
.pragma \"nounroll\";
ld.global.f32 	%f1, [%rd69];
ld.global.f32 	%f2, [%rd68];
add.rn.f32 	%f3, %f2, %f1;
st.global.f32 	[%rd68], %f3;
add.s64 	%rd72, %rd72, %rd10;
add.s64 	%rd69, %rd69, %rd17;
add.s64 	%rd68, %rd68, %rd17;
add.s64 	%rd71, %rd71, -1;
setp.ne.s64 	%p4, %rd71, 0;
@%p4 bra 	$L__BB17_6;
$L__BB17_7:
setp.lt.u64 	%p5, %rd67, 3;
@%p5 bra 	$L__BB17_10;
add.s64 	%rd54, %rd72, %rd8;
shl.b64 	%rd55, %rd54, 2;
add.s64 	%rd74, %rd2, %rd55;
shl.b64 	%rd29, %rd10, 2;
shl.b64 	%rd57, %rd72, 2;
add.s64 	%rd75, %rd1, %rd57;
$L__BB17_9:
ld.global.f32 	%f4, [%rd75];
ld.global.f32 	%f5, [%rd74];
")
    mut r = buf_str(b, "add.rn.f32 	%f6, %f5, %f4;
st.global.f32 	[%rd74], %f6;
add.s64 	%rd58, %rd74, %rd29;
add.s64 	%rd59, %rd75, %rd29;
ld.global.f32 	%f7, [%rd59];
ld.global.f32 	%f8, [%rd58];
add.rn.f32 	%f9, %f8, %f7;
st.global.f32 	[%rd58], %f9;
add.s64 	%rd60, %rd72, %rd10;
add.s64 	%rd61, %rd60, %rd10;
add.s64 	%rd62, %rd58, %rd29;
add.s64 	%rd63, %rd59, %rd29;
ld.global.f32 	%f10, [%rd63];
ld.global.f32 	%f11, [%rd62];
add.rn.f32 	%f12, %f11, %f10;
st.global.f32 	[%rd62], %f12;
add.s64 	%rd64, %rd61, %rd10;
add.s64 	%rd65, %rd62, %rd29;
add.s64 	%rd74, %rd65, %rd29;
add.s64 	%rd66, %rd63, %rd29;
add.s64 	%rd75, %rd66, %rd29;
ld.global.f32 	%f13, [%rd66];
ld.global.f32 	%f14, [%rd65];
add.rn.f32 	%f15, %f14, %f13;
st.global.f32 	[%rd65], %f15;
add.s64 	%rd72, %rd64, %rd10;
setp.lt.s64 	%p6, %rd72, %rd37;
@%p6 bra 	$L__BB17_9;
$L__BB17_10:
ret;
}
.visible .entry k_ple_in(
.param .u64 k_ple_in_param_0,
.param .u64 k_ple_in_param_1,
.param .u64 k_ple_in_param_2,
.param .u64 k_ple_in_param_3,
.param .u32 k_ple_in_param_4,
.param .u32 k_ple_in_param_5,
.param .f32 k_ple_in_param_6,
.param .f64 k_ple_in_param_7,
.param .f32 k_ple_in_param_8
)
.maxntid 1024, 1, 1
{
.reg .pred 	%p<18>;
.reg .f32 	%f<46>;
.reg .b32 	%r<56>;
.reg .f64 	%fd<8>;
.reg .b64 	%rd<28>;
.shared .align 4 .b8 _ZZ8k_ple_inE4part[128];
ld.param.u64 	%rd6, [k_ple_in_param_0];
ld.param.u64 	%rd9, [k_ple_in_param_1];
ld.param.u64 	%rd7, [k_ple_in_param_2];
ld.param.u64 	%rd8, [k_ple_in_param_3];
ld.param.s32 	%rd10, [k_ple_in_param_4];
ld.param.u32 	%r9, [k_ple_in_param_5];
ld.param.f32 	%f9, [k_ple_in_param_6];
ld.param.f64 	%fd1, [k_ple_in_param_7];
ld.param.f32 	%f10, [k_ple_in_param_8];
cvta.to.global.u64 	%rd1, %rd9;
mov.u32 	%r10, %ctaid.y;
cvt.u64.u32 	%rd11, %r10;
mul.lo.s64 	%rd12, %rd10, %rd11;
mov.u32 	%r11, %ctaid.x;
")
    mut r = buf_str(b, "cvt.u64.u32 	%rd13, %r11;
add.s64 	%rd14, %rd12, %rd13;
cvt.s64.s32 	%rd15, %r9;
mul.lo.s64 	%rd2, %rd14, %rd15;
mov.u32 	%r55, %tid.x;
mov.f32 	%f44, 0f00000000;
setp.lt.s32 	%p1, %r55, %r9;
@%p1 bra 	$L__BB18_1;
bra.uni 	$L__BB18_3;
$L__BB18_1:
mov.u32 	%r2, %ntid.x;
mov.u32 	%r54, %r55;
$L__BB18_2:
cvt.s64.s32 	%rd16, %r54;
add.s64 	%rd17, %rd2, %rd16;
shl.b64 	%rd18, %rd17, 2;
add.s64 	%rd19, %rd1, %rd18;
ld.global.f32 	%f13, [%rd19];
mul.rn.f32 	%f14, %f13, %f9;
fma.rn.f32 	%f44, %f14, %f14, %f44;
add.s32 	%r54, %r54, %r2;
setp.lt.s32 	%p2, %r54, %r9;
@%p2 bra 	$L__BB18_2;
$L__BB18_3:
mov.b32 	%r12, %f44;
mov.u32 	%r13, 31;
mov.u32 	%r14, 16;
mov.u32 	%r15, -1;
shfl.sync.bfly.b32 	%r16|%p3, %r12, %r14, %r13, %r15;
mov.b32 	%f15, %r16;
add.f32 	%f16, %f44, %f15;
mov.b32 	%r17, %f16;
mov.u32 	%r18, 8;
shfl.sync.bfly.b32 	%r19|%p4, %r17, %r18, %r13, %r15;
mov.b32 	%f17, %r19;
add.f32 	%f18, %f16, %f17;
mov.b32 	%r20, %f18;
mov.u32 	%r21, 4;
shfl.sync.bfly.b32 	%r22|%p5, %r20, %r21, %r13, %r15;
mov.b32 	%f19, %r22;
add.f32 	%f20, %f18, %f19;
mov.b32 	%r23, %f20;
mov.u32 	%r24, 2;
shfl.sync.bfly.b32 	%r25|%p6, %r23, %r24, %r13, %r15;
mov.b32 	%f21, %r25;
add.f32 	%f22, %f20, %f21;
mov.b32 	%r26, %f22;
mov.u32 	%r27, 1;
shfl.sync.bfly.b32 	%r28|%p7, %r26, %r27, %r13, %r15;
mov.b32 	%f23, %r28;
add.f32 	%f4, %f22, %f23;
mov.u32 	%r5, %ntid.x;
bar.sync 	0;
and.b32  	%r6, %r55, 31;
setp.ne.s32 	%p8, %r6, 0;
@%p8 bra 	$L__BB18_5;
shr.u32 	%r29, %r55, 3;
and.b32  	%r30, %r29, 536870908;
mov.u32 	%r31, _ZZ8k_ple_inE4part;
add.s32 	%r32, %r31, %r30;
st.shared.f32 	[%r32], %f4;
$L__BB18_5:
bar.sync 	0;
shr.u32 	%r33, %r5, 5;
")
    mut r = buf_str(b, "setp.ge.u32 	%p9, %r6, %r33;
mov.f32 	%f45, 0f00000000;
@%p9 bra 	$L__BB18_7;
shl.b32 	%r34, %r6, 2;
mov.u32 	%r35, _ZZ8k_ple_inE4part;
add.s32 	%r36, %r35, %r34;
ld.shared.f32 	%f45, [%r36];
$L__BB18_7:
mov.b32 	%r37, %f45;
mov.u32 	%r38, 31;
mov.u32 	%r39, 16;
mov.u32 	%r40, -1;
shfl.sync.bfly.b32 	%r41|%p10, %r37, %r39, %r38, %r40;
mov.b32 	%f25, %r41;
add.f32 	%f26, %f45, %f25;
mov.b32 	%r42, %f26;
mov.u32 	%r43, 8;
shfl.sync.bfly.b32 	%r44|%p11, %r42, %r43, %r38, %r40;
mov.b32 	%f27, %r44;
add.f32 	%f28, %f26, %f27;
mov.b32 	%r45, %f28;
mov.u32 	%r46, 4;
shfl.sync.bfly.b32 	%r47|%p12, %r45, %r46, %r38, %r40;
mov.b32 	%f29, %r47;
add.f32 	%f30, %f28, %f29;
mov.b32 	%r48, %f30;
mov.u32 	%r49, 2;
shfl.sync.bfly.b32 	%r50|%p13, %r48, %r49, %r38, %r40;
mov.b32 	%f31, %r50;
add.f32 	%f32, %f30, %f31;
mov.b32 	%r51, %f32;
mov.u32 	%r52, 1;
shfl.sync.bfly.b32 	%r53|%p14, %r51, %r52, %r38, %r40;
mov.b32 	%f33, %r53;
add.f32 	%f7, %f32, %f33;
bar.sync 	0;
setp.ne.s32 	%p15, %r55, 0;
@%p15 bra 	$L__BB18_9;
cvt.f64.f32 	%fd2, %f7;
cvt.rn.f64.s32 	%fd3, %r9;
div.rn.f64 	%fd4, %fd2, %fd3;
add.f64 	%fd5, %fd4, %fd1;
sqrt.rn.f64 	%fd6, %fd5;
rcp.rn.f64 	%fd7, %fd6;
cvt.rn.f32.f64 	%f34, %fd7;
st.shared.f32 	[_ZZ8k_ple_inE4part], %f34;
$L__BB18_9:
setp.ge.s32 	%p16, %r55, %r9;
bar.sync 	0;
@%p16 bra 	$L__BB18_12;
ld.shared.f32 	%f8, [_ZZ8k_ple_inE4part];
cvta.to.global.u64 	%rd3, %rd8;
cvta.to.global.u64 	%rd4, %rd7;
cvta.to.global.u64 	%rd5, %rd6;
$L__BB18_11:
cvt.s64.s32 	%rd20, %r55;
add.s64 	%rd21, %rd2, %rd20;
shl.b64 	%rd22, %rd21, 2;
add.s64 	%rd23, %rd1, %rd22;
ld.global.f32 	%f35, [%rd23];
mul.rn.f32 	%f36, %f35, %f9;
mul.rn.f32 	%f37, %f36, %f8;
mul.wide.s32 	%rd24, %r55, 4;
add.s64 	%rd25, %rd3, %rd24;
")
    mut r = buf_str(b, "ld.global.f32 	%f38, [%rd25];
mul.rn.f32 	%f39, %f37, %f38;
add.s64 	%rd26, %rd4, %rd22;
ld.global.f32 	%f40, [%rd26];
add.rn.f32 	%f41, %f39, %f40;
mul.rn.f32 	%f42, %f41, %f10;
add.s64 	%rd27, %rd5, %rd22;
st.global.f32 	[%rd27], %f42;
add.s32 	%r55, %r55, %r5;
setp.lt.s32 	%p17, %r55, %r9;
@%p17 bra 	$L__BB18_11;
$L__BB18_12:
ret;
}
.visible .entry k_ple_gate(
.param .u64 k_ple_gate_param_0,
.param .u64 k_ple_gate_param_1,
.param .u32 k_ple_gate_param_2,
.param .u32 k_ple_gate_param_3,
.param .u32 k_ple_gate_param_4,
.param .u32 k_ple_gate_param_5,
.param .u64 k_ple_gate_param_6,
.param .u64 k_ple_gate_param_7,
.param .u64 k_ple_gate_param_8
)
{
.reg .pred 	%p<30>;
.reg .b16 	%rs<5>;
.reg .f32 	%f<90>;
.reg .b32 	%r<91>;
.reg .b64 	%rd<51>;
.shared .align 4 .b8 _ZZ10k_ple_gateE3red[128];
ld.param.u64 	%rd6, [k_ple_gate_param_0];
ld.param.u64 	%rd7, [k_ple_gate_param_1];
ld.param.u32 	%r9, [k_ple_gate_param_2];
ld.param.u32 	%r10, [k_ple_gate_param_3];
ld.param.u32 	%r11, [k_ple_gate_param_4];
ld.param.u32 	%r12, [k_ple_gate_param_5];
ld.param.u64 	%rd8, [k_ple_gate_param_6];
ld.param.u64 	%rd9, [k_ple_gate_param_7];
ld.param.u64 	%rd10, [k_ple_gate_param_8];
cvta.to.global.u64 	%rd1, %rd10;
mov.u32 	%r13, %ctaid.y;
cvt.u64.u32 	%rd2, %r13;
mov.u32 	%r14, %ntid.x;
mov.u32 	%r15, %ctaid.x;
mul.lo.s32 	%r1, %r15, %r14;
mov.u32 	%r2, %tid.x;
add.s32 	%r3, %r1, %r2;
setp.ge.s32 	%p1, %r3, %r11;
mov.f32 	%f89, 0f00000000;
@%p1 bra 	$L__BB19_2;
cvta.to.global.u64 	%rd11, %rd6;
cvt.s64.s32 	%rd12, %r11;
mul.lo.s64 	%rd13, %rd12, %rd2;
cvt.s64.s32 	%rd14, %r3;
add.s64 	%rd15, %rd13, %rd14;
shl.b64 	%rd16, %rd15, 2;
add.s64 	%rd17, %rd11, %rd16;
ld.global.f32 	%f7, [%rd17];
mul.f32 	%f8, %f7, 0f3F000000;
mul.f32 	%f9, %f7, 0f3D372713;
mul.f32 	%f10, %f7, %f9;
fma.rn.f32 	%f11, %f7, %f10, %f7;
")
    mut r = buf_str(b, "mul.f32 	%f12, %f11, 0f3F4C422A;
abs.f32 	%f13, %f12;
mul.f32 	%f14, %f13, 0f4038AA3B;
ex2.approx.ftz.f32 	%f15, %f14;
add.f32 	%f16, %f15, 0f3F800000;
mov.f32 	%f17, 0f3F800000;
rcp.approx.ftz.f32 	%f18, %f16;
mov.f32 	%f19, 0fC0000000;
fma.rn.f32 	%f20, %f18, %f19, %f17;
setp.ge.f32 	%p2, %f13, 0f41102CB4;
selp.f32 	%f21, 0f3F800000, %f20, %p2;
copysign.f32 	%f22, %f12, %f21;
mul.f32 	%f23, %f12, %f12;
mov.f32 	%f24, 0fBD563CAE;
mov.f32 	%f25, 0f3C80F082;
fma.rn.f32 	%f26, %f25, %f23, %f24;
mov.f32 	%f27, 0f3E085941;
fma.rn.f32 	%f28, %f26, %f23, %f27;
mov.f32 	%f29, 0fBEAAA9ED;
fma.rn.f32 	%f30, %f28, %f23, %f29;
mov.f32 	%f31, 0f00000000;
fma.rn.f32 	%f32, %f30, %f23, %f31;
fma.rn.f32 	%f33, %f32, %f12, %f12;
setp.ge.f32 	%p3, %f13, 0f3F19999A;
selp.f32 	%f34, %f22, %f33, %p3;
add.f32 	%f35, %f34, 0f3F800000;
mul.f32 	%f36, %f8, %f35;
cvt.s64.s32 	%rd18, %r10;
mul.lo.s64 	%rd19, %rd18, %rd2;
cvt.s64.s32 	%rd20, %r9;
add.s64 	%rd21, %rd19, %rd20;
mul.lo.s64 	%rd22, %rd21, %rd12;
add.s64 	%rd23, %rd22, %rd14;
cvta.to.global.u64 	%rd24, %rd7;
shl.b64 	%rd25, %rd23, 2;
add.s64 	%rd26, %rd24, %rd25;
ld.global.f32 	%f37, [%rd26];
mul.rn.f32 	%f89, %f36, %f37;
st.global.f32 	[%rd17], %f89;
$L__BB19_2:
setp.eq.s32 	%p4, %r12, 1;
@%p4 bra 	$L__BB19_14;
setp.ne.s32 	%p5, %r12, 2;
@%p5 bra 	$L__BB19_19;
shr.u32 	%r4, %r2, 5;
abs.f32 	%f38, %f89;
mov.b32 	%r16, %f38;
mov.u32 	%r17, 31;
mov.u32 	%r18, 16;
mov.u32 	%r19, -1;
shfl.sync.bfly.b32 	%r20|%p6, %r16, %r18, %r17, %r19;
mov.b32 	%f39, %r20;
max.f32 	%f40, %f38, %f39;
mov.b32 	%r21, %f40;
mov.u32 	%r22, 8;
shfl.sync.bfly.b32 	%r23|%p7, %r21, %r22, %r17, %r19;
mov.b32 	%f41, %r23;
max.f32 	%f42, %f40, %f41;
mov.b32 	%r24, %f42;
mov.u32 	%r25, 4;
shfl.sync.bfly.b32 	%r26|%p8, %r24, %r25, %r17, %r19;
mov.b32 	%f43, %r26;
max.f32 	%f44, %f42, %f43;
mov.b32 	%r27, %f44;
")
    mut r = buf_str(b, "mov.u32 	%r28, 2;
shfl.sync.bfly.b32 	%r29|%p9, %r27, %r28, %r17, %r19;
mov.b32 	%f45, %r29;
max.f32 	%f46, %f44, %f45;
mov.b32 	%r30, %f46;
mov.u32 	%r31, 1;
shfl.sync.bfly.b32 	%r32|%p10, %r30, %r31, %r17, %r19;
mov.b32 	%f47, %r32;
max.f32 	%f3, %f46, %f47;
bar.sync 	0;
and.b32  	%r33, %r2, 31;
setp.ne.s32 	%p11, %r33, 0;
@%p11 bra 	$L__BB19_6;
shl.b32 	%r34, %r4, 2;
mov.u32 	%r35, _ZZ10k_ple_gateE3red;
add.s32 	%r36, %r35, %r34;
st.shared.f32 	[%r36], %f3;
$L__BB19_6:
bar.sync 	0;
shl.b32 	%r38, %r4, 2;
and.b32  	%r39, %r38, 536870880;
mov.u32 	%r40, _ZZ10k_ple_gateE3red;
add.s32 	%r41, %r40, %r39;
ld.shared.f32 	%f48, [%r41];
mov.u32 	%r90, 0;
max.f32 	%f49, %f3, %f48;
ld.shared.f32 	%f50, [%r41+4];
max.f32 	%f51, %f49, %f50;
ld.shared.f32 	%f52, [%r41+8];
max.f32 	%f53, %f51, %f52;
ld.shared.f32 	%f54, [%r41+12];
max.f32 	%f55, %f53, %f54;
ld.shared.f32 	%f56, [%r41+16];
max.f32 	%f57, %f55, %f56;
ld.shared.f32 	%f58, [%r41+20];
max.f32 	%f59, %f57, %f58;
ld.shared.f32 	%f60, [%r41+24];
max.f32 	%f61, %f59, %f60;
ld.shared.f32 	%f62, [%r41+28];
max.f32 	%f63, %f61, %f62;
mov.f32 	%f64, 0f42FE0000;
div.rn.f32 	%f4, %f63, %f64;
setp.eq.f32 	%p12, %f4, 0f00000000;
@%p12 bra 	$L__BB19_8;
div.rn.f32 	%f65, %f89, %f4;
cvt.rni.f32.f32 	%f66, %f65;
mov.f32 	%f67, 0fC2FE0000;
max.f32 	%f68, %f66, %f67;
min.f32 	%f70, %f68, %f64;
cvt.rzi.s32.f32 	%r90, %f70;
$L__BB19_8:
shr.s32 	%r42, %r11, 8;
mov.u32 	%r43, 8;
cvt.s64.s32 	%rd27, %r42;
mul.lo.s64 	%rd28, %rd27, %rd2;
shr.s32 	%r44, %r3, 8;
cvt.s64.s32 	%rd29, %r44;
add.s64 	%rd30, %rd28, %rd29;
mul.lo.s64 	%rd3, %rd30, 304;
and.b32  	%r45, %r2, 255;
cvt.u64.u32 	%rd4, %r45;
add.s64 	%rd31, %rd3, %rd4;
add.s64 	%rd32, %rd1, %rd31;
st.global.u8 	[%rd32], %r90;
")
    mut r = buf_str(b, "mov.u32 	%r46, 31;
mov.u32 	%r47, 1;
mov.u32 	%r48, -1;
shfl.sync.bfly.b32 	%r49|%p13, %r90, %r47, %r46, %r48;
add.s32 	%r50, %r49, %r90;
mov.u32 	%r51, 2;
shfl.sync.bfly.b32 	%r52|%p14, %r50, %r51, %r46, %r48;
add.s32 	%r53, %r50, %r52;
mov.u32 	%r54, 4;
shfl.sync.bfly.b32 	%r55|%p15, %r53, %r54, %r46, %r48;
add.s32 	%r56, %r53, %r55;
shfl.sync.bfly.b32 	%r57|%p16, %r56, %r43, %r46, %r48;
add.s32 	%r7, %r56, %r57;
and.b32  	%r58, %r2, 15;
setp.ne.s32 	%p17, %r58, 0;
@%p17 bra 	$L__BB19_10;
cvt.u32.u64 	%r59, %rd4;
add.s64 	%rd33, %rd1, %rd3;
shr.u32 	%r60, %r59, 4;
mul.wide.u32 	%rd34, %r60, 2;
add.s64 	%rd35, %rd33, %rd34;
st.global.u16 	[%rd35+256], %r7;
$L__BB19_10:
cvt.u32.u64 	%r61, %rd4;
setp.ne.s32 	%p18, %r61, 0;
@%p18 bra 	$L__BB19_12;
add.s64 	%rd36, %rd1, %rd3;
st.global.f32 	[%rd36+288], %f4;
$L__BB19_12:
setp.gt.u32 	%p19, %r61, 2;
@%p19 bra 	$L__BB19_19;
add.s64 	%rd37, %rd1, %rd3;
shl.b64 	%rd38, %rd4, 2;
add.s64 	%rd39, %rd37, %rd38;
mov.u32 	%r63, 0;
st.global.u32 	[%rd39+292], %r63;
bra.uni 	$L__BB19_19;
$L__BB19_14:
and.b32  	%r64, %r2, -32;
add.s32 	%r65, %r1, %r64;
add.s32 	%r8, %r11, 31;
and.b32  	%r66, %r8, -32;
setp.ge.u32 	%p20, %r65, %r66;
@%p20 bra 	$L__BB19_19;
abs.f32 	%f71, %f89;
mov.b32 	%r67, %f71;
mov.u32 	%r68, 31;
mov.u32 	%r69, 16;
mov.u32 	%r70, -1;
shfl.sync.bfly.b32 	%r71|%p22, %r67, %r69, %r68, %r70;
mov.b32 	%f72, %r71;
max.f32 	%f73, %f71, %f72;
mov.b32 	%r72, %f73;
mov.u32 	%r73, 8;
shfl.sync.bfly.b32 	%r74|%p23, %r72, %r73, %r68, %r70;
mov.b32 	%f74, %r74;
max.f32 	%f75, %f73, %f74;
mov.b32 	%r75, %f75;
mov.u32 	%r76, 4;
shfl.sync.bfly.b32 	%r77|%p24, %r75, %r76, %r68, %r70;
mov.b32 	%f76, %r77;
max.f32 	%f77, %f75, %f76;
mov.b32 	%r78, %f77;
mov.u32 	%r79, 2;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r80|%p25, %r78, %r79, %r68, %r70;
mov.b32 	%f78, %r80;
max.f32 	%f79, %f77, %f78;
mov.b32 	%r81, %f79;
mov.u32 	%r82, 1;
shfl.sync.bfly.b32 	%r83|%p26, %r81, %r82, %r68, %r70;
mov.b32 	%f80, %r83;
max.f32 	%f81, %f79, %f80;
mov.f32 	%f82, 0f42FE0000;
div.rn.f32 	%f5, %f81, %f82;
setp.eq.f32 	%p27, %f5, 0f00000000;
or.pred  	%p28, %p1, %p27;
mov.u16 	%rs4, 0;
@%p28 bra 	$L__BB19_17;
div.rn.f32 	%f83, %f89, %f5;
cvt.rni.f32.f32 	%f84, %f83;
mov.f32 	%f85, 0fC2FE0000;
max.f32 	%f86, %f84, %f85;
min.f32 	%f88, %f86, %f82;
cvt.rzi.s32.f32 	%r84, %f88;
cvt.u16.u32 	%rs4, %r84;
$L__BB19_17:
and.b32  	%r85, %r2, 31;
shr.s32 	%r86, %r8, 5;
cvt.s64.s32 	%rd40, %r86;
mul.lo.s64 	%rd5, %rd40, %rd2;
shl.b64 	%rd41, %rd5, 5;
and.b32  	%r87, %r3, -32;
or.b32  	%r88, %r87, %r85;
cvt.s64.s32 	%rd42, %r88;
add.s64 	%rd43, %rd41, %rd42;
cvta.to.global.u64 	%rd44, %rd8;
add.s64 	%rd45, %rd44, %rd43;
st.global.u8 	[%rd45], %rs4;
setp.ne.s32 	%p29, %r85, 0;
@%p29 bra 	$L__BB19_19;
shr.s32 	%r89, %r3, 5;
cvt.s64.s32 	%rd46, %r89;
add.s64 	%rd47, %rd5, %rd46;
cvta.to.global.u64 	%rd48, %rd9;
shl.b64 	%rd49, %rd47, 2;
add.s64 	%rd50, %rd48, %rd49;
st.global.f32 	[%rd50], %f5;
$L__BB19_19:
ret;
}
.visible .entry k_logits(
.param .u64 k_logits_param_0,
.param .u32 k_logits_param_1,
.param .f32 k_logits_param_2,
.param .f32 k_logits_param_3,
.param .u32 k_logits_param_4,
.param .u64 k_logits_param_5,
.param .u64 k_logits_param_6
)
{
.reg .pred 	%p<88>;
.reg .f32 	%f<112>;
.reg .b32 	%r<146>;
.reg .b64 	%rd<25>;
.shared .align 4 .b8 _ZZ8k_logitsE2bv[128];
.shared .align 4 .b8 _ZZ8k_logitsE2bi[128];
ld.param.u64 	%rd6, [k_logits_param_0];
ld.param.u32 	%r63, [k_logits_param_1];
")
    mut r = buf_str(b, "ld.param.f32 	%f36, [k_logits_param_2];
ld.param.f32 	%f37, [k_logits_param_3];
ld.param.u32 	%r64, [k_logits_param_4];
ld.param.u64 	%rd4, [k_logits_param_5];
ld.param.u64 	%rd5, [k_logits_param_6];
cvta.to.global.u64 	%rd1, %rd6;
mov.u32 	%r1, %ctaid.y;
cvt.u64.u32 	%rd7, %r1;
cvt.s64.s32 	%rd8, %r63;
mul.lo.s64 	%rd2, %rd8, %rd7;
mov.u32 	%r2, %ctaid.x;
mul.lo.s32 	%r65, %r2, %r64;
add.s32 	%r66, %r65, %r64;
min.s32 	%r3, %r66, %r63;
mov.u32 	%r4, %tid.x;
add.s32 	%r117, %r65, %r4;
setp.ge.s32 	%p1, %r117, %r3;
mov.u32 	%r126, 2147483647;
mov.f32 	%f100, 0fFF800000;
@%p1 bra 	$L__BB20_20;
setp.neu.f32 	%p2, %f36, 0f3F800000;
mov.u32 	%r6, %ntid.x;
@%p2 bra 	$L__BB20_13;
bra.uni 	$L__BB20_2;
$L__BB20_13:
mov.f32 	%f100, 0fFF800000;
mov.u32 	%r126, 2147483647;
$L__BB20_14:
cvt.s64.s32 	%rd17, %r117;
add.s64 	%rd18, %rd2, %rd17;
shl.b64 	%rd19, %rd18, 2;
add.s64 	%rd3, %rd1, %rd19;
ld.global.f32 	%f67, [%rd3];
mul.rn.f32 	%f98, %f67, %f36;
setp.leu.f32 	%p16, %f37, 0f00000000;
@%p16 bra 	$L__BB20_16;
mov.f32 	%f68, 0f3F800000;
div.rn.f32 	%f69, %f68, %f37;
mul.rn.f32 	%f70, %f98, %f69;
abs.f32 	%f71, %f70;
mul.f32 	%f72, %f71, 0f4038AA3B;
ex2.approx.ftz.f32 	%f73, %f72;
add.f32 	%f74, %f73, 0f3F800000;
rcp.approx.ftz.f32 	%f75, %f74;
mov.f32 	%f76, 0fC0000000;
fma.rn.f32 	%f77, %f75, %f76, %f68;
setp.ge.f32 	%p17, %f71, 0f41102CB4;
selp.f32 	%f78, 0f3F800000, %f77, %p17;
copysign.f32 	%f79, %f70, %f78;
mul.f32 	%f80, %f70, %f70;
mov.f32 	%f81, 0fBD563CAE;
mov.f32 	%f82, 0f3C80F082;
fma.rn.f32 	%f83, %f82, %f80, %f81;
mov.f32 	%f84, 0f3E085941;
fma.rn.f32 	%f85, %f83, %f80, %f84;
mov.f32 	%f86, 0fBEAAA9ED;
fma.rn.f32 	%f87, %f85, %f80, %f86;
mov.f32 	%f88, 0f00000000;
fma.rn.f32 	%f89, %f87, %f80, %f88;
fma.rn.f32 	%f90, %f89, %f70, %f70;
setp.ge.f32 	%p18, %f71, 0f3F19999A;
selp.f32 	%f91, %f79, %f90, %p18;
mul.rn.f32 	%f98, %f91, %f37;
$L__BB20_16:
")
    mut r = buf_str(b, "st.global.f32 	[%rd3], %f98;
setp.lt.f32 	%p19, %f100, %f98;
@%p19 bra 	$L__BB20_18;
setp.neu.f32 	%p20, %f100, %f98;
setp.le.s32 	%p21, %r126, %r117;
or.pred  	%p22, %p21, %p20;
@%p22 bra 	$L__BB20_19;
$L__BB20_18:
mov.f32 	%f100, %f98;
mov.u32 	%r126, %r117;
$L__BB20_19:
add.s32 	%r117, %r117, %r6;
setp.lt.s32 	%p23, %r117, %r3;
@%p23 bra 	$L__BB20_14;
bra.uni 	$L__BB20_20;
$L__BB20_2:
setp.gt.f32 	%p3, %f37, 0f00000000;
@%p3 bra 	$L__BB20_8;
bra.uni 	$L__BB20_3;
$L__BB20_8:
mov.f32 	%f41, 0f3F800000;
div.rn.f32 	%f4, %f41, %f37;
mov.f32 	%f100, 0fFF800000;
mov.u32 	%r126, 2147483647;
$L__BB20_9:
cvt.s64.s32 	%rd13, %r117;
add.s64 	%rd14, %rd2, %rd13;
shl.b64 	%rd15, %rd14, 2;
add.s64 	%rd16, %rd1, %rd15;
ld.global.f32 	%f42, [%rd16];
mul.rn.f32 	%f43, %f42, %f4;
abs.f32 	%f44, %f43;
mul.f32 	%f45, %f44, 0f4038AA3B;
ex2.approx.ftz.f32 	%f46, %f45;
add.f32 	%f47, %f46, 0f3F800000;
rcp.approx.ftz.f32 	%f49, %f47;
mov.f32 	%f50, 0fC0000000;
fma.rn.f32 	%f51, %f49, %f50, %f41;
setp.ge.f32 	%p9, %f44, 0f41102CB4;
selp.f32 	%f52, 0f3F800000, %f51, %p9;
copysign.f32 	%f53, %f43, %f52;
mul.f32 	%f54, %f43, %f43;
mov.f32 	%f55, 0fBD563CAE;
mov.f32 	%f56, 0f3C80F082;
fma.rn.f32 	%f57, %f56, %f54, %f55;
mov.f32 	%f58, 0f3E085941;
fma.rn.f32 	%f59, %f57, %f54, %f58;
mov.f32 	%f60, 0fBEAAA9ED;
fma.rn.f32 	%f61, %f59, %f54, %f60;
mov.f32 	%f62, 0f00000000;
fma.rn.f32 	%f63, %f61, %f54, %f62;
fma.rn.f32 	%f64, %f63, %f43, %f43;
setp.ge.f32 	%p10, %f44, 0f3F19999A;
selp.f32 	%f65, %f53, %f64, %p10;
mul.rn.f32 	%f6, %f65, %f37;
st.global.f32 	[%rd16], %f6;
setp.lt.f32 	%p11, %f100, %f6;
@%p11 bra 	$L__BB20_11;
setp.neu.f32 	%p12, %f100, %f6;
setp.le.s32 	%p13, %r126, %r117;
or.pred  	%p14, %p13, %p12;
@%p14 bra 	$L__BB20_12;
$L__BB20_11:
mov.f32 	%f100, %f6;
")
    mut r = buf_str(b, "mov.u32 	%r126, %r117;
$L__BB20_12:
add.s32 	%r117, %r117, %r6;
setp.lt.s32 	%p15, %r117, %r3;
@%p15 bra 	$L__BB20_9;
bra.uni 	$L__BB20_20;
$L__BB20_3:
mov.f32 	%f100, 0fFF800000;
mov.u32 	%r126, 2147483647;
$L__BB20_4:
cvt.s64.s32 	%rd9, %r117;
add.s64 	%rd10, %rd2, %rd9;
shl.b64 	%rd11, %rd10, 2;
add.s64 	%rd12, %rd1, %rd11;
ld.global.f32 	%f2, [%rd12];
setp.lt.f32 	%p4, %f100, %f2;
@%p4 bra 	$L__BB20_6;
setp.neu.f32 	%p5, %f100, %f2;
setp.le.s32 	%p6, %r126, %r117;
or.pred  	%p7, %p6, %p5;
@%p7 bra 	$L__BB20_7;
$L__BB20_6:
mov.f32 	%f100, %f2;
mov.u32 	%r126, %r117;
$L__BB20_7:
add.s32 	%r117, %r117, %r6;
setp.lt.s32 	%p8, %r117, %r3;
@%p8 bra 	$L__BB20_4;
$L__BB20_20:
mov.b32 	%r129, %f100;
mov.u32 	%r70, 31;
mov.u32 	%r71, 16;
mov.u32 	%r72, -1;
shfl.sync.bfly.b32 	%r21|%p24, %r129, %r71, %r70, %r72;
mov.b32 	%f14, %r21;
shfl.sync.bfly.b32 	%r22|%p25, %r126, %r71, %r70, %r72;
setp.lt.f32 	%p26, %f100, %f14;
@%p26 bra 	$L__BB20_22;
setp.neu.f32 	%p27, %f100, %f14;
setp.le.s32 	%p28, %r126, %r22;
or.pred  	%p29, %p27, %p28;
@%p29 bra 	$L__BB20_23;
$L__BB20_22:
mov.u32 	%r129, %r21;
mov.f32 	%f100, %f14;
mov.u32 	%r126, %r22;
$L__BB20_23:
mov.u32 	%r73, 31;
mov.u32 	%r74, 8;
mov.u32 	%r75, -1;
shfl.sync.bfly.b32 	%r25|%p30, %r129, %r74, %r73, %r75;
mov.b32 	%f16, %r25;
shfl.sync.bfly.b32 	%r26|%p31, %r126, %r74, %r73, %r75;
setp.lt.f32 	%p32, %f100, %f16;
@%p32 bra 	$L__BB20_25;
setp.neu.f32 	%p33, %f100, %f16;
setp.le.s32 	%p34, %r126, %r26;
or.pred  	%p35, %p33, %p34;
@%p35 bra 	$L__BB20_26;
$L__BB20_25:
mov.u32 	%r129, %r25;
mov.f32 	%f100, %f16;
mov.u32 	%r126, %r26;
$L__BB20_26:
")
    mut r = buf_str(b, "mov.u32 	%r76, 31;
mov.u32 	%r77, 4;
mov.u32 	%r78, -1;
shfl.sync.bfly.b32 	%r29|%p36, %r129, %r77, %r76, %r78;
mov.b32 	%f18, %r29;
shfl.sync.bfly.b32 	%r30|%p37, %r126, %r77, %r76, %r78;
setp.lt.f32 	%p38, %f100, %f18;
@%p38 bra 	$L__BB20_28;
setp.neu.f32 	%p39, %f100, %f18;
setp.le.s32 	%p40, %r126, %r30;
or.pred  	%p41, %p39, %p40;
@%p41 bra 	$L__BB20_29;
$L__BB20_28:
mov.u32 	%r129, %r29;
mov.f32 	%f100, %f18;
mov.u32 	%r126, %r30;
$L__BB20_29:
mov.u32 	%r79, 31;
mov.u32 	%r80, 2;
mov.u32 	%r81, -1;
shfl.sync.bfly.b32 	%r33|%p42, %r129, %r80, %r79, %r81;
mov.b32 	%f20, %r33;
shfl.sync.bfly.b32 	%r34|%p43, %r126, %r80, %r79, %r81;
setp.lt.f32 	%p44, %f100, %f20;
@%p44 bra 	$L__BB20_31;
setp.neu.f32 	%p45, %f100, %f20;
setp.le.s32 	%p46, %r126, %r34;
or.pred  	%p47, %p45, %p46;
@%p47 bra 	$L__BB20_32;
$L__BB20_31:
mov.u32 	%r129, %r33;
mov.f32 	%f100, %f20;
mov.u32 	%r126, %r34;
$L__BB20_32:
mov.u32 	%r82, 31;
mov.u32 	%r83, 1;
mov.u32 	%r84, -1;
shfl.sync.bfly.b32 	%r85|%p48, %r129, %r83, %r82, %r84;
mov.b32 	%f22, %r85;
shfl.sync.bfly.b32 	%r37|%p49, %r126, %r83, %r82, %r84;
setp.lt.f32 	%p50, %f100, %f22;
@%p50 bra 	$L__BB20_34;
setp.neu.f32 	%p51, %f100, %f22;
setp.le.s32 	%p52, %r126, %r37;
or.pred  	%p53, %p51, %p52;
@%p53 bra 	$L__BB20_35;
$L__BB20_34:
mov.f32 	%f100, %f22;
mov.u32 	%r126, %r37;
$L__BB20_35:
shr.u32 	%r39, %r4, 5;
and.b32  	%r40, %r4, 31;
setp.ne.s32 	%p54, %r40, 0;
@%p54 bra 	$L__BB20_37;
shl.b32 	%r86, %r39, 2;
mov.u32 	%r87, _ZZ8k_logitsE2bv;
add.s32 	%r88, %r87, %r86;
st.shared.f32 	[%r88], %f100;
mov.u32 	%r89, _ZZ8k_logitsE2bi;
add.s32 	%r90, %r89, %r86;
st.shared.u32 	[%r90], %r126;
$L__BB20_37:
bar.sync 	0;
setp.ne.s32 	%p55, %r39, 0;
")
    mut r = buf_str(b, "@%p55 bra 	$L__BB20_57;
mov.u32 	%r92, %ntid.x;
shr.u32 	%r93, %r92, 5;
setp.ge.u32 	%p56, %r40, %r93;
mov.u32 	%r138, 2147483647;
mov.f32 	%f107, 0fFF800000;
@%p56 bra 	$L__BB20_40;
shl.b32 	%r94, %r40, 2;
mov.u32 	%r95, _ZZ8k_logitsE2bv;
add.s32 	%r96, %r95, %r94;
ld.shared.f32 	%f107, [%r96];
mov.u32 	%r97, _ZZ8k_logitsE2bi;
add.s32 	%r98, %r97, %r94;
ld.shared.u32 	%r138, [%r98];
$L__BB20_40:
mov.b32 	%r139, %f107;
mov.u32 	%r99, 31;
mov.u32 	%r100, 16;
mov.u32 	%r101, -1;
shfl.sync.bfly.b32 	%r44|%p57, %r139, %r100, %r99, %r101;
mov.b32 	%f26, %r44;
shfl.sync.bfly.b32 	%r45|%p58, %r138, %r100, %r99, %r101;
setp.lt.f32 	%p59, %f107, %f26;
@%p59 bra 	$L__BB20_42;
setp.neu.f32 	%p60, %f107, %f26;
setp.le.s32 	%p61, %r138, %r45;
or.pred  	%p62, %p60, %p61;
@%p62 bra 	$L__BB20_43;
$L__BB20_42:
mov.u32 	%r139, %r44;
mov.f32 	%f107, %f26;
mov.u32 	%r138, %r45;
$L__BB20_43:
mov.u32 	%r102, 31;
mov.u32 	%r103, 8;
mov.u32 	%r104, -1;
shfl.sync.bfly.b32 	%r48|%p63, %r139, %r103, %r102, %r104;
mov.b32 	%f28, %r48;
shfl.sync.bfly.b32 	%r49|%p64, %r138, %r103, %r102, %r104;
setp.lt.f32 	%p65, %f107, %f28;
@%p65 bra 	$L__BB20_45;
setp.neu.f32 	%p66, %f107, %f28;
setp.le.s32 	%p67, %r138, %r49;
or.pred  	%p68, %p66, %p67;
@%p68 bra 	$L__BB20_46;
$L__BB20_45:
mov.u32 	%r139, %r48;
mov.f32 	%f107, %f28;
mov.u32 	%r138, %r49;
$L__BB20_46:
mov.u32 	%r105, 31;
mov.u32 	%r106, 4;
mov.u32 	%r107, -1;
shfl.sync.bfly.b32 	%r52|%p69, %r139, %r106, %r105, %r107;
mov.b32 	%f30, %r52;
shfl.sync.bfly.b32 	%r53|%p70, %r138, %r106, %r105, %r107;
setp.lt.f32 	%p71, %f107, %f30;
@%p71 bra 	$L__BB20_48;
setp.neu.f32 	%p72, %f107, %f30;
setp.le.s32 	%p73, %r138, %r53;
or.pred  	%p74, %p72, %p73;
@%p74 bra 	$L__BB20_49;
$L__BB20_48:
mov.u32 	%r139, %r52;
")
    mut r = buf_str(b, "mov.f32 	%f107, %f30;
mov.u32 	%r138, %r53;
$L__BB20_49:
mov.u32 	%r108, 31;
mov.u32 	%r109, 2;
mov.u32 	%r110, -1;
shfl.sync.bfly.b32 	%r56|%p75, %r139, %r109, %r108, %r110;
mov.b32 	%f32, %r56;
shfl.sync.bfly.b32 	%r57|%p76, %r138, %r109, %r108, %r110;
setp.lt.f32 	%p77, %f107, %f32;
@%p77 bra 	$L__BB20_51;
setp.neu.f32 	%p78, %f107, %f32;
setp.le.s32 	%p79, %r138, %r57;
or.pred  	%p80, %p78, %p79;
@%p80 bra 	$L__BB20_52;
$L__BB20_51:
mov.u32 	%r139, %r56;
mov.f32 	%f107, %f32;
mov.u32 	%r138, %r57;
$L__BB20_52:
mov.u32 	%r111, 31;
mov.u32 	%r112, 1;
mov.u32 	%r113, -1;
shfl.sync.bfly.b32 	%r114|%p81, %r139, %r112, %r111, %r113;
mov.b32 	%f34, %r114;
shfl.sync.bfly.b32 	%r60|%p82, %r138, %r112, %r111, %r113;
setp.lt.f32 	%p83, %f107, %f34;
@%p83 bra 	$L__BB20_54;
setp.neu.f32 	%p84, %f107, %f34;
setp.le.s32 	%p85, %r138, %r60;
or.pred  	%p86, %p84, %p85;
@%p86 bra 	$L__BB20_55;
$L__BB20_54:
mov.f32 	%f107, %f34;
mov.u32 	%r138, %r60;
$L__BB20_55:
@%p54 bra 	$L__BB20_57;
mov.u32 	%r115, %nctaid.x;
mad.lo.s32 	%r116, %r1, %r115, %r2;
cvta.to.global.u64 	%rd20, %rd4;
mul.wide.u32 	%rd21, %r116, 4;
add.s64 	%rd22, %rd20, %rd21;
st.global.u32 	[%rd22], %r138;
cvta.to.global.u64 	%rd23, %rd5;
add.s64 	%rd24, %rd23, %rd21;
st.global.f32 	[%rd24], %f107;
$L__BB20_57:
ret;
}
.visible .entry k_logits_join(
.param .u64 k_logits_join_param_0,
.param .u64 k_logits_join_param_1,
.param .u32 k_logits_join_param_2,
.param .u64 k_logits_join_param_3,
.param .u64 k_logits_join_param_4
)
{
.reg .pred 	%p<57>;
.reg .f32 	%f<45>;
.reg .b32 	%r<110>;
.reg .b64 	%rd<27>;
ld.param.u64 	%rd5, [k_logits_join_param_0];
ld.param.u64 	%rd6, [k_logits_join_param_1];
ld.param.u32 	%r53, [k_logits_join_param_2];
")
    mut r = buf_str(b, "ld.param.u64 	%rd3, [k_logits_join_param_3];
ld.param.u64 	%rd4, [k_logits_join_param_4];
cvta.to.global.u64 	%rd1, %rd5;
cvta.to.global.u64 	%rd2, %rd6;
mov.u32 	%r55, %tid.x;
and.b32  	%r1, %r55, 31;
setp.ge.s32 	%p1, %r1, %r53;
mov.u32 	%r88, 2147483647;
mov.f32 	%f30, 0fFF800000;
@%p1 bra 	$L__BB21_22;
mov.u32 	%r58, %ctaid.x;
mul.lo.s32 	%r2, %r58, %r53;
not.b32 	%r59, %r1;
add.s32 	%r60, %r59, %r53;
shr.u32 	%r3, %r60, 5;
add.s32 	%r61, %r3, 1;
and.b32  	%r98, %r61, 3;
setp.lt.u32 	%p2, %r60, 96;
mov.f32 	%f30, 0fFF800000;
mov.u32 	%r88, 2147483647;
mov.u32 	%r94, %r1;
@%p2 bra 	$L__BB21_16;
add.s32 	%r63, %r2, %r1;
add.s32 	%r86, %r63, 96;
add.s32 	%r64, %r98, -1;
sub.s32 	%r85, %r64, %r3;
mov.f32 	%f30, 0fFF800000;
mov.u32 	%r88, 2147483647;
mov.u32 	%r94, %r1;
$L__BB21_3:
add.s32 	%r65, %r2, %r94;
mul.wide.u32 	%rd7, %r65, 4;
add.s64 	%rd8, %rd2, %rd7;
add.s64 	%rd9, %rd1, %rd7;
ld.global.u32 	%r11, [%rd9];
ld.global.f32 	%f2, [%rd8];
setp.lt.f32 	%p3, %f30, %f2;
@%p3 bra 	$L__BB21_5;
setp.neu.f32 	%p4, %f30, %f2;
setp.le.s32 	%p5, %r88, %r11;
or.pred  	%p6, %p4, %p5;
@%p6 bra 	$L__BB21_6;
$L__BB21_5:
mov.f32 	%f30, %f2;
mov.u32 	%r88, %r11;
$L__BB21_6:
add.s32 	%r66, %r86, -64;
mul.wide.u32 	%rd10, %r66, 4;
add.s64 	%rd11, %rd2, %rd10;
add.s64 	%rd12, %rd1, %rd10;
ld.global.u32 	%r13, [%rd12];
ld.global.f32 	%f4, [%rd11];
setp.lt.f32 	%p7, %f30, %f4;
@%p7 bra 	$L__BB21_8;
setp.neu.f32 	%p8, %f30, %f4;
setp.le.s32 	%p9, %r88, %r13;
or.pred  	%p10, %p8, %p9;
@%p10 bra 	$L__BB21_9;
$L__BB21_8:
mov.f32 	%f30, %f4;
mov.u32 	%r88, %r13;
$L__BB21_9:
add.s32 	%r67, %r86, -32;
mul.wide.u32 	%rd13, %r67, 4;
")
    mut r = buf_str(b, "add.s64 	%rd14, %rd2, %rd13;
add.s64 	%rd15, %rd1, %rd13;
ld.global.u32 	%r15, [%rd15];
ld.global.f32 	%f6, [%rd14];
setp.lt.f32 	%p11, %f30, %f6;
@%p11 bra 	$L__BB21_11;
setp.neu.f32 	%p12, %f30, %f6;
setp.le.s32 	%p13, %r88, %r15;
or.pred  	%p14, %p12, %p13;
@%p14 bra 	$L__BB21_12;
$L__BB21_11:
mov.f32 	%f30, %f6;
mov.u32 	%r88, %r15;
$L__BB21_12:
mul.wide.u32 	%rd16, %r86, 4;
add.s64 	%rd17, %rd2, %rd16;
add.s64 	%rd18, %rd1, %rd16;
ld.global.u32 	%r17, [%rd18];
ld.global.f32 	%f8, [%rd17];
setp.lt.f32 	%p15, %f30, %f8;
@%p15 bra 	$L__BB21_14;
setp.neu.f32 	%p16, %f30, %f8;
setp.le.s32 	%p17, %r88, %r17;
or.pred  	%p18, %p16, %p17;
@%p18 bra 	$L__BB21_15;
$L__BB21_14:
mov.f32 	%f30, %f8;
mov.u32 	%r88, %r17;
$L__BB21_15:
add.s32 	%r94, %r94, 128;
add.s32 	%r86, %r86, 128;
add.s32 	%r85, %r85, 4;
setp.ne.s32 	%p19, %r85, 0;
@%p19 bra 	$L__BB21_3;
$L__BB21_16:
setp.eq.s32 	%p20, %r98, 0;
@%p20 bra 	$L__BB21_22;
add.s32 	%r96, %r94, %r2;
$L__BB21_18:
.pragma \"nounroll\";
mul.wide.u32 	%rd19, %r96, 4;
add.s64 	%rd20, %rd2, %rd19;
add.s64 	%rd21, %rd1, %rd19;
ld.global.u32 	%r29, [%rd21];
ld.global.f32 	%f13, [%rd20];
setp.lt.f32 	%p21, %f30, %f13;
@%p21 bra 	$L__BB21_20;
setp.neu.f32 	%p22, %f30, %f13;
setp.le.s32 	%p23, %r88, %r29;
or.pred  	%p24, %p22, %p23;
@%p24 bra 	$L__BB21_21;
$L__BB21_20:
mov.f32 	%f30, %f13;
mov.u32 	%r88, %r29;
$L__BB21_21:
add.s32 	%r96, %r96, 32;
add.s32 	%r98, %r98, -1;
setp.ne.s32 	%p25, %r98, 0;
@%p25 bra 	$L__BB21_18;
$L__BB21_22:
mov.b32 	%r103, %f30;
mov.u32 	%r68, 31;
mov.u32 	%r69, 16;
mov.u32 	%r70, -1;
")
    mut r = buf_str(b, "shfl.sync.bfly.b32 	%r35|%p26, %r103, %r69, %r68, %r70;
mov.b32 	%f16, %r35;
shfl.sync.bfly.b32 	%r36|%p27, %r88, %r69, %r68, %r70;
setp.lt.f32 	%p28, %f30, %f16;
@%p28 bra 	$L__BB21_24;
setp.neu.f32 	%p29, %f30, %f16;
setp.le.s32 	%p30, %r88, %r36;
or.pred  	%p31, %p29, %p30;
@%p31 bra 	$L__BB21_25;
$L__BB21_24:
mov.u32 	%r103, %r35;
mov.f32 	%f30, %f16;
mov.u32 	%r88, %r36;
$L__BB21_25:
mov.u32 	%r71, 31;
mov.u32 	%r72, 8;
mov.u32 	%r73, -1;
shfl.sync.bfly.b32 	%r39|%p32, %r103, %r72, %r71, %r73;
mov.b32 	%f18, %r39;
shfl.sync.bfly.b32 	%r40|%p33, %r88, %r72, %r71, %r73;
setp.lt.f32 	%p34, %f30, %f18;
@%p34 bra 	$L__BB21_27;
setp.neu.f32 	%p35, %f30, %f18;
setp.le.s32 	%p36, %r88, %r40;
or.pred  	%p37, %p35, %p36;
@%p37 bra 	$L__BB21_28;
$L__BB21_27:
mov.u32 	%r103, %r39;
mov.f32 	%f30, %f18;
mov.u32 	%r88, %r40;
$L__BB21_28:
mov.u32 	%r74, 31;
mov.u32 	%r75, 4;
mov.u32 	%r76, -1;
shfl.sync.bfly.b32 	%r43|%p38, %r103, %r75, %r74, %r76;
mov.b32 	%f20, %r43;
shfl.sync.bfly.b32 	%r44|%p39, %r88, %r75, %r74, %r76;
setp.lt.f32 	%p40, %f30, %f20;
@%p40 bra 	$L__BB21_30;
setp.neu.f32 	%p41, %f30, %f20;
setp.le.s32 	%p42, %r88, %r44;
or.pred  	%p43, %p41, %p42;
@%p43 bra 	$L__BB21_31;
$L__BB21_30:
mov.u32 	%r103, %r43;
mov.f32 	%f30, %f20;
mov.u32 	%r88, %r44;
$L__BB21_31:
mov.u32 	%r77, 31;
mov.u32 	%r78, 2;
mov.u32 	%r79, -1;
shfl.sync.bfly.b32 	%r47|%p44, %r103, %r78, %r77, %r79;
mov.b32 	%f22, %r47;
shfl.sync.bfly.b32 	%r48|%p45, %r88, %r78, %r77, %r79;
setp.lt.f32 	%p46, %f30, %f22;
@%p46 bra 	$L__BB21_33;
setp.neu.f32 	%p47, %f30, %f22;
setp.le.s32 	%p48, %r88, %r48;
or.pred  	%p49, %p47, %p48;
@%p49 bra 	$L__BB21_34;
$L__BB21_33:
mov.u32 	%r103, %r47;
mov.f32 	%f30, %f22;
mov.u32 	%r88, %r48;
")
    mut r = buf_str(b, "$L__BB21_34:
mov.u32 	%r80, 31;
mov.u32 	%r81, 1;
mov.u32 	%r82, -1;
shfl.sync.bfly.b32 	%r83|%p50, %r103, %r81, %r80, %r82;
mov.b32 	%f24, %r83;
shfl.sync.bfly.b32 	%r51|%p51, %r88, %r81, %r80, %r82;
setp.lt.f32 	%p52, %f30, %f24;
@%p52 bra 	$L__BB21_36;
setp.neu.f32 	%p53, %f30, %f24;
setp.le.s32 	%p54, %r88, %r51;
or.pred  	%p55, %p53, %p54;
@%p55 bra 	$L__BB21_37;
$L__BB21_36:
mov.f32 	%f30, %f24;
mov.u32 	%r88, %r51;
$L__BB21_37:
setp.ne.s32 	%p56, %r1, 0;
@%p56 bra 	$L__BB21_39;
mov.u32 	%r84, %ctaid.x;
cvta.to.global.u64 	%rd22, %rd3;
mul.wide.u32 	%rd23, %r84, 4;
add.s64 	%rd24, %rd22, %rd23;
st.global.u32 	[%rd24], %r88;
cvta.to.global.u64 	%rd25, %rd4;
add.s64 	%rd26, %rd25, %rd23;
st.global.f32 	[%rd26], %f30;
$L__BB21_39:
ret;
}
")
}
