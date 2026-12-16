/* The functions of C that a program of alang gives to an app: dfvm-as
   writes them into its object file (--object --target=ios or
   --target=ios-simulator).

   alang_main is the program's main with its argument count and vector;
   it gives main's result.  ios_call is the export fn of lib/ios.al by
   which the host calls a handler f (a function value of alang) with x.

   A program's own export fn NAME(a: T, ...) (r: T) is a function of C of
   the same name: declare it here or in a header of the app, with the
   types of "Functions of C" in dfvm/ASSEMBLY.md (i64 is int64_t, f64 is
   double, string is const char *, a slice [T] is a pointer and an
   int64_t, and a slice as a result is alang_slice). */
#ifndef ALANG_H
#define ALANG_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    void *ptr;
    int64_t len;
} alang_slice;

int alang_main(int argc, char **argv);
void ios_call(int64_t f, int64_t x);

#ifdef __cplusplus
}
#endif

#endif
