// Test dynamic Vec data structure using __malloc and __mem_load/__mem_store
fn vec_new(cap: i64) (r: i64) {
    mut r = __malloc(24)
    __mem_store(r + 0, __malloc(cap * 8))
    __mem_store(r + 8, 0)
    __mem_store(r + 16, cap)
    return r
}
fn vec_push(v: i64, val: i64) (r: i64) {
    let len: i64 = 0
    mut len = __mem_load(v + 8)
    let data: i64 = 0
    mut data = __mem_load(v + 0)
    __mem_store(data + len * 8, val)
    __mem_store(v + 8, len + 1)
    mut r = 0
}
fn vec_get(v: i64, idx: i64) (r: i64) {
    let data: i64 = 0
    mut data = __mem_load(v + 0)
    mut r = __mem_load(data + idx * 8)
}
fn main() (r: i64) {
    let v: i64 = vec_new(10)
    mut r = vec_push(v, 10)
    mut r = vec_push(v, 20)
    mut r = vec_push(v, 12)
    mut r = vec_get(v, 0) + vec_get(v, 1) + vec_get(v, 2)
}
