// examples/agent/ask.al: one question to a language model, and its
// answer as it is written (lib/llmc.al).
//
//   ask QUESTION
//
// The model is the one that the environment names (Llm::from_env):
// LLM_URL is a server with OpenAI's chat completions, such as llama.cpp,
// Ollama, vLLM or the --serve of lib/llm, with LLM_MODEL for its model
// and LLM_KEY for its key; without LLM_URL, the key of a provider in its
// usual variable names that provider.
//
//   LLM_URL=http://127.0.0.1:8080/v1 ./ask 'Why is the sky blue?'
//
// Build, from the top of the repository:
//
//   parser examples/agent/ask.al ask.dfasm
//   dfvm-as ask.dfasm ask --exec

import "lib/llmc.al"

fn show(piece: [u8]) {
    os_write_all(os_stdout(), piece)
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len != 2 {
        os_eprintln("usage: ask QUESTION      (the model: LLM_URL, LLM_MODEL and LLM_KEY, or the key of a provider)")
        return
    }
    let llm: *Llm = match Llm::from_env() {
        Some(l) => l,
        None => {
            os_eprintln("ask: the environment names no model: set LLM_URL to a server with OpenAI's chat completions")
            return
        }
    }
    let chat = LlmChat::new()
    chat.user(args[1])
    mut r = 1
    match llm.ask_stream(chat, llm_no_tools(), show) {
        Ok(reply) => {
            os_write_str(os_stdout(), "\n")
            mut r = 0
        }
        Err(e) => {
            os_write_str(os_stderr(), "ask: ")
            os_eprintln(e.text)
        }
    }
}
