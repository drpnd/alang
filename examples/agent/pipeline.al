// examples/agent/pipeline.al: two agents as nodes of a graph (lib/agent.al,
// agent_node): every line of the standard input is a question, a writer
// answers it, an editor makes the answer shorter, and what the editor
// gives is printed.
//
//   lines |> writer |> editor |> show
//
// Each node is a coroutine, and the edges between them are channels: the
// writer works on the second question while the editor still shortens
// the first answer, on connections of their own to the model.  The graph
// runs on one thread (graph_threads(1)), on which its nodes take turns
// while they wait.
//
//   printf 'Why is the sky blue?\nWhy is the sea salty?\n' | \
//       LLM_URL=http://127.0.0.1:8080/v1 ./pipeline
//
// The model is the one that the environment names (Llm::from_env).
// Build, from the top of the repository:
//
//   parser examples/agent/pipeline.al pipeline.dfasm
//   dfvm-as pipeline.dfasm pipeline --exec

import "lib/agent.al"

// The lines of the standard input, each a new string; empty lines are
// left out.
coro lines() (out: stream<string>) {
    let inb = make(Buf)
    let piece: [u8] = make([u8], 4096)
    let open: bool = true
    while open {
        let e: i64 = io_wait_read(os_stdin())
        let n: i64 = os_read(os_stdin(), piece)
        if n <= 0 {
            mut open = false
            // a last line without its line end
            buf_byte(inb, '\n')
        } else {
            buf_add(inb, piece[0..n])
        }
        let go: bool = true
        while go {
            let t: [u8] = buf_view(inb)
            let end: i64 = 0
            while end < t.len && t[end] != '\n' {
                mut end = end + 1
            }
            if end == t.len {
                mut go = false
            } else {
                let line: [u8] = tool_trim(t[0..end])
                if line.len > 0 { yield llm_string(line) }
                buf_drop(inb, end + 1)
            }
        }
    }
}

coro show(from: stream<string>) {
    for s in from {
        println(s)
        str_free(s)
    }
}

graph chain(writer: *Agent, editor: *Agent) {
    // one thread for all nodes: the two agents share a model (an Llm is
    // for one thread), and they wait for it most of the time
    let w: i64 = graph_threads(1)
    lines() |> agent_node(writer, true) |> agent_node(editor, true) |> show()
}

fn main() (r: i64) {
    mut r = 2
    let llm: *Llm = match Llm::from_env() {
        Some(l) => l,
        None => {
            os_eprintln("pipeline: the environment names no model: set LLM_URL to a server with OpenAI's chat completions")
            return
        }
    }
    let writer = Agent::new(llm)
    writer.system("Answer the question in three or four sentences of plain text.")
    // every question stands alone: nothing of the one before it is kept
    mut writer.keep_turns = -1
    let editor = Agent::new(llm)
    editor.system("You are given a text. Rewrite it as one short sentence that keeps its main point. Give only that sentence.")
    mut editor.keep_turns = -1
    chain(writer, editor)
    mut r = 0
}
