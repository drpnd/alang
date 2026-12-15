/*
 * The C interface of the MLX bridge: Gemma 4 E2B and E4B on Apple's GPU.
 *
 * gemma4_mlx.al declares these functions with `extern fn` and chat.py and
 * the tests load them from libgemma4_mlx.dylib with ctypes.  Every
 * argument and result is a 64-bit integer or a pointer, so that alang can
 * pass its i64 values unchanged.
 *
 * mlx_bridge.cpp: the model, its forward pass and the tokenizer.
 * terminal.cpp:   the line editor and the terminal during an answer.
 */
#ifndef GEMMA4_MLX_BRIDGE_H
#define GEMMA4_MLX_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* --- The model (mlx_bridge.cpp) --- */

/* Read the model and start the tokenizer.  model: a model.safetensors
 * file, the folder that holds it, or a Hugging Face id such as
 * google/gemma-4-E4B-it found in the local cache (nothing is downloaded).
 * config.json, tokenizer.json and generation_config.json come from the
 * same folder.  max_pos: the room of the cache of keys and values, in
 * tokens (0: 8192).  Returns 0, or -1 after a message on stderr. */
int64_t gm_load(const char *model, int64_t max_pos);

/* Free the model and stop the tokenizer. */
int64_t gm_unload(void);

/* The number of positions of the cache. */
int64_t gm_max_pos(void);

/* Run the n tokens ids[0..n-1] at the positions pos .. pos + n - 1 and
 * return the most likely token after the last one (greedy), or -1.  The
 * keys and values of the positions before pos must be in the cache from
 * earlier calls; those at pos and later are overwritten, so starting a
 * new conversation is calling this with pos 0 again. */
int64_t gm_forward(const int64_t *ids, int64_t n, int64_t pos);

/* Like gm_forward, but for every token: out[i] is the most likely token
 * after ids[i] and top[i] its logit (after the soft cap) times 10^6, as
 * gemma4_fast --trace prints them.  Returns 0 or -1.  For the tests. */
int64_t gm_forward_all(const int64_t *ids, int64_t n, int64_t pos,
                       int64_t *out, int64_t *top);

/* 1 when token id ends an answer (eos_token_id of
 * generation_config.json: <eos>, <turn|>, ...), else 0. */
int64_t gm_is_stop(int64_t id);

/* --- The tokenizer (mlx_bridge.cpp, through tokenizer_helper.py) --- */

/* The tokens of the len bytes of UTF-8 text at text.  Special tokens
 * written in the text, such as <bos> or <|turn>, become their ids.  At
 * most max ids go to out; returns how many the text has (more than max
 * when out was too short), or -1. */
int64_t gm_tokenize(const char *text, int64_t len, int64_t *out, int64_t max);

/* The id of the token written as text (such as "<turn|>"), or -1. */
int64_t gm_token_id(const char *text);

/* Add token id to the answer being written and print the text that is
 * complete so far: a character split over several tokens is printed when
 * its last byte comes.  Returns the number of bytes printed. */
int64_t gm_print_token(int64_t id);

/* Print what is left of the answer and start a new one. */
int64_t gm_print_end(void);

/* --- The terminal (terminal.cpp) --- */

/* Read a line into buf (at most max - 1 bytes and a zero).  On a
 * terminal: print prompt and edit the line (UTF-8, arrows, Home/End,
 * Ctrl-A/E/B/F/K/U/W/D, up and down for earlier lines).  Returns its
 * length, -1 at the end of the input, -2 when Ctrl-C dropped the line. */
int64_t gm_read_line(char *buf, int64_t max, const char *prompt);

/* Around an answer: no echo of what is typed meanwhile, and Ctrl-C sets
 * a flag (gm_interrupted) instead of ending the program.  A second
 * Ctrl-C before the flag is seen ends it. */
int64_t gm_answer_begin(void);
int64_t gm_answer_end(void);
int64_t gm_interrupted(void);

/* Milliseconds of a monotonic clock. */
int64_t gm_time_ms(void);

#ifdef __cplusplus
}
#endif

#endif
