// Comprehensive stdlib demo: shows Vec, HashMap and sorting
import "examples/lang/modules/stdlib.al"

fn main() (r: i64) {
    // Vec demo
    let v = vec_new()
    mut r = vec_push(v, 30)
    mut r = vec_push(v, 10)
    mut r = vec_push(v, 20)
    let vlen = vec_len(v)

    // HashMap demo
    let m = hashmap_new(64)
    mut r = hashmap_insert(m, 100, 42)
    mut r = hashmap_insert(m, 200, 99)
    let val = hashmap_get(m, 100)

    // Sorting demo: three numbers of 8 bytes each
    let arr = __malloc(24)
    __mem_store(arr, 30)
    __mem_store(arr + 8, 10)
    __mem_store(arr + 16, 20)
    mut r = quicksort(arr, 3)
    let first = __mem_load(arr)

    // The sum of the results: 3 + 42 + 10 = 55
    mut r = vlen + val + first
}
