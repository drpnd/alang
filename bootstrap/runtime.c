/* alang runtime helpers — non-variadic wrappers for string builtins.
 * Linked into minica_test_build so that bootstrap-compiled programs
 * can call __str_fmt_int, __str_cat, __print_str, __print_str_ln. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

/* __str_fmt_int(n): format integer as decimal string, return malloc'd buffer */
long __rt_str_fmt_int(long n) {
    char *buf = (char *)malloc(32);
    snprintf(buf, 32, "%ld", n);
    return (long)buf;
}

/* __str_cat(s1, s2): concatenate two strings, return malloc'd buffer */
long __rt_str_cat(const char *s1, const char *s2) {
    size_t len1 = strlen(s1);
    size_t len2 = strlen(s2);
    char *buf = (char *)malloc(len1 + len2 + 1);
    strcpy(buf, s1);
    strcat(buf, s2);
    return (long)buf;
}

/* __print_str(s): write string to stdout (no newline) */
long __rt_print_str(const char *s) {
    fputs(s, stdout);
    return 0;
}

/* __print_str_ln(s): write string + newline to stdout */
long __rt_print_str_ln(const char *s) {
    puts(s);
    return 0;
}

/* __prefetch(ptr): prefetch cache line at address */
void __prefetch(long addr) {
    __builtin_prefetch((void *)addr, 0, 3);  /* read, all cache levels */
}

/* ===== 4-Tier Memory Model ===== */

/* --- Tier 2: Region (bump allocator with reset) --- */
/* Region header: [start(8)] [current(8)] [end(8)] = 24 bytes */
typedef struct {
    char *start;
    char *current;
    char *end;
} region_t;

long __region_create(long size) {
    /* Allocate via mmap */
    region_t *r = (region_t *)mmap(0, size + sizeof(region_t),
        0x02 /* PROT_WRITE */ | 0x01 /* PROT_READ */,
        0x1002 /* MAP_PRIVATE | MAP_ANONYMOUS */,
        -1, 0);
    if (r == (region_t *)-1) return 0;
    r->start = (char *)(r + 1);
    r->current = r->start;
    r->end = r->start + size;
    return (long)r;
}

long __region_alloc(long region, long size) {
    region_t *r = (region_t *)region;
    if (!r) return 0;
    /* Align to 8 bytes */
    long aligned = (size + 7) & ~7;
    if (r->current + aligned > r->end) return 0; /* out of memory */
    long result = (long)r->current;
    r->current += aligned;
    return result;
}

long __region_reset(long region) {
    region_t *r = (region_t *)region;
    if (!r) return 0;
    r->current = r->start; /* O(1) reset */
    return 0;
}

long __region_destroy(long region) {
    region_t *r = (region_t *)region;
    if (!r) return 0;
    long total = r->end - r->start + sizeof(region_t);
    munmap(r, total);
    return 0;
}

/* --- Tier 3: Slab Pool (fixed-size object pool) --- */
/* Slab header: [slot_size(8)] [capacity(8)] [free_head(8)] [base(8)] = 32 bytes */
typedef struct {
    long slot_size;
    long capacity;
    long free_head;  /* offset of next free slot, -1 if none */
    char *base;
} slab_t;

long __slab_create(long size, long count, long align) {
    /* Align size */
    long aligned_size = (size + align - 1) & ~(align - 1);
    long total = aligned_size * count;
    /* Allocate slab + header */
    char *mem = (char *)mmap(0, total + sizeof(slab_t),
        0x02 | 0x01, 0x1002, -1, 0);
    if (mem == (char *)-1) return 0;

    slab_t *s = (slab_t *)mem;
    s->slot_size = aligned_size;
    s->capacity = count;
    s->base = mem + sizeof(slab_t);

    /* Build free list: each slot's first 8 bytes = offset of next free */
    long i;
    for (i = 0; i < count; i++) {
        long *slot = (long *)(s->base + i * aligned_size);
        *slot = (i < count - 1) ? (i + 1) : -1; /* next free, or -1 */
    }
    s->free_head = 0; /* first free slot index */

    return (long)s;
}

long __slab_alloc(long pool) {
    slab_t *s = (slab_t *)pool;
    if (!s || s->free_head == -1) return 0; /* no free slots */
    long idx = s->free_head;
    char *slot = s->base + idx * s->slot_size;
    s->free_head = *(long *)slot; /* next free */
    return (long)slot;
}

long __slab_free(long pool, long ptr) {
    slab_t *s = (slab_t *)pool;
    if (!s || ptr == 0) return 0;
    long idx = (ptr - (long)s->base) / s->slot_size;
    long *slot = (long *)ptr;
    *slot = s->free_head; /* push to free list */
    s->free_head = idx;
    return 0;
}

long __slab_destroy(long pool) {
    slab_t *s = (slab_t *)pool;
    if (!s) return 0;
    long total = s->slot_size * s->capacity + sizeof(slab_t);
    munmap(s, total);
    return 0;
}
