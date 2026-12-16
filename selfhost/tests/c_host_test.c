/* The C side of c_host.al: the functions that alang calls (extern fn)
   and a main that calls the functions of alang (export fn) and checks
   every value that crosses.  run_c_tests.sh builds it for macOS and for
   the iOS simulator.  Prints "N of N checks passed" and exits with 0 when
   all passed. */

#include <ctype.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct { void *ptr; int64_t len; } alang_slice;

/* the functions of alang (c_host.al) */
const char *a_ints(void);
const char *a_wrap(void);
const char *a_two(void);
int64_t a_many(void);
double a_floats(float a, double b);
double a_fmany(void);
bool a_truth(bool a);
const char *a_shout(const char *s);
void a_keep(const char *s);
const char *a_kept(void);
int64_t a_narrow(int64_t v);
int64_t a_small(int8_t a, uint8_t b, int16_t c, uint16_t d, int32_t e, uint32_t f);
uint64_t a_u64(uint64_t a);
double a_emany(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e, int64_t f,
               int64_t g, int64_t h, int8_t i, int16_t j, int32_t k, int64_t l,
               uint8_t m, bool n, double x1, double x2, double x3, double x4,
               double x5, double x6, double x7, double x8, float y, double z,
               const char *s);
double a_slices(void);
alang_slice a_scale(double *xs, int64_t n, double k);
int64_t a_total(int64_t n);
int64_t a_count(void);
int64_t a_back(int64_t x);
int64_t a_call(int64_t f, int64_t x);
int64_t a_coro(void);
int64_t a_threads(int64_t n);

/* the functions of C (the extern fn of c_host.al).  c_ints takes the
   small types as 32 bits, which Apple's convention fills for them, so
   that the test sees what alang put there. */
static char ints_buf[256];
const char *c_ints(int32_t a, uint32_t b, int32_t c, uint32_t d, int32_t e,
                   uint32_t f, int64_t g, uint64_t h)
{
    snprintf(ints_buf, sizeof ints_buf, "%d %u %d %u %d %u %lld %llu", a, b, c,
             d, e, f, (long long)g, (unsigned long long)h);
    return ints_buf;
}

static int64_t many[14];
int64_t c_many(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e, int64_t f,
               int64_t g, int64_t h, int8_t i, int16_t j, int32_t k, int64_t l,
               uint8_t m, bool n)
{
    int64_t v[14] = { a, b, c, d, e, f, g, h, i, j, k, l, m, n };
    int64_t s = 0;
    for (int x = 0; x < 14; x++) {
        many[x] = v[x];
        s += v[x] * (x + 1);
    }
    return s;
}

static double fmany[11];
double c_fmany(double a, double b, double c, double d, double e, double f,
               double g, double h, float i, double j, float k)
{
    double v[11] = { a, b, c, d, e, f, g, h, i, j, k };
    double s = 0;
    for (int x = 0; x < 11; x++) {
        fmany[x] = v[x];
        s += v[x] * (x + 1);
    }
    return s;
}

double c_floats(float a, double b) { return (double)a + b; }
float c_f32(float a) { return a; }

static int seen_bool = -1;
bool c_bool(bool a) { seen_bool = a; return a; }

static char upper_buf[256];
const char *c_upper(const char *s)
{
    size_t i = 0;
    for (; s[i] && i < sizeof upper_buf - 1; i++)
        upper_buf[i] = (char)toupper((unsigned char)s[i]);
    upper_buf[i] = 0;
    return upper_buf;
}

/* alang declares these with a small result; they give all 64 bits, and
   alang must cut them */
int64_t c_i8(int64_t a) { return a; }
int64_t c_u8(int64_t a) { return a; }
int64_t c_i16(int64_t a) { return a; }
int64_t c_u16(int64_t a) { return a; }
int64_t c_i32(int64_t a) { return a; }
int64_t c_u32(int64_t a) { return a; }

static int64_t sum_lens[3];
static int64_t sum_last;
double c_sum(const float *xs, int64_t nx, const int64_t *ys, int64_t ny,
             const uint8_t *zs, int64_t nz)
{
    double s = 0;
    sum_lens[0] = nx;
    sum_lens[1] = ny;
    sum_lens[2] = nz;
    sum_last = ny > 0 ? ys[ny - 1] : -1;
    for (int64_t i = 0; i < nx; i++) s += xs[i];
    for (int64_t i = 0; i < nz; i++) s += zs[i];
    return s;
}

void c_double(int32_t *xs, int64_t n)
{
    for (int64_t i = 0; i < n; i++) xs[i] *= 2;
}

static int16_t range_buf[64];
alang_slice c_range(int64_t n)
{
    for (int64_t i = 0; i < n && i < 64; i++) range_buf[i] = (int16_t)(i - 1);
    return (alang_slice){ range_buf, n };
}

int64_t c_call(int64_t f, int64_t x) { return a_call(f, x) + 1; }

static int nothing_count;
void c_nothing(void) { nothing_count++; }

/* the checks */
static int checks, failed;

static void check_i(const char *name, int64_t got, int64_t want)
{
    checks++;
    if (got != want) {
        failed++;
        printf("FAIL: %s: got %lld, expected %lld\n", name, (long long)got, (long long)want);
    }
}

static void check_f(const char *name, double got, double want)
{
    checks++;
    if (got != want) {
        failed++;
        printf("FAIL: %s: got %.17g, expected %.17g\n", name, got, want);
    }
}

