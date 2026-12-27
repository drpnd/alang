# Agents and bots

Programs that work with a language model, each a file to read and to copy
from. They use `lib/llmc.al` (a client of the servers of models),
`lib/agent.al` (a model that calls functions of the program) and
`lib/bot.al` (agents in front of people);
[the guide](../../docs/guide/libraries.md#agents-and-bots) has
their calls.

| Program | What it shows |
|---|---|
| `ask.al` | one question to a model, and the answer as it is written (`lib/llmc.al`) |
| `assistant.al` | an agent on the terminal (`lib/agent.al`): it looks up the date, calculates, reads the files of a folder, keeps notes between runs, and can ask before every call of a tool; one question, or a chat |
| `server.al` | a bot as a server (`lib/bot.al`): a chat page, `POST /chat` with whole answers or server-sent events, a WebSocket, a key |
| `pipeline.al` | two agents as nodes of a graph: a writer answers every line, an editor shortens the answer |
| `tools.al` | the tools they share: `now`, `calculate`, `read_file` |

[`examples/mailagent`](../mailagent/README.md) is a whole agent built
from these libraries: it reads a mailbox, writes a summary of every mail
and keeps the list of what the mail asks of its reader.

## The model

Every program asks the model that the environment names
(`Llm::from_env`):

| Variable | |
|---|---|
| `LLM_URL` | a server with the chat completions of OpenAI, up to its `/v1`: llama.cpp, vLLM, Ollama, the `--serve` of [`lib/llm`](../../lib/llm/README.md) |
| `LLM_MODEL`, `LLM_KEY` | its model, and its key when it asks for one |
| `LLM_TOOLS=text` | for a server that takes no tools: they go into the system prompt, and the calls are read out of the text |
| `LLM_API=anthropic` | the server at `LLM_URL` speaks the Messages API of Anthropic |
| `ANTHROPIC_API_KEY`, `ANTHROPIC_MODEL` | without `LLM_URL`: Anthropic (the model is `claude-opus-5-6` when none is named) |
| `OPENAI_API_KEY`, `OPENAI_MODEL` | without those: OpenAI |

A model that runs on this machine costs nothing and sends nothing
anywhere. Two that work:

```bash
# the engine of this repository, examples/llm (its server takes no tools: LLM_TOOLS=text)
bash examples/llm/build.sh /tmp/llm
/tmp/llm ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/* --serve --port 8080 &
export LLM_URL=http://127.0.0.1:8080/v1 LLM_MODEL=google/gemma-4-E4B-it LLM_TOOLS=text

# or Ollama, which takes tools
ollama serve &
export LLM_URL=http://127.0.0.1:11434/v1 LLM_MODEL=gemma4:e4b
```

## Build and run

From the top of the repository, with the tools of the
[install](../../docs/guide/install.md) (`parser`, `dfvm-as`):

```bash
build() { parser examples/agent/$1.al /tmp/$1.dfasm && dfvm-as /tmp/$1.dfasm /tmp/$1 --exec; }
for p in ask assistant server pipeline; do build $p; done
```

One question, and an assistant with its tools:

```bash
/tmp/ask 'Why is the sky blue? Answer in two sentences.'

/tmp/assistant 'What is 17.5% of 2480?'             # it calls calculate: 434
/tmp/assistant 'What day of the week is it today?'  # it calls now
/tmp/assistant --folder ~/notes 'What is on my list in todo.txt?'
/tmp/assistant --notes /tmp/notes.json 'Remember that my favourite tea is sencha.'
/tmp/assistant --notes /tmp/notes.json 'What tea do I like?'
/tmp/assistant --confirm                            # a chat; it asks before every tool
```

In the chat every text typed is a question, `/reset` starts a new
conversation, and `/quit` ends it. The tools that ran are named on the
standard error. On a terminal the chat reads with `lib/lineedit.al`: the
keys of a shell (the arrows, Ctrl-A, Ctrl-E, Ctrl-W, ...), Up, Down and
Ctrl-R for the questions before (`--history FILE` keeps them from run to
run), Alt-Enter or a `\` at the end of the line for a new line in a
question, a pasted text with its lines, and Ctrl-C, which stops an
answer and takes its question back out of the conversation; `/help`
lists the keys. Through a pipe every line is a question.

A bot with its page, and the same over HTTP:

```bash
/tmp/server 8090 &
open http://127.0.0.1:8090/
curl -H 'Content-Type: application/json' -d '{"text": "What is 12 * 34?"}' http://127.0.0.1:8090/chat
curl -N -H 'Content-Type: application/json' -d '{"text": "And times 2?", "stream": true}' http://127.0.0.1:8090/chat
```

The server listens on this machine only. `server 8090 0.0.0.0` listens on
every address; set `BOT_KEY` then, and every request needs
`Authorization: Bearer KEY`.

Two agents in a row:

```bash
printf 'Why is the sky blue?\nWhy is the sea salty?\n' | /tmp/pipeline
```

## A tool of your own

A tool is a name, a text that tells the model when to call it, its
arguments, and a function that writes the result into a buffer
(`tools.al` has three):

```alang
a.tool("opening_hours", "When the library is open. Call this when the user asks about opening hours.",
    "day?: string - a day of the week",
    |args: *ToolArgs, out: *Buf| (ok: bool) {
        buf_str(out, "9:00 to 20:00")
        mut ok = true
    })
```

The agent checks the arguments of every call before the function runs. A
tool does what its function does: one that changes or sends something
should ask first (`a.on_call`, as `--confirm` does), and one that reads
files or addresses should have a folder or a list that it cannot leave
(`tools_reader`).

## Tests

`bash examples/agent/tests/run.sh` builds the programs and runs each one
with a server that plays the model (`lib/tests/llm_mock.py`): no model is
needed, and nothing leaves the machine.
