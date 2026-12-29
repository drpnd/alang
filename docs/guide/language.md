# The language as it is built

This chapter describes what the self-hosting compiler (`selfhost/parser.al`)
accepts today and what the programs it compiles do. `SYNTAX.md` has the
grammar, and the design documents describe more than is built; where they
and the compiler differ, this chapter follows the compiler. Every program
below is compiled and run by `check_samples.py`, and the `output` block
under it is what it printed.

Write programs for the self-hosting compiler only. The C bootstrap that
built the first compiler is gone from the repository (it is at the tag
`c-bootstrap`); old comments and examples that mention it describe that
compiler.

Contents: [A program](#a-program) · [Variables](#variables) ·
[Whole numbers](#whole-numbers) · [Booleans and operators](#booleans-and-operators) ·
[Strings and characters](#strings-and-characters) · [Floats](#floats) ·
[Control flow](#control-flow) · [Functions](#functions) ·
[Structs](#structs) · [Enums and match](#enums-and-match) ·
[Methods](#methods) · [Addresses](#addresses) · [Memory](#memory) · [Slices](#slices) ·
[Globals](#globals) · [Constants](#constants) · [Closures](#closures) ·
[Imports](#imports) ·
[Routes](#routes) · [Errors](#errors) · [Contracts](#contracts) ·
[What the compiler reports](#what-the-compiler-reports)

## A program

A program is a file of functions, coroutines, structs, enums and globals,
in any order: a function may be called above its definition. `main` is
where it starts, and the value of its result is the exit status.

```alang
fn main() (r: i64) {
    println("Hello, World!")
    mut r = 0
}
```

```output
Hello, World!
```

`main` may take the arguments of the program, a slice of strings whose
first is the program's path; `os_args()` gives the same slice in any
function. The result of `main` is a whole number, or none for 0.

<!-- check: run args="one two" exit=3 -->
```alang
fn last() (r: string) {
    let args: [string] = os_args()
    mut r = args[args.len - 1]
}

fn main(args: [string]) (r: i64) {
    for a in args[1..] {
        println(a)
    }
    println(last())
    mut r = args.len
}
```

```output
one
two
two
```

Any other parameter of `main` is an error, also the count and the address
of the vector that it took before (`fn main(argc: i64, argv: i64)`).

Comments are `// to the end of the line` and `/* between these */`, also
over lines. Block comments nest, as in Rust, so a `/* */` can go around
code that has comments of its own; every `/*` needs its `*/`:

```alang
fn main() (r: i64) {
    let total: i64 = 2 /* a pair */ * 21
    /* left out for now:
    println(0)          // the old answer
    /* println(1) */
    */
    println(total)
    mut r = 0
}
```

```output
42
```

Inside a block comment `//` and quotes mean nothing: `/* "*/" */` ends at
the first `*/`. A file that ends in a block comment is an error at the line
where it begins, and so is a `*/` outside of one (`SYNTAX.md`, "Comments").

Statements end at the end of the line. A `;` between two statements on one
line is allowed and not needed. An expression goes on in the next line when
its line ends with an operator or a `,`, when the next line begins with an
operator such as `+`, `==`, `&&` or `.`, and inside `( )` and `[ ]`. A line
that begins with `-`, `*`, `&`, `(` or `[` is a new statement, since each of
them begins an expression too:

<!-- check: run -->
```alang
fn main() (r: i64) {
    let first = 10
    let second = 4
    let total = first +
        second
    let mean = (first
        - second) / 2
    let shifted = total
        + 100
    println(total)
    println(mean)
    println(shifted)
    mut r = 0
}
```

```output
14
3
114
```

<!-- check: error -->
```alang
fn main() (r: i64) {
    let a = 5
    -1                  // meant 5 - 1: end the line above with the -
    println(a)
    mut r = 0
}
```

```output
error: line 3: a line that begins with - is a statement of its own, and nothing uses its value; to go on with the line above, end that line with the -
```

## Variables

`let` declares a variable and `mut` gives it a new value. Every assignment
needs `mut`, also the compound ones.

```alang
fn main() (r: i64) {
    let x: i64 = 10      // with a type
    let y = 32           // the type comes from the value
    mut x = x + y
    mut x += 1
    mut x *= 2
    println(x)
    let mut z: i64 = 0   // the same as let z: i64 = 0
    mut z = 7
    println(z)
    mut r = 0
}
```

```output
86
7
```

The compound assignments are `+= -= *= /= %= &= |= ^= <<= >>=`. They work
on elements (`mut a[i] += 1`) and fields (`mut p.x += 1`) too. `mut`
changes only what is there: a name that no `let`, parameter or result has
made is an error, and so is an assignment without `mut`:

<!-- check: error -->
```alang
fn main() (r: i64) {
    let count = 1
    count = 2
    mut r = count
}
```

```output
error: line 3: an assignment begins with mut, as in mut x = 1
```

A variable lives in its block: from the `let` to the `}` that ends the
block around it. Two blocks side by side may use the same name for
different variables, also of different types. **There is no shadowing**: a
`let` of a name that is there already, in this block or in one around it,
is an error, and so is the use of a variable behind its block.

```alang
fn main() (r: i64) {
    let x = 1
    if x == 1 {
        let inner = 7
        mut x = inner        // the x above
    } else {
        let inner = "none"   // another variable
        println(inner)
    }
    println(x)
    mut r = 0
}
```

```output
7
```

<!-- check: error -->
```alang
fn main() (r: i64) {
    let x = 1
    if x == 1 {
        let x = 5
        let inner = 7
    }
    println(inner)
    mut r = 0
}
```

```output
error: line 4: there is a variable of this name around this block already (mut NAME = VALUE changes it): x
error: line 7: this variable was declared in a block that has ended (declare it before the block): inner
```

Words of the language cannot be names of variables, parameters,
results, functions or globals. These are all of them, 30:

```text
await    break    continue  coro     else     enum     extend   extern
false    fn       for       graph    if       import   in       let
loop     match    mod       mut      package  pipeline pub      return
route    struct   true      use      while    yield
```

`pub`, `mod`, `use`, `package`, `extend` and `pipeline` mean nothing yet;
they are kept for later. All but `true` and `false` cannot name a struct,
an enum or a field either. Every other word can be a name: the types
(`i64`, `string`, `chan`), `region`, `spawn`, `kernel`, `node`, `type`,
`as`, `make`, `free`, `view`. The compiler says which name is in the way:

<!-- check: error -->
```alang
fn main() (r: i64) {
    let loop = 1
    mut r = 0
}
```

```output
a variable needs a name that is not a word of the language
```

## Whole numbers

The types are `i8 u8 i16 u16 i32 u32 i64 u64`. Arithmetic is done in 64
bits, whatever the types of the operands, and the value is cut to the width
of the variable, the element or the field when it is stored, so it wraps
at the width of its type. The type of `a + b` is that of `a` and `b` when
they have the same type (a number of the source takes the type of the
other side), otherwise `i64`. A number in the source that does not fit its
type is an error, and so is a value of a wider type, or of the other sign,
that goes into a narrower place: write `u8(n)` to keep its low bits.

`/` rounds toward zero and `%` has the sign of the left side. `>>` keeps
the sign, except for a `u64`, whose `/`, `%`, `>>` and comparisons have no
sign.

```alang
fn main() (r: i64) {
    let a: i32 = 2147483647
    println(a + 1)              // computed in 64 bits
    mut a = a + 1               // stored in 32
    println(a)
    let n = 300
    let b: u8 = u8(n)           // the low 8 bits, said with u8(n)
    println(b)
    let c: u64 = 0xFFFFFFFFFFFFFFFF
    println(c)
    println(c / 10)
    println(c > 5)
    println(-7 / 2)
    println(-7 % 2)
    println(-8 >> 1)
    println(i8(200))            // TYPE(x): x as a value of the type
    mut r = 0
}
```

```output
2147483648
-2147483648
44
18446744073709551615
1844674407370955161
true
-3
-1
-4
-56
```

<!-- check: error -->
```alang
fn main() (r: i64) {
    let n: i64 = 300
    let b: u8 = n
    mut r = b
}
```

```output
error: line 3: a value of the type i64 may not fit in u8: write TYPE(x) to keep its low bits, or give the place a wider type: b
```

A `u64` does not go together with a variable of a type with a sign in `/`,
`%` and the comparisons `<`, `<=`, `>`, `>=`, where a negative number would
give a wrong answer. Write which one you mean, `u64(n)` or `i64(u)`.

A division by zero ends the program with the place on the standard error
and exit status 101:

<!-- check: run exit=101 file=demo.al -->
```alang
fn mean(sum: i64, n: i64) (r: i64) { sum / n }

fn main() (r: i64) {
    println(mean(10, 4))
    println(mean(10, 0))
    mut r = 0
}
```

```output
2
demo.al:1: division by zero
```

Literals are decimal (`42`), hexadecimal (`0xFF`) or binary (`0b101`), with
at most 64 bits. Digit separators (`1_000`) are an error.

## Booleans and operators

`bool` has `true` and `false`, which print as `true` and `false`. The
precedence follows Rust: `* / %`, then `+ -`, then `<< >>`, `&`, `^`, `|`,
the comparisons, `==` and `!=`, `&&`, `||`. `a & 6 == 2` is
`(a & 6) == 2`.

`a && b` computes `b` only when `a` holds, and `a || b` computes `b` only
when `a` does not. So the left side can guard the right one:

```alang
fn noisy(x: i64) (r: i64) {
    println(x)
    mut r = 1
}

fn leading(s: [u8], c: i64) (r: i64) {
    while r < s.len && s[r] == c { mut r += 1 }
}

fn main() (r: i64) {
    if 1 == 2 && noisy(7) == 1 { println(0) }     // noisy is not called
    if 1 == 1 || noisy(8) == 1 { println(1) }     // nor here
    let t: string = "aaab"
    println(leading(view([u8], t, 4), 'a'))
    println(leading(view([u8], t, 3), 'a'))       // never reads t[3]
    mut r = 0
}
```

```output
1
3
3
```

Both sides are `bool`s, and so are the conditions of `if` and `while`; a
number is an error there: write `n != 0`. `&` and `|` always compute both
sides, and so do `&&` and `||` in a `kernel fn`.

`!` is the logical not of a `bool` and the bitwise not of a whole number
(`!5` is `-6`). There is no `~`, and `and`, `or` are not operators. `!` of a
whole number cannot be a condition:

<!-- check: error -->
```alang
fn main() (r: i64) {
    let n = 3
    if !n { println(1) }
    mut r = 0
}
```

```output
! of an integer is the bitwise not and cannot be a condition
```

## Strings and characters

A `string` is the address of bytes that end with a zero byte. A literal
takes the escapes `\n \t \r \\ \" \' \a \b \f \v`, `\xHH`, `\NNN` (octal)
and `\uXXXX`, `\UXXXXXXXX` (written as UTF-8); a zero byte cannot be in
one. A character literal (`'a'`, `'\n'`, `'é'`) is the number of its code
point.

`println` writes a string and a line end, `print` the string alone. `==` and
`!=` compare the bytes of two strings; `lib/str.al` has the rest
([libraries](libraries.md#files-strings-clocks-and-the-system)):

```alang
import "lib/str.al"

fn main() (r: i64) {
    let s: string = str_cat("Hello, ", "alang")
    println(s)
    println(str_len(s))
    println(s == "Hello, alang")             // true or false
    println(str_cmp("abc", "abd"))           // the order: -1, 0 or 1
    println(str_at(s, 7))                    // a byte: 'a'
    print("n = ")
    println(-42)
    println('é')
    let none: string = 0                     // no string
    println(none == 0)
    mut r = 0
}
```

```output
Hello, alang
12
true
-1
97
n = -42
233
true
```

A string is not a number: `i64(s)` is its address, and an `i64` that holds
the address of a text goes into a `string` as it is (`let s: string = p`).

`str_cat`, `str_of_int` and `format` take new memory from the heap each time,
which `str_free(s)` gives back; nothing gives it back for you. Strings made for one piece of work
go back together at the end of a `region { }` block
([Regions](#regions)). For text that is built in a loop, or that a server
makes for every request, a buffer of `lib/buf.al`
([libraries](libraries.md)) is simpler.
To work on the bytes, view the string as a slice: `str_bytes(s)`.

### Formatting

`format("...")` makes a string of a text and values: each name in braces
is replaced by its value, written as `println` writes it. In the braces
stands a name or a field of one (`{p.x}`), or nothing, which takes the
next value after the text (`{}`), and after a `:` a spec as in Rust:
`[[fill]align][+][#][0][width][.precision][x|X|o|b|?]`. `{{` and `}}`
are one brace.

```alang
import "lib/str.al"

struct Item { name: string, price: f64, count: i64 }

fn main() (r: i64) {
    let it = Item { name: "tea", price: 3.5, count: 12 }
    let total = it.price * it.count
    let line = format("{it.name}: {it.count} x {it.price} = {total:.2}")
    println(line)
    str_free(line)                                  // new memory, as str_cat's
    println(format("[{it.name:<8}][{it.count:>5}][{it.count:05}][{total:+.1}]"))
    println(format("[{it.name:*^9}][{it.name:.2}][{it.name:?}]"))
    println(format("{it.count:x} {it.count:#X} {it.count:o} {it.count:#b}"))
    println(format("{} + {} = {}", 1, 2, 1 + 2))    // {} takes the values after the text
    println(format("{{literal}} {}", 0.1 + 0.2))
    let small: i8 = -1
    let tie = 0.125
    println(format("{small:x} {tie:.2}"))           // the bits of an i8; a tie to even
    mut r = 0
}
```

```output
tea: 12 x 3.5 = 42.00
[tea     ][   12][00012][+42.0]
[***tea***][te]["tea"]
c 0xC 14 0b1100
1 + 2 = 3
{literal} 0.30000000000000004
ff 0.12
```

The spec, piece by piece: a fill character and `<` `^` `>` (numbers go to
the right of the width and the rest to the left without one), `+` for a
sign also before a number that is not negative, `#` for `0x`, `0o` or
`0b`, `0` for zeros between the sign and the digits, the width in
characters, `.N` for the digits of a float behind the point (rounded
from the exact value of the float, a tie to an even digit) or the most
characters of a string, and `x`, `X`, `o`, `b` for a whole number in
hexadecimal, octal or binary, `?` for a string in quotes with escapes.
SYNTAX.md, "Formatting", has the table.

The compiler reads the text, which is a string literal: a name it does
not know, a struct in braces, `{n:.3}` of a whole number or `{s:x}` of a
string is an error at the line of the call. `println(format(...))` and
`print(format(...))` write the text and make no string, so they need no
`str_free`; in a `region { }` the string of `format` is the region's.
`buf_format(b, "...")` writes the same text into a buffer of `lib/buf.al`
([libraries](libraries.md#buffers-and-text)).

## Floats

`f64` is a double. `f32` is a float of 4 bytes: every `+ - * /` of `f32`
values is rounded to f32, so the results are the bits that C `float` or
`numpy.float32` give (no fused multiply-add). An operation with an `f64`
on one side is `f64`; a float literal alone is an `f64`, and next to an
`f32` it is the nearest f32.

A whole number next to a float becomes a float, and so does one that goes
into a float. **A float does not become a whole number by itself**:
`i64(x)` drops what is behind the point, and `let n: i64 = x` is an error.

`println` writes a float with the fewest digits that give the same float
back. For a fixed number of digits, `format("{x:.2}")`
([Formatting](#formatting)):

```alang
import "lib/str.al"

fn main() (r: i64) {
    let a: f64 = 1.5
    let b: f32 = 0.1
    let n: i64 = 7
    let half: f64 = n / 2                  // whole-number division first
    println(a)
    println(half)
    println(0.1 + 0.2)
    println(b)
    println(b * 3)                         // f32 arithmetic
    println(1.0 / 3)
    println(1e300 * 1e10)
    let x = a * 3
    let root = sqrt(2.0)
    let q = -0.25
    println(format("{x:.2} {root:.4} {q:.2} {root:8.3}|"))
    println(i64(2.9))
    println(str_cat("a = ", str_of_f64(a)))
    mut r = 0
}
```

```output
1.5
3.0
0.30000000000000004
0.1
0.3
0.3333333333333333
inf
4.50 1.4142 -0.25    1.414|
2
a = 1.5
```

`bf16` is the element type of a `[bf16]` slice only: reading gives an
`f32`, storing rounds to the nearest bf16.

## Control flow

`if`, `else if`, `else`, `while`, `loop`, `for`, `break` and `continue`
work as in Rust. A range is `a..b` (without `b`) or `a..=b` (with it).

```alang
fn main() (r: i64) {
    let x = 5
    let size: i64 = 0
    if x > 10 {
        mut size = 2
    } else if x > 3 {
        mut size = 1
    }
    println(size)
    for i in 0..5 {
        if i == 1 { continue }
        if i == 4 { break }
        print(i)
    }
    for i in 7..=9 { print(i) }
    println(0)
    let n = 0
    loop {
        mut n += 1
        if n == 3 { break }
    }
    while n < 6 { mut n = n + 1 }
    println(n)
    mut r = 0
}
```

```output
1
0237890
6
```

`print` writes a value without a line end.

`if` and `match` give a value in four places: behind `let v =`, behind
`mut v =`, behind `return`, and as the last statement of a function that
never assigns its result. The value is the last expression of the branch
that runs. Every branch must end with one, or leave with `return`, `break`
or `continue`; an `if` needs its `else`.

```alang
fn sign(n: i64) (r: i64) {
    if n < 0 { -1 } else if n == 0 { 0 } else { 1 }
}

fn main() (r: i64) {
    let a = if sign(-8) == -1 { 10 } else { 20 }
    println(a)
    let b: i64 = match a {
        10 => {
            let t = a * a
            t + 1
        }
        _ => 0
    }
    println(b)
    println(sign(b))
    mut r = 0
}
```

```output
10
101
1
```

Anywhere else, as in `println(if ...)`, they are an error: give the value a
name first.

`for i in a..b` counts from `a` while `i < b`. `for x in s` runs over the
elements of a slice, and in a coroutine `for v in c` takes the values of a
channel ([concurrency](concurrency.md)). `for` over anything else is an
error.

## Functions

A function names its parameters and its results. The result is a variable
that the body assigns; `return` alone ends the function with it, `return
e` gives `e`.

```alang
fn clamp(x: i64, lo: i64, hi: i64) (r: i64) {
    mut r = x
    if x < lo { return lo }
    if x > hi { mut r = hi }
}

fn square(x: i64) (r: i64) { x * x }     // the last expression is the result

fn div_mod(a: i64, b: i64) (q: i64, rem: i64) {
    mut q = a / b
    mut rem = a % b
}

fn fib(n: i64) (r: i64) {
    mut r = n
    if n >= 2 { mut r = fib(n - 1) + fib(n - 2) }
}

fn main() (r: i64) {
    println(clamp(-5, 0, 10))
    println(clamp(50, 0, 10))
    println(square(12))
    let (q, rem) = div_mod(17, 5)
    println(q * 10 + rem)
    mut (q, _) = div_mod(100, 7)      // _ drops a result
    println(q)
    println(fib(20))
    mut r = 0
}
```

```output
0
10
144
32
14
6765
```

The rules for the result:

- The value of the last statement is the result **only when the function
  never assigns its result variable**. The statement is an expression, or
  an `if` or `match` whose branches all give a value. When the function
  assigns its result anywhere, a call at the end is just a call.
- The results are written `(r: T)` or `(T)` after the parameters. `-> T`
  is an error.
- A function with several results is called as `let (a, b) = f(...)` or
  `mut (a, b) = f(...)`, never where one value is wanted. It ends at its
  end or with `return` alone. The results take 8 words at most (a slice
  takes two, a struct one for each field).
- A function without results is written `fn f(x: i64) { ... }`.
- `main`, an `export fn` and a closure give one result.

Parameters are copies, also of structs, and a result can be a struct of any
size ([Structs](#structs)). Recursion is fine;
a thread has 8 MiB of stack, so about 100,000 calls deep, and a deeper
recursion ends with `stack overflow` and status 139.

### Generic functions

A function with type parameters, `fn max<T: Comparable>(a: T, b: T) (r:
T)`, is compiled once for each list of types it is called with, as in
Rust: `max(3, 7)` calls the copy `max<i64>`, `max(2.5, 1.0)` the copy
`max<f64>`, and each copy is checked like any other function.

```alang
fn max<T: Comparable>(a: T, b: T) (r: T) {
    if a > b { mut r = a } else { mut r = b }
}

fn first<T>(s: [T]) (r: T) { s[0] }

fn zero<T: Numeric>() (r: T) { T(0) }

fn map<T, U>(s: [T], f: fn(T) (U)) (r: [U]) {
    mut r = make([U], s.len)
    for i in 0..s.len { mut r[i] = f(s[i]) }
}

fn half(x: i64) (r: f64) { f64(x) / 2.0 }

fn main() (r: i64) {
    println(max(3, 7))
    println(max(2.5, 1))                    // 1 is taken as an f64
    println(first(["a", "b"]))
    let z: f64 = zero()                     // T from the let
    println(z)
    println(first(map([5, 7], half)))
    let pick: fn(i64, i64) (i64) = max      // the copy max<i64>
    println(pick(4, 9))
    mut r = 0
}
```

```output
7
2.5
a
0.0
2.5
9
```

- The types come from the arguments: a parameter of the type `T`, `[T]`,
  `*T`, `chan<T>` or `fn(T) (U)` takes them from the argument in its
  place. A number written in the source takes the type that another
  argument gives, else it is an `i64` or an `f64`.
- A type that no argument shows comes from the place of the result (a
  `let` with a type, a parameter, a `return`); without one the call is an
  error. So is a parameter with two types (`max(i, s)` with an `i64` and
  a `string`).
- In the body, `T` is a type: `let x: T`, `[T]`, `make([T], n)`, and
  `T(x)` converts to it when `T` is `Numeric` (below).
- An error in a copy is reported with a note that names it, such as `in
  max<string>, the copy of the generic function for these types, made for
  this call`, at the line of the call.
- A generic function is a value only where a function type gives its
  types (`pick` above). `coro_new(produce, c, "hi", 3)` makes the copy of
  a generic coroutine for its arguments.
- A `kernel fn` and an `export fn` have no type parameters.

A type parameter without a constraint may be any type, a struct too, so
the body only passes its values on. A constraint after a colon says which
types it may be, and so what the body may do with its values: what every
one of those types has.

| Constraint | Its types | So the body has |
|---|---|---|
| `Numeric` | whole numbers and floats | `+ - * /`, `-x`, `< <= > >=`, `== !=`, `T(x)`, `print` |
| `Comparable` | whole numbers and floats | `< <= > >=`, `== !=`, `print` |
| `Hashable` | whole numbers, `bool`, `string` | `== !=`, `hash(x)`, `print` |
| `Display` | whole numbers, floats, `bool`, `string` | `print`, `println`, `== !=` |

`T: Numeric + Hashable` is a whole number, which has `%` and the bitwise
operators as well. Arithmetic and `T(x)` need `Numeric` itself:
`Comparable` gives the order only, as in Rust. There are no constraints
of the program's own.

```alang
fn sum<T: Numeric>(s: [T]) (r: T) {
    mut r = T(0)
    for x in s { mut r = r + x }
}

fn count<T: Hashable>(s: [T], x: T) (r: i64) {
    for y in s {
        if y == x { mut r = r + 1 }
    }
}

fn show<T: Display>(label: string, x: T) {
    print(label)
    println(x)
}

fn main() (r: i64) {
    show("sum: ", sum([0.5, 0.25]))
    show("a: ", count(["a", "b", "a"], "a"))
    show("true: ", count([true, false], true))
    mut r = 0
}
```

```output
sum: 0.75
a: 2
true: 1
```

An operation that a constraint does not give is an error in the generic
function (`the type parameter T may be a type without an order (< <= >
>=)`, `as in <T: Comparable>`), and a call with a type that a constraint
does not take is an error at the call (`the type parameter T is
Comparable, and string is not: max`). Strings have no order (`<`), so
they are not `Comparable`.

Structs and enums have type parameters too:
[Generic structs and enums](#generic-structs-and-enums).

## Structs

A struct is a value: assignments, parameters, results, elements of slices,
values of enum variants, closures and channels copy it as a whole.

```alang
struct Point { x: i64, y: i64 }
struct Rect { tl: Point, br: Point, name: string }
struct Buf { id: i64, data: [f32] }

let g_unit: Point = Point { x: 1, y: 1 }       // a global: constants only

fn add(a: Point, b: Point) (r: Point) { Point { x: a.x + b.x, y: a.y + b.y } }

fn width(r: Rect) (w: i64) { r.br.x - r.tl.x }

fn moved(r: Rect, by: Point) (o: Rect) {
    mut o = r                         // a copy; the caller keeps its own
    mut o.tl = add(r.tl, by)
    mut o.br = add(r.br, by)
}

fn main() (r: i64) {
    let p = Point { x: 3, y: 4 }
    let q = p                         // a copy
    mut q.x = 10
    println(p.x)
    println(add(p, q).x)              // a field of a result
    let box = Rect { br: Point { x: 7, y: 2 }, name: "box" }  // tl is 0, 0
    let there = moved(box, g_unit)
    println(width(there))
    println(there.br.y)
    println(there.name)
    let none: Point                   // every field 0
    println(none.y)
    let b = Buf { id: 1, data: make([f32], 4) }
    mut b.data[2] = 2.5
    println(b.data.len)

    let ps = make([Point], 3)         // three structs in a row
    for i in 0..ps.len { mut ps[i] = Point { x: i, y: i * i } }
    mut ps[2].y += 1
    let sum: Point
    for e in ps { mut sum = add(sum, e) }
    println(sum.y)

    let shift = |a: Point| (r: Point) { mut r = add(a, q) }   // q goes along
    println(shift(p).x)
    mut r = 0
}
```

```output
3
13
7
3
box
0
4
6
13
```

- `NAME { field: value, ... }` takes the fields in any order, and a field
  that is left out is 0. A field that the struct does not have, a field
  given twice and a value of another type are errors.
- A struct has no operators: compare the fields, not `a == b`. `println`
  of a struct is an error.
- A function that should change the caller's struct gives a new one back
  (`mut p = moved(p, d)`) or takes its [address](#addresses).
- Every field takes 8 bytes, whatever its type; a slice field takes 16 and
  a struct field as much as its struct. `__size_of(Point)` is 16.
- A struct of a few words costs as much as the words in variables of their
  own. A struct of more than 8 words goes through memory when it is the
  result of a function; pass its address in a loop that has to be fast.

## Enums and match

An enum has variants, and a variant may carry a value of any type, or
several (`Rect(i64, i64)`). A value of an enum is a value like a struct:
the variant's number and the words of its values, copied where it goes,
with no memory to give back; `match` finds the variant and takes the
values out.

```alang
enum Shape { Circle(i64), Square(i64), Empty }

fn area(s: Shape) (r: i64) {
    match s {
        Circle(rad) => 3 * rad * rad,
        Square(side) => {
            let a = side * side
            a
        }
        Empty => 0
    }
}

fn main() (r: i64) {
    println(area(Circle(2)))
    let s = Square(5)
    println(area(s))
    println(area(Empty))
    mut r = 0
}
```

```output
12
25
0
```

An arm is one statement or a block, and arms are separated by a comma or a
new line. Variants are written alone, `Circle(2)`, not `Shape::Circle(2)`.
`Circle(_)` takes the variant without its value.

`match` compares whole numbers, characters, `bool`s and strings as well,
from the first arm to the last. `_` takes everything else:

```alang
fn code(op: string) (r: i64) {
    match op {
        "add" => 1,
        "sub" => 2,
        _ => 0
    }
}

fn main() (r: i64) {
    for n in -1..=2 {
        match n {
            -1 => println("minus one"),
            0 => println("zero"),
            1 => {
                print("one ")
                println(n)
            }
            _ => println("many"),
        }
    }
    println(code("sub"))
    println(code("mul"))
    println(match_char('b'))
    mut r = 0
}

fn match_char(c: i64) (r: i64) { match c { 'a' => 1, 'b' => 2, _ => 3 } }
```

```output
minus one
zero
one 1
many
2
0
2
```

Every `match` has an arm for every value: one for each variant and all
of its values, `true` and `false`, or `_`; a match of numbers or strings
needs `_` (or a name), and `_ => {}` is the arm for the values that need
nothing. Without one the compiler names what has no arm. An arm that can
never run, because the arms before it take all its values, is an error.

### Patterns

A pattern takes a value apart, and patterns stand inside one another:
the values of a variant (`Rect(w, h)`, `Some(Rect(w, _))`), the fields of
a struct (`Point { x: 0, y }`, with `..` for the fields it leaves out), a
range of numbers or characters (`'0'..='9'`, `0..10`), alternatives
(`'a' | 'e'`), a literal, `_`, and a name with a small letter, which
takes the value. An arm may have a guard, `if COND`, after its pattern.
`if let` runs a block when a value fits a pattern, `while let` loops as
long as it does, and `let PATTERN = VALUE else { ... }` takes a value
apart or leaves (the `else` ends with `return`, `break` or `continue`):

```alang
enum Shape { Rect(i64, i64), Circle(i64), Dot }
struct Point { x: i64, y: i64 }

fn name(s: Shape) (r: string) {
    mut r = match s {
        Rect(w, h) if w == h => "square",
        Rect(_, _) => "rectangle",
        Circle(0) | Dot => "dot",
        Circle(_) => "circle",
    }
}

fn kind(c: i64) (r: string) {
    mut r = match c {
        'a' | 'e' | 'i' | 'o' | 'u' => "vowel",
        '0'..='9' => "digit",
        n if n < 0 => "negative",
        _ => "other",
    }
}

fn area(o: Option<Shape>) (r: i64) {
    let Some(Rect(w, h)) = o else { return 0 }
    mut r = w * h
}

fn main() (r: i64) {
    println(name(Rect(2, 2)))
    println(name(Rect(2, 5)))
    println(name(Dot))
    println(kind('7'))
    println(area(Some(Rect(3, 4))))
    println(area(Some(Dot)))
    let p = Point { x: 0, y: 7 }
    match p {
        Point { x: 0, y } => println(y),
        Point { x, .. } => println(x),
    }
    let Point { x, y } = p
    if let Circle(rad) = Circle(x + y) { println(rad) }
    mut r = 0
}
```

```output
square
rectangle
dot
digit
12
0
7
7
```

The names of a pattern are new variables of the arm (or, for `let ...
else`, of the rest of the block), so they cannot be the names of
variables around it. A name with a capital letter that is no variant is
an error, not a name that takes the value.

A value of an enum takes as many words as the variant with the largest
value, plus one: `Circle(i64)` and `Square(i64)` make a `Shape` two words.
`let s: Shape` and the elements of `make([Shape], n)` are the first variant
with 0 in it. An enum cannot hold itself; a variant holds its address
(`Cons(*List)`) or that of a struct that holds it.

### Generic structs and enums

A struct or an enum with type parameters is a declaration of many:
`Pair<i64, f64>` is a struct whose field `b` is an `f64`, `Option<string>`
an enum whose `Some` holds a `string`. The compiler makes one copy of the
declaration for each list of types, as for a generic function.
`Option<T>` is the enum of the prelude, which every program has
([Errors](#errors)): `enum Option<T> { Some(T), None }`.

```alang
struct Pair<A, B> { a: A, b: B }
struct Node<T> { v: T, next: *Node<T> }

fn swap<A, B>(p: Pair<A, B>) (r: Pair<B, A>) {
    Pair { a: p.b, b: p.a }
}

fn get_or<T>(o: Option<T>, d: T) (r: T) {
    match o {
        Some(v) => v,
        None => d,
    }
}

fn push<T>(head: *Node<T>, v: T) (r: *Node<T>) {
    let n: *Node<T> = make(Node<T>)
    mut n.v = v
    mut n.next = head
    mut r = n
}

fn main() (r: i64) {
    let p = Pair { a: 1, b: 2.5 }
    println(swap(p).a)
    let o = Some("x")
    let none: Option<string> = None
    println(get_or(o, "-"))
    println(get_or(none, "-"))
    let list: *Node<i64> = 0
    mut list = push(push(list, 2), 1)
    println(list.next.v)
    mut r = 0
}
```

```output
2.5
x
-
2
```

- A value takes its types from the place it goes to when that names
  them (`let none: Option<string> = None`, a parameter, a field, a
  `return`, the function's result), else from its parts: `Pair { a: 1,
  b: 2.5 }` is a `Pair<i64, f64>`, `Some("x")` an `Option<string>`.
- The fields and variants of a copy have its types, so a value of another
  type is an error, and two copies are two types: a `Pair<i64, f64>` is no
  `Pair<i64, i64>`.
- `NAME<...>` is a type anywhere: `[Pair<i64, f64>]`, `*Node<T>`,
  `chan<Option<i64>>`, `Option<Option<i64>>` (`>>` closes two).
- The name without types, `Pair` or `Result`, is the declaration as it was
  before generic types: each type parameter is one word that is not
  checked, and a value whose types neither its place nor its parts give,
  `let o = None`, is one of it. A copy goes where it is wanted, and back,
  when the two have as many words.

## Methods

`impl T { ... }` gives a struct or an enum its functions. A function of
the block whose first parameter is `self` is a method, called as
`x.f(a)`; every function of the block is called as `T::f(a)`. Each call
goes to one function that the compiler knows: there are no traits and no
dynamic dispatch.

```alang
struct Point { x: i64, y: i64 }

impl Point {
    fn origin() (r: Point) { Point { x: 0, y: 0 } }
    fn len2(self) (r: i64) { self.x * self.x + self.y * self.y }
    fn move_by(self: *Point, dx: i64, dy: i64) {
        mut self.x = self.x + dx
        mut self.y = self.y + dy
    }
    fn plus(self, o: Self) (r: Self) { Self { x: self.x + o.x, y: self.y + o.y } }
}

enum Shape { Circle(i64), Square(i64) }

impl Shape {
    fn area(self) (r: i64) {
        match self {
            Circle(d) => 3 * d * d,
            Square(s) => s * s,
        }
    }
}

struct Stack<T> { items: [T], n: i64 }

impl<T> Stack<T> {
    fn new() (r: *Stack<T>) { make(Stack<T>) }
    fn push(self: *Self, x: T) {
        if self.n == self.items.len {
            let ys = make([T], self.n * 2 + 4)
            for i in 0..self.n { mut ys[i] = self.items[i] }
            if self.n > 0 { free(self.items) }
            mut self.items = ys
        }
        mut self.items[self.n] = x
        mut self.n = self.n + 1
    }
    fn top(self: *Self) (r: Option<T>) {
        if self.n == 0 { return None }
        mut r = Some(self.items[self.n - 1])
    }
}

fn main() (r: i64) {
    let p = Point { x: 3, y: 4 }
    println(p.len2())
    let q = make(Point)                   // an address: move_by changes *q
    q.move_by(1, 2)
    println(Point::origin().plus(*q).y)
    println(Circle(2).area() + Square(3).area())
    let s: *Stack<string> = Stack::new()  // the type from the place
    s.push("a")
    s.push("b")
    println(s.top().unwrap_or("none"))
    mut r = 0
}
```

```output
25
2
21
b
```

- `self` alone is a copy of the value. A method that changes it takes its
  [address](#addresses): `self: *Point`, or `self: *Self`. `Self` is the
  type of the block, also in `Self { ... }` and `Self::f()`.
- `x.f()` gives `x` to `self` as the method wants it: a value, its
  address when `x` is a field or an element behind an address
  (`h.acc.add(5)`, `ps[1].move_by(5, 5)`), or the value at `x` when `x` is
  an address and `self` a value. A variable has no address, so a method
  with `self: *T` is called on what `make(T)` gave, not on `let p = T {
  ... }`.
- `impl<T> Stack<T>` names the type with the block's type parameters in
  their order, and each function of it is generic in them: `s.push("a")`
  calls `Stack.push<string>`. A function of the block may have type
  parameters of its own after them (`fn map<U>(self: *Self, f: fn(T)
  (U)) (r: *Stack<U>)`). `Stack::new()` takes `T` from the place of its
  result, as any generic function does.
- `Option` and `Result` have methods in the prelude: `o.unwrap_or(d)`,
  `o.ok_or(e)`, `o.is_some()`, `o.is_none()`, `x.map_err(f)`,
  `x.is_ok()`, `x.is_err()`.
- Two types may each have a `len`: the functions are `Point.len` and
  `Stack.len` in the program (and in a report of a crash). `T::f` without
  a call is the function as a value. The libraries of lists, maps and sets
  are methods ([libraries](libraries.md#lists-maps-and-sets)); the older
  libraries are functions with a prefix (`buf_str(b, s)`).

<!-- check: error -->
```alang
struct Counter { n: i64 }

impl Counter {
    fn inc(self: *Counter) { mut self.n = self.n + 1 }
}

fn main() (r: i64) {
    let c = Counter { n: 0 }
    c.inc()
    mut r = 0
}
```

```output
error: line 9: Counter.inc takes self as an address, and this Counter is a value with no address
```

## Addresses

`*T` is the address of a `T` in memory. `make(T)` makes one, all 0, and
`free(p)` gives it back. Lists, trees and everything that several places
change is built with them:

```alang
struct Node { key: i64, left: *Node, right: *Node }

fn insert(t: *Node, key: i64) (r: *Node) {
    if t == 0 {
        let n = make(Node)
        mut n.key = key                 // a field through the address
        return n
    }
    if key < t.key {
        mut t.left = insert(t.left, key)
    } else {
        mut t.right = insert(t.right, key)
    }
    mut r = t
}

fn show(t: *Node) {
    if t != 0 {
        show(t.left)
        println(t.key)
        show(t.right)
        free(t)                         // t is not used behind this
    }
}

fn double(x: *i64) { mut *x *= 2 }

struct Account { owner: string, cents: i64 }

fn main() (r: i64) {
    let root: *Node = 0                 // the address of nothing
    for k in view([i64], keys(), 5) { mut root = insert(root, k) }
    println(root.left.key)
    show(root)

    let as = make([Account], 2)
    mut as[1] = Account { owner: "Ada", cents: 250 }
    let a = &as[1]                      // the address of an element
    double(&a.cents)                    // and of a field
    println(as[1].cents)
    let copy = *a                       // the whole struct
    mut *a = Account { owner: "Bob" }
    println(copy.owner)
    println(as[1].owner)
    mut r = 0
}

fn keys() (p: i64) {
    let a = make([i64], 5)
    mut a[0] = 50
    mut a[1] = 20
    mut a[2] = 70
    mut a[3] = 10
    mut a[4] = 60
    mut p = a.ptr
}
```

```output
20
10
20
50
60
70
500
Ada
Bob
```

- `&` takes the address of something in memory: `&p.x` behind an address,
  `&s[i]` of a slice. A variable has none, so `&x` is an error; make the
  value with `make(T)` when others should change it.
- `p[i]` is the `T` that lies `i` elements behind `p`. Nothing checks it;
  a slice checks its index.
- 0 is the address of nothing. A read or write there ends the program with
  a segmentation fault (status 139), and the place and the calls on the
  standard error ([crashes](debugging.md#crashes)).
- Nothing checks that an address is still good: do not use `p` after
  `free(p)`, do not free it twice, and free only what `make(T)` gave. What
  you do not free stays until the program ends, which is fine for a short
  program.
- `free(0)` does nothing. `free(xs)` gives back a slice that
  `make([T], n)` gave, whole (not a part `xs[a..b]`, not a `view`).
- A `*` or `&` at the start of a line begins a new statement, as `-`, `(`
  and `[` do. Leave an operator at the end of the line when an expression
  goes on in the next.

`make(T)`, `make([T], n)` and every string the program joins
take their memory from one heap with lists of free pieces, in any thread:
up to 32768 bytes a piece costs about as much as a few function calls,
not a system call, and what is freed is used again. Larger memory is
whole pages from the kernel.

### Regions

`region { ... }` gives back everything that was made in it at its end,
at once. In the block, `make(T)`, `make([T], n)` and the strings that
`str_cat` and `str_of_int` (and `str_of_u64`, `str_of_f64`,
`str_of_f32`) make come from an arena of the block, and no `free` is
needed. It ends at its `}`, and also when `return`, `break` or `continue`
leaves it. This is the way to handle one item at a time:

```alang
struct Word { text: string, next: *Word }

fn main() (r: i64) {
    let total: i64 = 0
    for line in 0..100000 {
        region {
            let head: *Word = 0
            for i in 0..5 {
                let w = make(Word)
                mut w.text = str_cat("w", str_of_int(line * 5 + i))
                mut w.next = head
                mut head = w
            }
            while head != 0 {
                mut total = total + str_len(head.text)
                mut head = head.next
            }
        }                               // the words and the strings go here
    }
    println(total)
    mut r = 0
}
```

```output
3388890
```

The 500,000 words and their strings take a few kilobytes at any time,
not tens of megabytes; and a region is faster than a `make` and a `free`
for each (in a test of 10 million small structs, 4.7 times).

The compiler sees to it that nothing that may lie in the arena outlives
the block. A string, a slice, an address, a channel, a function value or
a struct with one of them, made in the region or read from one of its
variables, cannot go into a variable from before the block, be returned
or yielded, go into a channel or to another coroutine or thread, or be
given to `free`. It may go into memory that a `make` of the same region
gave (a field of `w` above), but not into a slice or struct from before
the block. Numbers and `bool` leave freely, so the block hands out what it
found as numbers (a count, a total, an index), or copies text into a
buffer that was made before it (`lib/buf.al`). A call that is given a
value of the region may give it back, so its result counts as one too.

<!-- check: error -->
```alang
fn main() (r: i64) {
    let last = ""
    for i in 0..3 {
        region {
            let name = str_cat("item ", str_of_int(i))
            println(name)
            mut last = name
        }
    }
    mut r = 0
}
```

```output
error: line 7: this value may be memory of the region around it, which goes back at the end of the region, so it cannot go into a variable from outside the region
```

What a function called from the block makes comes from the heap, as
outside: only the code written in the block takes the arena, unless the
block gives a function the arena itself. `region_arena()` is the arena
of the innermost region around it, which `Vec::new_in`, `Map::new_in` and
`Set::new_in` take ([libraries](libraries.md#lists-maps-and-sets)): the
list or map that they make lives in the region, and the compiler keeps it there as it
keeps what `make` gave. Regions may be nested; each gives back its own. The check does not follow an address
that went through an `i64`, or what a function keeps of an address that
it was given: as with `free`, that is yours to get right.

## Memory

A program takes memory with `make(T)` and `make([T], n)`, gives it back
with `free`, or lets a `region { }` give it back; slices check their
indexes. Below the types, memory is bytes at addresses, and an address is
an `i64`. An `i64` goes into a `*T` and into a `string`; `i64(p)` is the
number. These builtins work on raw memory; they are for the libraries
and for code that needs the machine itself, and a program does not call
them ([builtins](builtins.md#for-programs)):

| Builtin | |
|---|---|
| `__malloc(n)` | `n` new bytes, all 0 (from the heap; more than 32768 from the kernel) |
| `__release(p, n)` | give the `n` bytes at `p` from `__malloc` back, with the same `n` |
| `__os_alloc(n)`, `__os_release(p, n)` | whole pages from the kernel and back (for `__os_mprotect`) |
| `__heap_alloc(n)`, `__heap_free(p, n)` | what `make(T)` and `free(p)` call |
| `__mem_load(p)`, `__mem_store(p, v)` | 8 bytes |
| `__byte_load(p, i)`, `__byte_store(p, i, v)` | the byte at `p + i` |
| `__mem_load_f32(p)`, `__mem_store_f32(p, x)`, `__mem_load_bf16(p)` | floats of 4 and 2 bytes |
| `__alloca(n)` | `n` bytes in the frame of the function (not in a coroutine) |

Other widths are read through a slice over the memory, `view([u32], p,
n)` ([Slices](#slices)). In a library, an array is memory and an index:

```alang
fn main() (r: i64) {
    let n: i64 = 10
    let a: i64 = __malloc(n * 8)
    for i in 0..n {
        __mem_store(a + i * 8, i * i)
    }
    mut a[3] = 1000                 // a[i] is the word at a + i * 8
    let sum: i64 = 0
    for i in 0..n { mut sum = sum + a[i] }
    println(sum)
    let bytes: i64 = __malloc(4)
    __byte_store(bytes, 0, 'h')
    __byte_store(bytes, 1, 'i')
    let text: string = bytes        // the address of a text is a string
    println(text)
    let e: i64 = __release(a, n * 8)
    mut r = 0
}
```

```output
1276
hi
```

`__malloc` gives a piece of the heap up to 32768 bytes and whole pages of
the kernel above that; `__release` needs the same number of bytes, or the
piece goes to the list of another size. `a[i]` is checked by nothing; a
wrong address ends the program with a segmentation fault (exit status
139).

## Slices

A slice `[T]` is two words: the address of its first element and its
length. The elements are numbers (`i8` to `u64`, `f32`, `f64`, `bf16`),
strings, structs, slices or addresses. Numbers are read and written with
their size: a store keeps the low bytes, a read of `i8`, `i16`, `i32`
extends the sign. Everything else takes 8 bytes for each word.

```alang
fn total(xs: [i64]) (r: i64) {
    for x in xs { mut r = r + x }
}

fn tail(xs: [i64]) (r: [i64]) { xs[1..] }

fn main() (r: i64) {
    let xs: [i64] = make([i64], 5)        // new memory, all 0
    for i in 0..xs.len { mut xs[i] = i * 10 }
    println(total(xs))
    println(total([1, 2, 3]))             // a slice of these values
    for w in ["one", "two"] { println(w) }
    println(total(xs[1..3]))              // elements 1 and 2, no copy
    println(tail(xs).len)
    let bytes: [u8] = make([u8], 4)
    mut bytes[0] = 300                    // 300 & 0xFF
    println(bytes[0])
    let signed: [i8] = view([i8], bytes.ptr, 4)
    mut signed[1] = 200
    println(signed[1])
    let text: string = "hello"
    let t: [u8] = view([u8], text, str_len(text))
    println(t[1])
    mut r = 0
}
```

```output
100
6
one
two
30
4
44
-56
101
```

- `make([T], n)` takes new memory, all 0, which `free(xs)` gives back.
  Memory from `__malloc` is looked at with `view([T], p, n)` and given
  back with `__release(p, bytes)`, with the bytes it was asked for.
- `[a, b, c]` is a new slice of these values (also given back with
  `free`). Its elements have the type of the first, an `i64` for a whole
  number and an `f64` for a float written as such, or the element type
  of the slice that is wanted: `let b: [u8] = [1, 2, 250]`, a parameter
  `[u8]`. `[]` is an error: an empty slice is `make([T], 0)`.
- `view([T], p, n)` looks at memory the program has: from `__malloc`, a
  string, a mapped file, another slice's `.ptr`. A slice owns nothing.
- `s.len` and `s.ptr` are its two words, `s[a..b]`, `s[a..]`, `s[..b]`
  parts that share the memory.
- Where one word is wanted (`println(s)`, arithmetic, a builtin) a slice
  is an error; pass `s.ptr` and `s.len`.
- Slices cannot be compared.

Every index and part is checked. A failed check prints the place and stops
the program with exit status 101:

<!-- check: run exit=101 file=demo.al -->
```alang
fn main() (r: i64) {
    let xs: [i64] = make([i64], 5)
    println(xs[7])
    mut r = 0
}
```

```output
demo.al:3: index 7 out of range for length 5
```

`make([T], n)` is checked too: `n` must be 0 or more, its elements may
take at most 2^48 bytes, and there must be memory for them. Without the
check a length that comes from outside (a size in a file, a number in a
request) could give a slice longer than its memory, whose `xs[i]` writes
anywhere:

<!-- check: run exit=101 file=demo.al -->
```alang
fn main() (r: i64) {
    let n: i64 = 0 - 3
    let xs: [i64] = make([i64], n)
    println(xs.len)
    mut r = 0
}
```

```output
demo.al:3: no memory for -3 elements of 8 bytes
```

`parser --no-bounds-check` leaves the checks out.

## Globals

A global is declared at the top level with a type and a constant value.
Functions read it by name and change it with `mut`.

```alang
let g_count: i64 = 0
let g_rate: f64 = 2.5
let g_name: string = "first"    // set before main runs
let g_data: [u8]                // a slice global starts empty

fn bump() (r: i64) {
    mut g_count = g_count + 1
    mut r = g_count
}

fn main() (r: i64) {
    let a: i64 = bump()
    mut a = bump()
    println(g_count)
    println(g_name)
    mut g_name = "set in main"
    println(g_name)
    mut g_data = make([u8], 16)
    println(g_data.len)
    mut r = 0
}
```

```output
2
first
set in main
16
```

The value of a global must be a constant: a number, a float literal, a
string literal, 0, or a `const` declared above it. A string literal is set
when the program starts, before the first line of `main`. Globals are not
safe to change from several threads at once (use `atomic_add` and the
other `atomic_*`).

## Constants

`const NAME = VALUE` at the top of a file gives a value a name. A
constant is no variable: it takes no memory and cannot be changed, and
where the name stands the program has the value itself, as if the literal
were written there. Give every number that means something a name (a
limit, a size, a code of a protocol), so that the program says what the
number is.

```alang
const MAX_USERS = 64
const BUFFER = MAX_USERS * 1024         // worked out by the compiler
const NEWLINE = '\n'
const VERBOSE = false
const GREETING = "hello"
const HALF = 0.5
const PORT: u16 = 8080                  // a value of the type u16

const HTTP_OK = 200
const HTTP_NOT_FOUND = 404

let g_room: i64 = MAX_USERS - 1         // in the value of a global

fn reason(status: i64) (r: string) {
    match status {
        HTTP_OK => { mut r = "OK" }
        HTTP_NOT_FOUND => { mut r = "Not Found" }
        _ => { mut r = "?" }
    }
}

fn main() (r: i64) {
    let seats: u8 = MAX_USERS           // fits, as 64 does
    println(seats)
    println(BUFFER)
    println(g_room)
    println(GREETING)
    println(HALF + 1.0)
    let p: u16 = PORT
    println(p)
    if !VERBOSE { println(reason(HTTP_NOT_FOUND)) }
    println(LAST)                       // declared below: fine in a function
    mut r = 0
}

const LAST = MAX_USERS + 1
```

```output
64
65536
63
hello
1.5
8080
Not Found
65
```

- The value is a whole number or a character, `true` or `false`, a float
  literal, a string literal, or an expression of whole numbers and of the
  constants declared above it (`+ - * / % & | ^ << >>`, comparisons,
  `&&`, `||`, `-`, `!`). A call, a global or arithmetic on floats is an
  error.
- With a type (`const PORT: u16 = 8080`) the value must fit, and the name
  is a value of that type, as `u16(8080)` is. Without one it fits
  wherever the literal fits.
- The name means the constant in the whole program, also across
  `import`. A variable, a parameter, a function or a global of the same
  name is an error, and so is `mut NAME = ...`. By convention constants
  are written in capitals.
- `const` stands at the top of a file only, not in a function.

## Closures

A closure is a function without a name: `|x| x * 2`, `|a: i64, b: i64|
a + b`, `|| 42`, or with a block and a result, `|x: i64| (r: i64) { ... }`.
It is a value that can be stored, passed and returned, and it is called by
the name of its variable. A function's name is a value as well. The type
of a function value is written `fn(PARAMETERS) (RESULT)`: `fn(i64) (i64)`
takes a whole number and gives one, `fn(f64, f64) (f64)` two floats,
`fn(string)` gives nothing. A parameter, a result, a variable or a field
of such a type holds any function or closure that takes and gives those
types, and a call through it is checked and converted like a call of a
function.

A closure **copies** the variables of the function around it when it is
made (like a `move` closure in Rust). Later changes on either side do not
reach the other, and the copy stays from call to call.

```alang
fn make_counter() (r: fn(i64) (i64)) {
    let count: i64 = 0
    mut r = |x: i64| (r: i64) {
        mut count = count + x
        mut r = count
    }
}

fn apply(f: fn(i64) (i64), v: i64) (r: i64) { mut r = f(v) }

fn twice(x: i64) (r: i64) { mut r = x * 2 }

fn main() (r: i64) {
    let c = make_counter()
    println(c(10) + c(20) + c(12))        // 10 + 30 + 42
    let k = 3
    let add_k = |x: i64| x + k
    mut k = 100                           // add_k keeps 3
    println(apply(add_k, 1))
    println(apply(twice, 21))             // a function as a value
    let scale: fn(f64) (f64) = |x: f64| x * 1.5
    println(scale(3.0))
    let half = |x: f64| x / 2.0
    println(half(9))
    mut r = 0
}
```

```output
82
4
42
4.5
4.5
```

A function of another type is an error where a function type is wanted
(`expected fn(f64) (f64), and this is fn(i64) (i64)`), and so is a call
through a variable that is a number (`this is a variable of the type i64,
not a function`).

Limits:

- A function value still goes into an `i64` (some libraries take their
  callbacks so, and call them with `__call_fn`); calls through an `i64`
  are not checked, so give your own parameters a function type.
- A closure cannot use the variable it is being stored in (no recursion
  through itself).
- A closure that copied variables takes a few bytes that are never given
  back, and it cannot be a coroutine for `coro_new`.

## Imports

`import "path"` puts the text of another file in its place. The path is
looked for next to the file that imports, then in the folder the compiler
runs in, then in `$ALANG_HOME`, the alang repository: `import "util.al"`
in `src/main.al` is `src/util.al`, and `import "lib/json.al"` finds the
library wherever the program is, once `~/.alang/env.sh` has set
`ALANG_HOME` ([build and run](build-and-run.md#a-project-of-your-own)). A
file is read once, also when two paths name it, so libraries import what
they need. There are no namespaces: every library puts a prefix on its
names (`json_`, `net_`, `http_`).

```alang
import "lib/json.al"

fn main() (r: i64) {
    let text: string = "{\"name\": \"alang\", \"tags\": [1, 2, 3]}"
    let s: [u8] = view([u8], text, str_len(text))
    let tape: [i64] = make([i64], json_tape_words(s.len))
    let n: i64 = json_parse(s, tape)
    let tags: i64 = json_member(s, tape, 0, "tags")
    println(n)
    println(json_count(tape, tags))
    println(json_int(s, tape, json_item(tape, tags, 2)))
    mut r = 0
}
```

```output
8
3
3
```

`use "path"` is the same as `import`. `pub` in front of a declaration and
`package "name"` are read and do nothing.

## Routes

A `route` is a function of one value that calls the first handler whose
condition holds (0 when none does):

```alang
route Classify {
    p if p < 10 => low,
    p if p == 80 => web,
    _ => other
}

fn low(p: i64) (r: i64) { mut r = 1 }
fn web(p: i64) (r: i64) { mut r = 2 }
fn other(p: i64) (r: i64) { mut r = 3 }

fn main() (r: i64) {
    println(Classify(3) * 100 + Classify(80) * 10 + Classify(50))
    mut r = 0
}
```

```output
123
```

## Errors

There are no exceptions. A function that can fail gives a Result, and
`?` passes an error on: `f(x)?` is the value that `Ok` holds, and when
`f(x)` is `Err` the function returns that `Err` at once. Every program
has the enums `Result` and `Option` and a few functions on them without
an import: they are the prelude.

```alang
fn parse_number(s: string) (r: Result<i64, string>) {
    if str_len(s) == 0 { return Err("empty") }
    let v = 0
    for i in 0..str_len(s) {
        let c = str_at(s, i)
        if c < '0' || c > '9' { return Err(str_cat("not a number: ", s)) }
        mut v = v * 10 + c - '0'
    }
    Ok(v)
}

fn area(w: string, h: string) (r: Result<i64, string>) {
    let a = parse_number(w)?
    Ok(a * parse_number(h)?)
}

fn ratio(w: string, h: string) (r: Result<f64, string>) {
    Ok(f64(parse_number(w)?) / f64(parse_number(h)?))
}

fn show(res: Result<i64, string>) {
    match res {
        Ok(v) => println(v),
        Err(e) => println(e),
    }
}

fn main() (r: i64) {
    show(area("3", "5"))
    show(area("3", "x5"))
    show(area("3", ""))
    match ratio("3", "4") {
        Ok(x) => println(x),
        Err(e) => println(e),
    }
    mut r = 0
}
```

```output
15
not a number: x5
empty
0.75
```

The prelude has these, and every program shares them with every library:

```
enum Option<T> { Some(T), None }        // a value that may be missing
enum Result<T, E> { Ok(T), Err(E) }     // what a step made, or what went wrong

unwrap_or(o, d)       // what the Option o holds, or d when it is None
ok_or(o, e)           // the Option o as a Result: Ok(v), or Err(e) for None
map_err(x, f)         // the Result x with f applied to what its Err holds
is_some(o), is_none(o), is_ok(x), is_err(x)    // a bool
```

- `Result<i64, string>` is a copy for those types
  ([Generic structs and enums](#generic-structs-and-enums)): `Ok` holds an
  `i64`, so `parse_number(w)?` is one. A `?` passes the `Err` on to a
  function whose result is another copy whose `Err` holds the same type,
  as `ratio` does.
- On an `Option`, `o?` is what `Some` holds, and the function returns
  `None` when `o` is `None`; its result is an Option of any type.
  `ok_or(o, e)?` gives an `Err` in a function whose result is a Result.
  The example below finds a place with an Option.
- A program declares no `Result`, `Option`, `Ok`, `Err`, `Some` or `None`
  of its own: those are the prelude's, and the compiler says so at the
  line of the declaration. A program written before the prelude that had
  `enum Result { Ok(Config), Err(string) }` leaves it out and writes
  `Result<Config, string>`. A function of the program with the name of
  one of the prelude (`unwrap_or`) comes first.
- `Ok` holds a value: a step that makes nothing gives a
  `Result<bool, string>` with `Ok(true)`, and `check(x)?` as a statement
  drops the value.
- The name without types, `(r: Result)`, is the declaration as it was
  before: `Ok` and `Err` hold one word that is not checked, so give the
  value of `e?` its type where it goes, `let n: i64 = parse(s)?`.
- `?` stands behind any expression that is a Result or an Option: a
  call, a variable, `parse(s)?.width`, `read(p)?[0]`, an argument
  `f(a, g(b)?)`, also in a generic function on a `Result<T, string>`.
- The function around the `?` returns the `Err` (or `None`), so its one
  result is a Result (an Option). In `main`, a coroutine, a kernel fn, or a function
  with no result or with several, `?` is an error: take the value apart
  with `match` there, as `show` does above.
- In a `region`, the region gives its memory back before the function
  returns, and an `Err` made of the region's memory cannot leave it.
- A Result that nothing looks at is an error, since its `Err` would be
  lost: a call `parse(s)` as a statement says `nothing looks at the Result
  of this call`. Take it apart with `?` or `match`, or drop it on purpose
  with `let _ = parse(s)`. A call at the end of a function that gives a
  Result is its result.

```alang
fn index_of(s: string, c: i64) (r: Option<i64>) {
    for i in 0..str_len(s) {
        if str_at(s, i) == c { return Some(i) }
    }
    None
}

// The part of "key=value" after the =, if it has one.
fn value_of(s: string) (r: Option<i64>) {
    let i = index_of(s, '=')?
    Some(str_len(s) - i - 1)
}

fn main() (r: i64) {
    println(unwrap_or(value_of("port=8080"), -1))
    println(unwrap_or(value_of("port"), -1))
    println(is_some(index_of("a=b", '=')))
    mut r = 0
}
```

```output
4
-1
true
```

The libraries give a negative number for a failure (the system calls give
`-errno`: `-2` for a file that is not there), 0 or more for success, and
the programs check those by hand:

<!-- check: run exit=1 -->
```alang
import "lib/os.al"

fn read_file(path: string, buf: [u8]) (r: i64) {
    let fd: i64 = os_open(path)
    mut r = fd
    if fd >= 0 {
        mut r = os_read(fd, buf)
        os_close(fd)
    }
}

fn main() (r: i64) {
    let buf = make([u8], 4096)
    let n: i64 = read_file("no/such/file", buf)
    if n < 0 {
        print("error ")
        println(n)
        mut r = 1
        return
    }
    mut r = 0
}
```

```output
error -2
```

The program ends with status 1. To stop at
once from anywhere, call `os_exit(status)` of `lib/os.al`.

## Contracts

A contract says what holds at a place: `requires` what a function needs
when it starts, `ensures` what it gives when it returns, `invariant` what
a `while` keeps, `assert(E)` what holds at one statement. The program
checks them when it runs.

```alang
// The remainder of x modulo 3329, without a division.
fn reduce(x: i64) (r: i64)
    requires 0 <= x && x < 23419515
    ensures 0 <= r && r < 3329 && r == x % 3329
{
    let t: i64 = x - ((x * 5039) >> 24) * 3329
    assert(0 <= t && t < 2 * 3329)
    mut r = t - 3329
    mut r = r + ((r >> 63) & 3329)
}

fn bump(mut n: i64) (r: i64)
    ensures r == old(n) + 1
{
    mut n = n + 1
    return n
}

fn sum_to(n: i64) (s: i64)
    requires n >= 0
    ensures s == n * (n - 1) / 2
{
    let i: i64 = 0
    while i < n
        invariant 0 <= i && i <= n
        invariant s == i * (i - 1) / 2
    {
        mut s = s + i
        mut i = i + 1
    }
}

fn main() (r: i64) {
    println(reduce(12345678))
    println(bump(41))
    println(sum_to(10))
    mut r = 0
}
```

```output
1746
42
45
```

A contract that does not hold ends the program with the file and the line
of the contract, and status 101, as an index outside a slice does:

<!-- check: run exit=101 file=reduce.al -->
```alang
fn reduce(x: i64) (r: i64)
    requires 0 <= x && x < 23419515
{
    let t: i64 = x - ((x * 5039) >> 24) * 3329
    mut r = t - 3329
    mut r = r + ((r >> 63) & 3329)
}

fn main() (r: i64) {
    println(reduce(23419514))
    println(reduce(23419515))
    mut r = 0
}
```

```output
3328
reduce.al:2: requires does not hold
```

- `requires` and `ensures` stand between the results and the `{`, an
  `invariant` between the condition of a `while` and its `{`; there may be
  several of each. `assert(E)` is a statement.
- A `requires` sees the parameters and the globals. An `ensures` sees them
  too, and the results as the function returns them, by its end, a
  `return` or a `?`; `old(X)` is the value `X` had when the function
  started. It does not see the variables of the body.
- An `invariant` is checked before the condition each time: before the
  first turn, after each turn, at a `continue`.
- Kernel functions have contracts too. A coroutine has `requires` only,
  closures and `for` loops have none.
- `parser --no-contract-check` leaves the checks out, so a contract must
  not change anything.
- `repeatable` in the same place is no check but a word of the one who
  wrote the function: it gives the same result for the same arguments,
  whatever it reads. A node of a graph that says `memo` may call such a
  function, and the compiler does not look into it
  ([memo](concurrency.md#calls-that-are-remembered-memo)); the functions
  of `lib/store.al` that read objects say it.
- `needs(linux, "ssd")` in the same place says what the host of a node
  that calls the function must have: a system, a processor, `fuse`,
  `mlx`, or a label of the daemon
  ([hosts that fit](distributed.md#hosts-that-fit-mac-and-linux-mlx-fuse)).
- The words are names elsewhere: a program with a function or a variable
  `assert`, `old`, `requires` keeps it.

### Proving contracts

`alang-verify` proves the contracts of a program before it runs, with the
SMT solver [Z3](https://github.com/Z3Prover/z3) (`brew install z3`, `apt
install z3`): for every claim it says whether it holds in every run.

<!-- check: run file=reduce.al -->
```alang
// The remainder of x modulo 3329, without a division.
fn reduce(x: i64) (r: i64)
    requires 0 <= x && x < 23419515
    ensures 0 <= r && r < 3329
{
    let t: i64 = x - ((x * 5039) >> 24) * 3329
    assert(0 <= t && t < 2 * 3329)
    mut r = t - 3329
    mut r = r + ((r >> 63) & 3329)
}

fn sum(xs: [i64], n: i64) (s: i64)
    requires 0 <= n && n <= xs.len
{
    let i: i64 = 0
    while i < n
        invariant 0 <= i && i <= n
    {
        mut s = s + xs[i]
        mut i = i + 1
    }
}

fn main() (r: i64) {
    let xs: [i64] = [1, 2, 3]
    println(sum(xs, 3))
    println(reduce(sum(xs, 2) * 1000))
    mut r = 0
}
```

```output
6
3000
```

```text
$ alang-verify reduce.al
reduce.al:7: assert: proved
reduce.al:4: ensures (at the end): proved
reduce.al:17: invariant before the first turn: proved
reduce.al:19: index inside the slice: proved
reduce.al:17: invariant after a turn: proved
reduce.al:26: requires of sum (line 13): proved
reduce.al:27: requires of sum (line 13): proved
reduce.al:27: requires of reduce (line 3): does not hold
7 of 8 claims proved
```

- The claims are the contracts, the `requires` of every call of a
  function that has one, every index of a slice and every divisor, in a
  function with a contract; in the others only the `requires` of their
  calls. Each holds for every value that the `requires` allow, also those
  that no test tries.
- A call is its contracts: `sum` says nothing about its result, so the
  prover cannot tell that `sum(xs, 2) * 1000` is small enough for
  `reduce`. An `ensures s >= 0 && s < 23419` on `sum` (with an invariant
  that bounds `s`) would let it. `does not hold` comes with values of the
  parameters for which the claim is false, when the function has any.
- Numbers are 64 bits that wrap, as the program computes them, so a proof
  holds for the numbers the program really has. A loop needs an
  `invariant` that says what its body keeps; floats, strings, structs and
  globals are not known, so a claim on them says `(on values it does not
  follow)` and is `not proved` rather than `does not hold`. `SYNTAX.md`,
  "Proofs", has the whole list.
- Each copy of a generic function has its own claims, named by the copy:
  `ensures (at the end), in max<i64>: proved`, and `in max<f64> (on
  values it does not follow): not proved`, whose check stays in that copy
  only. The check of secrets takes each copy as a function of its own
  too.
- `decreases E` after the condition of a `while` (or with the
  `requires` of a function that calls itself) says that the loop ends: `E`
  is a whole number that is at least 0 in each turn and gets smaller after
  it. The program checks it when it runs (`decreases does not hold`), the
  prover proves it, here for a loop that the `requires` alone could not
  bound:

  ```text
  while y != 0
      invariant x >= 0 && y >= 0
      decreases y
  {
      let t: i64 = x % y
      mut x = y
      mut y = t
  }
  ```

  ```text
  gcd.al:9: decreases (at least 0 in a turn): proved
  gcd.al:9: decreases (smaller after a turn): proved
  ```

  (with Z3 5.5; an older Z3, as the one of Ubuntu, may not prove that
  `x % y` is below `y`, and says `not proved`)
- A claim that the solver does not answer in 10 s is `not proved`
  (`--timeout=S` gives it more): products of two unknown numbers, such as
  `r == x % 3329` or `n * (n - 1) / 2`, are hard for it.
- `parser --verify reduce.al reduce.dfasm` (or `alang-verify reduce.al
  reduce.dfasm`) builds the program with the proofs: the compiler runs
  Z3 itself, and a claim that does not hold is a compile error (here the call
  of `reduce`), one not proved a warning that keeps its check (an error
  with `--strict`), and every claim that is proved loses its check, so
  the program does not compute it when it runs. Without such a build the
  program checks its contracts when it runs.

### Secrets and time

A function that handles a key says so with `secret`, and the compiler
checks that the time the program takes does not depend on the key, so that
who measures it learns nothing (`SYNTAX.md`, "Secrets and time"): no `if`,
loop or `match` on a secret, no `&&` or `||` that it decides, no index or
address from one, no `/` or `%` of one. A compare that stops at the first
difference is the classic leak:

<!-- check: error -->
```alang
fn same(p: [u8], key: [u8]) (r: i64) secret key {
    mut r = 1
    for i in 0..p.len {
        if p[i] != key[i] {         // the loop learns where they differ
            mut r = 0
        }
    }
}

fn main() (r: i64) {
    let key: [u8] = make([u8], 3)
    let p: [u8] = make([u8], 3)
    mut key[0] = 7
    println(same(p, key))
    mut r = 0
}
```

```output
error: line 4: an if on a secret, in same
  same says secret key
```

Every byte is compared instead, and `public(E)` says what may be known:
here the answer, which the other side learns anyway.

<!-- check: run -->
```alang
fn same(p: [u8], key: [u8]) (r: i64) secret key {
    let d: i64 = 0
    for i in 0..p.len {
        mut d = d | (p[i] ^ key[i])
    }
    // whether it was the key may be known: it is the answer
    mut r = 0
    if public(d == 0) {
        mut r = 1
    }
}

fn main() (r: i64) {
    let key: [u8] = make([u8], 3)
    let p: [u8] = make([u8], 3)
    mut key[0] = 7
    println(same(p, key))
    mut p[0] = 7
    println(same(p, key))
    mut r = 0
}
```

```output
0
1
```

- The compiler follows a secret through calls (a function that a secret
  reaches is checked for it, with the calls that brought it in the
  message), through memory (the bytes that hold it) and through the
  fields of structs, at compile time; a program without `secret` is not
  checked.
- `public` as an argument says that what the call reads or writes there
  is public: the output of a cipher, a public key, a result that a test
  prints.
- `lib/secure.al`, `lib/tls.al` and the libraries under them say what is
  secret, and where their protocols make a value public; a program that
  uses them gets the check of what it does with their secrets.

## What the compiler reports

Errors and warnings go to the standard error, with the line, and with the
name of the file when it is an imported one:

```text
error: line 12: unknown function: prnt
error: src/util.al: line 7: expected ) at the end of the expression, not: }
```

After an error the compiler goes on, so one run shows the errors of several
places. It then ends with status 1 and writes no file.

Everything the compiler does not know is an error. Besides wrong syntax
that is: an unknown variable or function, a wrong number of arguments (also
to builtins), an unknown `__` builtin, a name that is declared twice (a
function, a global, a struct, a field, a parameter), a word of the language
as a name, an assignment without `mut`, `mut` of a name that is no
variable, an expression whose value nothing uses, `!` of a whole number as
a condition, a slice where one word is wanted, a several-results call where
one value is wanted, a global whose value is not a constant, a field that a
struct does not have, the address of a variable, a `match` arm that can never run, `break`
outside a loop, `yield` outside a coroutine, and faults in a `graph` block.

A statement behind `return`, `break` or `continue` never runs; that is a
warning, and the program is written.

Types are checked too: a value of one type where another one goes, a
number in the source that does not fit, a float that goes into a whole
number, a number as a condition. What the program hides in an `i64` cannot
be checked: an address, or a word that `__mem_load` gives. [Pitfalls](pitfalls.md)
