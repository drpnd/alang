// The hash of a string: h = h * 33 + byte, from 5381 (djb2)
fn hash(key: string) (r: i64)
{
    let i: i64 = 0
    let c: i64 = __byte_load(key, 0)
    mut r = 5381
    while c != 0 {
        mut r = r * 33 + c
        mut i = i + 1
        mut c = __byte_load(key, i)
    }
}

fn main() (r: i64)
{
    println(hash("test"))       // 6385723493
    mut r = hash("test") % 256  // 37
}
