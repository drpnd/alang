/*
 * The C interface of the MLX bridge (mlx_bridge.cpp): Gemma 4 E2B and E4B
 * on Apple's GPU.
 *
 * gemma4_mlx calls gm_load, gm_dims, gm_model_file and gm_forward_rows
 * from alang (gpu_mlx.al, through the shims of dfvm_shims.s); chat.py and
 * the tests load all of them from libgemma4_mlx.dylib with ctypes.  Every
 * argument and result is a 64-bit integer or a pointer, so that alang can
 * pass its i64 values unchanged.
 */
#ifndef GEMMA4_MLX_BRIDGE_H
#define GEMMA4_MLX_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* --- The model (mlx_bridge.cpp) --- */

/* Read the model.  model: a model.safetensors
 * file, the folder that holds it, or a Hugging Face id such as
 * google/gemma-4-E4B-it found in the local cache (nothing is downloaded).
 * config.json, tokenizer.json and generation_config.json come from the
 * same folder.  max_pos: the room of the cache of keys and values, in
 * tokens (0: 8192).  Returns 0, or -1 after a message on stderr. */
int64_t gm_load(const char *model, int64_t max_pos);

/* The sizes of the model in out[0..7]: layers, hidden size, heads, key
 * and value heads, vocabulary, layers that share keys and values,
 * positions of the cache, and the MB of the GPU's memory in use.
 * Returns 0, or -1 without a model. */
int64_t gm_dims(int64_t *out);

/* The model.safetensors that gm_load read (its folder has config.json and
 * tokenizer.json), or "". */
const char *gm_model_file(void);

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

/* Like gm_forward, for the tokens from ids[first] on: out[i] is the most
 * likely token after ids[i] and top[i] (when top is not NULL) its logit
 * after the soft cap, as a double times 10^6 and cut to a whole number,
 * as gemma4_fast --trace prints it, for first <= i < n.  When last is not
 * NULL, it gets the vocabulary's logits (f32, after the soft cap) after
 * the last token.  first == n computes no logits, only the keys and
 * values of the cache.  Returns 0 or -1. */
int64_t gm_forward_rows(const int64_t *ids, int64_t n, int64_t pos, int64_t first,
                        int64_t *out, int64_t *top, float *last);

/* gm_forward_rows with first 0 and no logits: the greedy token after
 * every token. */
int64_t gm_forward_all(const int64_t *ids, int64_t n, int64_t pos,
                       int64_t *out, int64_t *top);

/* 1 when token id ends an answer (eos_token_id of
 * generation_config.json: <eos>, <turn|>, ...), else 0. */
int64_t gm_is_stop(int64_t id);

/* --- The tokenizer (tokenizer_helper.py in a process of its own,
 *     started at the first call) --- */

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

#ifdef __cplusplus
}
#endif

#endif
