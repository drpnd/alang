/*
 * examples/trie/compare/poptrie_c.c: the lookups of the reference
 * implementation of Poptrie in C, timed as examples/trie/poptrie_bench.al
 * times its own (compare/run.sh builds and runs both).
 *
 *   poptrie_c ROUTES [PREFIX [SZ1 SZ0]]
 *
 * ROUTES has a route a line, "A.B.C.D/LEN NEXTHOP", the next hop a number
 * from 1 or an IPv4 address (the addresses get the numbers 1, 2, ... as
 * they come).  2^20 random addresses of PREFIX (0.0.0.0/0) are looked up
 * 8 times, one call of poptrie_lookup() each; the best time counts.  The
 * sum of the next hops is printed to compare with the alang program,
 * which draws the same addresses.  SZ1 and SZ0 are the arguments of
 * poptrie_init() (19 and 22).
 *
 * This file is part of alang; it is linked with the reference
 * implementation, which is not (see its LICENSE).
 */
#include "poptrie.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static uint64_t rng_s;

static void
rng_new(uint64_t seed)
{
    rng_s = seed * 0x9e3779b97f4a7c15ULL + 0x2545f4914f6cdd1dULL;
    if ( 0 == rng_s ) {
        rng_s = 1;
    }
}

static uint64_t
rng_next(void)
{
    uint64_t x = rng_s;

    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    rng_s = x;
    return x * 0x2545f4914f6cdd1dULL;
}

/*
 * The instructions and the cycles of the processor for this program so
 * far, where the system counts them (macOS); 0 where it does not.
 */
#ifdef __APPLE__
#include <libproc.h>
#include <unistd.h>
static int
counts(unsigned long long *ins, unsigned long long *cyc)
{
    struct rusage_info_v4 ri;

    if ( 0 != proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&ri) ) {
        return 0;
    }
    *ins = ri.ri_instructions;
    *cyc = ri.ri_cycles;
    return 1;
}
#else
static int
counts(unsigned long long *ins, unsigned long long *cyc)
{
    *ins = 0;
    *cyc = 0;
    return 0;
}
#endif

static double
now(void)
{
    struct timespec ts;

    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

static uint32_t g_hops[65536];
static int g_nhops;

static int
hop_of(uint32_t a)
{
    static int last;
    int i;

    if ( g_nhops > 0 && g_hops[last] == a ) {
        return last + 1;
    }
    for ( i = 0; i < g_nhops; i++ ) {
        if ( g_hops[i] == a ) {
            last = i;
            return i + 1;
        }
    }
    g_hops[g_nhops] = a;
    last = g_nhops;
    return ++g_nhops;
}

int
main(int argc, char *argv[])
{
    struct poptrie *pt;
    FILE *fp;
    char buf[4096];
    char hop[256];
    int p[4];
    int h[4];
    int len;
    int sz1 = 19;
    int sz0 = 22;
    uint32_t base = 0;
    int blen = 0;
    long routes = 0;
    int n = 1 << 20;
    uint32_t *keys;
    double t0, t1, best;
    uint64_t sum = 0;
    int run;
    int i;
    long nh;
    unsigned long long i0, c0, i1, c1;

    if ( argc < 2 ) {
        fprintf(stderr, "usage: %s ROUTES [PREFIX [SZ1 SZ0]]\n", argv[0]);
        return 2;
    }
    if ( argc > 2 ) {
        if ( 5 != sscanf(argv[2], "%d.%d.%d.%d/%d", &p[0], &p[1], &p[2], &p[3],
                         &blen) ) {
            return 2;
        }
        base = ((uint32_t)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3];
    }
    if ( argc > 4 ) {
        sz1 = atoi(argv[3]);
        sz0 = atoi(argv[4]);
    }
    fp = fopen(argv[1], "r");
    if ( NULL == fp ) {
        fprintf(stderr, "cannot read %s\n", argv[1]);
        return 2;
    }
    pt = poptrie_init(NULL, sz1, sz0);
    if ( NULL == pt ) {
        return 2;
    }
    t0 = now();
    while ( fgets(buf, sizeof(buf), fp) ) {
        if ( 6 != sscanf(buf, "%d.%d.%d.%d/%d %255s", &p[0], &p[1], &p[2],
                         &p[3], &len, hop) ) {
            continue;
        }
        if ( 4 == sscanf(hop, "%d.%d.%d.%d", &h[0], &h[1], &h[2], &h[3]) ) {
            nh = hop_of(((uint32_t)h[0] << 24) | (h[1] << 16) | (h[2] << 8)
                        | h[3]);
        } else {
            nh = atol(hop);
        }
        if ( poptrie_route_update(pt, ((uint32_t)p[0] << 24) | (p[1] << 16)
                                  | (p[2] << 8) | p[3], len,
                                  (void *)(uintptr_t)nh) < 0 ) {
            fprintf(stderr, "route %ld was not added\n", routes + 1);
            return 1;
        }
        routes++;
    }
    t1 = now();
    fclose(fp);
    printf("%ld lines, made in %.0f ms\n", routes, (t1 - t0) * 1000);

    keys = malloc(sizeof(uint32_t) * n);
    rng_new(99);
    for ( i = 0; i < n; i++ ) {
        keys[i] = base | (uint32_t)((rng_next() >> 32) >> blen);
    }
    best = 1e30;
    for ( run = 0; run < 8; run++ ) {
        sum = 0;
        t0 = now();
        for ( i = 0; i < n; i++ ) {
            sum += (uintptr_t)poptrie_lookup(pt, keys[i]);
        }
        t1 = now();
        if ( t1 - t0 < best ) {
            best = t1 - t0;
        }
    }
    printf("%d random addresses: %.1f million lookups a second; their sum: "
           "%llu\n", n, n / best / 1e6, (unsigned long long)sum);
    if ( counts(&i0, &c0) ) {
        sum = 0;
        for ( i = 0; i < n; i++ ) {
            sum += (uintptr_t)poptrie_lookup(pt, keys[i]);
        }
        counts(&i1, &c1);
        printf("    a lookup: %.1f instructions and %.1f cycles (%.2f "
               "instructions a cycle)\n", (double)(i1 - i0) / n,
               (double)(c1 - c0) / n, (double)(i1 - i0) / (c1 - c0));
    }

    return 0;
}
