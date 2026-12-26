# The plain engine: Gemma 4 in one file

`gemma_inference.al` is the forward pass of Gemma 4 E4B (and E2B) in one
file of plain alang: one thread, every product a loop over the bf16
weights, adding doubles one after the other, and the tokens chosen
greedily. It reads its weights from a file of its own format, which
`gemma_convert.py` writes from the model on Hugging Face (with
`safetensors`, `huggingface_hub` and `torch`), or `gemma_mock_weights.py`
writes for a model of small sizes with random weights.
[`../cpu`](../cpu/README.md) (`gemma4_fast`) is the engine to run Gemma 4
with; this one is the plainest form of the same arithmetic, and a test
of the compiler and the assembler.

| File | |
|---|---|
| `gemma_inference.al` | the engine: `gemma_inf WEIGHTS [PROMPT] [trace]` |
| `gemma_inference_vec.al` | the same program with its inner loops replaced by the vector kernels of the assembler (4-byte floats, added in the kernels' order) |
| `gemma_reference.py` | the same arithmetic in Python, statement by statement, bit for bit; `--kernels` for `gemma_inference_vec.al` |
| `gemma_mock_weights.py` | a small model with random weights, for the checks |
| `gemma_convert.py` | the weights of a real model in the engine's format |
| `gemma_mlx_runtime.py` | an older runner of those weights on MLX, in Python |

From the top of the repository:

```
python3 examples/llm/gemma4/plain/gemma_mock_weights.py --output /tmp/gemma_mock.bin
parser examples/llm/gemma4/plain/gemma_inference.al gemma_inf.dfasm
dfvm-as gemma_inf.dfasm gemma_inf --exec
./gemma_inf /tmp/gemma_mock.bin hello trace
```

With `trace` the program prints a line for every forward pass: the
position, the token that went in, the token that came out and a
checksum of all logits. `selfhost/tests/run_gemma_check.sh` compares
these lines of both programs with `gemma_reference.py`, so a float that
differs in one bit is found; `run_examples.sh` builds both too.
