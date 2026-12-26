// Calls from alang to C: gemma4_mlx's code is DFVM machine code
// (dfvm/ASSEMBLY.md, "Object files"), which calls _dfvm.NAME with the
// arguments on the stack, 16 bytes each, the first highest and the last
// at sp, and takes the result from x0.  Each shim loads the arguments
// into x0..x7, as the C function _NAME takes them, and jumps there; the
// C function returns to the caller.  It keeps x19 (the caller's data),
// x20 (the running coroutine) and x29 as the C convention keeps them.

.macro shim name, n
	.globl _dfvm.\name
	.p2align 2
_dfvm.\name:
	.if \n >= 1
	ldr x0, [sp, #16 * (\n - 1)]
	.endif
	.if \n >= 2
	ldr x1, [sp, #16 * (\n - 2)]
	.endif
	.if \n >= 3
	ldr x2, [sp, #16 * (\n - 3)]
	.endif
	.if \n >= 4
	ldr x3, [sp, #16 * (\n - 4)]
	.endif
	.if \n >= 5
	ldr x4, [sp, #16 * (\n - 5)]
	.endif
	.if \n >= 6
	ldr x5, [sp, #16 * (\n - 6)]
	.endif
	.if \n >= 7
	ldr x6, [sp, #16 * (\n - 7)]
	.endif
	.if \n >= 8
	ldr x7, [sp, #16 * (\n - 8)]
	.endif
	b _\name
.endm

	.text
	shim gm_load, 2
	shim gm_dims, 1
	shim gm_model_file, 0
	shim gm_forward_rows, 7
