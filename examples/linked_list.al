// Linked list using struct-like memory layout
// Demonstrates manual memory management, struct field access, iteration
// Each node: [value(8)] [next_ptr(8)] = 16 bytes
fn make_node(val: i64) (r: i64) {
    let node = __malloc(16)
    __mem_store(node, val)
    __mem_store(node + 8, 0)
    mut r = node
}

fn list_append(head: i64, val: i64) (r: i64) {
    let node = make_node(val)
    if head == 0 {
        mut r = node
    } else {
        let cur = head
        let next = __mem_load(head + 8)
        while next != 0 {
            mut cur = next
            mut next = __mem_load(cur + 8)
        }
        __mem_store(cur + 8, node)
        mut r = head
    }
}

fn list_print(head: i64) (r: i64) {
    let cur = head
    while cur != 0 {
        let val = __mem_load(cur)
        __print_str_ln(__str_fmt_int(val))
        mut cur = __mem_load(cur + 8)
    }
    mut r = 0
}

fn list_sum(head: i64) (r: i64) {
    let cur = head
    let sum = 0
    while cur != 0 {
        let val = __mem_load(cur)
        mut sum = sum + val
        mut cur = __mem_load(cur + 8)
    }
    mut r = sum
}

fn main() {
    let head = 0
    mut head = list_append(head, 10)
    mut head = list_append(head, 20)
    mut head = list_append(head, 30)
    mut head = list_append(head, 40)
    mut head = list_append(head, 50)
    __print_str_ln("List contents:")
    let p = list_print(head)
    let total = list_sum(head)
    __print_str_ln(__str_cat("Sum: ", __str_fmt_int(total)))
}
