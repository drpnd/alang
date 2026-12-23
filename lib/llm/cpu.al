// The LLM library (lib/llm): the CPU engine.  A program imports the
// library (llm.al), this file and a template (turns.al), and defines
// be_name:
//
//   import "lib/llm/llm.al"
//   import "lib/llm/cpu.al"
//   import "lib/llm/turns.al"
//
//   fn be_name() (r: string) {
//       mut r = "my_llm"
//   }
//
// engine.al describes the engine and its options.

import "lib/kernels.al"
import "lib/llm/kernels.al"
import "lib/llm/config.al"
import "lib/llm/model.al"
import "lib/llm/team.al"
import "lib/llm/attn.al"
import "lib/llm/mla.al"
import "lib/llm/ffn.al"
import "lib/llm/gemma4.al"
import "lib/llm/glm5.al"
import "lib/llm/decoder.al"
import "lib/llm/engine.al"
