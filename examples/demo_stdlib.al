// Comprehensive stdlib demo: shows Vec, HashMap, string ops, sorting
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
    
    // Sorting demo
    let arr = __region_alloc(24)
    __mem_store(arr, 0, 30)
    __mem_store(arr, 8, 10)
    __mem_store(arr, 16, 20)
    mut r = quicksort(arr, 3)
    let first = __mem_load(arr, 0)
    
    // Return sum of results
    mut r = vlen + val + first
}
