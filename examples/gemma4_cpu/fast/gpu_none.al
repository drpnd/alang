// The GPU of gemma4_fast.al: none.  The program computes on the CPU.
//
// examples/gemma4_mlx/gpu_mlx.al has the same four functions for Apple's
// GPU; examples/gemma4_mlx/build.sh compiles gemma4_fast.al with it in
// place of this file, and the program is gemma4_mlx.

// The program's name, at the start of its messages.
fn prog_name() (r: i64) {
    mut r = "gemma4_fast"
}

// 1 when forward() runs on the GPU (gpu_start, gpu_forward), 0 when it
// runs on the CPU (cpu_start, forward_cpu).
fn gpu_on() (r: i64) {
    mut r = 0
}

// Read MODEL for the GPU, set the sizes of the model and the buffers of
// forward() (g_logits, g_bout, g_btop, g_one), say so on the standard
// error and return the path of the model's file.
fn gpu_start(model: i64, t0: i64) (r: i64) {
    mut r = fail("there is no GPU")
}

// forward() on the GPU: run the block toks at position pos; g_bout and
// g_btop get the token after each token from lf on and its logit,
// g_logits the logits after the last.  Returns the token after the last.
fn gpu_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    mut r = fail("there is no GPU")
}
