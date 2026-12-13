# Syntax

## EBNF Grammar (ISO/IEC 14977)

    token =
            "true" | "false"
             | "fn" | "coro" | "return" | "break"
             | "if" | "else" | "while" | "for" | "loop" | "match" | "in"
             | "let" | "mut" | "yield" | "await" | "node" | "source" | "sink" | "graph"
             | "struct" | "enum" | "type" | "as"
             | "pub" | "mod" | "use" (* reserved for future module system *)
             | "-" | "+" | "*" | "/" | "%" | "&" | "|" | "^"
             | "," | "." | "!" | "!="
             | "<" | "<<" | "<=" | ">" | ">>" | ">=" | "=" | "==" 
             | "<-" (* channel receive *)
             | "->" | "=>" | "|>"
             | "[" | "]" | "{" | "}" | "(" | ")" | ":" | ";"
             | ".." | "..=" | "!.." | "!..="
             | string | integer | float | NEWLINE

    identifier =
            (letter | "_") (letter | digit | "_")*

    letter =
            lowercase | uppercase

    lowercase =
            "a"..."z"

    uppercase =
            "A"..."Z"

    digit =
            "0"..."9"

    (* LITERALS *)

    string =
            '"' stringitem* '"'

    stringitem =
            <ascii character except for \> | escapeseq

    escapeseq =
            "\x" [0-9a-fA-F]{2} | "\" [0-9]{1,3} | "\" <any ascii char>

    binint =
            0b ("0" | "1")*

    hexint =
            0x (digit | "a"..."f" | "A"..."F")*

    decint =
            digit*

    integer =
            hexint | decint

    float =
            digit+ "." digit* | "." digit+

    literal_list =
            literal ("," literal)*

    literal =
            string | integer | float

    (* DATA TYPES *)

    integer_type =
            "i8" | "u8" | "i16" | "u16" | "i32" | "u32" | "i64" | "u64"

    fp_type =
            "fp4" | "fp8" | "f16" | "f32" | "f64"

    string_type =
            "string"

    boolean_type =
            "bool"

    struct_name =
            identifier

    struct_type =
            "struct" struct_name

    enum_name =
            identifier

    enum_type =
            "enum" enum_name

    stream_type =
            "stream" "<" type ">"

    chan_type =
            "chan" "<" type ">"

    reference_type =
            "&" [ "mut" ] type

    type =
            integer_type | fp_type | string_type | boolean_type
            | struct_type | enum_type | stream_type | chan_type
            | reference_type

    field =
            [ "mut" ] identifier ":" type

    member =
            field [ ";" ]

    member_list =
            member ( "," member )*

    struct_def =
            struct_type "{" member_list "}"

    type_list =
            type ( "," type )*

    enum_variant =
            identifier
            | identifier "(" [ type_list ] ")"
            | identifier "{" member_list "}"

    enum_variant_list =
            enum_variant ( "," enum_variant )* [ "," ]

    enum_def =
            enum_type "{" [ enum_variant_list ] "}"

    type_alias =
            "type" identifier "=" type

    (* PRIMITIVES *)

    declaration =
            "let" [ "mut" ] identifier [ ":" type ] "=" expression

    reassign =
            "mut" identifier assign_op expression

    assign_op =
            "=" | "+=" | "-=" | "*=" | "/=" | "%="
            | "&=" | "|=" | "^=" | "<<=" | ">>="

    atom =
            literal | identifier

    primary =
            atom | "(" expression_list ")" | closure

    closure =
            "|" [ closure_param ( "," closure_param )* ] "|" closure_body
            | "||" closure_body

    closure_param =
            identifier [ ":" type ]

    closure_body =
            expression
            | [ "(" identifier ":" type ")" ] block

    (* EXPRESSIONS *)

    p_expr =
            primary
            | p_expr ( "." identifier
                      | "[" expression_list "]"
                      | "(" expression_list ")" )*

    u_expr =
            p_expr | "*" u_expr | "-" u_expr | "+" u_expr  | "!" u_expr

    cast_expr =
            u_expr ( "as" type )*

    m_expr =
            cast_expr ( ( "*" | "/" | "%" ) cast_expr )*

    a_expr =
            m_expr ( ( "+" | "-" ) m_expr )*

    shift_expr =
            a_expr ( ( "<<" | ">>" ) a_expr )*

    and_expr =
            shift_expr ( "&" shift_expr )*

    xor_expr =
            and_expr ( "^" and_expr )*

    or_expr =
            xor_expr ( "|" xor_expr )*

    comparison =
            or_expr ( ("<" | ">" | "<=" | ">=") or_expr )*

    comparison_eq =
            comparison ( ("==" | "!=") comparison )*

    and_test =
            comparison_eq ( "&&" comparison_eq )*

    or_test =
            and_test ( "||" and_test )*

    assign_expr =
            reassign | or_test

    else_block =
            "else" block
            | "else" if_expr

    if_expr =
            "if" expression block [ else_block ]

    match_arm =
            pattern [ "if" expression ] "=>" expression

    match_expr =
            "match" expression "{" match_arm ( "," match_arm )* [ "," ] "}"

    yield_expr =
            "yield" expression
            | "yield" identifier "<-" expression

    control_expr =
            if_expr
            | match_expr
            | yield_expr
            | assign_expr

    expression =
            control_expr

    expression_list =
            expression ( "," expression )*

    range =
            expression ( ".." | "..=" | "!.." | "!..=" ) expression
            | expression ".."
            | ".." expression
            | ".."

    (* PATTERNS *)

    pattern =
            literal | identifier | "_"
            | "(" pattern_list ")"
            | "[" pattern_list "]"

    pattern_list =
            [ pattern ( "," pattern )* ]

    (* STATEMENTS *)

    return_stmt =
            "return" expression
            | "return" ";"

    while_expr =
            "while" expression block

    for_expr =
            "for" pattern "in" ( range | expression ) block

    loop_expr =
            "loop" block

    statement =
            declaration
            | reassign
            | expression_list
            | return_stmt
            | while_expr
            | for_expr
            | loop_expr
            | fndef
            | crdef

    statements =
            statement*

    (* BLOCKS *)

    block =
            "{" statement* [ expression ] "}"

    suite =
            block

    graphsuite =
            "{" statement* "}"

    (* FUNCTION / COROUTINE *)

    funcarg =
            [ "mut" ] identifier ":" type

    funcargs =
            "(" [ funcarg ( "," funcarg )* ] ")"

    retval =
            "(" retval_named ( "," retval_named )* ")"
            | type

    retval_named =
            [ identifier ":" ] type

    generic_params =
            "<" identifier ( "," identifier )* ">"

    (* DIRECTIVES *)
    (* Module system deferred for initial implementation *)

    (* Top-level declaration *)

    nodedef =
            "node" identifier funcargs [ "->" retval ] suite

    graphdef =
            "graph" identifier [ funcargs ] [ "->" retval ] graphsuite

    fndef =
            "fn" identifier [ generic_params ] funcargs [ retval ] suite

    crdef =
            "coro" identifier [ generic_params ] funcargs [ retval ] suite

    top_level_decl =
            nodedef
            | graphdef
            | fndef
            | crdef

    top_level =
            top_level_decl*

    input =
            top_level EOF