static void check_s(const char *name, const char *got, const char *want)
{
    checks++;
    if (got == NULL || strcmp(got, want) != 0) {
        failed++;
        printf("FAIL: %s: got \"%s\", expected \"%s\"\n", name, got ? got : "(null)", want);
    }
}

int main(void)
{
    check_s("whole numbers to C", a_ints(),
            "-5 250 -300 65000 -70000 4000000000 9007199254740993 18446744073709551615");
    check_s("whole numbers cut to their types", a_wrap(),
            "-5 250 -25536 65535 -2147483648 4294967295 0 0");
    check_s("a string from C is copied", a_two(), "FIRSTSECOND");

    int64_t want_many[14] = { 1, 2, 3, 4, 5, 6, 7, 8, -9, -1000, -100000, 12345678901LL, 200, 1 };
    int64_t want_sum = 0;
    for (int x = 0; x < 14; x++) want_sum += want_many[x] * (x + 1);
    check_i("arguments on the stack", a_many(), want_sum);
    for (int x = 0; x < 14; x++) check_i("an argument on the stack", many[x], want_many[x]);

    double want_f[11] = { 1, 2, 3, 4, 5, 6, 7, 8, 0.5, 0.25, 0.125 };
    double want_fsum = 0;
    for (int x = 0; x < 11; x++) want_fsum += want_f[x] * (x + 1);
    check_f("floats on the stack", a_fmany(), want_fsum);
    for (int x = 0; x < 11; x++) check_f("a float argument", fmany[x], want_f[x]);

    check_f("floats", a_floats(0.1f, 2.0), (double)0.1f + 2.0 + (double)0.1f);
    check_i("true", a_truth(true), 0);
    check_i("true reached C", seen_bool, 1);
    check_i("false", a_truth(false), 1);
    check_i("false reached C", seen_bool, 0);
    bool (*truth_wide)(int64_t) = (bool (*)(int64_t))a_truth;
    check_i("a bool is its lowest byte", truth_wide(0x100), 1);

    check_s("strings", a_shout("hello"), "HELLO!");
    check_s("an empty string", a_shout(""), "!");
    char keep[16] = "keep me";
    a_keep(keep);
    strcpy(keep, "changed");
    check_s("a string to alang is copied", a_kept(), "keep me");

    int64_t v = -200 + (5LL << 40);
    int64_t want_narrow = (int64_t)(int8_t)v + (int64_t)(uint8_t)v * 10 +
                          (int64_t)(int16_t)v * 100 + (int64_t)(uint16_t)v * 1000 +
                          (int64_t)(int32_t)v * 10000 + (int64_t)(uint32_t)v * 100000;
    check_i("results are cut", a_narrow(v), want_narrow);

    int64_t want_small = -5 + 250 * 10 + -300 * 100 + 65000LL * 1000 + -70000LL * 10000 +
                         4000000000LL * 100000;
    check_i("small types", a_small(-5, 250, -300, 65000, -70000, 4000000000u), want_small);
    /* the same with garbage above the bits of each type */
    int64_t (*small_wide)(int64_t, int64_t, int64_t, int64_t, int64_t, int64_t) =
        (int64_t (*)(int64_t, int64_t, int64_t, int64_t, int64_t, int64_t))a_small;
    int64_t g = 0x7700000000000000LL;
    check_i("small types are cut", small_wide(g | 0xFB, g | 0xFA, g | 0xFED4, g | 0xFDE8,
                                              g | 0xFFFEEE90LL, g | 0xEE6B2800LL), want_small);
    check_i("u64", (int64_t)a_u64(UINT64_MAX), -1);

    double want_emany = (double)(1 + 2 + 3 + 4 + 5 + 6 + 7 + 8 - 9 - 1000 - 100000 +
                                 12345678901LL + 200 + 1) +
                        1 + 2 + 3 + 4 + 5 + 6 + 7 + 8 + 0.5 + 0.25;
    check_f("arguments of C on the stack", a_emany(1, 2, 3, 4, 5, 6, 7, 8, -9, -1000, -100000,
                                                   12345678901LL, 200, true, 1, 2, 3, 4, 5, 6,
                                                   7, 8, 0.5f, 0.25, "abc"),
            want_emany);

    check_f("slices", a_slices(), 3.75 + 255 + 166000);
    check_i("slice lengths", sum_lens[0] * 100 + sum_lens[1] * 10 + sum_lens[2], 10);
    check_i("a slice of i64", sum_last, 10);

    double xs[4] = { 1, 2, 3, 4 };
    alang_slice s = a_scale(xs, 4, 2);
    check_i("a slice from alang", s.len, 3);
    check_i("it is part of C's array", (double *)s.ptr == xs + 1, 1);
    check_f("changed in place", xs[0] + xs[1] * 10 + xs[2] * 100 + xs[3] * 1000, 2 + 40 + 600 + 8000);
    check_i("a slice from C", a_total(5), 5);

    check_i("count", a_count(), 1);
    check_i("count again", a_count(), 2);
    check_i("c_nothing", nothing_count, 2);
    check_i("a closure through C", a_back(5), 111);
    check_i("a coroutine", a_coro(), 123);
    check_i("threads", a_threads(100), 4950);

    printf("%d of %d checks passed\n", checks - failed, checks);
    return failed ? 1 : 0;
}
