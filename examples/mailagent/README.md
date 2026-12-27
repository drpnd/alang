# A mail agent

`mail_agent` reads the mail of a mailbox over IMAP, lets a language model
write a summary of every mail, and keeps the list of what the mail asks
of its reader: a task is added when a mail asks for something, with the
day it is due, and it is closed when a later mail shows that it is done.
It can wait for mail and read it as it comes, say what matters now, and
answer questions about the mail and the list. It uses
`lib/mailagent.al` (the agent), `lib/mailtext.al` (a mail as a person
reads it), `lib/imap.al`, `lib/llmc.al`, `lib/agent.al` and `lib/bot.al`;
[the guide](../../docs/guide/libraries.md#an-agent-that-reads-mail) has
their calls.

| File | What it is |
|---|---|
| `mail_agent.al` | the program: its command line, and what it prints |
| `demo.sh` | the agent on a mailbox of example mails, to try it with a model and without a mailbox of one's own |
| `tests/mails.py` | those mails: requests with a day, an answer that settles one, a reminder, a newsletter, an invoice, a mail in Japanese, a page of HTML, a mail that tries to give the model orders |
| `tests/run.sh`, `tests/check.py` | the tests: the agent against the IMAP server of `examples/mail`, with a server that plays the model |

## The model

The agent asks the model that the environment names (`Llm::from_env` of
`lib/llmc.al`, as the programs of [`examples/agent`](../agent/README.md)):
`LLM_URL` with `LLM_MODEL`, `LLM_KEY` and `LLM_TOOLS=text` for a server
with the chat completions of OpenAI, or the key of a provider
(`ANTHROPIC_API_KEY`, or `OPENAI_API_KEY` with `OPENAI_MODEL`). Without
any of them it asks the server of this machine at port 8080, where the
`--serve` of [`lib/llm`](../../lib/llm/README.md) listens. With a model
on this machine nothing leaves it; with a provider's model the text of
every mail goes to that provider.

Gemma 4 E4B-it, with the engine of this repository, on the GPU of a Mac
(`--backend mlx`) or on the CPU:

```bash
bash examples/llm/gemma4/cpu/build.sh /tmp/gemma4_fast
/tmp/gemma4_fast ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/*/model.safetensors \
    --serve --backend mlx --max-pos 8192 &
```

`--max-pos 8192` gives the model room for a long mail (4096 tokens
without it; the agent sends half of a mail's text again when the server
says that it was too long). The same model in Ollama, or any other
server:

```bash
ollama serve &
export LLM_URL=http://127.0.0.1:11434/v1 LLM_MODEL=gemma4:e4b
```

## Try it

```bash
bash examples/mailagent/demo.sh                 # the mailbox of example mails is read
bash examples/mailagent/demo.sh ask 'What is due this week?'
bash examples/mailagent/demo.sh watch 120 &     # waits for mail for two minutes ...
bash examples/mailagent/demo.sh mail-in         # ... and one comes
bash examples/mailagent/demo.sh stop
```

`demo.sh` builds the agent and the IMAP server of `examples/mail`, fills
a Maildir with the mails of `tests/mails.py`, starts the server, and runs
`mail_agent` against it with the words behind its name. With Gemma 4
E4B-it on the GPU of an M5 Max the eleven mails take 20 seconds:

```
#1  2026-12-24 10:05  Bob Builder <bob@example.org>
    Q4 report
    Bob Builder is asking Ann Example to send him the Q4 report for the board meeting.
    + 1. Send the Q4 report to Bob Builder  [due 2026-12-27]  (mail #1, Bob Builder <bob@example.org>)

#2  2026-12-24 11:00  Shop News <news@shop.example>  [low]
    Winter sale: 20% off everything
    Shop News sent a notification about their winter sale, offering 20% off everything until the end of the month.
...
#9  2026-12-26 09:40  Bob Builder <bob@example.org>
    Re: Q4 report
    Bob Builder is acknowledging receipt of the Q4 report and stating that the numbers look good.
    - 1. Send the Q4 report to Bob Builder  [due 2026-12-27]  [done by mail #9]  (mail #1, Bob Builder <bob@example.org>)
...
11 new mails. Open tasks:
3. Tell Dee Planner if Ann Example can attend the Atlas project kickoff  [due 2026-12-28]  (mail #4, Dee Planner <dee@example.org>)
5. Send the invoice for the recent work  [due 2026-12-30]  (mail #6, 山田 太郎 <yamada@example.jp>)
2. Review the Initech contract draft and send comments to Carol Chief  [due 2027-01-01]  (mail #3, Carol Chief <carol@example.org>)
4. Pay invoice 2026-1187  [due 2027-01-07]  (mail #5, Billing <billing@hosting.example>)
```

## A mailbox of one's own

From the top of the repository, with the tools of the
[install](../../docs/guide/install.md) (`parser`, `dfvm-as`):

```bash
parser examples/mailagent/mail_agent.al /tmp/mail_agent.dfasm && dfvm-as /tmp/mail_agent.dfasm /tmp/mail_agent --exec

export MAIL_PASSWORD='the password of the mailbox'      # or MAIL_TOKEN, a bearer token of OAuth 2.0
A="/tmp/mail_agent --imap imap.example.org --user ann@example.org --zone +0900"
$A sync                         # the newest 20 mails of INBOX the first time, then what is new
$A watch                        # the same, and then every mail when it comes (IDLE)
$A brief                        # what matters now, written by the model
$A actions                      # the open tasks; actions all, actions done
$A done 3                       # a task is done; drop 4, reopen 3, due 5 2027-01-10
$A add 'Call the dentist' 2027-01-05
$A mail carol                   # the mail that was read, with these words
$A ask 'What did Carol write about the contract?'
$A chat                         # a conversation on the terminal
$A serve 8090                   # the same as a page: http://127.0.0.1:8090/
```

| Option | |
|---|---|
| `--imap HOST[:PORT]` | the IMAP server, over TLS from the first byte (port 993); `--starttls` and `--plain` are STARTTLS and no protection (port 143) |
| `--user NAME` | the login; the password is in `MAIL_PASSWORD` of the environment, a bearer token of OAuth 2.0 in `MAIL_TOKEN` |
| `--box NAME` | a mailbox to read (`INBOX`); more than once for several: with `--box INBOX --box Sent` the agent also sees what the reader promised and what the reader answered |
| `--roots FILE` | the roots that the server's certificate is checked against (those of the system) |
| `--state FILE` | where the agent keeps what it read (`mail_agent.json`): the notes, the tasks, how far each mailbox is read |
| `--me WHO` | whose mail it is, as `"Ann Example <ann@example.org>"` (the login, when that is an address) |
| `--language NAME` | the language of the summaries, the tasks and the answers (English) |
| `--zone +HHMM` | the reader's zone, for today's date and the times shown (`+0000`) |
| `--first N` | how many mails are read of a mailbox that is new to the agent, the newest (20; 0 for all) |
| `--text BYTES` | the most bytes of a mail's text that the model gets (6000) |

`mail`, `actions`, `add`, `done`, `drop`, `reopen` and `due` need neither
the mail server nor the model: they work on the file. `ask`, `chat` and
`serve` need the model, and the mail server only to read a mail again or
to look for new mail. `serve` listens on this machine; with `BOT_KEY` in
the environment every question needs that key (`lib/bot.al`). `chat` on
a terminal reads with `lib/lineedit.al`: the keys of a shell, Up and
Ctrl-R for the questions before, Alt-Enter for a new line in a question,
Ctrl-C to stop an answer (its question is taken back), `/reset`, `/help`
and `/quit`; through a pipe every line is a question.

## What the agent does, and what it does not

- It opens a mailbox to read only and takes mail without marking it as
  read. It sends no mail, deletes none and moves none. Of a large mail it
  takes the first 256 KiB: the text, not the files.
- It reads a mail once. What it knows is in its file, written after every
  mail, for its owner alone (mode 0600): a mail is recognised by its
  Message-ID, so a mailbox that the server numbers anew is not read
  again.
- A task is closed by a mail only when the model names it among the open
  tasks that were shown with that mail: those of the conversation and of
  the sender. A task that an open one says already is not added twice.
  Everything can be set right by hand (`done`, `drop`, `reopen`, `due`).
- A mail is text of a stranger, and may be written to give a model
  orders. The model is told to report a mail and never to do what it
  says; the mail stands between two lines with a number that its sender
  cannot know; and whatever the model answers can become nothing but a
  note and tasks of this list. In a conversation the agent can read mail
  and change the list, and nothing else. What the model writes is shown
  without characters that steer a terminal.
- A small model is wrong at times: it makes a task of a mail that only
  informs, misses one, or takes a day wrongly. The note of every mail
  names the mail, so that the mail itself is one step away.

## Tests

```bash
bash examples/mailagent/tests/run.sh
```

builds the agent and the IMAP server of `examples/mail` and runs the
agent against it over a Maildir with the example mails, with a server
that plays the model (`lib/tests/llm_mock.py`): no model and no mailbox
of a person is needed, and nothing leaves the machine.
