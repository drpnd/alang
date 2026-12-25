/*
 * examples/trie/compare/palmtrie_c.c: the lookups of the reference
 * implementation of Palmtrie in C, timed as
 * examples/trie/palmtrie_bench.al times its own (compare/run.sh builds
 * and runs both).
 *
 *   palmtrie_c LIST PACKETS [N [TYPE]]
 *
 * LIST and PACKETS are the files that palmtrie_eval_acl of the reference
 * implementation reads (its tests/eval_acl.c: an entry "KEY MASK PRIORITY
 * VALUE" a line, a key a line).  TYPE is popmtpt (Palmtrie+, the default),
 * mtpt, tpt or sl.  At most N packets are read (2^24), and each is looked
 * up 3 times, one call of palmtrie_lookup() each; the best time counts.
 * 2^20 is added to every priority (those of the largest list go below 0,
 * which the library refuses), and the value of an entry is that priority
 * plus 1 here; the sum of what all packets found is printed, to compare
 * with the alang program.  The stride is that of the build
 * (-DPALMTRIE_MTPT_STRIDE=6 or 8), the key has 128 bits
 * (-DPALMTRIE_SHORT=1).
 *
 * This file is part of alang; it is linked with the reference
 * implementation, which is not (see its LICENSE).
 */
#include "palmtrie.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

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

static int
hex2bin(char c)
{
    if ( c >= '0' && c <= '9' ) {
        return c - '0';
    } else if ( c >= 'a' && c <= 'f' ) {
        return c - 'a' + 10;
    } else if ( c >= 'A' && c <= 'F' ) {
        return c - 'A' + 10;
    }
    return 0;
}

/* The key of 32 hexadecimal digits, as tests/eval_acl.c reads it: the
   first two digits are the lowest byte */
static void
hex_key(const char *s, addr_t *a)
{
    int k;

    memset(a, 0, sizeof(addr_t));
    for ( k = 0; k < 16; k++ ) {
        a->a[k >> 3] |= (u64)(hex2bin(s[2 * k]) * 16 + hex2bin(s[2 * k + 1]))
            << ((k & 7) << 3);
    }
}

int
main(int argc, char *argv[])
{
    struct palmtrie pt;
    enum palmtrie_type type = PALMTRIE_PLUS;
    FILE *fp;
    char buf[4096];
    char d0[1024];
    char d1[1024];
    int priority;
    int action;
    addr_t addr;
    addr_t mask;
    addr_t *pattern;
    long max = 1L << 24;
    long n = 0;
    long lines = 0;
    long j;
    int run;
    double t0, t1, t2, best;
    u64 sum = 0;
    unsigned long long i0, c0, i1, c1;

    if ( argc < 3 ) {
        fprintf(stderr, "usage: %s LIST PACKETS [N [TYPE]]\n", argv[0]);
        return 2;
    }
    if ( argc > 3 ) {
        max = atol(argv[3]);
    }
    if ( argc > 4 ) {
        if ( 0 == strcmp(argv[4], "sl") ) {
            type = PALMTRIE_SORTED_LIST;
        } else if ( 0 == strcmp(argv[4], "tpt") ) {
            type = PALMTRIE_BASIC;
        } else if ( 0 == strcmp(argv[4], "mtpt") ) {
            type = PALMTRIE_DEFAULT;
        }
    }
    palmtrie_init(&pt, type);
    fp = fopen(argv[1], "r");
    if ( NULL == fp ) {
        fprintf(stderr, "cannot read %s\n", argv[1]);
        return 2;
    }
    t0 = now();
    while ( fgets(buf, sizeof(buf), fp) ) {
        if ( 4 != sscanf(buf, "%1000s %1000s %d %d", d0, d1, &priority,
                         &action) || strlen(d0) != 32 || strlen(d1) != 32 ) {
            continue;
        }
        hex_key(d0, &addr);
        hex_key(d1, &mask);
        /* (the priorities of the largest list of the paper go below 0) */
        priority += 1 << 20;
        if ( palmtrie_add_data(&pt, addr, mask, priority, priority + 1) < 0 ) {
            fprintf(stderr, "line %ld was not added\n", lines + 1);
            return 1;
        }
        lines++;
    }
    t1 = now();
    if ( palmtrie_commit(&pt) < 0 ) {
        return 1;
    }
    t2 = now();
    fclose(fp);
    printf("%ld lines; added in %.0f ms (with reading the text), committed "
           "in %.0f ms; stride %d, a key of %d bits\n", lines,
           (t1 - t0) * 1000, (t2 - t1) * 1000, PALMTRIE_MTPT_STRIDE,
           PALMTRIE_ADDR_BITS);

    fp = fopen(argv[2], "r");
    if ( NULL == fp ) {
        fprintf(stderr, "cannot read %s\n", argv[2]);
        return 2;
    }
    pattern = malloc(sizeof(addr_t) * max);
    while ( n < max && fgets(buf, sizeof(buf), fp) ) {
        if ( 1 != sscanf(buf, "%1000s", d0) || strlen(d0) != 32 ) {
            continue;
        }
        hex_key(d0, &pattern[n]);
        n++;
    }
    fclose(fp);

    best = 1e30;
    for ( run = 0; run < 3; run++ ) {
        sum = 0;
        t0 = now();
        for ( j = 0; j < n; j++ ) {
            sum += palmtrie_lookup(&pt, pattern[j]);
        }
        t1 = now();
        if ( t1 - t0 < best ) {
            best = t1 - t0;
        }
    }
    printf("%ld packets: %.2f million lookups a second; their sum: %llu\n",
           n, n / best / 1e6, (unsigned long long)sum);
    if ( counts(&i0, &c0) ) {
        sum = 0;
        for ( j = 0; j < n; j++ ) {
            sum += palmtrie_lookup(&pt, pattern[j]);
        }
        counts(&i1, &c1);
        printf("    a lookup: %.1f instructions and %.1f cycles (%.2f "
               "instructions a cycle)\n", (double)(i1 - i0) / n,
               (double)(c1 - c0) / n, (double)(i1 - i0) / (c1 - c0));
    }

    return 0;
}