## Fundamental features

- Pre-defined types
- User-defined types
- Variables

### Pre-defined types

Unsigned and signed integers:
- i8: signed 8-bit integer
- u8: unsigned 8-bit integer
- i16: signed 16-bit integer
- u16: unsigned 16-bit integer
- i32: signed 32-bit integer
- u32: unsigned 32-bit integer
- i64: signed 64-bit integer
- u64: unsigned 64-bit integer

Floating points:
- f16: 16-bit half-precision float (IEEE 754 binary16)
- f32: 32-bit floating point (IEEE 754 binary32)
- f64: 64-bit floating point (IEEE 754 binary64)
- fp4: 4-bit low-precision float (E2M1)
- fp8: 8-bit low-precision float (E4M3 / E5M2)

String:
- string: string

Boolean
- bool: boolean


### User-defined types

In addition to the pre-defined types, custom types can be defined.


### Variables

A variable is declared with `let`, optionally with `mut` for mutability.
The type of a variable is annotated following a `:`.

    let x: i32 = 0
    let mut y: i32 = 1
    mut y = 2
    mut y += 1

Bare `=` (without `let` or `mut`) is a compile error, eliminating
the `=` vs `==` bug class.


## Advanced features


## DATA FLOW PROCESSING

All the data are carried a packet.

