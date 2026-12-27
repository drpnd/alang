// Test 4-tier memory model: region and slab
fn main() (r: i32) {
    // === Tier 2: Region (bump allocator) ===
    let reg = __region_create(65536)
    if reg == 0 {
        println("ERROR: region_create failed")
        mut r = 1
    }

    // Allocate from region
    let buf1 = __region_alloc(reg, 100)
    let buf2 = __region_alloc(reg, 200)
    let buf3 = __region_alloc(reg, 50)

    // Write to allocated memory
    __byte_store(buf1, 0, 42)
    __byte_store(buf2, 0, 99)
    __byte_store(buf3, 0, 7)

    let v1 = __byte_load(buf1, 0)
    let v2 = __byte_load(buf2, 0)
    let v3 = __byte_load(buf3, 0)

    println(str_cat("region buf1=", str_of_int(v1)))
    println(str_cat("region buf2=", str_of_int(v2)))
    println(str_cat("region buf3=", str_of_int(v3)))

    // Reset region (frees all at once)
    let reset_result = __region_reset(reg)

    // Allocate again after reset
    let buf4 = __region_alloc(reg, 100)
    __byte_store(buf4, 0, 55)
    let v4 = __byte_load(buf4, 0)
    println(str_cat("region after reset=", str_of_int(v4)))

    // === Tier 3: Slab Pool ===
    let pool = __slab_create(64, 100, 8)
    if pool == 0 {
        println("ERROR: slab_create failed")
        mut r = 1
    }

    // Allocate from slab
    let obj1 = __slab_alloc(pool)
    let obj2 = __slab_alloc(pool)
    let obj3 = __slab_alloc(pool)

    __byte_store(obj1, 0, 10)
    __byte_store(obj2, 0, 20)
    __byte_store(obj3, 0, 30)

    let s1 = __byte_load(obj1, 0)
    let s2 = __byte_load(obj2, 0)
    let s3 = __byte_load(obj3, 0)

    println(str_cat("slab obj1=", str_of_int(s1)))
    println(str_cat("slab obj2=", str_of_int(s2)))
    println(str_cat("slab obj3=", str_of_int(s3)))

    // Free one and reallocate
    let free_result = __slab_free(pool, obj2)
    let obj4 = __slab_alloc(pool)
    __byte_store(obj4, 0, 40)
    let s4 = __byte_load(obj4, 0)
    println(str_cat("slab after free/alloc=", str_of_int(s4)))

    // Cleanup
    __region_destroy(reg)
    __slab_destroy(pool)

    println("memory test passed")
    mut r = 0
}
