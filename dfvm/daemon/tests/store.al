// The graph of store_check.py: a blob that is larger than a message may
// be (256 MiB) goes from the host src to the host dst as a reference, 48
// bytes, and dst reads a part of it, which its daemon fetches from the
// daemon of src (DAEMON.md, "The store").  Its arguments are
//
//   0  the MiB of the blob
//   1  how much of it dst reads, in thousandths, from its middle on;
//      1000: the whole blob as a view; 0: nothing
//   2  a second number that changes the bytes of the blob
//
// src prints "made ID"; dst prints "has false" (the blob is not on its
// machine), then "read N fine" for N bytes that are what src made, "read
// N wrong", or "refused: WHY".

import "lib/graph.al"
import "lib/store.al"

struct Big {
    blob: Ref<u8>,      // five numbers
    salt: i64
}

// Word i of the blob.
fn word_of(i: i64, salt: i64) (w: u64) {
    mut w = (u64(i) + u64(salt)) * 0x9e3779b97f4a7c15
}

coro produce(out: chan<Big>, mib: i64, salt: i64) {
    let n: i64 = mib * 1048576
    let xs: [u64] = make([u64], n / 8)
    for i in 0..xs.len {
        mut xs[i] = word_of(i, salt)
    }
    match store_put(view([u8], i64(xs.ptr), n)) {
        Ok(r) => {
            println(str_cat("made ", r.hex()))
            let e: i64 = chan_send(out, Big { blob: r, salt: salt })
        },
        Err(e) => {
            let k: i64 = graph_fail(e)
        }
    }
    free(xs)
}

coro consume(from: chan<Big>, part: i64) {
    for b in from {
        println(str_cat("has ", str_of_int(i64(b.blob.has()))))
        let n: i64 = b.blob.len
        let a: i64 = (n / 2) & -8
        let z: i64 = a + ((n / 1000 * part) & -8)
        if part == 1000 {
            mut a = 0
            mut z = n
        }
        if part > 0 {
            let got = b.blob.range(a, z)
            match got {
                Ok(v) => {
                    let w: [u64] = view([u64], i64(v.ptr), v.len / 8)
                    let bad: i64 = 0
                    for i in 0..w.len {
                        if w[i] != word_of(a / 8 + i, b.salt) {
                            mut bad = bad + 1
                        }
                    }
                    if bad == 0 {
                        println(str_cat(str_cat("read ", str_of_int(v.len)), " fine"))
                    } else {
                        println(str_cat(str_cat("read ", str_of_int(v.len)), " wrong"))
                    }
                    b.blob.done()
                },
                Err(e) => println(str_cat("refused: ", e))
            }
        }
    }
}

graph main {
    e = chan<Big>(1)
    @src/produce(graph_num(0, 1), graph_num(2, 0)) |> e
    e |> @dst/consume(graph_num(1, 10))
}
