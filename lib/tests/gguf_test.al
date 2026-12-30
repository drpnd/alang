// The reader of GGUF files of lib/llm (lib/llm/gguf.al) with files that
// are damaged: the program of the library's CPU engine, which
// gguf_check.py runs with headers that are cut, counts that are wrong and
// bytes that are changed.  It must end with a message, never with a
// signal.
//
//   parser lib/tests/gguf_test.al t.dfasm && dfvm-as t.dfasm t --exec
//   python3 lib/tests/gguf_check.py ./t WORK

import "lib/llm/llm.al"
import "lib/llm/cpu.al"
import "lib/llm/turns.al"

fn be_name() (r: string) {
    mut r = "gguf_test"
}
