/* alang runtime helpers — non-variadic wrappers for string builtins.
 * Linked into minica_test_build so that bootstrap-compiled programs
 * can call __str_fmt_int, __str_cat, __print_str, __print_str_ln. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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