### Multi-port coroutines (bifurcation)

Coroutines can have multiple named output ports. Use
`yield port <- value` to route data to a specific port:

    coro classifier(input: stream<Packet>) (tcp: stream<Packet>, udp: stream<Packet>, other: stream<Packet>) {
        for p in input {
            match p.protocol {
                "tcp" => yield tcp <- p,
                "udp" => yield udp <- p,
                _     => yield other <- p,
            }
        }
    }

Single-port coroutines use `yield value` (implicit port).

### Several processors

Threads, atomic memory and a parallel loop are builtins for now
(`dfvm/ASSEMBLY.md`, "Threads and atomic memory"); keywords may come
later on top of them. They work in machine code (`dfvm-as --exec`,
`--object`, `--run`).

    // sum of squares of 0 .. n-1, split over every processor
    fn part(start: i64, end: i64, out: i64) (r: i64) {
        let s: i64 = 0
        let i: i64 = start
        while i < end {
            mut s = s + i * i
            mut i = i + 1
        }
        let old = __atomic_add(out, s)
        mut r = 0
    }
    fn main() (r: i64) {
        let out = __malloc(8)
        __par_for(1000000, part, out)
        println(__atomic_load(out))
        mut r = 0
    }

`__par_for(n, f, ctx)` calls `f(start, end, ctx)` for parts of `0 .. n`
on `__par_workers()` threads (the number of processors unless
`__par_set_workers(w)` set another) and returns when all parts are done.
`f` may be a closure. `__thread_spawn(f, arg)` runs `f(arg)` on a
thread; `__atomic_load`, `__atomic_store`, `__atomic_add`,
`__atomic_cas`, `__atomic_swap` and `__fence` share memory between
threads safely, `__thread_wait(addr, v)` and `__thread_wake(addr, n)`
let a thread sleep on a word. Channels work across threads:
`__chan_close(c)` ends a stream, and `__chan_wait_recv(c)` waits for a
value (1) or the close (0):

    while __chan_wait_recv(c) == 1 {
        println(__chan_recv(c))
    }

Coroutines run on several processors when their scheduler has more
than one worker: `__sched_set_workers(q, 0)` before `__sched_run(q)`
gives it one per processor. Without it a scheduler resumes its
coroutines one after the other on one thread, as before. Each `graph`
block runs its source, its stages and its sink as three coroutines on
workers of their own, so reading, computing and writing overlap; the
values keep their order.

### Standard library operations

- `split(p)`: Split a stream into two by predicate
- `route(f, n)`: Route to N output streams by index function
- `broadcast(n)`: Duplicate data to N output streams
- `merge(...)`: Merge multiple streams into one


## References and Pointers

The language uses Rust-style references for borrowed values. Raw
pointers (C-style `*T`) are not supported (no `unsafe` mode, no FFI).

    let x: i32 = 0
    let y: &i32 = &x          // shared reference (borrow)
    let z: i32 = *y           // dereference

    let mut w: i32 = 0
    let r: &mut i32 = &mut w  // mutable reference
    mut *r = 42               // dereference and assign

Heap allocation uses `Box<T>` (owned, future implementation).

## Div/Mod operation

    let q = x / y
    let r = x % y
    let q, r = x / y
    let _, r = x / y

## List expression

    let a, b = x + y, x + z

## if-else and match expressions

    let r = if condition { true } else { false }

    let r = match x {
        0 => "zero",
        1 => "one",
        _ => "many",
    }

## Range operators

    0..10       # [0, 10)  half-open (default)
    0..=10      # [0, 10]  inclusive
    0!..10      # (0, 10)  open
    0!..=10     # (0, 10]  half-open-left
    0..         # [0, inf)
    ..10        # (-inf, 10)
    ..          # (-inf, inf)

## Precedence of operators

1. `()`, `[]`, `.`
1. `!`, unary `+` `-`
1. `as` (type cast)
1. `*`, `/`, `%`
1. `+` `-`
1. `<<` `>>`
1. `&`
1. `^`
1. `|`
1. `<` `<=` `>` `>=`
1. `==` `!=`
1. `&&`
1. `||`
1. range (`..` `..=` `!..` `!..=`; non-associative)
1. pipe `|>` (left-associative)
1. `return` / `yield` / keyword constructs
1. `let` / `mut`
1. `,`

