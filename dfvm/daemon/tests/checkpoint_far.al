// A graph whose daemon keeps checkpoints, with a sink of a file on another
// host (checkpoint_check.py): its part stops the graph at its start, since
// files and connections stay on the machine of the hub.
import "lib/graph.al"

struct Pos { next: i64 }

coro numbers(n: i64, st: *Pos) (out: stream<i64>) {
    while st.next < n {
        yield st.next
        mut st.next = st.next + 1
    }
}

graph main {
    numbers[state](10) |> @left/sink("file:far.bin")
}