The bitwise operators `&`, `^` and `|` bind tighter than the comparisons,
as in Rust and unlike C: `a & 6 == 2` means `(a & 6) == 2`.

## The `!` operator

`!` is the only not operator, as in Rust. There is no `~`.

- On a `bool`, `!x` is the logical not: `!true` is `false`.
- On an integer, `!x` is the bitwise not, every bit flipped: `!0` is `-1`
  and `!5` is `-6`.

The compilers have no type checker yet, so they go by what the source
declares. An expression is a `bool` when it is one of these:

- `true` or `false`;
- a comparison (`==` `!=` `<` `<=` `>` `>=`), an `&&` or an `||`;
- a `!` applied to a `bool`;
- a name declared with the type `bool`: a local variable, a parameter, a
  result variable or a global;
- a variable from a `let` without a type whose value is a `bool`
  (`let ok = a < b`);
- a call of a function whose result is declared `bool`.

Everything else counts as an integer. That includes a struct field, an
array element and the result of an indirect call, whatever type they were
declared with.

The `!` of an integer is an integer, so it cannot be a condition: `if !n`,
`while !n` and `!n` as an operand of `&&` or `||` are compile errors when
`n` is not a `bool`. Write `n == 0`, or declare `n` as `bool`.

## Closures

A closure is a function without a name, written where it is used. It is
a value: it can be kept in a variable, handed to a function and returned.

    let double = |x| x * 2
    let add = |a: i64, b: i64| a + b
    let answer = || 42
    let clamp = |x: i64| (r: i64) {
        mut r = x
        if x > 100 { mut r = 100 }
    }

The parameters stand between two `|`, with or without a type; `||` is a
closure without parameters. The body is one expression, or a block. With
a block the closure is written like a function: it may declare its result
in parentheses before the block, and what it gives is that result
variable (without a declaration: the variable `r`, or 0).

A function value is called like a function, by the name of the variable
that holds it, or with `__call_fn`:

    println(double(21))
    println(__call_fn(add, 15, 27))

A name followed by `(` is a function of the file first; when the file
has no function of that name, it is a variable (a local before a global).

### Variables of the function around a closure

A closure sees its parameters, the globals and the variables of the
function it is written in. Of those variables it gets its own copy at the
moment it is made:

- a later change of the variable in the function does not reach the
  closure;
- what the closure changes, it changes in its copy. The copy belongs to
  the closure value and stays from call to call, also after the function
  has returned;
- the function never sees a change the closure made.

This is how a `move` closure behaves in Rust.

    fn make_counter() (r: i64) {
        let count: i64 = 0
        mut r = |x: i64| (r: i64) {
            mut count = count + x
            mut r = count
        }
    }

    fn main() (r: i64) {
        let c: i64 = make_counter()
        mut r = c(10) + c(20) + c(12)       // 10 + 30 + 42 = 82
    }

Every call of `make_counter` gives a counter of its own. A closure in a
closure takes over variables of the outer closure and, through it, of
the function.

What a closure cannot take over is a compile error that names the
variable:

- the variable the closure is being stored in (`let f = |n| f(n - 1)`):
  it has no value yet when the copy would be made. A closure that must
  call itself gets itself as an argument, or is written as a function;
- a struct variable. Copy the fields it needs into variables first.

A closure that took variables over lives in memory that the program never
gives back, a few bytes for each closure that is made. It works in
programs made by `dfvm-as` (machine code); the bytecode interpreter
(`--run-dfvm`) runs only closures that take nothing over. Such a closure
can be called, kept and passed on like any function value, but it is not
a function for `coro_create`, the scheduler or a graph stage.

The result of a call of a function value counts as a whole number, since
the compiler does not know which function it will be. One case is known:
a variable that got a closure as its value where it is declared or
assigned (`let half = |x: f64| x / 2.0`). A call of that variable is a
float when the closure's result is one. Elsewhere `__fadd(f(x), 0.0)`
says that the result is a float.

The bootstrap compiler has no closures.

## Grammar (EBNF)
