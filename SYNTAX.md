# Syntax

The compiler reads a program strictly: what it does not know is an error
with the file and the line, never a guess or a silent 0 ("What the compiler
rejects"). The grammar holds a few forms that are planned and not built yet.
They are marked `(* planned *)`, and the compiler rejects them.

## EBNF Grammar (ISO/IEC 14977)

    token =
            "true" | "false"
             | "fn" | "coro" | "return" | "break"
             | "if" | "else" | "while" | "for" | "loop" | "match" | "in"
             | "let" | "mut" | "yield" | "await" | "node" | "graph" | "route"
             | "struct" | "enum" | "type" | "as"
             | "pub" | "mod" | "use" (* reserved for future module system *)
             | "-" | "+" | "*" | "/" | "%" | "&" | "|" | "^"
             | "," | "." | "!" | "!=" | "?"
             | "<" | "<<" | "<=" | ">" | ">>" | ">=" | "=" | "==" 
             | "<-" (* channel receive *)
             | "->" | "=>" | "|>"
             | "[" | "]" | "{" | "}" | "(" | ")" | ":" | "::" | ";"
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

    (* COMMENTS: between two tokens, as spaces and line breaks are *)

    comment =
            "//" <any character except for NEWLINE>*
            | blockcomment

    blockcomment =
            "/*" ( <any character> | blockcomment )* "*/"
            (* block comments nest; the first */ ends the innermost *)

    (* LITERALS *)

    string =
            '"' stringitem* '"'

    stringitem =
            <ascii character except for \> | escapeseq

    escapeseq =
            "\a" | "\b" | "\f" | "\n" | "\r" | "\t" | "\v"
            | "\\" | "\'" | "\""
            | "\x" [0-9a-fA-F]{2} | "\" [0-7]{1,3}
            | "\u" [0-9a-fA-F]{4} | "\U" [0-9a-fA-F]{8}

    char =
            "'" ( <character except for ' and \> | escapeseq ) "'"

    binint =
            "0b" ("0" | "1")+

    hexint =
            "0x" (digit | "a"..."f" | "A"..."F")+

    decint =
            digit+

    integer =
            binint | hexint | decint
            (* at most 64 bits; no letter or digit may follow *)

    float =
            ( digit+ "." digit* | "." digit+ ) [ exponent ]
            | digit+ exponent

    exponent =
            ( "e" | "E" ) [ "+" | "-" ] digit+

    literal_list =
            literal ("," literal)*

    literal =
            string | char | integer | float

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
            struct_name [ generic_args ]

    enum_name =
            identifier

    enum_type =
            enum_name [ generic_args ]

    generic_args =                       (* a copy of a generic struct or enum *)
            "<" type ( "," type )* ">"

    stream_type =
            "stream" "<" type ">"

    chan_type =
            "chan" "<" type ">"

    address_type =
            "*" type

    slice_type =
            "[" ( type | "bf16" ) "]"

    vector_type =
            "f32x8" | "i32x8" | "i16x16" | "i8x32"
            (* locals of a kernel fn only *)

    type =
            integer_type | fp_type | string_type | boolean_type
            | struct_type | enum_type | stream_type | chan_type
            | address_type | slice_type | vector_type

    field =
            [ "mut" ] identifier ":" type

    member_list =
            field ( ( "," | NEWLINE ) field )* [ "," ]

    struct_def =
            "struct" struct_name [ generic_params ] "{" member_list "}"

    type_list =
            type ( "," type )*

    enum_variant =
            identifier
            | identifier "(" type_list ")"          (* one value or several *)
            | identifier "{" member_list "}"        (* planned *)

    enum_variant_list =
            enum_variant ( "," enum_variant )* [ "," ]

    enum_def =
            "enum" enum_name [ generic_params ] "{" [ enum_variant_list ] "}"

    type_alias =                         (* planned *)
            "type" identifier "=" type

    (* PRIMITIVES *)

    declaration =
            "let" [ "mut" ] identifier [ ":" type ] "=" value
            | "let" [ "mut" ] identifier ":" type       (* starts with 0 *)
            | "let" [ "mut" ] results_names "=" p_expr  (* a call of a function *)
            | "let" pattern "=" expression [ "else" block ]
                    (* a pattern that begins with NAME( or NAME { *)

    reassign =
            "mut" place assign_op expression
            | "mut" place "=" value
            | "mut" results_names "=" p_expr            (* a call of a function *)

    place =
            identifier
            | p_expr "." identifier                     (* a field *)
            | p_expr "[" expression "]"                 (* an element *)
            | "*" u_expr                                (* what lies at an address *)

    value =
            expression
            | if_stmt | match_stmt       (* each branch ends with an expression *)

    results_names =
            "(" result_name "," result_name ( "," result_name )* ")"

    result_name =
            identifier | "_"

    assign_op =
            "=" | "+=" | "-=" | "*=" | "/=" | "%="
            | "&=" | "|=" | "^=" | "<<=" | ">>="

    atom =
            literal | identifier
            | identifier "::" identifier   (* a function of an impl block: "Methods" *)

    primary =
            atom | "(" expression_list ")" | closure | struct_value | memory_form
            | slice_value

    slice_value =
            "[" expression ( "," expression )* [ "," ] "]"

    struct_value =
            struct_name "{" identifier ":" expression
                            ( "," identifier ":" expression )* [ "," ] "}"

    memory_form =
            "make" "(" type ")"                         (* one T: its address *)
            | "make" "(" slice_type "," expression ")"
            | "view" "(" slice_type "," expression "," expression ")"
            | "frame" "(" slice_type "," expression ")" (* in a kernel fn *)
            | "__size_of" "(" type ")"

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
                      | "." identifier "(" [ expression_list ] ")"   (* a method *)
                      | "[" expression_list "]"
                      | "[" [ expression ] ".." [ expression ] "]"
                      | "(" expression_list ")"
                      | "?" )*                  (* what Ok holds, or return *)

    u_expr =
            p_expr | "-" u_expr | "!" u_expr | "*" u_expr | "&" place

    m_expr =
            u_expr ( ( "*" | "/" | "%" ) u_expr )*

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

    expression =
            or_test

    expression_list =
            expression ( "," expression )*

    range =
            expression ( ".." | "..=" ) expression

    (* PATTERNS *)

    literal_pattern =
            [ "-" ] integer | char | string | "true" | "false"

    field_pattern =
            identifier [ ":" pattern ]                  (* F alone takes F *)

    one_pattern =
            literal_pattern
            | literal_pattern ( ".." | "..=" ) literal_pattern
            | identifier            (* a variant, a constant, or a name
                                       with a small letter that takes
                                       the value *)
            | identifier "(" pattern ( "," pattern )* [ "," ] ")"
            | identifier "{" [ field_pattern ( "," field_pattern )* ]
                  [ "," ".." | ".." ] "}"               (* a struct *)
            | "(" pattern ")"
            | "_"                                       (* everything *)

    pattern =
            one_pattern ( "|" one_pattern )*

    (* STATEMENTS *)

    else_block =
            "else" block
            | "else" if_stmt

    if_stmt =
            "if" expression block [ else_block ]
            | "if" "let" pattern "=" expression block [ else_block ]

    match_arm =
            pattern [ "if" expression ] "=>" ( block | statement )

    match_stmt =
            "match" expression "{"
            [ match_arm ( ( "," | NEWLINE ) match_arm )* [ "," ] ] "}"

    yield_stmt =
            "yield" expression
            | "yield" identifier "<-" expression

    return_stmt =
            "return" [ value ]

    while_stmt =
            "while" expression ( "invariant" expression
                               | "decreases" expression )* block
            | "while" "let" pattern "=" expression block

    for_stmt =
            "for" identifier "in" ( range | expression ) block

    loop_stmt =
            "loop" block

    region_stmt =
            "region" block      (* "region" is a name anywhere else *)

    select_arm =
            ( identifier "<-" expression        (* NAME, or _, takes a value *)
            | p_expr "<-" expression            (* a channel gets one *)
            | "after" "(" expression ")"         (* milliseconds *)
            | "_" )
            "=>" ( block | statement )

    select_stmt =
            "select" "{"        (* "select" is a name anywhere else *)
            [ select_arm ( ( "," | NEWLINE ) select_arm )* [ "," ] ] "}"

    statement =
            declaration
            | reassign
            | expression                 (* a call, or the last expression *)
            | if_stmt
            | match_stmt
            | return_stmt
            | yield_stmt
            | while_stmt
            | for_stmt
            | loop_stmt
            | region_stmt
            | select_stmt
            | "break" | "continue"
            | fndef
            | crdef

    statements =
            statement*

    (* BLOCKS *)

    block =
            "{" ( statement [ ";" ] )* "}"

    suite =
            block

    graphsuite =
            "{" graphline* "}"

    graphline =
            graphedge | graphchain | "let" identifier ":" type "=" expression

    graphedge =
            identifier "=" "chan" "<" type ">"
            [ "(" ( expression { "," edgeoption } | edgeoption { "," edgeoption } ) ")" ]

    edgeoption =
            firstvalues | full

    firstvalues =                        (* what the edge holds at the start *)
            "first" ":" "[" expression ( "," expression )* "]"

    full =                               (* what a full edge does *)
            "full" ":" ( "drop_new" | "drop_oldest" | "latest" )

    graphchain =
            graphitem ( "|>" graphitem )+

    graphitem =
            identifier                                      (* an edge *)
            | "(" port ( "," port )* ")"                    (* several edges *)
            | [ "@" identifier [ "[" "]" ] "/" ] [ "spawn" ] ( identifier | "route" )
              [ "[" ( expression { "," nodeoption } | nodeoption { "," nodeoption } ) "]" ]
              [ "(" [ expression ( "," expression )* ] ")" ]
              (* a node: a coroutine, a function, a route, a graph or a
                 part of lib/graph.al, of which route(F) is one; with
                 spawn, a new coroutine or graph for every value of the
                 edge it reads.  spawn is a word only in front of a name
                 on the same line *)

    port =
            [ identifier ":" ] identifier   (* the port of the node, the edge *)

    nodeoption =                        (* how its copies take values, what
                                           the library keeps for it, and
                                           what a failure in it does *)
            "ordered" | "by" expression
            | "state"                   (* "The state of a node" *)
            | "memo"                    (* "The store in a graph" *)
            | "fail" ":" ( "stop" | "skip" | "restart" "(" expression "," expression ")" | identifier )
            | needs                     (* "The hosts that a node needs" *)

    needs =
            "needs" "(" need ( "," need )* ")"

    need =
            needword ( "|" needword )*

    needword =                          (* macos linux freebsd web aarch64
                                           x86_64 wasm fuse mlx cuda here,
                                           or a label *)
            identifier | string

    (* FUNCTION / COROUTINE *)

    funcarg =
            [ "mut" ] identifier ":" type

    funcargs =
            "(" [ funcarg ( "," funcarg )* ] ")"

    retval =
            "(" retval_named ( "," retval_named )* ")"

    retval_named =
            [ identifier ":" ] type

    generic_params =
            "<" generic_param ( "," generic_param )* ">"

    generic_param =                      (* "Constraints of type parameters" *)
            identifier [ ":" constraint ( "+" constraint )* ]

    constraint =
            "Numeric" | "Comparable" | "Hashable" | "Display"

    (* DIRECTIVES *)
    (* Module system deferred for initial implementation *)

    (* Top-level declaration *)

    nodedef =                            (* planned *)
            "node" identifier funcargs [ "->" retval ] suite

    graphdef =
            "graph" [ identifier ] [ funcargs [ funcargs ] ] graphsuite
            (* the second list: the results stream<T>, the edges that it
               writes *)

    contract =
            "requires" expression
            | "ensures" expression      (* old(X) stands here only *)
            | "secret" identifier { "," identifier }   (* parameters *)
            | "decreases" expression    (* a whole number *)
            | "repeatable"              (* "The store in a graph" *)
            | needs                     (* "The hosts that a node needs" *)
            (* requires, ensures, invariant, decreases, secret,
               repeatable and needs are words only here *)

    fndef =
            [ "kernel" | "export" ] "fn" identifier [ generic_params ] funcargs [ retval ]
            contract* suite
            | "test" "fn" identifier "(" ")" suite    (* a test; "Tests" *)

    impldef =                            (* "Methods"; impl is a word only here *)
            "impl" [ generic_params ] identifier [ generic_args ]
            "{" ( "fn" identifier [ generic_params ] implargs [ retval ] contract* suite )* "}"

    implargs =
            "(" [ ( "self" [ ":" type ] | funcarg ) ( "," funcarg )* ] ")"
            (* self first: a value of the type, or self: *Self, its address *)

    externdef =
            "extern" "fn" identifier funcargs [ retval ] ( "repeatable" | needs )*

    crdef =
            "coro" identifier [ generic_params ] funcargs [ retval ]
            ( "requires" expression )* suite

    globaldef =
            "let" [ "mut" ] identifier [ ":" type ] [ "=" expression ]
            (* the expression is a constant *)

    constdef =
            "const" identifier [ ":" type ] "=" expression
            (* the expression is a constant; const is a word only here *)

    importdef =
            "import" string

    top_level_decl =
            graphdef
            | fndef
            | impldef
            | externdef
            | crdef
            | struct_def
            | enum_def
            | globaldef
            | constdef
            | importdef

    top_level =
            top_level_decl*

    input =
            top_level EOF


## Fundamental features

- Pre-defined types
- User-defined types
- Variables

### Pre-defined types

| Type | Values |
|---|---|
| `i8` `i16` `i32` `i64` | whole numbers with a sign |
| `u8` `u16` `u32` `u64` | whole numbers without a sign |
| `f32` `f64` | floats of 32 and 64 bits (IEEE 754) |
| `bool` | `true` and `false` |
| `string` | a text: the address of its bytes, which end with a zero byte |
| `[T]` | a slice ("Slices") |
| `*T` | the address of a value of type `T` ("Addresses") |
| `fn(T, U) (R)` | a function value that takes a `T` and a `U` and gives an `R`; `fn(T)` gives nothing ("Closures") |
| the name of a `struct` or an `enum` | "Structs", "if and match" |
| `chan<T>` | a channel whose values are `T` |
| `stream<T>` | what a coroutine yields |
| `msg` | a piece of memory that goes from node to node of a graph |

`f16`, `fp4` and `fp8` are names of types that are not built yet, and
`bf16` is a type of slice elements and of values behind an address only. A name that is no type is an
error. "Types" below says what goes together.

### Structs

A struct is a value made of fields:

    struct Point { x: i64, y: i64 }
    struct Line { from: Point, to: Point, name: string }

    let a = Point { x: 1, y: 2 }
    let l = Line { to: a, name: "first" }      // l.from is 0, 0
    let b: Point                               // every field 0
    mut b = a                                  // a copy of all fields
    mut b.x = 10                               // a.x is still 1
    mut l.from = Point { x: b.x, y: 7 }
    println(l.from.x + l.to.y)

- `NAME { field: value, ... }` is a value. The fields may come in any
  order, and one that is left out is 0. A value of another type than the
  field's is an error, as everywhere ("Types").
- A field has any type but a vector: a number, a text, a slice, another
  struct, the address of one. A struct cannot hold itself, but it can hold
  an address of its own type (`next: *Node`). The order of the
  declarations in the file does not matter.
- A struct is copied as a whole: by `let` and `mut`, as a parameter, as a
  result, into a field, an element or the value of a variant, into a
  closure and through a channel. A change of the copy does not reach the
  original. To change the original, pass its address ("Addresses").
- The fields of a value can be read right away: `add(a, b).x`.
- A global of a string may have a string literal as its value, `let
  g_name: string = "alang"`; it is set when the program starts, before the
  first line of `main`.
- A global may be a struct, with constants for its fields: `let origin:
  Point = Point { x: 3, y: -4 }`.
- Structs have no operators. `a == b` is an error; compare the fields.

In memory every field takes 8 bytes, whatever its type, and a slice or a
struct in a struct takes 8 for each of its words. The fields lie in the
order of the declaration. `__size_of(T)` is the number of bytes of a `T`:
32 for `struct Node { val: i64, next: *Node, at: Point }`, 2 for `u16`.

### Variables

A variable is declared with `let`, optionally with `mut` for mutability.
The type of a variable is annotated following a `:`.

    let x: i32 = 0
    let mut y: i32 = 1
    mut y = 2
    mut y += 1

`mut` takes `=`, `+=`, `-=`, `*=`, `/=`, `%=`, `&=`, `|=`, `^=`, `<<=` and
`>>=`, for a variable, an element `a[i]`, a field `p.x` and the value at an
address `*p`. `=` takes a value of any type, the others a number.

Bare `=` (without `let` or `mut`) is a compile error, eliminating
the `=` vs `==` bug class. `mut` of a name that no `let`, parameter or
result has made is an error as well, so a mistyped name does not become a
new variable.

A variable lives from its `let` to the end of the block the `let` stands
in: the body of an `if`, a loop, an arm or a function. Using it behind that
block is an error; declare it before the block instead. Two blocks side by
side may each have a variable of the same name, also of another type. A
`let` of a name that can be seen already, in the same block or in one
around it, is an error: `mut` changes the variable that is there. A
variable may have the name of a global or of a function, and a parameter
of a closure the name of a variable around it.

### Constants

`const NAME = VALUE`, at the top of a file, gives a value a name:

    const MAX_USERS = 64
    const BUFFER = MAX_USERS * 1024
    const NEWLINE = '\n'
    const VERBOSE = false
    const GREETING = "hello"
    const HALF = 0.5
    const PORT: u16 = 8080

A constant is no variable. It takes no memory and cannot be changed, and
where its name stands the program has the value itself, as if the literal
were written there: `let b: u8 = MAX_USERS` is `let b: u8 = 64`, and
`MAX_USERS` fits wherever `64` fits. Use a constant for a number that
means something (a limit, a code of a protocol, a size), so that the
program says what the number is.

- The value is a whole number or a character, `true` or `false`, a float
  literal, a string literal, or an expression of whole numbers with `+ - *
  / % & | ^ << >>`, the comparisons, `&&`, `||`, `-` and `!`, in which
  the constants declared above it may stand. It is worked out when the
  program is compiled. A call, a global, or arithmetic on floats is an
  error.
- With a type, `const PORT: u16 = 8080`, the value must fit in the type,
  and the name is a value of that type, as `u16(8080)` is. The type is a
  number type, `bool` or `string`.
- A constant can stand in the initial value of a global and in the value
  of another constant when it is declared above them, and as the pattern
  of a `match` on a number or a string. In the body of a function it can
  be used above its declaration, as a function and a global can.
- Its name means the constant in the whole program, also in the files
  that import its file and in those it imports. A variable, a parameter,
  a function, a global or a variant of an enum of the same name is an
  error, and so is `mut NAME = ...`.
- `const` is no word of the language: it begins a declaration only at
  the top of a file, before a name. In a function it is an error.

### Words of the language

These 30 words cannot be the name of a variable, a parameter, a result,
a function or a global; the compiler says `a variable needs a name that
is not a word of the language` and the like. All but `true` and `false`
cannot name a struct, an enum, a variant or a field either.

    await    break    continue  coro     else     enum     extend   extern
    false    fn       for       graph    if       import   in       let
    loop     match    mod       mut      package  pipeline pub      return
    route    struct   true      use      while    yield

`pub`, `mod`, `use`, `package`, `extend` and `pipeline` are kept for
later and mean nothing yet. Every other word may be a name: the types
(`i64`, `string`, `chan`, `stream`, `msg`), the words that mean something
in one place only (`region` and `spawn` before a block or a node,
`select` before a block and `after` in one,
`kernel` and `test` before `fn`, `const` before a name at the top of a file,
`impl` before a type at the top of a file, `self` and `Self` in an impl
block ("Methods"),
`requires`, `ensures`, `decreases`, `secret`, `repeatable` and `needs`
after the results of a function, `invariant` and `decreases` after the
condition of a `while`, `ordered`, `by`, `state`, `memo`, `fail` and
`needs` in the brackets of a node,
`node`, `type`, `as`, `export`), and the names of `make`, `free`, `view`,
`frame` ("Kernel functions"),
`assert`, `old` ("Contracts") and `public` ("Secrets and time").

### Comments

A comment can stand wherever a space can. `//` begins one that runs to the
end of the line, and `/*` one that runs to its `*/`, also over lines:

```alang
/* The sum of a pair,
   both parts of it. */
fn pair_sum(a: i64, b: i64) (r: i64) {
    mut r = a /* the first */ + b      // and the second
}
```

Block comments nest, as in Rust: each `/*` inside one needs a `*/` of its
own, so a comment can go around code that has comments already:

```alang
/*
fn twice(x: i64) (r: i64) {
    mut r = x /* or x + x */ * 2   // left out for now
}
*/
```

Inside a block comment `//` and quotes mean nothing, so `/* "*/" */` ends at
the first `*/`. A file that ends inside a block comment is an error at the
line where the comment begins (`a block comment without its closing */`),
and so is a `*/` outside of one (`a */ without a /* before it`); `a*/*c*/b`
is `a * b` with a comment between.

### Lines

A statement ends at the end of its line; a `;` may stand between two
statements on one line. An expression goes on in the next line when its
line ends with an operator or a `,`, when the next line begins with an
operator that cannot begin an expression (`+`, `/`, `==`, `&&`, `.`,
`|>`, ...), and everywhere inside `( )` and `[ ]`:

    let total = first +
        second                     // first + second
    let mean = (first
        - second) / 2              // inside ( ): first - second

A line that begins with `-`, `*`, `&`, `(` or `[` begins a new statement,
since each of them also begins an expression: `-x`, `*p`, `&s[0]`,
`(a + b)`, `[1, 2]`. A call has its `(` on the line of its name, and an
index its `[` on the line of the value. So the second line of each pair
below is a statement of its own, and an error, since nothing uses its
value:

    let a = 5
    -1                             // not a = 5 - 1
    let b = f
    (3)                            // not b = f(3)

The arms of a `match` may begin with a negative number (`-1 => ...`) on
the line after the arm before.

### Whole numbers

A whole number is written in decimal, in hexadecimal (`0xff`) or in binary
(`0b101`), with at most 64 bits. A letter or another digit right after it is
an error (`12ab`, `0b102`, `1_000`).

Three functions count the bits of a whole number, each with an
instruction of the processor: `popcount(x)` the bits that are 1,
`clz(x)` the 0 bits above the highest 1 bit and `ctz(x)` the 0 bits
below the lowest one (64 for 0). `prefetch(p)` asks the processor to
fetch the memory at the address `p` before the program reads it, and
changes nothing. A function of the program with one of these names
comes first.

### Types

The compiler finds the type of every expression before it writes anything.
A value that does not fit the place it goes to is an error:

    error: line 7: expected i64, and this is string: takes

A place is a variable or a global with a type, an argument, a result, a
field, the value of a variant, what a coroutine yields and what goes into
a channel. Without a type, `let y = x` gives `y` the type of `x`, except
that a whole number becomes an `i64` (a `u64` stays a `u64`), and a float
written in the source an `f64`.

| From | To | |
|---|---|---|
| a whole number | another type of whole numbers that holds all its values (`u8` into `i16` or `u16`, `i32` into `i64`) | the same number |
| a whole number | a narrower type, or one of the other sign below 64 bits | an error; `u8(n)` keeps its low bits: 300 as a `u8` is 44, 200 as an `i8` is -56 |
| a number written in the source | a type it is too large for | an error (`let x: u8 = 256`) |
| a whole number | `f32`, `f64` | the nearest float |
| `f64` | `f32` | the nearest `f32` |
| a float | a whole number | an error; `i64(x)` drops what is behind the point |
| `bool` | a whole number | 0 or 1 |
| a whole number | `bool` | an error; write `x != 0` |
| `i64` | `string`, `*T`, `chan<T>`, `msg`, an enum whose variants hold no value, a function value | taken as the address (for the enum, the number of the variant); of the numbers in the source only 0 is one, the address of nothing |
| one of those | `i64` | an error, except for a function value; `i64(x)` is the address |

`TYPE(x)` is `x` as a value of that type, for the types in the first five
rows of "Pre-defined types": `u8(x)` cuts, `f64(n)` converts, `i64(s)` is
the address of a string. A float that becomes a whole number is cut toward
zero; one that is too large gives the nearest number of 64 bits, and NaN
gives 0.

Operators:

- `+ - * /` `%` `&` `|` `^` `<<` `>>` of whole numbers compute with 64 bits,
  whatever the widths of their sides, and the result is cut when it is
  stored: with `a: u8 = 250`, `a + 10` is 260 and `mut a = a + 10` makes
  `a` 4. The type of the result is that of its sides when they have the
  same type narrower than 64 bits, or one of them is a number of the
  source (`a + 10` is a `u8`); for `<<` and `>>` that of the left side;
  otherwise `i64` (or `u64`). So arithmetic of one narrow type goes back
  into its place and wraps at its width there, while a value of a wider
  type needs `TYPE(x)`: `let b: u8 = n` with `n: i64` is an error.
- When one side is a `u64`, the numbers have no sign: `/`, `%`, `<`, `<=`,
  `>`, `>=`, and `>>` for a `u64` on its left. The other side of those
  (except `>>`) must not be a variable of a type with a sign, since the
  answer would be wrong for a negative number: write `u64(n)` or `i64(u)`.
- Floats have `+ - * /` and the comparisons. `<`, `<=`, `>`, `>=` and `==`
  are false when a side is NaN, and `!=` is true; `0.0 == -0.0` is true.
- The condition of `if` and `while` and the sides of `&&` and `||` are
  `bool`s. `&`, `|` and `^` of two `bool`s give a `bool`. A `bool` has no
  other operators, and is not compared with a number.
- `==` and `!=` of two strings compare their bytes. `__str_cmp(a, b)`
  gives their order. A string compared with 0 says whether there is one:
  0 is equal to no string, not even to `""`.
- An address (`*T`, `chan<T>`, `msg`) is compared with one of the same
  type, or with 0. A value of an enum is taken apart by `match` and not
  compared.
- A string or an address plus or minus a whole number is an `i64`.

A call of a function that declares no result gives no value, and using one
is an error.

Not checked is what the program hides in an `i64`: an address that it
loads with `__mem_load`, or a function value that it keeps as a number.

### Printing

`println(x)` writes a value and the end of the line, `print(x)` the value
alone: a string as its text, a whole number in decimal, a `bool` as
`true` or `false`, and a float with the fewest digits that give the same float back when
they are read:

    println(0.1)                  // 0.1
    println(0.1 + 0.2)            // 0.30000000000000004
    println(f32(1) / 3)           // 0.33333334
    println(2.0)                  // 2.0
    println(1e16)                 // 1e16; also below 0.00001: 1.5e-7
    println(1.0 / 0.0)            // inf, -inf or NaN

`__str_fmt_int(n)`, `__str_fmt_u64(n)`, `__str_fmt_f64(x)` and
`__str_fmt_f32(x)` give the same text as a string. Other values have no
text: `println` of a struct, an enum, a channel or a function value is an
error.

### Formatting

`format("TEXT")` gives a new string: the text, with the value of each
name in braces in its place. In the braces stands a name, a field of one
(`p.x`, `a.b.c`), or nothing, which takes the next value after the text;
after a `:` comes a spec of how to write the value. `{{` and `}}` write
one brace.

    let n = 42
    let x = 3.14159
    let name = "Ada"
    let p = Point { x: 1, y: 2 }
    let s = format("{name} has {n} items at ({p.x}, {p.y})")
    println(format("{} + {} = {}", 1, 2, 1 + 2))   // 1 + 2 = 3
    println(format("{n:>6}|{n:<6}|{n:06}|{n:#x}"))  //     42|42    |000042|0x2a
    println(format("{x:.3} {name:?}"))              // 3.142 "Ada"

A value is written as `println` writes it: a whole number in decimal, a
`bool` as `true` or `false`, a float with the fewest digits that give it
back, a string as its text; a value whose type is not said (a parameter of
a closure without one, `|kind| format("{kind}")`) is a word, written as a
whole number. Other values are an error, as for `println`.
The spec is that of Rust, `[[fill]align][+][#][0][width][.precision][type]`:

| | |
|---|---|
| `<` `^` `>` | the value to the left, in the middle, to the right of the width; without one numbers go to the right and the rest to the left |
| fill | the character before the alignment fills the width, a space without one: `{n:*^9}` is `***42****` |
| `+` | a `+` before a number that is not negative |
| `#` | `0x`, `0o` or `0b` before a number of `x`, `X`, `o` or `b` |
| `0` | zeros between the sign and the digits, up to the width: `{n:05}` of -42 is `-0042`; for numbers |
| width | the least number of characters (code points) the value takes, at most 65535 |
| `.precision` | of a float the digits behind the point, from the exact value of the float, rounded to the nearest and a tie to an even digit (`{x:.2}` of 0.125 is `0.12`, of 2.675 `2.67`, since 2.675 is 2.67499999... as a float); of a string the most code points it writes; at most 32767 |
| `x` `X` `o` `b` | a whole number in hexadecimal (with small or capital letters), octal or binary; a negative one in the bits of its type (`{n:x}` of an `i8` -1 is `ff`) |
| `?` | a string in quotes, with `\"`, `\\`, `\n`, `\r`, `\t` and `\xHH` for the bytes below 32 and 127; other values as without it |

A float with a precision is never written with an exponent (`{x:.1}` of
1e22 is `10000000000000000000000.0`); `inf`, `-inf` and `NaN` stay as
they are and are padded with the fill, not with zeros.

The text of `format` is a string literal, and the compiler reads it: a
name that it does not know, a value that has no text, a spec that does
not fit the type of its value (`.3` of a whole number, `x` of a string, `+`
or `0` of a string), a `{` without its `}` and more or fewer values after
the text than `{}` in it are errors at the line of the call. In a generic
function the value of a type parameter needs the constraint `Display`.

The string is new memory of the heap, which `str_free(s)` of
`lib/str.al` gives back; in a `region { }` block it is memory of the
region ("Regions"). `print(format(...))` and `println(format(...))` write
the text and make no string. `buf_format(b, "TEXT")` writes the same text
at the end of the buffer `b`, a `*Buf` of `lib/buf.al`, and gives 1, or 0
when there was no memory, as the functions of that file do.

A function or a variable of the program named `format` or `buf_format`
comes first. The calls become calls of functions `__fmt_...` that a
program which formats has without an import, from a text of the compiler
named `format` (`selfhost/parser/format.al`), as the prelude is read; a
crash in one of them names that file.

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

Single-port coroutines use `yield value` (implicit port). In a graph such a
coroutine is a node whose results are the edges it writes ("Coroutines
that yield" under "Graphs"). A parameter `stream<T>`, `input` here, is a
channel that the coroutine reads: `for p in input` takes its values, and a
send to it or a close of it is an error ("Ports in the signature").

A coroutine without results yields with `yield` alone, before `;` or `}`
(`yield;`): it gives the other coroutines of its scheduler a turn and goes
on after them. A coroutine that computes for a long time between two
waits, the model of `lib/llm/serve.al` for example, does so.

The port is one of the results of the coroutine: `yield tcp <- p` is
`__yield_to(0, p)` here, `yield other <- p` is `__yield_to(2, p)`, and
the side that resumes the coroutine reads the port with `__coro_port(c)`.
`yield PORT <- VALUE` stands in a `coro` only, and `PORT` must be one of
its results. `<-` is one token: `a<-1` is an error, so a comparison with
a negative number is written `a < -1`.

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
coroutines one after the other on one thread, as before. The nodes of a
`graph` run on workers of their own ("Graphs" below).

A variable or a parameter of the type `chan<T>` is a channel whose values
have the type `T`. In a coroutine `for v in c` takes its values one after
the other, waits while there is none, and ends when the channel is closed
and empty:

    coro add(from: chan<i64>, to: chan<i64>) {
        let sum: i64 = 0
        for v in from { mut sum = sum + v }
        let e: i64 = __chan_send_b(to, sum)
    }

A struct or a slice goes through a channel as a whole: the sender may
change or drop its own right after `__chan_send_b`. (It travels as the
address of a copy on the heap, which the receiver gives back. The elements
of a slice are shared, as always.) Raw builtins have no types: a
`__chan_recv(c)` on a `c` that is declared `i64` gives that address.

    coro sum(from: chan<Point>) {
        let s: Point
        for p in from { mut s.x += p.x  mut s.y += p.y }
        println(s.x)
    }

A coroutine yields a struct in the same way. `__coro_resume(c)` then gives
the address of the copy, and who resumes frees it:

    coro corners(a: Point, b: Point) (r: stream<Point>) {
        yield a
        yield Point { x: b.x, y: a.y }
    }
    let c = __coro_create(corners, p, q)
    let k: *Point = __coro_resume(c)
    println(k.x)
    free(k)

Several coroutines may loop over one channel; each value goes to one of
them. With `__chan_wait_recv` and `__chan_recv` that does not work, since
another one may take the value in between. (The loop uses
`__chan_take(c)`: 1 when it took a value, which then is in the word +40 of
the coroutine's frame.) `__chan_len(c)` is how many values wait.
`__chan_send_n(c, p, n)` puts up to `n` values, 8 bytes each from the
address `p` on, into the channel with one call and gives how many went in
(0 when it is full, -1 when it is closed); `__chan_recv_n(c, p, n)` takes
up to `n` values into the memory at `p` and gives how many (0 when it is
empty). Neither waits. A
coroutine without a result is written without one, `coro add(...) { }`.

### Graphs

A graph connects its nodes by channels, its edges. A node is a coroutine,
a function, a route, another graph, or a part of `lib/graph.al` such as
`source("stdin")` or `map(F)`. The graph of a program is the one without
parameters that no graph uses as a node. It is what runs: such a program
has no function `main`. A program with a graph has `lib/graph.al` without
importing it: the compiler takes it as an `import "lib/graph.al"`
would find it ("Imports": the folder it runs in, or `$ALANG_HOME`), and
says so when it is not there. An `import "lib/graph.al"` of
the program's own changes nothing.

    coro numbers(out: chan<i64>, n: i64) {
        for i in 0..n {
            if __chan_send_b(out, i) != 1 { break }
        }
    }
    coro square(from: chan<i64>, to: chan<i64>) {
        for v in from { let e: i64 = __chan_send_b(to, v * v) }
    }
    coro print(from: chan<i64>) {
        for v in from { println(v) }
    }

    graph main {
        work = chan<i64>(8)
        let n: i64 = graph_num(0, 100)

        numbers(n) |> work
        work |> @left/square[4] |> print
    }

- `NAME = chan<TYPE>(SIZE)` declares an edge. `SIZE` values fit into it
  (8 when it is left out); a node that sends more waits until one is
  taken. The type is any type that a channel carries: a number, `bool`, a
  string, a struct, a slice, an address, an enum, or `msg` for a message
  of `lib/msg.al`. Not all of them go from one host to another ("Types on
  the edges" below).
- `A |> B` connects a node with the next one, or with an edge. Two nodes
  side by side get an edge without a name. Several nodes may write an edge,
  and several may read it: each value goes to one of them, to whichever
  takes it first.
- `(a, b) |> node |> (c, d)` gives a node several edges to read or to
  write; `(big: b, small: s)` says which port of the node each edge is.
- A node is `NAME(ARGUMENTS)` or just `NAME`. Its coroutine gets the
  channels that it reads, then those that it writes, then the arguments;
  one with ports reads its parameters `stream<T>` and writes its results
  `stream<T>` ("Ports in the signature").
  `NAME[N]` runs N copies; `[0]` is one for each processor, and
  `graph_copy()` in the arguments is the number of the copy.
- A function of one value that gives one is a node, too, and at the end of
  a chain one that gives nothing: `numbers(9) |> twice |> show`.
- A coroutine whose results are `stream<TYPE>` writes its edges with
  `yield` ("Coroutines that yield" below).
- A graph with parameters is a node, too ("Graphs in graphs" below), and
  so are the parts of the library ("Parts of the library") and the routes
  of the program ("A route as a node").
- `spawn NAME` starts a new coroutine or graph `NAME` for every value of
  the edge it reads ("A graph for every value" below).
- What the name of a node means is looked up in this order: an edge of the
  graph, a function or coroutine of the program, a graph, a route, a part
  of the library. So a program with a coroutine `merge` of its own has that
  one in its graphs.
- `@HOST/NODE` says on which host the node runs, the others run on `here`.
  Started as a program, all nodes run in this process and the names do not
  matter. A `dfvmd` runs them on other daemons and in pages
  (`dfvm/daemon/DAEMON.md`, "Graphs over several hosts").
- A node that needs something of its host says so with `needs(...)`, and
  so do the functions that it calls ("The hosts that a node needs" below).
- `@HOST[]/NODE` runs the node on every host of a group, and any of them may
  be lost while the graph runs: the others do its work, and each result
  comes once. Such a node reads one edge; it keeps nothing from one value
  for the next, and sends only while it works on a value ("Groups of hosts"
  in the same file). `graph_place()` is the number of the host in its
  group. A host is a group in all nodes of a graph or in none.
- When a graph has a standby, also the other hosts and the daemon that
  started it may be lost ("A graph that outlives its daemon" in the same
  file). Their nodes start again from the beginning with the same values,
  and must then send and print the same as before.
- `let` gives a name to a value for the arguments and sizes. `graph_arg(i)`
  is argument i of the program as a string (0 when there is none),
  `graph_num(i, d)` as a number, and d without it.

A node ends when its coroutine ends. An edge ends when all nodes that write
it have ended and its values are taken; then the loops of its readers end.
When all its readers have ended, `__chan_send_b` gives -1 and values are
dropped. The graph ends with its last node, with status 0.
`graph_fail(text)` in a node writes the text to the error output and stops
the whole graph.

The nodes run on as many threads as there are nodes, at most one per
processor; `let w: i64 = graph_threads(1)` sets another number. So a
global that one node changes and another one reads or changes, or that
the copies of a node change, is an error, with the nodes that change it
and read it (with the functions that they call); `graph_threads(1)`
allows it ("Graphs that repeat").

When every node waits for a channel and nothing can come, the graph stops
with status 1 and says on the error output who waits for what:

    graph main: every node waits, and nothing will come
      pair waits for a value of the edge left
      feed waits for room in the edge right

This is what happens to a node that reads all of one edge before another,
while their writer fills both in turn. The copies of a node that wait for
the same are one line, an edge without a name is `the edge from A to B`,
and a channel that the node made itself is `a channel of its own`. It
holds for a graph that runs in one process: a part of a graph on several
hosts also waits for its daemon and is not stopped. A graph whose nodes get
values from outside of them, from a function that a page calls later or
from a thread that a node has started, says so with
`let k: i64 = graph_keep()`, and is not stopped either.

The compiler looks for such a state before the program runs. When the
nodes of a graph may come to wait for each other, it says so, with who
would wait for what (here for the graph of the guide,
`docs/guide/concurrency.md`, "A graph that cannot go on"):

    warning: line 15: the graph main may come to wait for ever: every node waits, and nothing will come
      feed waits for room in the edge right
      pair waits for a value of the edge left

It tries every order in which the nodes may run and every way in which
their data may decide (an `if`, how many times a loop turns, which values
`filter` lets through), on a model of the graph: the sends and receives of
each node, the sizes of the edges, the parts of the library as they work
(in batches of up to 64; `merge` takes from every edge as values come),
the copies of a node, the graphs in it. So the warning says that the
graph may get there for some values; with `--strict-proofs`
(`alang-verify --strict`) it is an error. A graph whose nodes and edges
form no loop (a chain, a tree, `broadcast` to sinks) cannot get there:
a node that waits for a value waits for the writers of its edge, which
wait for other edges, and so on, a path that in a graph without loops ends
at a node that does not wait. The values that edges hold when the graph
starts are in the model ("Edges that start with values"), and so are the
sends of a coroutine that yields (a plain `yield` of one with several
results goes to the port it used last, which the model does not follow).
Not checked are `spawn`, a group of hosts, copies or sizes that are no
constants, channels that go into calls or variables, `graph_keep()`, the
parts of time (`ticks`, `window_ms`, `timeout`, `debounce`), edges that
drop values (`full:`), and a graph with more than 200,000 states.

    coro send(out: chan<msg>, text: string) {
        let m: msg = msg_of(view([u8], text, __str_len(text)))
        let e: i64 = __chan_send_b(out, m)      // out has it now
    }
    coro receive(from: chan<msg>) {
        for m in from {
            let e: i64 = __os_write(1, msg_bytes(m).ptr, msg_len(m))
            mut e = msg_free(m)
        }
    }

`msg_new(n)` gives a message of n bytes, and `msg_bytes(m)`, `msg_i64s(m)`,
`msg_i32s(m)`, `msg_f64s(m)` and `msg_f32s(m)` its bytes as slices. Who has
a message owns it: a send hands it over, and the last one calls `msg_free`.

#### Types on the edges

An edge carries values of every type but the vectors of a `kernel fn`:

    struct Point { x: i64, y: i64 }
    struct Sum { n: i64, x: i64, y: i64 }

    coro points(out: chan<Point>, n: i64) {
        for i in 0..n {
            if __chan_send_b(out, Point { x: i, y: i * i }) != 1 { break }
        }
    }
    fn swap(p: Point) (r: Point) { mut r = Point { x: p.y, y: p.x } }
    fn add(p: Point, s: Sum) (r: Sum) {
        mut r = Sum { n: s.n + 1, x: s.x + p.x, y: s.y + p.y }
    }
    fn show(s: Sum) {
        println(s.n)
        println(s.x)
    }

    graph main {
        points(1000) |> swap |> filter(|p| p.x > 10)
            |> reduce(add, Sum { n: 0, x: 0, y: 0 }) |> show
    }

- Coroutines, functions, closures, routes, graphs in graphs and all parts
  of the library ("Parts of the library" below) take and give them.
- A struct goes through an edge as a copy: the node that takes it has a
  value of its own, and there is nothing to free. A slice goes as its
  address and its length, so both nodes have the same elements; a string
  and a `*T` are addresses.
- A closure of a part that gives another type than it takes says so:
  `map(|p| (r: i64) { mut r = p.x + p.y })`. With a struct or a slice on
  its edges, `F` is the name of a function or a closure.
- In one process an edge carries all these types. From one host to
  another go the values that mean the same there: numbers, `bool`, `msg`,
  and structs of those (also with such structs in them). A string, a
  slice, an address, an enum, and a struct that holds one of them, stay on
  their host, and the compiler says so:

      error: line 21: this edge goes from one host to another, and what it carries cannot (numbers, bool, msg and structs of numbers can)
        it carries Line, whose field name is of the type string
        name is on the host of the program, and show is on the host right

  The hosts are those that the program names: a node without one is on
  the host of the graph it stands in, and a node on a group of hosts
  (`@NAME[]/`) is always on another one. This is checked for every
  program, also one that will run in a single process.
- Between hosts, in a file and through a connection a struct is its
  bytes: 8 for each number and `bool` in it, in the order of its fields,
  lowest byte first.

#### Coroutines that yield

A coroutine whose results are all `stream<TYPE>` is a node whose results
are the edges it writes, one for each result in their order. `yield v`
puts v on the edge, `yield PORT <- v` on the edge of the result PORT, and
a plain `yield v` on the edge of the port used last (the first one before
any). Its parameters are the channels it reads, then its arguments:

    struct Point { x: i64, y: i64 }

    coro count(n: i64) (r: stream<i64>) {
        for i in 0..n { yield i }
    }
    coro classify(from: chan<i64>, half: i64) (small: stream<i64>, big: stream<Point>) {
        for v in from {
            if v < half {
                yield small <- v
            } else {
                yield big <- Point { x: v, y: v * 2 }
            }
        }
    }
    fn show(p: Point) (s: string) { mut s = __str_fmt_int(p.x + p.y) }

    graph main {
        small = chan<i64>(8)
        big = chan<Point>(8)
        count(10) |> classify(5) |> (small, big)
        small |> sink("stdout")
        big |> show |> sink("stdout")
    }

A coroutine that yields and has no channel among its parameters may also
read one edge. Then it yields one value for each value of that edge,
which takes the place of the value that came (the coroutine does not see
it), and it ends when the edge ends or when it ends itself:

    coro stamps() (r: stream<i64>) {
        let i: i64 = 1
        loop {
            yield i
            mut i = i + 1
        }
    }

    count(5) |> stamps |> sink("stdout")        // 1 2 3 4 5

- Each `yield` sends its value to its edge at once and waits while the
  edge is full, as `__chan_send_b` of a coroutine of channels does, at the
  same cost: the node is the coroutine, and the compiler writes its yields
  so that they send when it runs as a node. The closure of the node puts a
  record of the channels of its edges at +64 of the frame of the
  coroutine; outside of a graph +64 is the port of `__yield_to`, a small
  number, and the yields yield.
- A coroutine that ends ends the node: its edges end as for any node.
  What it yields to an edge that no node reads any more is dropped, and
  when that is so for all its edges, the node ends the next time it
  sends: a coroutine that yields for ever (`loop { yield i }`) is a source
  that ends when its readers do.
- Its results may be of any type that an edge carries, each one its own.

#### Ports in the signature

A coroutine may say which edges it reads and which it writes: its
parameters `stream<T>` are the edges that it reads, in their order, its
results `stream<T>` the edges that it writes, and its other parameters
are the arguments of the node, wherever they stand among the streams:

    struct Point { x: i64, y: i64 }

    coro classify(from: stream<i64>, limit: i64) (small: stream<i64>, big: stream<Point>) {
        for v in from {
            if v < limit {
                yield small <- v
            } else {
                yield big <- Point { x: v, y: v / 10 }
            }
        }
    }

    coro diff(a: stream<i64>, b: stream<i64>) (r: stream<i64>) {
        for x in a {
            let y: i64 = chan_recv(b)
            yield x - y
        }
    }

    graph main {
        ...
        count(10) |> classify(30) |> (big: b, small: s)
        (b: ones, a: tens) |> diff |> sink("stdout")
    }

(`examples/lang/graphs/graph_ports.al`.)

- A parameter `stream<T>` is a channel that the coroutine only reads
  (`for v in from`, `chan_recv`, `chan_try_recv`, `__chan_wait_recv`); a
  send to it, a close or a free is an error. A `chan<T>` goes where a
  `stream<T>` is wanted. A function has no parameter `stream<T>`.
- A coroutine with ports has no parameter `chan<T>`: it gets its edges as
  streams, or all as channels. A coroutine of channels stays the one for a
  node that needs `chan_try_recv` or closes an edge early.
- `(NAME: EDGE, ...)` in a chain names the port of the node that each edge
  is: for the edges that the node writes a result of its coroutine, for
  those that it reads a parameter `stream<T>`; of a coroutine of channels
  or a graph of `chan<T>` its first parameters for the edges it reads and
  the next ones for those it writes. The ports of the node take the order
  of the names. Every edge in the parentheses has a name or none does, and
  the edges of a part of the library have none.

#### Graphs in graphs

A graph with parameters is a node of other graphs:

    graph stage(from: chan<i64>, to: chan<i64>, k: i64) {
        let size: i64 = 64
        mid = chan<i64>(size)
        from |> square |> mid |> scale(k) |> to
    }

    graph main {
        numbers(1000) |> stage(3) |> stage[2](5) |> show
    }

- Its parameters are, like those of a coroutine, the edges that it reads,
  then those that it writes, then its arguments. Every parameter has a
  type, `chan<TYPE>` for an edge. Which edges it reads and which it writes
  follows from its chains: an edge that is a parameter is read in the graph
  or written, not both.
- A graph with ports says it in its signature, as a coroutine does: its
  parameters `stream<T>` are the edges that it reads, a second list of
  results `stream<T>` the edges that it writes, and its other parameters
  are its arguments:

      graph sorted(from: stream<i64>, limit: i64) (small: stream<i64>, big: stream<Point>) {
          from |> squares |> classify(limit) |> (small: small, big: big)
      }

  It reads its streams and writes its results, and the compiler says so
  when it does not. Its function `NAME.graph` takes the streams, the
  results, then the arguments. A graph has its edges as streams and
  results or all as `chan<T>`, not both.
- Using it puts its nodes and its own edges into the graph around it. An
  edge that it gets is that edge: no value is copied on the way in or out.
- `stage[4]` is four of them, each with nodes and edges of its own; all
  four read and write the edges that they get. The number is 1 or more.
  `graph_copy()` in a `let` of the graph is the number of the copy.
- `@HOST/stage(3)` is the host of those of its nodes that name none. A
  graph does not run on a group of hosts as a whole (`@HOST[]/`); its nodes
  can.
- The names of its nodes and edges have its name in front: `stage.square`,
  and `stage#1.square` in the second copy. The description of the graph
  (`PROGRAM --graph`), a daemon and the report of a graph that cannot go on
  have these names.
- A `let` of a graph is computed once for each use.
- A graph that stands in itself, directly or through others, is an error.
  So is a second graph without parameters that no graph uses, and a graph
  with the name of a function or coroutine.
- An imported file may have graphs with parameters, so a library can give
  graphs as well as functions. A program without a graph of its own has a
  function `main` as ever, and its graphs with parameters run only as
  nodes, or as functions (below).

A graph whose parameters are all values, none an edge, is also a function
of its name: a call runs the graph and returns when it has ended. So a
program with a function `main` runs a graph from a function, and one graph
after another:

    graph total(n: i64, at: i64) {
        numbers(n) |> map(|x| x * x) |> reduce(add, 0) |> keep(at)
    }

    fn main() (r: i64) {
        let at: i64 = __malloc(8)
        let e: i64 = total(10, at)              // runs the graph
        println(__mem_load(at))                 // 385
        mut e = total(100, at)                  // and again
        println(__mem_load(at))                 // 338350
        mut r = 0
    }

(`examples/lang/graphs/graph_call.al`). The call gives 0, or ends the
program as the graph does (`graph_fail`, a graph that cannot go on).
`graph_arg(i)` has no arguments in such a graph: they come as its
parameters. The server of `lib/llm` is such a graph (`srv_graph`), which
`srv_serve` runs.

The compiler makes a function from every graph, which describes its nodes
and edges to `lib/graph.al`; the function of the graph `stage` is
`stage.graph`. A message about an argument of a node that is a graph names
this function.

#### Edges that start with values

A loop of edges in which every edge starts empty waits for ever: each
node waits for the one before it. An edge may hold values when the graph
starts:

    a = chan<i64>(1, first: [0])
    b = chan<i64>(1, first: [1])
    (a: a, b: b) |> step(12) |> (out: fibs, na: a, nb: b)

and `delay(V)` is the same on a chain, a part that passes on the values of
its edge after `V`, which its edge holds when the graph starts:

    (from: nums, acc: acc) |> add |> (sum: sums, back: back)
    back |> delay(0) |> acc

`scan(F, FIRST)` is `reduce` that sends every step: `r = F(v, r)` for every
value, from `r = FIRST`, and each `r` goes on
(`examples/lang/graphs/graph_loop.al`).

- `first: [V, ...]` stands behind the size, or alone (`chan<i64>(first:
  [5])`, size 8). The values have the type of the edge; a struct or a slice
  goes in as a copy, as a send does. An edge holds at most its size: more
  first values than a size that is a number is an error, and the graph
  stops when they do not fit into one that is not.
- The function of the graph sends them to a channel of their own, and
  `lib/graph.al` puts them into the edge when its channel is made, also in
  each copy that `spawn` starts.
- An edge with first values, and the edge that `delay` writes, has its
  writers and its readers on one host.
- The search for a graph that cannot go on counts them: a loop with one is
  shown to go on.

#### Graphs that repeat

A graph gives the same output in every run, on any number of threads,
when each of its edges has one node that writes it and one that reads it,
it has no `merge`, `combine_latest` or `join`, no node has copies (but
copies that keep the order, `[N, ordered]`), starts copies with `spawn` or
runs on a group of hosts, no edge drops values (`full:`), no part waits
for time (`ticks`, `window_ms`, `timeout`, `debounce`), no node starts
again after a failure only so many times in a time (`fail: restart(K,
MS)`), and no node uses time or chance (`__clock_ns`, `__time_ns`,
`__os_time`, `__random`, `chan_len`, `chan_try_recv`, also in a function
that it calls, but not in one that says `repeatable`, "The store in a
graph"): the order in which its nodes run cannot change what they
send (Kahn). `parser --emit-graph` says for every graph whether
it does, why not, and which node (`tools/graphview/FORMAT.md`, "checks"),
and the viewer marks that node. A host that a standby starts again must
send the same as before (`dfvm/daemon/DAEMON.md`).

What breaks a graph also in one run is refused: a global that one node
changes and another one uses, or that the copies of a node change, as
under "Graphs" above. For nodes that name hosts it is one warning with the
globals: a daemon runs the nodes of each host in a process of its own, and
a page on one thread, but started as a program the graph runs them all on
several threads. The globals of the libraries (files in `lib/`) are
theirs.

#### Edges that drop values

An edge whose writers must not wait, as one of the events of a user or
of a sensor, says what it does when it is full:

    clicks = chan<Click>(16, full: drop_oldest)
    level = chan<i64>(full: latest)

- `full: drop_new`: a value sent to the full edge is dropped.
- `full: drop_oldest`: the oldest value in the edge is dropped, and the
  new one goes in.
- `full: latest`: the edge holds one value, the newest (size 1, which may
  be left out).

A writer never waits for room in such an edge. A struct that is dropped
goes back to the heap; an edge of `msg` cannot drop (the owner of a
message gives it back), and both ends of such an edge are on one host.
The edge counts what it drops (`--graph-stats`, the live view). A graph
with one is not repeatable, and the search for a graph that waits for ever
leaves it out.

#### Copies in order and by key

The brackets of a node hold its number of copies and its options, `NAME[N,
OPTION, ...]` (without a number, one copy):

    numbers(1000) |> square[4, ordered] |> show      // in the order of the values
    flows |> track[8, by flow_of] |> totals          // each key to one copy

- `ordered`: the results of the copies leave in the order in which their
  values came. A copy gets one value at a time; what it sends before it
  asks for the next is the result of that value, which waits until the
  results of the values before it have gone. At most `2 N + 16` values are
  in work or wait at once. A graph whose copies are ordered can be
  repeatable ("Graphs that repeat").
- `by F`: every value goes to the copy `F(v)` picks: `F` gives a whole
  number, and each one goes to the same copy every time, so a copy may
  keep what it knows of its keys (Flink's `keyBy`). The order of the
  values of one key is kept.
- The node reads one edge. A node on a group of hosts, `spawn` and a graph
  in a graph take neither.
- The other options are `fail:` ("When a node fails"), `state` ("The
  state of a node") and `memo` ("The store in a graph").

#### When a node fails

A failure in a node stops the whole graph: an index outside a slice, a
division by zero, `make` without memory, a contract that does not hold
(status 101), or `graph_fail(text)` (status 1). A node may say otherwise in
its brackets:

    numbers(100) |> parse[fail: skip] |> sink("stdout")
    lines |> parse[4, fail: errors] |> rows
    errors |> sink("stdout")
    events |> session[fail: restart(3, 60000)] |> totals

- `fail: skip`: a function or a part of the library (`map`, `filter`,
  `split`, `route`, `scan`) loses only the value whose call failed; a
  coroutine starts again, a new one with the same arguments and edges,
  which takes the next values.
- `fail: restart(K, MS)`: the same, at most `K` times in `MS`
  milliseconds; one more failure stops the graph.
- `fail: EDGE`: the same, and the text of each failure, `NODE: FILE:LINE:
  ...`, goes to `EDGE`, an edge of strings that the node writes as well.
- `fail: stop` is what a node without the option does.

The scheduler of such a graph runs every coroutine under a guard
(`catch_set` and `catch_jump`, `dfvm/ASSEMBLY.md`), and a part calls `F`
under one of its own: a failure ends the coroutine or the call instead of
the program. What the coroutine held is not given back. A failure in a node
without the option stops the graph as before, with its message. A page has
no guards, and its failures stop the graph. `ordered`, `spawn`, a group of
hosts and a graph in a graph take no `fail:`; a failure in a copy that
`spawn` started stops the graph. A node with `state` keeps what it knew
before the value that failed ("The state of a node").

#### The state of a node

A coroutine whose last parameter is the address of a struct may leave that
struct to the library with `state` in its brackets:

    struct Flows { n: i64, bytes: i64, last: i64 }

    coro track(from: stream<Pkt>, st: *Flows) (to: stream<i64>) {
        for p in from {
            mut st.n = st.n + 1
            mut st.bytes = st.bytes + p.len
            mut st.last = p.at
        }
        yield st.bytes
    }

    graph main {
        packets() |> track[4, by flow_of, state, fail: restart(3, 60000)] |> totals
    }

- The node's arguments leave out the last parameter: each copy gets a
  struct of its own from the library, all 0 at the start.
- A copy gets one value at a time. When it asks for the next value, it is
  done with the last one, and the library copies the bytes of its state
  aside.
- When the copy fails and the node starts it again (`fail: skip`,
  `restart(K, MS)` or `EDGE`), the new coroutine gets the state as it was
  before the value that failed. That value is lost, and what the copy sent
  for it stays sent; without `state` a new copy begins with nothing.
- The struct holds numbers, `bool` and structs of those, as a value that
  goes from one host to another ("Types on the edges"): its bytes are all
  of it. The coroutine reads one edge; with `by F` each key stays with the
  state of its copy. `ordered`, `spawn`, a group of hosts, a graph in a
  graph and a graph that `spawn` starts take no `state`.
- A source may have state too: a coroutine that reads no edge and yields
  the values of one. Its state says what it sends next, so it changes
  the state after the yield:

      struct Next { n: i64 }

      coro numbers(n: i64, st: *Next) (r: stream<i64>) {
          while st.n < n {
              yield st.n
              mut st.n = st.n + 1
          }
      }

  A worker of the library hands its values on to the edge. When the
  source waits to send its next value, all before it is on the edge, and
  the library copies the state aside; a source that starts again after a
  failure, or from a checkpoint ("Checkpoints"), begins with it.

#### A function that gives a Result

A function that gives `Result<T, E>` may write two edges: the payloads of
`Ok` go to the first, those of `Err` to the second:

    fn parse(line: string) (r: Result<i64, string>) { ... }

    graph main {
        good = chan<i64>(8)
        bad = chan<string>(8)
        source("stdin") |> parse |> (good, bad)
        good |> reduce(add, 0) |> sink("stdout")
        bad |> sink("stdout")
    }

With one edge, the edge carries the `Result`s.

#### Record and replay

`PROGRAM --graph-record=FILE ARGUMENTS` keeps in `FILE` what the sources
of the graph gave, the nodes that read no edge, on each edge that only
sources write. `PROGRAM --graph-replay=FILE ARGUMENTS` starts none of them
and sends those values again, in their order. A graph that is repeatable
gives the output of the recorded run, also when its files, its clock or
its connections give other values now. Numbers, `bool`, strings, messages
and structs of numbers go into a record; an edge of slices or addresses is
refused. Both are for a graph that runs as one program.

#### Checkpoints

A graph that runs long may keep its state in a file from time to time,
and go on from there when its program is started again after a crash, a
kill or a reboot of the machine:

    struct Seen { n: i64 }

    coro count(from: stream<Event>, st: *Seen) (to: stream<i64>) {
        for e in from {
            mut st.n = st.n + 1
            yield st.n
        }
    }

    graph main {
        let k: i64 = graph_checkpoint("file:events.ck", 60)
        source("file:events.bin") |> parse |> count[4, by user_of, state] |> sink("file:counts.bin")
    }

- Every `SECONDS` the library takes a checkpoint at a quiet moment: the
  sources hold, and the other nodes take what is on the edges until each
  one waits between two values (on one worker, `graph_threads(1)`, too,
  where the coroutines run in turn). Then nothing runs, and the library
  takes what the edges hold, the state of each copy of a node that has one,
  what each part of the library keeps (the sum of `reduce`, the window of
  `window`, the values that `zip` holds, ...), and where each source and
  each sink of a file is. The sources go on, and the checkpoint replaces
  the one before in the file in one step. The graph stands still for about
  as long as a value takes from a source to a sink, once in `SECONDS`.
- `PROGRAM --graph-checkpoint=file:PATH[,SECONDS] ARGUMENTS` says the same
  from the command line (60 seconds without them) and wins over the
  program; `--graph-checkpoint=off` turns checkpoints off.
- A program that finds a checkpoint at its place when it starts goes on
  from it, when the checkpoint is of the same graph (its nodes with their
  copies and the sizes of their state, its edges with their types and
  sizes) and of the same arguments; a new build of the program, with a
  fix, is the same graph. Else the program stops with a message and
  changes nothing; so it does for a checkpoint that is damaged, a part of
  it missing or a length in it not what it was ("the checkpoint file:PATH
  is damaged"). The checkpoint is the state of the program: whoever can
  write the file says what the graph goes on with. When the graph has
  ended well, the checkpoint is removed.
- What may be in such a graph: functions, the parts of the library but
  `window_ms`, `timeout` and `debounce` (a pause would change what they
  send), nodes with state, `spawn`, and coroutines that keep nothing from
  one value to the next. The compiler sees that a coroutine keeps nothing
  when its body is `let`s, then a loop `for v in E` over one of its
  parameters, then anything, and the loop changes no variable that is
  declared outside it, nor a place through one, and takes no other value
  of `E`. Any other node stops the graph at its start with a message that
  names it: give it `state`, or write it so.
- Sources: `source("file:PATH")` goes on from the first value that it had
  not sent (refused when the size of the file, or its first or its last
  64 KiB before that place, changed), `source("store:NAME")` with the same
  object at the same value, `ticks` with the next tick, and a source with
  state as its state says. `source("stdin")`, sockets and sources of the
  program without state are refused.
- Sinks: `sink("file:PATH")` is cut back to its length at the checkpoint,
  so that every value lands in it once; `sink("stdout")` prints again
  what it printed after the last checkpoint. Sinks of sockets and of the
  store are refused. What a node does besides, a file that it writes
  itself or a request to another server, it does again for the values
  after the checkpoint.
- The values are those that a record takes ("Record and replay"), and
  slices of numbers. `--graph-stats` says how many checkpoints were
  written, and how long the sources held.
- A page and a part of a graph that a daemon runs keep no checkpoints of
  their own: there `graph_checkpoint` does nothing. A daemon keeps the
  checkpoints of a graph over several hosts when its request says
  `"checkpoint"` (`dfvm/daemon/DAEMON.md`, "Checkpoints").

#### The store in a graph

The store (`lib/store.al`) keeps objects that never change, named by the
hash of their bytes, and names that move from one object to the next. A
graph reads and writes it in three ways. A program whose graph uses one of
them has the library without an import: the compiler takes
`lib/graph_store.al` in, which imports `lib/store.al`.

    struct Tile { row: i64, pixels: Ref<f32> }

    fn render(row: i64) (r: Result<Tile, string>) {
        let px: [f32] = make([f32], 4096)
        // ... compute the row into px ...
        let p: Ref<f32> = store_put(px)?        // hashed and written once
        free(px)
        mut r = Ok(Tile { row: row, pixels: p })
    }

    fn brightness(t: Tile) (r: Result<f64, string>) {
        let px: [f32] = t.pixels.view()?        // mapped from the store
        let s: f64 = 0.0
        for v in px { mut s = s + f64(v) }
        t.pixels.done()
        mut r = Ok(s / f64(px.len))
    }

    graph main {
        tiles = chan<Tile>(8)
        sums = chan<f64>(8)
        failed = chan<string>(4)
        rows(48) |> render[0, ordered, memo] |> (tiles, failed)
        tiles |> brightness |> (sums, failed)
        sums |> sink("store:runs/brightness")   // one swap of the name at the end
        failed |> sink("stdout")
    }

The first run renders 48 rows; a second run of the same program renders
none (`examples/store/brightness.al`).

**`sink("store:NAME")`** makes one object of all the values that reach it
and gives it the name `NAME` when the graph has ended:

- On an edge of numbers, `bool` or structs of numbers the object is a blob
  of the values, each as a `[T]` holds it (an `f32` is 4 bytes, an `i64`
  8, a struct its bytes), so `Ref<T>` of the library views it. On an edge
  of references, `Ref<T>` or `StoreObj`, it is a tree whose entries are
  those objects, named `0`, `1`, ... in the order in which they came.
- The blob has the type of its values, spelled by their layout: `[f64]`,
  `[struct{row:i64,sum:f64}]`; the entries of a tree of `Ref<T>` have the
  type `[T]`.
- The name moves once, when the graph has ended with status 0: a graph
  that fails (`graph_fail`, a failed check, a node that waits for ever)
  or is stopped changes no name, and whoever reads the name sees the
  object of the run before or the one of this run, never a half. A name
  that another writer moved meanwhile is read again and moved: the sink is
  the one that writes it.
- A sink of the store has one copy and one host, no group, and does not
  stand in a graph that `spawn` starts. Its edge carries no strings and no
  messages. A blob of structs that hold references does not keep their
  objects from the collector: send the references themselves to a sink.

**`source("store:NAME")`** gives what the name holds when the node
starts: the values of a blob on an edge of numbers, `bool` or structs, the
entries of a tree on an edge of `Ref<T>` (blobs), `Ref<Tree>` (trees) or
`StoreObj` (any). A name that is not set, a tree where the edge takes
values (or the other way round), a blob whose bytes are no whole values,
and a blob or an entry whose type is not that of the edge stop the graph
with a message; an object without a type is taken as it is. The place of
a source or a sink of the store is written as a string in the graph: that
is how the compiler knows that the program needs the store.

**`NAME[memo]`**: a call of the node, its code and the value that it
read, that was done before is not done again: the memo table of the store
has what the node sent for that value, and gives it back. The key of a
call is the id of the program (the SHA-256 of the texts that the compiler
read for it), the name of the function, the type of the value and its
bytes, and, when the code computes with floats or calls an `extern fn`,
the processor of the machine (`aarch64 Apple M5 Max`; on a Mac the chip
also names its GPU), since two processors may differ in the last bits of
a float. So a change of the program runs every call again, another value
runs that call, and a result is used again only where the same bits would
have come out. The compiler takes `memo` only where the same value must
give the same result, and names the rule that a node breaks:

- The node is a function of one value, `map(F)` or `filter(F)`: it reads
  one edge and writes one (two for a function that gives a `Result`). A
  coroutine may keep what it has from one value to the next, and so do
  `reduce`, `scan`, the parts with two edges and the windows; a node with
  `state` does. `spawn` does not take `memo` yet, and `fail:` does not go
  with it (a node that says `memo` stops the graph when it fails). On
  another host or a group of hosts, `@workers[]/render[2, memo]`, the
  machine that starts the graph keeps the calls (below).
- Its code, with the functions that it calls, uses no clock and no chance
  (as a graph that repeats), opens, reads and changes no file, socket or
  process, changes no global and reads none that the program changes
  anywhere. Printing is allowed, but a call that is not done prints
  nothing.
- It calls an `extern fn` only when that one says `repeatable` (below).
- `F` is the name of a function, or a closure that uses no `let` and no
  parameter of the graph: the value of the edge is all that the key
  holds.
- The values that it reads and writes are bytes that mean the same in
  every run: numbers, `bool`, strings, messages and structs of numbers
  (references to the store are such structs).

What reads and writes objects of the store is allowed in such a node,
because an object never changes: `store_put`, `view`, `range` and the
trees of `lib/store.al` say `repeatable`. The names of the store change,
so `name_get` in a node that says `memo` is an error.

    fn stamp() (r: i64) repeatable { ... }
    extern fn amx_op2(op: i64, a: i64, b: i64) (r: i64) repeatable

`repeatable` stands after the results of a function, with its contracts,
or after an `extern fn`: the function gives the same result for the same
arguments and does nothing else that counts, on the word of whoever wrote
it. The compiler does not look into such a function, for `memo` and for
"Graphs that repeat". It is for a library whose function reads files that
never change, or calls the host for a pure computation (the bridge of
`lib/mlx.al`); a program seldom needs it.

- A call that gave `Err` is not kept (a function that gives a `Result` to
  two edges): it runs again the next time.
- A record is a small file of the store (`memo/`): what the node sent for
  the value, in the record itself up to 1024 bytes and else as a blob,
  the objects that the value names, the code, who did the call, when and
  how long it took. `memo` pays for a function that takes milliseconds: a
  call that is remembered costs about 20 microseconds, a new one about
  0.1 ms and 4 KiB of the disk (M5 Max).
- A record whose result is not in the store any more, or names an object
  that is not (a `Ref` in the value that the node sent), is no record: the
  call runs. The collector keeps what the records of the calls that were
  used in the last days name (`dfvm-store gc --keep-days N`, 7), and takes
  the records that nobody used in those days.
- When two copies of the node get the same value at once, the second one
  waits for the first, and takes its result.
- `PROGRAM --graph-stats` and the live view say for each such node how
  many calls the table had and how many ran: `memo 48 hits, 0 misses`.
  `dfvm-store memo` lists the records (the call, the program and the
  function, when, how long it took, the result, by whom), `dfvm-store
  memo --drop TEXT` takes those of a function away.
- The table is in the store of the machine that starts the graph
  (`~/.alang/store`, `ALANG_STORE`), and so are the names of sources and
  sinks of the store, which run there; the name of a sink moves when the
  hub says that every other part of the graph has ended well
  (`dfvm/daemon/DAEMON.md`, "The store").
- A node on another host or on a group of hosts, `@far/render[memo]` or
  `@workers[]/render[2, memo]`, runs its function there, but the calls
  are kept on the machine that starts the graph: the graph has three
  nodes for it (`lib/graph_store.al`, "Memo on another host").
  `render.ask` there looks each value up, and only a value that was not
  done before goes to the hosts, as a message on the edge `render.ask`;
  `render` sends what it gave back on `render.done`, with the processor
  of its host; `render.keep` keeps the record and sends the values on, in
  their order. A second run of the same graph runs such a node on no
  host. With floats the key has the processor of the host that did the
  call, so the first values of a run on hosts of another processor than
  this machine's go to them. `by F` does not go with `memo` on another
  host yet. A program that its user starts has the three nodes too, and
  runs them all itself.
- A page has no store, and a program with the store is not assembled for
  the web (`lib/store.al` asks the kernel for files): a graph that has a
  page among its hosts cannot use these three yet.
- A reference, `Ref<T>`, `Ref<Tree>` or `StoreObj`, names an object of the
  store of one machine: a daemon refuses a graph in which an edge of them
  goes from one host to another. A node on another host gets the data
  itself, a slice or a message that a node here read from the store.

#### A graph for every value (spawn)

`spawn NAME` is a node that reads one edge and starts a new `NAME` for
every value of it: a coroutine of channels, or a copy of a graph with
parameters, whose nodes and edges are its own. `NAME` gets the edges that
the node writes, then the arguments of the node, then the value:

    struct Count { n: i64, steps: i64 }

    coro walk(n: i64) (r: stream<i64>) { ... }     // the Collatz steps from n
    coro label(from: chan<i64>, out: chan<Count>, n: i64) { ... }

    graph steps(out: chan<Count>, n: i64) {
        walk(n) |> map(one) |> reduce(add, 0) |> label(n) |> out
    }

    graph main {
        counts = chan<Count>(16)
        numbers(30) |> spawn steps[8] |> counts
        counts |> reduce(longest, Count { n: 0, steps: 0 - 1 }) |> show
    }

(`examples/lang/graphs/graph_spawn.al`). A server that serves every
connection with a coroutine of its own is a graph of two nodes:

    coro connections(port: i64) (r: stream<i64>) { ... yield fd ... }
    coro echo(fd: i64) { ... __io_wait(fd, 1) ... }

    graph main {
        connections(8090) |> spawn echo
    }

(`examples/lang/graphs/tcp_echo_spawn.al`).

- A coroutine that `spawn` starts has no results; one that yields can be
  a node of a graph that `spawn` starts. A graph that it starts writes
  each edge that is its parameter and reads none.
- `spawn NAME[N]` runs at most `N` copies at once: the next value waits
  until one has ended, and the edge before the node fills up. Without
  `[N]` there is no limit, but with 65,536 coroutines of the graph or more
  `spawn` waits until fewer run. While an edge that the copies write is
  full, the next copy starts only when one has ended: a new one would wait
  for room too.
- Every copy writes the edges of the node: they end when the node has
  ended, after the last value, and every copy that it started has ended.
- The copies are called `NAME#K` for the K-th from 0 (on a group of
  hosts, from 0 on each host), and their nodes `steps#3.walk`: in the
  report of a graph that cannot go on, which has a line for each copy
  that waits, and in the live view.
- When the last coroutine of a copy has ended, its memory goes back: the
  frames of its coroutines (not on a page), its edges and its records. A
  struct that came as the value is the copy's own.
- A copy runs on the host of the node, so the nodes of a graph that
  `spawn` starts name no host. `@left/spawn steps` starts all copies on
  the host `left` when a daemon runs the graph
  (`dfvm/daemon/DAEMON.md`, "Graphs over several hosts").
- `@workers[]/spawn steps[N]` fans the values out over a group of hosts:
  each host starts a copy for each value that it gets, at most `N` at
  once (without `[N]`, as many as the size of the edge that the node
  reads). What a copy sends to the edges of the node is the result of its
  value: it goes on when the copy has ended, all at once. When a host is
  lost, the others start copies for its values, and every result comes
  once ("Groups of hosts" in the same file). Started as a program, all
  copies run in this process, as for any group.
- The copies run on the threads of the graph and add none:
  `graph_threads(n)` sets how many.
- `spawn` is a word only in front of a name on the same line: `spawn(x)`
  and `a |> spawn |> b` are a node of the name `spawn`.

#### The hosts that a node needs

Each daemon runs the same DFVM text and writes the system calls of its
own machine (`dfvm/ASSEMBLY.md`, "System calls"), so a node runs on a Mac
and on Linux alike. Some code runs only where the host has something: the
GPU of a Mac through MLX, file systems in user space, the functions of a
page, a system call of one system, a disk or a card that only some
machines have. A function says so behind its results, a node in its
brackets:

    extern fn amx_matmul(a: i64, b: i64) (r: i64) needs(mlx)   // lib/mlx.al
    fn mount_tiles(dir: string) (r: i64) needs(fuse) { ... }
    fn cpu_temp() (r: i64) needs(linux) { mut r = __syscall(...) }

    graph main {
        frames() |> @gpu/infer |> @nas/save |> watch[needs("ssd")] |> sink("stdout")
    }

- The words: the systems `macos`, `linux`, `freebsd` and `web` (a page),
  the processors `aarch64`, `x86_64` and `wasm`, `fuse` (file systems in
  user space can be mounted, `lib/fuse.al`), `mlx` (the program has the
  functions of MLX, `lib/mlx.al`: a Mac with Apple silicon) and `cuda`
  (an NVIDIA GPU with its driver and the relay of `lib/cuda.al`: Linux),
  and `here`,
  the machine that starts the graph (below). A label in
  quotes, `"ssd"`, is a word that a daemon gets from its user
  (`dfvmd --has ssd`), of small letters, digits and `. _ -`. `A | B` is one
  of them, a comma between two needs says both: `needs(linux | freebsd,
  "ssd")`. Another word, a word in quotes and `needs()` are errors.
- Files, sockets, processes and the store stay on the machine that starts
  the graph; the processor, the GPU and the memory of other hosts are what
  a graph over daemons is for. A node whose code, with the functions that
  it calls (also those of a library that say `repeatable`), opens, reads
  or changes a file, a directory, a socket or a process, mounts, or uses
  the store (`lib/store.al`) needs `here`, and so does a source or a sink
  of the library at another place than `stdout`. Printing, the clock,
  chance, signals and what `lib/host.al` asks of the machine do not count.
  The description says why: `"local":"os_open in load_rows"`, the call of
  the program that leads to it. Such a node on a group of hosts is an
  error (`files, sockets, processes and the store stay on the machine that
  starts the graph, and a node on a group of hosts runs on others (os_open
  in load_rows): load`), and a daemon refuses one on another host. A
  function says `needs(here)` for what the compiler cannot see.
- A node needs what its brackets say and what its code needs, with the
  functions that it calls (a closure, a function of `map(F)` and the
  handlers of a route too, and for `spawn` of a graph the nodes of that
  graph). `infer` above calls `amx_matmul` and needs `mlx`.
- A call inside an `if` that asks the host first does not count, so code
  that chooses at run time runs anywhere: `if host_has("mlx") { ... }`
  (`lib/host.al`, also `!host_has(...)` and its `else`, and `&&`), and an
  `if` that compares `__target_os()` or `__target_cpu()` (both ways).
  `lib/llm` runs its engine of the GPU so: a node that runs a model needs
  no host with MLX.
- Needs that no host has at once are an error: those of one node
  (`a node needs what no host has at once (macos,linux): b`), and those of
  the nodes of one host of a graph (`the nodes of the host far need what no
  host has at once: a needs linux; b needs macos`). `mlx` is macOS on
  aarch64, `cuda` Linux, `web` WebAssembly, and a page mounts nothing.
- `__syscall(N, ...)` with a number written there calls one system: the
  number means another call on the others. The compiler warns unless the
  function says its system in `needs(...)` or the call is inside an `if`
  of `__target_os()`; the calls of every system have names
  (`dfvm/ASSEMBLY.md`, "System calls").

The function of the graph tells `lib/graph.al` what each node needs
(`graph_needs`), and the description of the graph has it for the daemon:
`"needs":"linux|freebsd,ssd"`. A daemon checks the needs of the nodes of
each part against what its machine has before anything of it runs: a host
outside groups that lacks one ends the graph at its start, with the node
and what it needs; on a group the host is left out and the others do the
work (`dfvm/daemon/DAEMON.md`, "Hosts that fit"). Only the hub's own
parts have `here`. Started as a program, a graph checks every node here at
its start:

    graph main: twice needs linux, which this machine lacks (it has macos,aarch64,fuse)

A program without a graph has the needs of `main` in its DFVM text
(`.needs @main`): `dfvm-as` refuses it for a target of another system or
processor, and a daemon whose machine lacks a need refuses to run it.
`__target_has()` is the words that the extern fns of the program need
whose functions are linked in (not stubs of `--host-stubs`): `"mlx"` in a
program that `tools/mlx/build.sh` builds, `""` elsewhere.

#### The live view

Started as `PROGRAM --graph-live=WHERE ARGUMENTS`, a program with a graph
writes a line of JSON about the graph about every 100 ms, and one when
the graph has ended: for every node how many of its copies run, wait for
a value, for room in an edge or for a descriptor, or have ended, and the
share of the time since the line before in each; for every edge how many
values wait in it, how many have gone in, how many a second and how often
it was full; for a `spawn` node how many copies run and how many it
started, and the nodes and edges of its copies summed. The node that
limits the graph says so: it runs at least half of the time and waits
for room less than a fifth of it, while another node waits. A thread
looks at the graph every 2 ms for it, and the runtime counts the values
that go into every channel (`dfvm/ASSEMBLY.md`).

Started as `PROGRAM --graph-stats ARGUMENTS`, it writes a table of the
whole run to the error output when the graph has ended: the same shares
for every node, the values of every edge, how many a second and how often
it was full, and the node that limits the graph. An edge that drops values
(`full:`) says how many it dropped, and a node with `fail:` how many
failures it had, in both. With `--graph-tap` as well, each line of the
live view has the last 4 values that went into each edge of numbers or
`bool`, which the editor writes on the edge while the program runs. The
options stand in front of the arguments of the graph, and all may.
`WHERE` is a descriptor, a number, or a file. A thread of the program
writes the lines; on a page there is none. The format is in
`tools/graphview/FORMAT.md`, "The live view": `tools/graphview` runs a
program so and draws the lines on its graph.

#### Parts of the library

`lib/graph.al` has the nodes that most graphs need, so that a program
writes only its own steps:

    fn double(x: i64) (r: i64) { mut r = x + x }

    graph main {
        source("file:numbers.bin") |> double |> filter(|x| x > 3) |> sink("stdout")
    }

| part | reads | writes | what it does |
|---|---|---|---|
| `source(PLACE)` | | 1 | gives the values of a file, of a connection, of the standard input or of a name of the store |
| `sink(PLACE)` | 1 | | prints the values, or writes them to a file, a connection or a name of the store |
| `map(F)` | 1 | 1 | `F(v)` for every value `v` |
| `filter(F)` | 1 | 1 | the values for which `F(v)` is true (not 0) |
| `reduce(F, FIRST)` | 1 | 1 | one value when its edge has ended: `r = F(v, r)` for every value, from `r = FIRST` |
| `broadcast` | 1 | 1 or more | every value to each of its edges |
| `merge` | 1 or more | 1 | the values of all its edges, as they come |
| `concat` | 1 or more | 1 | all values of its first edge, then all of the second, and so on |
| `split(F)` | 1 | 2 | the values for which `F(v)` is true to the first edge, the others to the second |
| `route(F)` | 1 | 1 or more | every value to the edge with the number `F(v)`, counted from 0; -1 drops it |
| `delay(V)` | 1 | 1 | `V` first, which its edge holds when the graph starts, then the values of the edge it reads |
| `scan(F, FIRST)` | 1 | 1 | `r = F(v, r)` for every value, from `r = FIRST`, and each `r` goes on |
| `zip(F)` | 2 | 1 | `F(a, b)` of one value of each edge, as long as the shorter edge |
| `combine_latest(F)` | 2 | 1 | `F(a, b)` of the newest value of each edge whenever one comes, once both have given one |
| `join(KA, KB, N, F)` | 2 | 1 | `F(a, b)` for every `a` and `b` whose keys `KA(a)` and `KB(b)` are the same, among the last `N` values of each edge, when the later of the two comes |
| `window(N)` | 1 | 1 | the values in slices `[T]` of `N`, the last one shorter |
| `ticks(MS)` | | 1 | 0, 1, 2, ... every `MS` milliseconds, until nobody reads them |
| `window_ms(MS)` | 1 | 1 | a slice `[T]` of the values of every `MS` milliseconds |
| `timeout(MS, V)` | 1 | 1 | the values, and `V` whenever `MS` milliseconds pass without one |
| `debounce(MS)` | 1 | 1 | a value when `MS` milliseconds pass without a newer one: the last of each burst |

    graph main {
        let least: i64 = graph_num(0, 4)
        small = chan<i64>(8)
        large = chan<i64>(8)

        numbers(100) |> split(|x| x < least) |> (small, large)
        small |> reduce(|v, sum| v + sum, 0) |> sink("stdout")
        large |> map[4](square) |> sink("file:squares.bin")
    }

- `F` is a function of the program by its name or a closure. A closure may
  use the `let`s and the parameters of its graph. The compiler checks both:
  one parameter (two for `reduce`: the value, and what the calls before
  gave), their types against the edges, and what `F` gives: a value for the
  edge that the part writes (`map`, `reduce`, `scan`), a `bool` or a whole number
  (`filter`, `split`), a whole number (`route`). A parameter of a closure
  that has no type gets the type of its edge. `F` may also be any other
  expression that gives a function, such as a parameter of the graph; that
  one is not checked.
- The types of the edges around a part follow from `F` and from the nodes
  at their other ends, as for any node. `filter`, `broadcast`, `merge`,
  `concat`, `split`, `route` and `delay` pass values on, so all their
  edges carry one type. `map`, `reduce` and `scan` may change the type: `map(|x: i64| (r: f64) { mut r =
  f64(x) * 0.5 })`.
- `PLACE` is a string. For a source it is `"file:PATH"`, `"stdin"`,
  `"tcp-listen:PORT"`, which waits on that port of this machine
  (127.0.0.1) for one connection, `"tcp:PORT"`, which connects to it,
  `"udp:PORT"`, the datagrams that come to that port, or
  `"listen:PORT"`, the descriptor of every connection to that port, for a
  `spawn` node that serves it and closes it (an edge of `i64`). For a sink
  it is `"stdout"`, `"file:PATH"`, which replaces the file, `"tcp:PORT"`,
  or `"udp:PORT"`, a datagram for every value. For both it is also
  `"store:NAME"`, a name of the store ("The store in a graph"). The compiler checks a place that is written as a string;
  any other expression, such as `graph_arg(0)`, is checked when the graph
  starts.
- `scan` takes `F` and `FIRST` as `reduce` does; `delay` takes a value of
  the type of its edges.
- `zip`, `combine_latest` and `join` read two edges, `(a, b) |> zip(F)`,
  and `F` takes a value of each: `F(a, b)` gives the value of the edge
  they write. `KA` and `KB` of `join` give the keys, whole numbers (`hash`
  of a string is one).
- `window` and `window_ms` write an edge of `[T]` of the `T` that they
  read. Each slice is the reader's, as `make([T], n)` gives one: `free(xs)`
  gives it back. `window_ms` sends a slice every `MS` ms, also an empty one,
  and at the end of its edge what it has.
- `ticks`, `window_ms`, `timeout` and `debounce` wait for time as well as
  for values; a page has no clock for them, and they stop the graph there.
  `ticks` writes `i64`s, and ends when nobody reads them: `(ticks(20), c)
  |> zip(|t, v| v)` gives the values of `c` every 20 ms.
- A source takes 8 bytes for each number, as the value lies in memory (an
  `f64` is its 8 bytes), for a struct the bytes of its fields ("Types on
  the edges"), and drops bytes at the end that are no whole value. On an
  edge of `msg` it gives the bytes as they come, in messages of up to
  64 KiB that end anywhere (from `"udp:PORT"`, a message is a datagram).
  On an edge of `string` it gives each line, without its end (`\n` or
  `\r\n`), as a new string that `str_free` gives back. Slices, addresses
  and enums do not come from a source.
- A sink to `"stdout"` prints each number and each string on a line of
  its own, as `println` does, and the bytes of a message as they are. A
  struct does not print: a function at the end of the chain prints its
  fields. A file or a connection gets 8 bytes for each number, the bytes
  of a struct, the text of a string and a new line, and of a message its
  bytes. Slices, addresses and enums do not go into a sink. A sink frees
  the messages that it gets, and `broadcast` gives each of its edges a
  message and a struct of its own.
- A part that cannot go on stops the graph, as `graph_fail` does: `graph
  main: source: cannot open the file numbers.bin`. So do a port where
  nobody listens and a `route(F)` whose number is no edge. When the other
  side of a sink is gone (a connection or a pipe that is closed), the sink
  ends, and with it the nodes that write to it.
- A part has copies and a host like any node: `map[4](F)`, `@left/map(F)`.
  With copies the values leave in another order. `map`, `filter`, `split`,
  `route` and `broadcast` also run on a group of hosts (`@HOST[]/`);
  `reduce` and `scan` keep what they have from one value to the next and
  do not.
- The parts hand the values on in batches of up to 64, so a chain of parts
  is fast even when each step is small. A run of functions of one value,
  `map` and `filter`, each with one copy, no host and no options, whose
  values are numbers, `bool` or strings, and whose edges between them have
  one writer and one reader, runs as one node: each step goes over a whole
  batch, and the values make no hop between the steps (10 million numbers
  through a function, `map` and `filter`: 0.46 s instead of 0.73 s).
  `--emit-graph` keeps every node and says which run it is in ("fused");
  the run is called `inc+map+filter` in the live view. `parser --fuse=0`
  leaves the nodes as they are.
- A page has the files and the input that it was given (`web/alang.js`),
  and no sockets: a source or a sink with `tcp:` or `tcp-listen:` stops
  the graph there. In a graph that a daemon runs on several hosts,
  `source("stdin")` is not there: the standard input of such a part is its
  link to the daemon.

#### A route as a node

A route of the program is a node that reads one edge:

    fn small(x: i64) (r: i64) { mut r = x }
    fn middle(x: i64) (r: i64) { mut r = x / 10 }
    fn large(x: i64) (r: i64) { mut r = x / 100 }

    route size {
        v if v < 10 => small,
        v if v < 100 => middle,
        _ => large
    }

    graph main {
        few = chan<i64>(8)
        some = chan<i64>(8)
        many = chan<i64>(8)
        numbers(1000) |> size |> (few, some, many)
        ...
    }

- With an edge for each arm, a value goes to the edge of the first arm
  whose condition holds: the edge gets what the handler of that arm gives
  for it, here `small(v)`.
- With one edge, `numbers(1000) |> size |> show`, that edge gets what the
  handlers give.
- A value that no arm takes is dropped (a route without `_`).
- Its handlers are functions of one value that give one. The edge that the
  route reads has the type of their parameter, which may be a struct or a
  slice, and each edge that it writes the type of what its handler gives:
  one word, so no struct and no slice.
- A route as a node has no arguments. It has copies and a host like any
  node, and runs on a group of hosts.

`route(F)` of the library sends the values on as they are, to the edge
whose number a function gives; a route of the program names its edges by
conditions and changes the values with its handlers.

### select

`select` waits until one of its arms can go, and runs it:

    select {
        job <- jobs => work(job),          // takes a value of jobs
        results <- r => sent(),            // puts r into results
        _ <- quit => mut going = false,    // takes a value, and no name
        after(100) => tick(),              // 100 ms and no arm could go
    }

- `NAME <- CHANNEL` takes a value of the channel into a new variable of
  the arm (`_` gives it no name); `CHANNEL <- VALUE` puts the value into
  the channel. The left of `<-` is a channel when it is a variable or a
  global of the program (or a field, `p.out`), else the name of a new
  one. A channel is a `chan<T>`, or a `stream<T>` parameter that a
  coroutine reads; its values may be structs and slices, as with
  `chan_send` and `chan_recv`.
- The channels and the values to send are found once, in their order,
  when the select starts. Then the arms are tried in their order, and
  the first one that can go runs: put the one that matters most first.
- `_ => ...` runs when no arm can go at once: the select does not wait.
  `after(MS) => ...` runs when no arm could go for `MS` milliseconds.
  A select has at most one of each, and not both.
- A closed channel lets no arm go: one that is empty has no value for a
  receive, and one that is closed takes no send. When every channel of a
  select is closed and it has no `after` or `_`, it ends without running
  an arm, as `for v in c` ends.
- In a coroutine that a scheduler runs, the select waits as `chan_recv`
  does: the coroutine is put on the waiting list of every channel of
  the select, and with `after` on the times of the scheduler, and any of
  them lets it go on; the thread runs other coroutines meanwhile, and
  sleeps when none can run. Elsewhere (in `main`, in a function) the
  thread sleeps until a channel lets it go on, or, with `after`, looks
  again every millisecond.

The compiler makes the select a record on the heap and a call of the
builtin `__select` (dfvm/ASSEMBLY.md, "select"), whose result says which
arm went; `__select_try` does the same without waiting.

### Waiting for descriptors

A coroutine waits for a socket, a pipe or a terminal with
`__io_wait(fd, events)`: the events of `poll(2)`, 1 data to read and 4
room to write. It gives the events that came (also 8 an error, 16 the
other end hung up) or a negative error number. While the descriptor is
not ready the coroutine yields, and its scheduler resumes it when `poll`
finds it ready; the scheduler polls every waiting descriptor at once and
sleeps in `poll` when no coroutine can run. So one thread serves many
connections, each with a coroutine that reads and writes as if it were
alone:

    import "lib/net.al"

    coro echo(fd: i64) (r: stream<i32>) {
        let buf: i64 = __malloc(4096)
        let go: i64 = 1
        while go == 1 {
            let e: i64 = __io_wait(fd, 1)
            let n: i64 = net_recv(fd, buf, 4096)
            if n > 0 {
                let k: i64 = net_send(fd, buf, n)   // lib/http.al keeps what is not sent yet
            }
            if n == 0 || (n < 0 && net_again(n) == 0) {
                mut go = 0                          // closed, or an error
            }
        }
        let f: i64 = net_close(fd)
        yield 0
    }

    coro listener(q: i64, sfd: i64) (r: stream<i32>) {
        while 1 == 1 {
            let e: i64 = __io_wait(sfd, 1)
            let fd: i64 = net_accept(sfd)
            while fd >= 0 {
                __sched_spawn(q, __coro_create(echo, fd))
                mut fd = net_accept(sfd)
            }
        }
        yield 0
    }

    fn main() (r: i64) {
        let q: i64 = __sched_create()
        __sched_spawn(q, __coro_create(listener, q, net_listen(net_ipv4("127.0.0.1"), 8000, 128)))
        __sched_run(q)
        mut r = 0
    }

`__io_wait_until(fd, events, t)` waits the same way until the time `t`
of `__clock_ns()` at most: it gives the events that came, 0 when `t`
came first, or a negative error number. The scheduler wakes the
coroutine at that time, so a server closes a connection that opens and
says nothing. Programs write `io_wait_read(fd)` and `io_wait_write(fd)`
for `__io_wait`, and `io_wait_read_for(fd, ms)`,
`io_wait_write_for(fd, ms)` (milliseconds from now) and
`io_wait_read_until(fd, t)`, `io_wait_write_until(fd, t)` (a time of
`time_clock_ns()`, for one limit over several waits) for
`__io_wait_until`.

The sockets are without blocking, so that a call gives "not now"
(`net_again`) instead of waiting. A wait stands in the coroutine itself:
a function called by a coroutine cannot yield, and `__io_wait` in a
function makes the whole thread wait in `poll`. So the libraries try and
say "not now", and the coroutine waits and tries again. The libraries:

- `lib/buf.al`: buffers of bytes that grow.
- `lib/net.al`: TCP sockets, without blocking (`net_listen`,
  `net_accept`, `net_recv`, `net_send`, `net_close`, `net_gone`), over
  IPv4 and IPv6: addresses of 16 bytes, an IPv4 one mapped into IPv6
  (`net_ip_parse`, `net_ip_text`, `net_listen_at`, `net_peer` for the
  other end of a connection), networks (`net_cidr_parse`, "10.0.0.0/8",
  "fd00::/8", "all") and access lists of them, where the first rule that
  holds an address decides (`net_acl_new`, `net_acl_add`,
  `net_acl_allows`).
- `lib/http.al`: the server side of HTTP/1.1: requests one after the
  other on a connection, responses whole or in chunks (server-sent
  events).
- `lib/json.al`: JSON parsed into a tape of nodes, and written.
- `lib/spawn.al`: `spawn(q, c)` in place of `__sched_spawn` gives the
  memory of the coroutine back when it has finished.
- `lib/proc.al`: programs in processes of their own (`proc_start`), whose
  output and end a coroutine waits for with `__io_wait`.
- `lib/sha256.al`: SHA-256.
- `lib/msg.al`, `lib/graph.al`: messages and graphs (above).
- `lib/ws.al`: the server side of WebSocket on a connection of
  `lib/http.al`.
- `lib/tls.al`: TLS 1.3 with post-quantum key exchange: the server side,
  between the socket and `lib/http.al` or `lib/ws.al`, and the client
  side, which checks the server's certificates with `lib/x509.al`
  (`docs/guide/libraries.md`, "TLS").
- `lib/dns.al`: names to addresses with the name servers of
  `/etc/resolv.conf`; it waits with `poll`, so it holds the thread.
- `lib/httpc.al`: the client side of HTTP/2 and HTTP/1.1; a coroutine
  waits on `hc_fd` for `hc_events` and calls `hc_step`
  (`docs/guide/libraries.md`, "The HTTP client").

`lib/llm/serve.al` uses them for an HTTP server with
OpenAI's chat completions, and `dfvm/daemon/dfvmd.al` for a daemon that
runs programs.

## Addresses

`*T` is the type of an address of a value of type `T` in memory. `make(T)`
makes one, all 0, and gives its address:

    struct Node { val: i64, next: *Node, at: Point }

    let n = make(Node)            // a *Node
    mut n.val = 5                 // a field of the struct at the address
    mut n.next = make(Node)
    mut n.next.at.y = 7           // from address to address
    let copy = *n                 // the whole struct
    mut *n = Node { val: 6 }
    let y = &n.at.y               // a *i64: the address of one field
    mut *y += 1
    free(n)

| | |
|---|---|
| `make(T)` | new memory for a `T`, all 0; `T` is any type |
| `p.x` | the field `x` of the struct at the address `p` |
| `*p` | the value at the address `p` |
| `p[i]` | the `T` that lies `i` times the size of a `T` behind `p`, without a check |
| `&PLACE` | the address of a place in memory: `&p.x` and `&p.x.y` of an address `p`, `&s[i]` of a slice, `&*p` |
| `free(p)` | gives the memory of `make(T)` back; nothing for the address 0 |
| `free(s)` | gives the memory of the slice `s` of `make([T], n)` back, whole |

- A variable has no address: `&x` is an error, and so is `&a.x` for a
  struct variable `a`. A value that others change through its address is
  made with `make(T)`, or is an element of a slice.
- `&p.w` is an error for a field of a type smaller than 8 bytes (`i32`,
  `bool`, `f32`, ...), which takes a whole word in its struct.
- `*p` and `p[i]` read and write with the size of the type: 4 bytes for a
  `*i32`, as an element of a `[i32]`.
- 0 is the address of nothing: `while n != 0 { mut n = n.next }`. An
  address is compared with another one of its type. Reading or writing at
  the address 0 ends the program with a signal.
- Nothing checks how long an address is good. After `free(p)`, `p` must not
  be used, and an address from anywhere but `make(T)` must not be given to
  `free`; nor a slice from anywhere but `make([T], n)`, or a part of one.
  Memory that is never given back stays until the program ends.
- `make(T)`, `make([T], n)`, `__malloc(n)` and the strings that the
  program joins or writes (`format`, `__str_cat`, `__str_fmt_int`, ...)
  take their memory from one heap: up to 32768 bytes a piece of 16 bytes
  or more, larger ones whole pages of the kernel. What `free` gives back
  is used again for the next memory of that size.
- A `*` or `&` at the start of a line begins a new statement or
  expression, so `*p` may be the last line of a function. An expression
  that goes on in the next line ends its line with the operator, or stands
  in parentheses ("Lines").

Any thread may make and free memory. There are no references that the
compiler checks (`&mut`, as in Rust), and `x as T` is not built: `TYPE(x)`
converts ("Types").

### Regions

`region { ... }` is a block whose memory goes back as a whole at its end.
In it, `make(T)`, `make([T], n)` and the strings that the program joins
or writes (`format`, `__str_cat`, `__str_fmt_int`, `__str_fmt_u64`,
`__str_fmt_f64`, `__str_fmt_f32`) take their memory from an arena of the
block, and nothing gives it back one by one. The block ends at its `}`,
and also when `return`, `break` or `continue` leaves it; then the arena
goes back, with everything in it.

    for line in lines {
        region {
            let words = make([string], 8)
            let key = __str_cat("k:", __str_fmt_int(n))
            mut words[0] = key
            ...
            mut total = total + count(words)    // a number leaves
        }
    }

A region suits the work on one value at a time: what is made for it goes
when the value is done. The compiler sees to it that nothing that may lie
in the arena outlives the block. A value that holds an address (a string,
a slice, a `*T`, a struct with one of those, a channel, a function value)
and that may come from the region cannot

- go into a variable from outside the region (`mut x = ...` where `x` was
  declared before the block, a global, or a result of the function);
- be the value of `return`, `yield` or the last line of the function;
- go into memory that does not surely belong to the region: a field or an
  element of `p` is fine only when `p` is a variable of the region that
  `make` there gave and that no `mut` changes;
- go to a channel, a new coroutine or a thread (`__chan_send`,
  `__coro_create`, `__thread_spawn`, ...), which may use it later;
- be given to `free`.

A value may come from the region when it is made there, read from a
variable of the region, or given back by a call that one of those went
into (the compiler does not look into the function: it may give back
what it got). Numbers, `bool` and structs of them leave the region
freely. The check does not follow an address that went through a number
(`i64(p)`, `.ptr`) or `__mem_store`, nor what a function keeps of an
address that it was given; those are the program's to get right, as with
`free`. A function that the block calls takes its memory as before, from
the heap, and so does a closure: only what is written in the block itself
comes from the arena. Regions may be nested, and each one goes back at
its own end. A kernel fn has no region.

A library takes its memory from the region when the program gives it
`region_arena()`, the arena of the innermost region block around the
call, a `*u8` (an error outside a region block, and in a closure, whose
`make` takes the heap). `lib/vec.al`, `lib/map.al` and `lib/set.al` do so
with `Vec::new_in(region_arena())` and the like, and take their pieces with
`__arena_take`; what is made of the arena is the region's for the check
above, so such a list cannot leave the block either.

What must outlive the region is made before it, or copied out byte by
byte, for example into a buffer of `lib/buf.al` made before the region.
An arena starts with 256 bytes and grows by chunks that double up to
64 KiB; a piece of more than 16 KiB gets its own.

## Div/Mod operation

    let q = x / y
    let r = x % y

A quotient of whole numbers is cut toward zero, and the rest has the sign
of `x`: `-7 / 2` is -3 and `-7 % 2` is -1. When `y` is 0 the program writes
the place on the standard error and stops with exit status 101, on every
processor:

    model.al:42: division by zero

The compiler leaves the check out when `y` is a number in the source. The
option `--no-div-check` leaves out all of them; what a division by 0 gives
then depends on the processor. The lowest `i64` divided by -1 is itself,
with the rest 0. A float divided by 0.0 is an infinity or NaN.

A function that gives both has two results ("Several results").

## if and match

`if C { ... } else if D { ... } else { ... }` runs one block. `match`
compares a value with its patterns, from the first, and runs the arm of the
first one that fits:

    match n {
        0 => println("zero"),
        -1 => println("minus one"),
        10 => {
            println("ten")
            mut tens += 1
        }
        _ => println("many"),
    }

- A variant of an enum holds no value, one value of any type (a number,
  a struct, a slice), or several, which are written in its parentheses
  as its values are: `enum Shape { Dot(Point), Outline([Point]), Rect(i64,
  i64), None }`, and `Rect(3, 4)` is a value of it.
- A value of an enum is a value like a struct, and takes no memory: the
  number of its variant, then the words of the values that the variant
  holds, as many as the largest values of a variant take (a `Dot(Point)`
  of the enum above is three words, and so is `None`). It is copied by
  assignments, as an argument and a result, into fields, elements,
  channels and closures. A value whose words are all 0 (`let s: Shape`,
  an element of `make([Shape], n)`) is the first variant with a value of
  0. An enum whose variants hold no value is one word, the number of the
  variant, which `i64(c)` gives. An enum cannot hold itself; a variant may
  hold the address of one (`*List`, from `make(List)`).
- An arm is one statement or a block. Arms are separated by `,` or a new
  line.

A pattern is one of these, and a pattern may stand in another where a
value of a variant or a field is taken apart:

| Pattern | Takes |
|---|---|
| `5`, `-1`, `'a'`, `true`, `"abc"` | that number, character, `bool` or string (by its bytes); the name of a constant is its value |
| `'0'..='9'`, `0..10` | a whole number or a character from the first to the last (`..=`) or before the last (`..`); a `u64` is compared without a sign |
| `Circle`, `Square(side)`, `Rect(w, h)`, `Rect(_, 0)` | the variant, and its values with the patterns in the parentheses, one for each value; `Square` alone takes the variant with any value |
| `Point { x: 0, y }`, `Point { x, .. }` | a struct, and its fields with their patterns; a field alone takes its value under its name; `..` leaves the other fields out, and without it every field has a pattern |
| `n`, `side` | any value, under that name in the arm: a name that begins with a small letter or `_` and is no variant and no constant |
| `A \| B \| C` | a value that one of them takes; the alternatives take the same names, of the same types |
| `_` | any value, and gives it no name |

    match s {
        Rect(w, h) if w == h => square(w),      // if COND: a guard
        Rect(w, _) | Line(w) => wide(w),
        Circle(0) => dot(),
        Circle(r) => round(r),
        Text(Label { size: 1..=9, .. }) => small(),
        Some(Rect(w, h)) => ...,                // inside one another
        _ => other(),
    }

- An arm may have a guard after its pattern, `if COND`: it runs when the
  value fits the pattern and `COND`, with the names of the pattern, is
  true; else the next arm is tried.
- The patterns of one `match` are of the type of its value. A float is
  no pattern; compare it in a guard.
- An arm that can never run is an error: one after `_` or a name, or one
  whose values the arms before it all take (`this arm never runs: the arms
  before it take every value it takes`). An arm with a guard takes none
  for this, since its guard may be false.
- Every `match` has an arm for every value, without a guard: for every
  variant of the enum and for all of its values, `true` and `false`,
  every value of the fields of a struct, or `_` or a name. A match of
  numbers or strings needs `_` or a name. One without is an error that
  names a variant without an arm (`a match needs an arm for every
  variant, or _ for the rest; this one has none for: Empty`), or one
  some of whose values have none; `_ => {}` is the arm for values that
  need nothing.

### if let, while let and let ... else

`if let PATTERN = VALUE { ... } else { ... }` runs its block with the
names of the pattern when the value fits it, and the `else` when it does
not; it gives a value as `if` does. `while let PATTERN = VALUE { ... }`
runs the block as long as the value, read again before every turn,
fits. `let PATTERN = VALUE else { ... }` takes the value apart into
variables that the rest of the block sees, or runs the block of the
`else`, which leaves: it ends with `return`, `break` or `continue`.
`let PATTERN = VALUE` without `else` takes a pattern that every value
fits, such as the fields of a struct. Such a `let` begins with the
pattern of a variant or of a struct (`let Some(v)`, `let Point { x, y }`).

    if let Some(i) = find(xs, k) {
        println(i)
    } else {
        println("none")
    }
    while let Some(job) = next(queue) {
        run(job)
    }
    fn first_word(s: string) (r: Option<string>) {
        let Some(at) = find_space(s) else { return None }
        mut r = Some(str_part(s, 0, at))
    }
    let Point { x, y } = p

### Their value

`if` and `match` give a value behind `let NAME =`, `mut PLACE =` and
`return`, and as the last statement of a function that does not assign its
result. The value is the last expression of the branch that ran:

    let sign = if n < 0 { -1 } else if n == 0 { 0 } else { 1 }

    let text: string = match n {
        0 => "zero",
        1 => "one",
        _ => "many",
    }

    fn area(s: Shape) (r: i64) {
        match s {
            Circle(d) => d * d * 3 / 4,
            Square(side) => {
                let a = side * side
                a
            }
        }
    }

Every branch gives a value or leaves with `return`, `break` or `continue`.
The `if` needs an `else`; the `match` has an arm for every value, as every
`match` does. Elsewhere, such as in an argument or an operand, `if` and `match` are
errors.

## Range operators

    0..10       // 0 to 9
    0..=10      // 0 to 10

A range stands in `for i in a..b`. A part of a slice is `s[a..b]`, `s[a..]`,
`s[..b]` or `s[..]`. The forms that leave out the first number (`0!..10`,
`0!..=10`) are planned.

## Precedence of operators

1. `()`, `[]`, `.`, `?`
1. `!`, unary `-`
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
1. range (`..` `..=`; non-associative)
1. pipe `|>` (left-associative)
1. `return` / `yield` / keyword constructs
1. `let` / `mut`
1. `,`

The bitwise operators `&`, `^` and `|` bind tighter than the comparisons,
as in Rust and unlike C: `a & 6 == 2` means `(a & 6) == 2`.

`&&` and `||` stop early: `a && b` does not compute `b` when `a` is
`false`, and `a || b` does not when `a` is `true`. So
`i < s.len && s[i] > 0` is safe, and `ok && send(x)` as a statement calls
`send` only when `ok` holds. Both sides are `bool`s. `&` and `|` always
compute both sides, and in a `kernel fn` so do `&&` and `||`, which there
work on the bits of two comparisons.

`and` and `or` are not operators, as in Rust: `if a == 2 and b < 3` is a
compile error that says to write `&&` (and `||` for `or`). `and` and `or`
are still names.

## The `!` operator

`!` is the only not operator, as in Rust. There is no `~`.

- On a `bool`, `!x` is the logical not: `!true` is `false`.
- On an integer, `!x` is the bitwise not, every bit flipped: `!0` is `-1`
  and `!5` is `-6`.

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
variable. Without one it gives nothing.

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

A slice or a struct is taken over as a whole. A closure cannot use the
variable it is being stored in (`let f = |n| f(n - 1)`): it has no value
yet when the copy would be made, and that is an error with its name. A
closure that must call itself gets itself as an argument, or is written as
a function.

A closure that took variables over lives in memory that the program never
gives back, a few bytes for each closure that is made. It can be called,
kept and passed on like any function value, and a part of a graph takes
one (`map(|x| x + k)`), but it is not a function for `coro_create` or the
scheduler.

### The type of a function value

`fn(T, U) (R)` is the type of a function value that takes a `T` and a `U`
and gives an `R`; `fn(T)` gives nothing, `fn() (R)` takes nothing. A
parameter, a result, a variable, a global or a field may have such a type:

    fn apply(f: fn(f64) (f64), x: f64) (r: f64) { mut r = f(x) }
    fn adder(k: i64) (r: fn(i64) (i64)) { mut r = |x: i64| x + k }

    println(apply(|v: f64| v * 2.0, 1.5))     // 3.0
    let add5 = adder(5)
    println(add5(37))                         // 42

- It holds a function of the program or a closure whose parameters have
  those types (a parameter of a closure without a type fits any) and whose
  result has that type. Another one is an error: `expected fn(f64) (f64),
  and this is fn(i64) (i64)`. A function type in a function type is
  compared the same way: `fn(i64) (fn(i64) (i64))`.
- A call through it is checked as a call of a function: the number of the
  arguments, their types, whole numbers into float parameters, structs and
  slices as their words, and the type of the result.
- The compiler also knows the type of a variable that got a closure or the
  name of a function (`let half = |x: f64| x / 2.0`).
- A call `f(x)` through a variable or a parameter of a function type
  calls that value also when the program has a function named `f`: the
  variable hides the function where it is seen. A variable of another
  type does not, so `f(x)` still calls the function there.
- A call through a variable that is a number (`f(x)` with `f: i64`) is an
  error: `this is a variable of the type i64, not a function`. A function
  value still goes into an `i64`, where libraries keep callbacks, and
  `__call_fn(f, args...)` calls it without any check: its arguments are
  passed as they are, a whole number where the function wants a float
  included.

## f32 and f64

A float variable holds 64 bits. One of type `f64` holds a double; one of
type `f32` holds the double of an f32 number, and every `+ - * /` of the
type `f32` is rounded to f32 when it is done. The results are those of
32-bit float arithmetic without fused multiply-add: the same bits as C
`float` or `numpy.float32`.

    let a: f32 = 0.1          // the f32 nearest to 0.1
    let b: f32 = a + a * 3    // a * 3 and the sum are each rounded to f32
    let c: f64 = a + 0.1      // f64: a is exact as a double
    let n: i64 = i64(b * 100.0)   // 40: the fraction is dropped

The type of `+ - * /` and of a comparison is `f64` when one side is an
`f64`, else `f32` when one side is an `f32`. A float literal next to an
`f32`, or where an `f32` goes, is the f32 nearest to the literal (not the
nearest double rounded again); a float literal alone is an `f64`. A whole
number next to a float becomes a float.

A value that goes into an `f32` is rounded to f32, and a whole number that
goes into a float becomes one ("Types"). `__f64_bits(x)` is the 64 bits of
a float as a whole number, and `__f64_from_bits(n)` the float with these
bits.

Float literals: `1.5`, `2.`, `.5`, `1e-6`, `2.5E3`. The compiler finds
the nearest double and the nearest f32 of a literal itself, with ties to
even; a literal too large for the type it is used as is an error.

`bf16` is not a type of a value: it is the element type of a slice
`[bf16]` (two bytes each, the upper half of an f32). Reading an element
gives an f32; storing one rounds the value to the nearest bf16, ties to
even (a NaN stays a NaN).

## Slices

A slice `[T]` is a view of `n` elements of type `T` that lie one after
the other in memory: two words, the address of the first element and the
number of elements. The elements have any type but a vector: numbers
(`bf16` among them), texts, structs, slices, addresses.

    let xs: [f32] = make([f32], 1024)   // new memory, all 0
    let w: [bf16] = view([bf16], p, n)  // the n elements at address p
    mut xs[0] = 1.5
    let y: f32 = xs[0] * 2
    let n: i64 = xs.len                 // the number of elements
    let p: i64 = xs.ptr                 // the address of xs[0]
    let part = xs[2..10]                // elements 2 to 9, the same memory
    let rest = xs[2..]                  // also xs[..10], xs[..]

`[a, b, c]` is a new slice of these values, in new memory as `make`
takes it:

    for n in [0, 1, 3, 55] { println(n) }
    let xs = [10, 20, 30]               // [i64]: a number written as such
    let f = [1.5, 2, 3.25]              // [f64]
    let b: [u8] = [1, 2, 250]           // the slice that is wanted: [u8]
    let ps = [Point { x: 1, y: 2 }, Point { x: 3, y: 4 }]
    let rows: [[u8]] = [[1], [2, 3]]

The elements have the type of the first one, an `i64` for a whole number
written as such and an `f64` for such a float, unless a slice type is
wanted where the value goes (a `let`, `mut` or parameter of that type, a
result): then they are of its element type. The others must be values of
that type, as for a `let` of it. A `,` may follow the last element; `[]`
is an error (`make([T], 0)` is an empty slice).

`make([T], n)` and `[a, b, c]` take new memory, which `free(xs)` gives
back (see "Addresses"); `view([T], address, n)` looks at memory the program has
already: from `__malloc`, a mapped file (`__os_map_file`), or another
slice's `ptr`. A slice owns nothing and copies nothing: `mut b = a` and a
part `a[i..j]` share the elements of `a`, and after `free(a)` neither may
be used.

An element is read and written with the size of its type. A whole number
stored into a smaller element keeps its low bytes; reading `i8`, `i16`,
`i32` extends the sign, reading `u8`, `u16`, `u32` does not. `[f32]` and
`[bf16]` elements are f32 values, `[f64]` elements f64 values. An element
of any other type takes 8 bytes for each of its words:

    let ps = make([Point], 4)
    mut ps[2] = Point { x: 5, y: 6 }    // a whole struct
    mut ps[2].x += 1                    // one field of it
    let p = &ps[2]                      // its address, a *Point
    for q in ps { println(q.x) }        // q is a copy
    let rows = make([[i64]], 3)         // slices of different lengths
    mut rows[0] = make([i64], 10)

`xs[i]` checks that `0 <= i < xs.len`, and `xs[a..b]` that `a <= b <=
xs.len`. `make([T], n)` checks that `n` is 0 or more, that `n` elements
take at most 2^48 bytes, and that there is memory for them: else the slice
would be longer than its memory, and `xs[i]` would write anywhere. When a
check fails the program writes the place and the numbers on the standard
error and stops with exit status 101:

    model.al:42: index 7 out of range for length 7
    model.al:43: range end 11 out of range for length 10
    model.al:44: range starts at 5 but ends at 4
    model.al:45: no memory for -3 elements of 8 bytes

The compiler option `--no-bounds-check` leaves the checks out.

A slice can be a local variable, a global (declared `let G: [T]` with no
value: it starts empty, address 0 and length 0), a parameter and the
result of a function; a function gives a slice as its last expression or
with `return`, like any other result. A closure takes a copy of a slice
of the function around it (the two words; the elements are shared), and
it can take and give slices like a function:

    let tail = |s: [f32], k: i64| (o: [f32]) { mut o = s[k..] }
    let head = |s: [f32]| s[..2]
    let t: [f32] = tail(xs, 3)

A slice argument of a call of a function value is its two words, and a
struct argument the words of its fields, so the closure must declare that
parameter with its type. A call gives a slice or a struct when the
variable got a closure with such a result where it was declared (`let tail
= |...| (o: [f32]) ...`), as for a float result.

A field of a struct can be a slice; it takes two words of the struct,
the address and the length:

    struct Buf {
        id: i64,
        data: [f32],
    }
    let b: Buf = Buf { id: 7, data: make([f32], 4) }
    mut b.data[1] = 2.5
    mut b.data = b.data[1..]
    let n: i64 = b.data.len

`for x in s` runs its block for every element of `s`, from the first;
`x` has the type of an element as a value (`f32` for `[f32]` and
`[bf16]`, `f64` for `[f64]`, a whole number for the others). The address
and the length of `s` are taken once before the loop, so setting the
variable `s` in the block does not change the loop; `break` and
`continue` work as in `for i in a..b`. A `for` over anything but a range
`a..b`, a slice or a channel ("Several processors") is an error.

    let total: f32 = 0.0
    for x in xs {
        mut total = total + x
    }

Not built yet: comparing slices. Where one word is expected
(`println(xs)`, arithmetic, a builtin) a slice is an error: use `xs.ptr`
or `xs.len`.

The interpreter of the compiler (`--run-dfvm`) runs programs with
slices: `make` takes memory from a block of 64 MiB of its own, and a
failed check of an index stops it with the same line and status 101 as
machine code. A slice it runs must come from `make` or from another
slice; an address from elsewhere (`__os_map_file`, a string) is machine
code only.

## Kernel functions

`kernel fn` declares a kernel function: a function which may compute
with vectors of 256 bits. It is called like any other function. The
machine code of every function keeps its values in registers where it
can (`dfvm/ASSEMBLY.md`, "Register functions"); a kernel function has
more registers for its locals, and the assembler counts the turns of its
loops.

    kernel fn dot(a: [f32], b: [f32]) (r: f32)
    {
        let acc: f32x8 = 0.0
        let i: i64 = 0
        while i + 8 <= a.len && i + 8 <= b.len {
            mut acc = acc + load(f32x8, a, i) * load(f32x8, b, i)
            mut i = i + 8
        }
        let s: f32 = sum(acc)
        while i < a.len && i < b.len {
            mut s = s + a[i] * b[i]
            mut i = i + 1
        }
        mut r = s
    }

A kernel function is a leaf: it calls no function (only the operations
below, and `sqrt`, `popcount`, `clz`, `ctz` and `prefetch`), does not
allocate, print or yield, and is machine code or
WebAssembly (not `--dfvm` bytecode, not the interpreter). On the web
(`--target=web`) its vectors are pairs of the 128-bit vectors of
WebAssembly (SIMD128), with the same bits as the machine code. `kernel` is a word of its own
only in front of `fn`.

The vector types are types of the locals of a kernel function only, not
of parameters, results or globals:

| Type | Lanes |
|---|---|
| `f32x8` | 8 `f32` |
| `i32x8` | 8 whole numbers of 32 bits |
| `i8x32` | 32 whole numbers of 8 bits (signed) |
| `i16x16` | 16 whole numbers of 16 bits (no operations yet) |

| Operation | Gives |
|---|---|
| `a + b`, `a - b`, `a * b`, `a / b` | `f32x8`: lane by lane, each lane rounded to f32 once (no fused multiply-add); a number on one side is in every lane |
| `a + b`, `a - b`, `a ^ b` | `i32x8`: lane by lane, in 32 bits |
| `rotl(a, K)` | `i32x8`: the 32 bits of every lane turned left by `K`, a number from 1 to 31 |
| `-a` | `0 - a` |
| `load(f32x8, s, i)` | `s[i]` to `s[i + 7]` of an `[f32]`, or of a `[bf16]` made f32 |
| `load(i32x8, s, i)` | `s[i]` to `s[i + 7]` of an `[i32]` or a `[u32]` |
| `load(i8x32, s, i)` | `s[i]` to `s[i + 31]` of an `[i8]` |
| `store(s, i, v)` | `v` into `s[i]` to `s[i + 7]` of an `[f32]`, or an `i32x8` into an `[i32]` or a `[u32]` |
| `min(a, b)`, `max(a, b)` | `a < b ? a : b` and `a > b ? a : b`, lane by lane (`f32x8`) |
| `sqrt(a)` | lane by lane (`f32x8`) |
| `sum(a)` | the lanes of an `f32x8` (an `f32`) or of an `i32x8` (in 32 bits) added in halves: lane `j` and lane `j + 4`, then `j + 2`, then `j + 1` |
| `hmax(a)` | the largest lane of an `f32x8`, in the order of `sum` |
| `dot4(a, b)` | of two `i8x32`, the `i32x8` whose lane `k` is the sum of the products of the bytes `4k` to `4k + 3` (exact) |
| `hadd(a, b)` | of two `i32x8`, the lanes added in pairs: `a0 + a1`, `a2 + a3`, `a4 + a5`, `a6 + a7`, then the same of `b` |
| `f32x8(v)`, `i32x8(v)` | an `i32x8` made floats (to nearest, to even on a tie), an `f32x8` made whole numbers (toward zero, for values from -2^31 to 2^31) |
| `f32x8(x)`, `i32x8(x)` | the number `x` in every lane |

The results are the same bits on every processor (NEON on aarch64, SSE2
and AVX2 on x86-64; `dfvm/ASSEMBLY.md`, "Kernel functions"), except for
the sign and payload of a NaN.

`load` and `store` check `0 <= i` and `i + 8 <= s.len` (`i + 32` for an
`i8x32`), as `s[i]` checks its index. Inside `while i + C <= s.len` (any
number of such conditions joined by `&&`) the compiler leaves out the
check of an index `i + D` of `s` when `D` plus the lanes is at most `C`,
and of `s[i + D]` when `D` is below `C`; the loops above need no checks.

A vector expression holds at most 3 vectors at a time and an expression
of numbers at most 6 numbers; a deeper expression is an error, so give a
part of it a name. The locals get the registers by where they are
needed: two that are never needed at the same time share one, and the
ones that loops use most come first (`dfvm/ASSEMBLY.md`, "Places of the
locals"; `dfvm-as --locals` prints where each one lives).

A `while` loop is fastest when its condition is made only of `V + C <=
LIMIT` (or `<`, `>=`, `>`) joined by `&&`, where `V` is an `i64` local
that grows by a power of two each turn, `C` a constant and `LIMIT` a
local or the length of a slice, and when its body is only vector
operations, `load` and `store`. The assembler then knows the number of
turns before the first one and writes a loop without checks and with
moving pointers (`dfvm/ASSEMBLY.md`, "Loops of a kernel"). The first loop
of `dot` above is one, its second is not.

### Memory in the frame

    let st: [u32] = frame([u32], 64)

`frame([T], N)` is a slice of `N` elements in the frame of the kernel
function, all 0: memory that needs no allocation and is gone when the
function returns. `N` is a number that is written there (or a constant),
and the slice has at most 4096 bytes. It is the value of a `let` only,
and the variable is used as `st[i]` and `st.len` only, so that the
memory cannot leave the function: `st.ptr`, `mut t = st`, a part
`st[a..b]` and `st` as a result are errors. Every time the `let` runs
the elements are 0 again; in a loop that is once a turn.

### Loops whose turns are independent

A loop that looks something up for each of many keys waits for memory
most of the time, when the table is larger than the caches of the
processor:

    kernel fn lookup_all(table: [u64], next: [u32], keys: [u32], out: [u64]) (r: i64)
    {
        let i: i64 = 0
        while i < keys.len && i < out.len {
            let a: u64 = next[keys[i]]         // waits for next
            let v: u64 = table[a]              // waits for table
            if (v & 1) != 0 {
                mut v = table[next[a]]         // waits twice more
            }
            mut out[i] = v
            mut i = i + 1
        }
        mut r = i
    }

No turn of this loop needs what another turn did. The compiler sees
that and says so to the assembler, which writes the loop a second time
with several turns on their way at once: where a turn would wait, it
asks for the memory and goes on with another turn (`dfvm/ASSEMBLY.md`,
"Turns that wait for memory"). The program measures as it runs which of
the two is faster, and takes that one; the results are the same.

The compiler takes a `while` loop of a kernel function for one of
independent turns when

- its condition is comparisons `V < LIMIT` (or `V + C <= LIMIT` and the
  like) joined by `&&`, all on one `i64` variable `V` of the function,
  and the last statement of its body is `mut V = V + STEP` with `STEP`
  1, 2, 4 or 8; nothing else changes `V`;
- every other variable that the body changes is declared in the body
  (a `let`, or the variable of a `for`);
- the body stores only into its own variables, into slices of `frame()`
  that it declares, and into `S[V]` of slices of the function: the
  element of the turn;
- it loads only from slices (`S[e]`, `S.len`, `S.ptr`) and from its own
  variables: no `*p`, no field behind an address, no global;
- it calls nothing but `popcount`, `clz`, `ctz`, `prefetch`, `sqrt` and
  the conversions of numbers;
- it has no `return`, and `break` and `continue` only in loops of its
  own.

A slice that the loop stores into must share no memory with another
slice that the loop uses: the loop compares their addresses when it
starts, and runs as it is written when they overlap. Such a slice is
read at `S[V]` only. A value that a turn needs across its own steps
(the stack of a search) lives in a slice of `frame()`, which every turn
has for itself.

`lib/kernels.al` writes the f32, bf16 and q8 kernels of the
assembler (`__vec_dot_f32`, `__vec_matvec_q8` and others) as kernel
functions with their order of operations, and
`examples/lang/compiler/kernels_check.al` checks that they give the same
bits. Its `kmatmul_q8` and `kmatmul_bf16` multiply a matrix by several
vectors, each with the bits of `__vec_matvec_q8` or
`__vec_matvec_bf16_f32`, reading each row once for all of them.

## The result of a function

A function gives the value of its result variable (`r` in `fn f() (r:
i64)`). When the function never assigns its result variable, the value
of its last statement, if that is an expression, is the result:

    fn double(x: i64) (r: i64) { x * 2 }       // 2x
    fn tail(xs: [f32]) (r: [f32]) { xs[1..] }

When the function assigns its result anywhere, its last statement is only
a statement: a call or a store at the end does not replace the result.

    fn f() (r: i64) {
        mut r = 5
        log_value(r)                           // f gives 5
    }

`return` alone ends the function with the value its result variable has
then; `return e` gives `e`. A function that declares no result gives
nothing: `return e` in it is an error, and so is a use of its call as a
value.

An `if` or a `match` as the last statement gives a value in the same way
when all its branches do ("Their value").

The results are written in parentheses after the parameters, `(r: T)` or
`(T)`. `fn f() -> T` and `fn f() T` are compile errors.

### Several results

A function may give several results. Each has a name and a type, and the
caller takes them all with `let (a, b, ...) = f(...)`:

    fn div_mod(a: i64, b: i64) (q: i64, rem: i64) {
        mut q = a / b
        mut rem = a % b
    }

    let (q, rem) = div_mod(7, 2)            // 3 and 1
    mut (q, _) = div_mod(100, 7)            // q is 14; _ drops a result

- `let (a, b) = ...` declares the names, with the types of the results;
  `mut (a, b) = ...` assigns names declared before, and converts between
  whole numbers and floats as `mut a = ...` does. `_` drops a result.
- The right side is a call of a function of the program by its name, and
  the names are as many as its results. A coroutine, an `extern fn`, a
  closure or a function value cannot be called this way.
- The function sets its result variables and ends at the end of its body
  or with `return` alone; `return e` is an error there. The last
  expression of the body is not a result.
- A call of such a function where one value is wanted, as in
  `println(div_mod(7, 2))`, is a compile error. A call as a statement,
  whose results are dropped, is allowed.
- Several results take 8 words at most: a slice is two (its address and
  its length), a struct the words of its fields. One result alone may be a
  struct of any size. A kernel fn may give 2 words, `main` and an `export
  fn` give one result, and a closure gives one.

In DFVM assembly two words return with `ret2` and `push_ret2`, three to
eight with `retn N` and `push_retn K` (`dfvm/ASSEMBLY.md`). A struct of
more than 8 words returns as the address of a copy on the heap, which the
caller gives back.

## Generic functions

A function with type parameters in `<` `>` after its name is generic:

    fn max<T: Comparable>(a: T, b: T) (r: T) {
        if a > b { mut r = a } else { mut r = b }
    }
    fn first<T>(s: [T]) (r: T) { s[0] }
    fn swap<A, B>(a: A, b: B) (x: B, y: A) { mut x = b  mut y = a }

    max(3, 7)                   // max<i64>: 7
    max(2.5, 1)                 // max<f64>: 2.5
    first(["a", "b"])           // first<string>: a
    let (x, y) = swap(1, "two") // swap<i64,string>

The compiler makes one copy of the function for each list of types it is
called with, as Rust does, and checks and compiles each copy as a
function of its own; the generic function itself has no code. In the
DFVM assembly a copy is named `NAME<T1,T2>`, with no blank (`.func
@max<i64>`).

- The types come from the arguments. A parameter of the type `T`, `[T]`,
  `*T`, `chan<T>`, `stream<T>` or `fn(T) (U)` takes `T` (and `U`) from the
  argument in its place. A whole number or a float written in the source
  takes the type that another argument gives (`max(x, 1)` with an `f64`
  `x` is `max<f64>`), else `i64` or `f64`.
- A type that no argument shows comes from the place of the result: a
  `let` with a type, a parameter, a field, a `return`, the result of the
  function around it (`let z: f64 = zero()` with `fn zero<T: Numeric>()
  (r: T)`).
  Without one the call is an error.
- One type parameter with two types, as in `max(i, s)` with an `i64` and a
  `string`, is an error.
- In the body, a type parameter is a type: `let x: T = ...`, `[T]`,
  `make([T], n)`, `__size_of(T)`, and `T(x)` converts `x` to it when it
  is `Numeric`. The body may do with a value of the type `T` only what
  the constraints of `T` give ("Constraints of type parameters"); the
  generic function is checked once that way, before any copy.
- Each copy is checked with its types. An error in one names the copy and
  the call that made it:

      error: line 1: expected i64, and this is string
      note: line 4: in mul<string>, the copy of the generic function for these types, made for this call

- A generic function is a function value where a function type gives its
  types: `let f: fn(i64, i64) (i64) = max` is the copy `max<i64>`.
  `coro_new(produce, c, "hi", 3)` makes the copy of a generic coroutine
  for the types of its arguments.
- A `kernel fn` and an `export fn` have no type parameters.
- A generic function calls generic functions, also itself; a call in a
  copy makes the copy it needs. A function that calls itself with a
  larger type each time is an error at its 1001st copy, or when the name
  of a copy grows past 1000 bytes.

## Generic structs and enums

A struct or an enum with type parameters is generic too, and
`NAME<T1, T2>` is its copy for those types: a struct or an enum of its
own, whose fields and variants hold values of those types.

    struct Pair<A, B> { a: A, b: B }
    struct Node<T> { v: T, next: *Node<T> }
    // and enum Option<T> { Some(T), None } of the prelude

    let p = Pair { a: 1, b: 2.5 }           // Pair<i64, f64>
    let q: Pair<string, i64> = Pair { a: "x", b: 2 }
    let o = Some(3)                         // Option<i64>
    let none: Option<f64> = None            // Option<f64>
    let deep: Option<Option<i64>> = Some(Some(1))

    fn swap<A, B>(p: Pair<A, B>) (r: Pair<B, A>) { Pair { a: p.b, b: p.a } }
    fn get_or<T>(o: Option<T>, d: T) (r: T) {
        match o {
            Some(v) => v,
            None => d,
        }
    }

- `NAME<T1, T2>` is a type wherever a type stands: a `let`, a parameter,
  a result, a field, `[Pair<i64, f64>]`, `*Node<T>`, `chan<Option<i64>>`,
  `make(Node<T>)`, `__size_of(Pair<i64, [f64]>)`. It names as many types
  as the declaration has parameters. `>>` closes two of them.
- A value takes its types from the place it goes to when that is a copy
  (a `let` with a type, a parameter, a field, a `return`, the result of
  the function), else from its parts: `Pair { a: 1, b: 2.5 }` is a
  `Pair<i64, f64>` and `Some("x")` an `Option<string>`. A whole number or
  a float written in the source is an `i64` or an `f64`.
- The fields of a copy have its types, so `p.b` of a `Pair<i64, f64>` is
  an `f64`, and a value of another type is an error as everywhere
  (`expected f64, and this is string`). Two copies are two types:
  `Pair<i64, f64>` is no `Pair<i64, i64>`.
- A `match` on a value of a copy takes its variants: in `Some(v) => ...`
  on an `Option<i64>`, `v` is an `i64`.
- In a generic function, `Pair<A, B>` is a copy once the function is: the
  template sees the fields of the declaration (`p.a`), and each copy of
  the function has the copies of the types it names.
- The name without types, `Pair` or `Result`, is the declaration as it
  always was, for the programs written before generic types: its type
  parameters are one word each, whose type is not checked, and a value
  whose types neither its place nor its parts give (`let o = None`) is one
  of it. A value of a copy goes where one of the name without types is
  wanted, and back, when the two have as many words (every type parameter
  one word); the words are taken as they are.
- A struct cannot hold a copy of itself (`next: L<T>` in `struct L<T>`),
  only its address (`next: *L<T>`). A declaration that holds a larger
  copy of itself (`struct W<T> { w: *W<Pair<T, T>> }`) is an error when
  the name of a copy grows past 1000 bytes, or at its 1001st copy.

A copy is named `NAME<T1,T2>`, with no blank, in messages, and a variant
of a copy of an enum `NAME<T1,T2>.VARIANT` inside the compiler; it is
the declaration read again with the type parameters standing for the
types, as for a generic function.

## Constraints of type parameters

A type parameter of a function, a coroutine, a struct or an enum may have
constraints after a colon, joined by `+`. They say which types it may be:

| Constraint | Its types | The body has, on its values |
|---|---|---|
| `Numeric` | the whole numbers and the floats | `+ - * /`, `-x`, `T(x)`, `< <= > >=`, `== !=`, `print` |
| `Comparable` | the whole numbers and the floats | `< <= > >=`, `== !=`, `print` |
| `Hashable` | the whole numbers, `bool`, `string` | `== !=`, `hash(x)`, `print` |
| `Display` | the whole numbers, the floats, `bool`, `string` | `print`, `println`, `== !=` |

    fn sum<T: Numeric>(s: [T]) (r: T) {
        mut r = T(0)
        for x in s { mut r = r + x }
    }
    fn low<T: Numeric + Hashable>(x: T) (r: T) { x & T(255) }
    struct Labelled<T: Display> { label: string, v: T }

- `A + B` is the types that both take: `T: Numeric + Hashable` is a whole
  number, so `%`, `& | ^ << >>` and `!` are there as well. Arithmetic
  (`+ - * /`, `-x`, `T(x)`, `%`, the bitwise operators and `!`) needs
  `Numeric` itself: `Comparable` gives the order and no arithmetic, though
  its types are numbers today, as in Rust. A type
  parameter without a constraint may be any type, a struct or a slice
  too: the body passes its values on, stores and loads them, and takes
  their size, and nothing more.
- The generic function is checked once with what its constraints give.
  An operation that they do not give is an error there, before any copy:
  `the type parameter T may be a type without an order (< <= > >=); its
  constraints say what it has, as in <T: Comparable>`.
- A call, a struct or a variant whose type for a parameter is not one of
  its types is an error where it is made: `the type parameter T is
  Comparable, and string is not: max`. In a generic function, a type
  parameter of its own goes to another only when its constraints give
  all of the other's (`T: Numeric` to `U: Comparable`; not `T` to `U:
  Display`, nor `T: Comparable` to `U: Numeric`).
- A string has no order (`<` on strings is an error), so it is not
  `Comparable`; `str_cmp` compares two strings.
- `hash(x)` is a `u64` of a whole number, a `bool` or a string, and of a
  value of a type parameter that is `Hashable`: two values that `==`
  calls equal have the same hash, also of two types of whole numbers
  (`hash(u8(7)) == hash(7)`), and it is the same in every run. A string
  is hashed by its bytes. `lib/map.al` takes the hash of its keys this
  way. Another type is an error: `hash(x) is of a whole number, a bool or
  a string (Hashable), and this is: f64`.
- A call of a generic function in a generic function gives its result
  with the types of the arguments and the place: in `fn wrap<K>(x: K) (r:
  [K]) { one(x) }`, the `[T]` of `fn one<T>(x: T) (r: [T])` is a `[K]`.
- There are no constraints of the program's own (no traits). The names
  are words only here.

## Methods

`impl T { ... }` holds functions of the struct or the enum `T`. One whose
first parameter is `self` is a method: `x.f(a)` calls it with `x` as
`self`. Any function of the block is called as `T::f(a)`, also a method
with its `self` first (`Point::len2(p)`), and `T::f` without a call is its
value.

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

    let p = Point { x: 3, y: 4 }
    println(p.len2())                   // 25
    let q = make(Point)                 // a *Point
    q.move_by(1, 2)                     // changes *q
    println(Point::origin().plus(p).x)  // 3
    let f = Point::len2                 // a fn(Point) (i64)

- `self` alone is a value of the type, a copy, as any struct parameter.
  A method that changes the value takes its address, `self: *Point` or
  `self: *Self`; `self` of another type is an error. `Self` is the type
  of the block wherever a type or the name of a struct stands in it
  (`Self { x: 0 }`, `Self::origin()`).
- `x.f(a)` is the call `T::f(x, a)` for the type `T` of `x`, or for the
  type that `x` is the address of. When `self` is an address and `x` is a
  value, `x` must lie in memory: a field or an element behind an address
  (`h.acc.add(5)` with `h: *Holder`, `ps[1].move_by(5, 5)`) gives its
  address. A variable has no address, so `p.move_by(1, 2)` with `let p =
  Point { ... }` is an error; `make(Point)` gives one. When `self` is a
  value and `x` an address, the value at `x` goes.
- Every call goes to one function that the compiler knows: there are no
  traits, no dynamic dispatch, and the block may be in another file than
  the type. A function of a block is the function `T.f` of the program,
  a name that no other function can have, so two types may each have a
  `len`. A method may give several results (`let (s, c) =
  h.acc.both()`), have contracts and be called in a `test fn`.
- `impl<A, B> Pair<A, B> { ... }` holds functions of a generic struct or
  enum; the block names the type with its type parameters, in their order,
  and their constraints are those of the block (`impl<K: Hashable, V>
  Map<K, V>`). Each function is generic in them, and in its own type
  parameters after them (`fn map<U>(self: *Stack<T>, f: fn(T) (U)) (r:
  *Stack<U>)`), and `x.f()` of a `*Stack<string>` calls the copy
  `Stack.f<string>`. A function of the block without `self` takes its
  types from its arguments and its place: `let v: *Vec<i64> =
  Vec::new()`.
- The prelude has methods of `Option` and `Result`: `o.unwrap_or(d)`,
  `o.ok_or(e)`, `o.is_some()`, `o.is_none()`, `x.map_err(f)`,
  `x.is_ok()`, `x.is_err()` ("The prelude").
- `impl` is a word only in front of a type at the top of a file, and
  `self` and `Self` only in a block. A method of a type without one, a
  function that the block of `T` does not have, a method without `self`
  called as `x.f()`, a block of a type that is not a struct or an enum of
  the program, a block of a generic type without its type parameters, and
  anything but `fn` in a block are errors:

      error: line 3: P.inc takes self as an address, and this P is a value with no address: call it on the address that make gave (let p = make(T)), or on a field or an element behind an address

In the DFVM assembly the function `f` of the block of `Point` is
`@Point.f`, and its copy for `Stack<i64>` `@Stack.f<i64>`.

## The function main

A program starts at its function `main`. `main` takes the arguments of the
program as a slice of strings, or nothing:

    fn main(args: [string]) (r: i64) {
        for a in args[1..] { println(a) }      // args[0]: the program
        mut r = args.len - 1
    }

    fn count() (r: i64) { os_args().len }      // the same slice

    fn main() { println(count()) }

- `args` may have any name. `args[0]` is the path of the program, as the
  system gives it, the arguments follow, and `args.len` counts them all.
  The slice is the vector of the arguments that the program gets: nothing
  is copied, and it stays while the program runs. `mut args = args[1..]`
  works as for any slice; `free(args)` does not, since no `make` gave it.
- `os_args()` gives the same slice in any function, as
  `std::env::args()` does in Rust. A function of the program named
  `os_args` comes first. Of a program in several object files (`--object`
  and the linker) the file with `main` has it; in the others, whose
  globals are their own, it is empty.
- The result of `main` is the exit status of the program: none, which is
  0, or one whole number, as in `(r: i64)` or `(r: i32)`.
- Any other parameter of `main` is an error, and so is a result that is
  no whole number. That holds for the count and the address of the
  vector, which `main` took before (`fn main(argc: i64, argv: i64)`):

      error: line 1: main takes the arguments of the program as a slice of strings, not as their count and the address of their vector: fn main(args: [string]), with args.len and args[i]

- A page gives the arguments of `run` behind the name of the program
  (`app.run("one", "two")`, `web/alang.js`), `dfvmd` those of the run,
  `dfvm-as --run` the input path and the words behind `--run`, and an
  iOS app those of `alang_main(argc, argv)`. The interpreter of the
  compiler (`--run-dfvm`) gives none: `args` is empty.
- On macOS, Linux and FreeBSD the strings of the environment,
  `NAME=VALUE` each, follow the vector and its 0: their addresses lie at
  `args.ptr + (args.len + 1) * 8` and on, up to another 0.
- A program with a graph that runs has no `main` of its own: the compiler
  writes it ("Graphs").

In DFVM assembly `main` takes the count and the vector as its two
parameters, `main.argc` and `main.argv`, when it has `args` or the
program calls `os_args()`, and makes `args` of them; for `os_args()` it
keeps them in the globals `os.argc` and `os.argv`. So the entry points,
the web, `--run`, `dfvmd` and iOS pass them as before (`dfvm/ASSEMBLY.md`,
"Object files").

## The prelude

Every program has these declarations without an import, as if it
imported them last:

    enum Option<T> { Some(T), None }
    enum Result<T, E> { Ok(T), Err(E) }

    fn unwrap_or<T>(o: Option<T>, d: T) (r: T)          // what o holds, or d
    fn ok_or<T, E>(o: Option<T>, e: E) (r: Result<T, E>) // Some(v) is Ok(v), None Err(e)
    fn map_err<T, E, F>(x: Result<T, E>, f: fn(E) (F)) (r: Result<T, F>)
    fn is_some<T>(o: Option<T>) (r: bool)
    fn is_none<T>(o: Option<T>) (r: bool)
    fn is_ok<T, E>(x: Result<T, E>) (r: bool)
    fn is_err<T, E>(x: Result<T, E>) (r: bool)

`Option<T>` is a value that may be missing, `Result<T, E>` the result of
a step that can fail: what it made, or what went wrong. Both are generic
enums ("Generic structs and enums"), so `Option<i64>` and
`Result<Config, string>` are copies whose variants hold those types, and
the functions are generic functions: a program gets the code of those it
calls, for the types it calls them with. The text of the prelude is in
`selfhost/parser/prelude.al`; in messages its file is `prelude`.

    fn find(s: [i64], x: i64) (r: Option<i64>) {
        for i in 0..s.len {
            if s[i] == x { return Some(i) }
        }
        None
    }

    println(unwrap_or(find([5, 7, 9], 7), -1))   // 1
    println(is_none(find([5, 7, 9], 8)))         // true

- The names of variants are the same in the whole program, so these
  enums are the ones that the program and every library share. A
  program that declares an enum or a struct named `Option` or `Result`,
  or a variant `Some`, `None`, `Ok` or `Err` of an enum of its own, has
  an error at the line of its declaration:

      error: line 1: every program has enum Result<T, E> { Ok(T), Err(E) } (the prelude), so it declares no enum of this name: leave this one out, and write the types where it is used, as in: Result<i64, string>

  A program written before the prelude that declared `enum Result {
  Ok(Config), Err(string) }` leaves the declaration out and writes
  `Result<Config, string>` where it named `Result`.
- A function of the program with the name of one of the prelude comes
  first, as one with the name of a builtin does, and the prelude's is
  left out.
- `Ok` holds a value, always: a step that makes nothing gives a
  `Result<bool, string>` with `Ok(true)`, and `check(x)?` drops the
  value.
- The prelude's `impl` blocks give the same functions as methods
  ("Methods"): `find(xs, 7).unwrap_or(-1)`, `half(n).is_err()`,
  `x.map_err(f)`.

## Errors: Result and `?`

A function that can fail gives a Result. `e?` takes the Result `e`
apart: when it is `Ok`, `e?` is the value that `Ok` holds; when it is
`Err`, the function around the `?` returns `e` at once, and nothing after
the `?` runs. On an Option, `e?` is what `Some` holds, and the function
returns `None` when `e` is `None`.

    fn digit(c: i64) (r: Result<i64, string>) {
        if c < '0' || c > '9' { return Err("not a digit") }
        Ok(c - '0')
    }

    fn two_digits(s: string) (r: Result<i64, string>) {
        let tens = digit(str_at(s, 0))?
        Ok(tens * 10 + digit(str_at(s, 1))?)
    }

    fn area(s: string) (r: Option<i64>) {
        let x = index_of(s, 'x')?             // an Option<i64>
        Some(...)
    }

`two_digits("42")` is `Ok(42)`, `two_digits("4x")` is the `Err("not a
digit")` that `digit('x')` gave.

- `?` takes a `Result` or an `Option` of the prelude ("The prelude"), a
  copy of either: in `parse(s)?` of a `Result<i64, string>`, the value is
  an `i64`. Any other value behind `?` is an error (`? takes a Result or
  an Option ...; this is: i64`).
- The function around a `?` on a Result returns the `Err`, so its one
  result is a Result whose `Err` holds the same type: `?` on a
  `Result<i64, string>` in a function whose result is a `Result<f64,
  string>` returns the `Err` as that. The function around a `?` on an
  Option returns `None`, so its one result is an Option, of any type
  (`Option<Pair>` around a `find(s, x)?` of an `Option<i64>`).
  `ok_or(o, e)?` gives a Result's `Err` in place of `None`.
- In a generic function, `?` takes a Result or an Option of its type
  parameters (`first(s)?` of a `Result<T, string>`); each copy is checked
  with its types.
- The name without types, `(r: Result)`, is the declaration as before:
  `Ok` and `Err` hold one word each (a number, a `bool`, a string, an
  address), and the value of `e?` is not checked. Give it its type where
  it goes: `let n: i64 = parse(s)?`.
- `?` binds as `.`, `[]` and a call do, after the expression before it:
  `f(x)?`, `r?` of a variable, `parse(s)?.width`, `read(p)?[0]`,
  `-f(x)?` (the negative of the value). It stands where an expression does, also in an argument,
  a condition or a branch that gives a value. A `?` whose value nothing
  uses is a statement: `check(x)?`.
- A `?` in `main` (whose result is the exit status),
  in a coroutine, in a kernel fn, in a function with no result or with
  several results, or in one whose result is no Result (no Option), is a
  compile error; take the value apart with `match` there. A closure that
  declares the Result as its result returns from the closure.
- A Result that nothing looks at is an error, since its `Err` would be
  lost: `parse(s)` as a statement (`nothing looks at the Result of this
  call, so an Err would be lost`). `let _ = parse(s)` drops it on purpose;
  `_` may be declared again and again. A Result as the last statement of
  a function that does not assign its result is the function's result.
  An Option may be dropped.
- As `return` does, a `?` in a `region` gives the region's memory back
  before it returns, and an `Err` that may be memory of the region cannot
  leave it ("Regions").

In DFVM assembly `e?` is the value in a hidden local `__dfvm_q`, a
comparison of the number of its variant (`Err`, or `None`), and a `ret`
of it; values of the expression around it may still lie on the operand
stack, which `ret` leaves behind. What `Ok` or `Some` holds is loaded
from 8 bytes behind its address. When the result of the function is
another copy of the Result or the Option, the `ret` gives the number of
the variant, the words of what `Err` holds, and 0 for the rest of its
words.

## Tests

`test fn NAME() { ... }` at the top of a file is a test. It takes nothing
and gives nothing, and checks the program with `assert` ("Contracts"):

    fn add(a: i64, b: i64) (r: i64) { a + b }

    fn main() { println(add(1, 2)) }

    test fn add() {
        assert(add(1, 2) == 3)
        assert(add(-1, 1) == 0)
    }

A build leaves the tests out: they are read, and get no code, and their
types are not checked. `parser --test prog.al` runs the tests of
`prog.al`, each in a process of its own:

    $ parser --test prog.al
    test add ... ok
    prog.al:15: assert does not hold
    test wrong ... FAILED (status 101)
    2 tests: 1 passed, 1 failed

- `graph_eval(NODE(ARGUMENTS), VALUES)` runs a graph, a coroutine or a
  function that reads one edge and writes one on the values of the slice
  `VALUES`, and gives what it wrote as a slice, which `free` gives back:

      graph stage(from: stream<i64>, k: i64) (to: stream<i64>) { ... }

      test fn stage() {
          let r: [i64] = graph_eval(stage(3), [1, 2, 3])
          assert(r.len == 2 && r[0] == 19)
      }

  The compiler writes a graph of three nodes around `NODE` and a function
  that runs it (a file of its own, `graph_eval`). A repeatable graph gives
  the same slice every time.
- A test passes when it returns. One that fails, as an `assert` that
  does not hold (status 101), a crash (`FAILED (signal 11)` after the
  crash report) or `os_exit` with another status, ends its own process,
  and the next test runs. `parser --test` ends with status 1 when a test
  failed, else 0. The output of a test comes before its line.
- The tests are those of the file named on the command line, in their
  order; those of the files it imports are not run. A library has its
  tests in its own file, next to its functions, and `parser --test
  lib/x.al` runs them. The rest of the program comes with them, but its
  `main` (and the main of a graph that runs): the program of the tests
  has a `main` of its own.
- A test is a function of its own name space: `test fn add` may stand
  next to `fn add`, and no code calls a test. Two tests of one name are
  an error (`defined twice: test.add`). A test with parameters, a result
  or type parameters is an error.
- `parser --test` runs the program of the tests with `dfvm-as --run`:
  the assembler is `DFVM_AS`, else `dfvm-as` in the folder of the
  compiler, else `dfvm-as` on the `PATH`. `parser --test prog.al
  prog_test.dfasm` writes its DFVM assembly instead, which `dfvm-as`
  builds for any target (`dfvm-as prog_test.dfasm prog_test --exec`).
  On a system without processes (WebAssembly) each test runs in the one
  process, and the first that fails ends the run.
- `--test` with `--no-contract-check` is an error: it would leave out
  the asserts.
- `test` is no word of the language; it begins a test only before `fn`
  at the top of a file.

In DFVM assembly a test is the function `@test.NAME`; the main of the
tests, its file named `tests`, calls each through `@tests.one`, which
forks, calls the test in the child and waits for it (`__os_fork`,
`__os_wait`).

## Contracts

A contract says what holds at a place of the program. The program checks
it when it runs, and one that does not hold ends the program as an index
outside a slice does:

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

`reduce(23419515)` writes `prog.al:3: requires does not hold` on the
standard error and stops with status 101.

| Contract | Where | Holds |
|---|---|---|
| `requires E` | between the results of a function and its `{` | when the function starts |
| `ensures E` | there too | when the function returns: at its end, at each `return` and at each `?` that returns an `Err` |
| `invariant E` | between the condition of a `while` and its `{` | each time before the condition is computed: before the first turn, after each turn and at a `continue` |
| `decreases E` | there too, or with the `requires` of a function | `E`, a whole number, is at least 0 at each turn and smaller than at the turn before: the loop ends. Of a function: at each call of the function from itself, smaller with the arguments than with its parameters |
| `assert(E)` | a statement | there |

- `E` is a `bool`, but for `decreases`. A function, a loop or a coroutine
  may have any number of each (one `decreases`), in any order; they are
  checked in their order.
- The program checks the `decreases` of a `while` at the start of each
  turn: `E` is at least 0, and below its value at the turn before
  (`prog.al:5: decreases does not hold`); its value goes into a hidden
  `i64`. The `decreases` of a function is for the prover only: a
  recursion that does not end runs out of stack when the program runs.
  The prover follows a function that calls itself, not two that call each
  other.
- A `requires` sees the parameters and the globals; an `ensures` also the
  results, with the values they have when the function returns, and
  `old(X)`: the value that `X` had when the function started, for a
  parameter that the function changes (`fn bump(mut n: i64) (r: i64)
  ensures r == old(n) + 1`). `X` is computed at the start, after the
  `requires`, and sees what a `requires` sees. An `invariant` sees the
  variables before its loop; a function's own variables are not seen by
  its `ensures`.
- A `?` that returns an `Err` gives the ensures that `Err` as the result.
  A function with several results checks its ensures before each way out,
  with the values its results have then.
- A coroutine has a `requires`, checked when it first runs, and no
  `ensures`: it gives its values with `yield`. A kernel fn has all of
  them; its checks jump to the end of its code, as its checks of indexes
  do. A closure, an `extern fn` and a `for` loop have none.
- The compiler option `--no-contract-check` leaves all checks out (they
  are still read and their types checked). A contract should not change
  anything, since it is not computed then; the compiler does not check
  that.
- `repeatable`, after the results of a function with its contracts, is
  no check: it says that the function gives the same result for the same
  arguments, for a node of a graph that says `memo` ("The store in a
  graph").
- `requires`, `ensures`, `invariant`, `decreases` and `repeatable` are
  words only in their place,
  and `old` only in an `ensures`. `assert(E)` is a contract when the
  program has no function and no variable `assert`; it is a statement and
  gives no value.
- "Proofs" below says how a solver proves them before the program runs.

In DFVM assembly a contract is its expression, a `br_if` over a call of
`bounds_fail` with the kind 5, and a `pop` (in a kernel a `br_ifz` to the
call behind its body). `old(X)` is a hidden local `old.cN` that a `let`
at the start of the function sets; a `while` with a `decreases` has the
hidden locals `dec.pN` (the value at the turn before), `dec.fN` (1 before
the first turn) and `dec.tN` (the value of this turn), and its checks are
of the kind 5 with the word 5.

### Proofs

`parser --emit-vc prog.al prog.smt2` writes the claims of the contracts
of a program as questions to an SMT solver, in SMT-LIB 2, and
`tools/verify/alang-verify prog.al` asks the solver Z3 and says which
of them hold in every run:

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

(the program `reduce.al` of the guide, `docs/guide/language.md`, "Proving
contracts": `sum` has no `ensures`, so the prover does not know that
`sum(xs, 2) * 1000` is small enough for `reduce`).  With a `requires`
that allows too much, a counterexample comes with its values:

    fn wide(x: i64) (r: i64)
        requires 0 <= x && x < 23419516
        ensures 0 <= r && r < 3329
    { ... }

    wide.al:3: ensures (at the end): does not hold, for x = 23419515

The claims, each at its line:

- an `ensures` at each way out of its function, an `assert`, an
  `invariant` before the first turn of its loop and after each turn;
- a `decreases` of a `while`: at least 0 in a turn, and smaller after the
  turn (at its end and at each `continue`); of a function: at each call of
  itself, at least 0 and smaller with the arguments;
- the `requires` of a function at each call of it;
- an index inside its slice, the ends of a part of a slice, and a divisor
  that is not 0.

A function with a contract (a `requires`, an `ensures`, an `invariant` or
an `assert`) gets all of them; every other function only the `requires`
of the functions it calls. A claim that is proved holds for every value
of the parameters that the `requires` allow, also those that no test
tries. `does not hold` gives values of the parameters with which the
program gets to the claim and the claim is false. `not proved` may still
hold: it may need an `invariant` or an `ensures` more, or more time
(`--timeout=S`, 10 s for each claim). The status of `alang-verify` is 0
when every claim is proved, 1 when one is not, 2 when the program does
not compile or the solver fails. `ALANG_COMPILER` and `ALANG_SMT` name
the compiler and Z3.

What the prover follows:

- Whole numbers have 64 bits, as the program computes them: `+`, `-` and
  `*` wrap around, `/` and `%` cut toward 0, a value is cut to the width
  of its place, and a `u64` is compared without the sign. So `start + 2
  * len <= 256` does not keep `start + len` small when `start` is near
  2^63, and `q * 10 + m == a` does not fix `m` unless `q` is small.
- `&&` and `||` compute their right side only where it runs (both sides
  in a kernel fn, which computes both).
- A slice is its address and its length. Its elements lie in memory, one
  memory for each type of element, so a store through one slice changes
  what another one of that type may see. The elements of a slice of
  floats, structs or slices are not known.
- A call of a function of the program is its contracts: its `requires`
  is a claim, and its `ensures` holds after it, where a parameter that
  the function changes is not known. Without an `ensures` its results are
  not known. Memory is not known after a call, unless the function or
  builtin changes none (`__byte_load`, `__mem_load`, the strings,
  `println`, ...).
- A loop is cut at its head: what its body may change is not known there,
  but for its `invariant`s; in a `for i in a..b` whose body does not set
  `i`, `i` is at least `a`.
- Not known, and so anything, are floats, strings, structs, enums (a
  `match` of variants may take any arm), what lies at an address,
  globals, a function value and coroutines. A store through an address
  makes memory not known. A claim that compares or computes floats,
  strings or structs ends with `(on values it does not follow)`: it is
  proved or `not proved`, never `does not hold`, since the values that
  make it false may be none that the program has.
- Each copy of a generic function ("Generic functions") has the claims
  of its contracts, for its types, named by the copy (`ensures (at the
  end), in max<i64>`), and its checks are left out or kept on their own:
  `fn max<T: Comparable>(a: T, b: T) (r: T) ensures r >= a && r >= b`
  is proved in `max<i64>`, and its check stays in `max<f64>`, on floats.
- Memory seen as two types at once (`view` of the memory of another
  slice) is not followed.

#### A build with the proofs

`parser --verify prog.al prog.dfasm` (or `alang-verify prog.al
prog.dfasm`) proves the claims and then builds the program with them, so
that what is proved is not checked again when it runs. The compiler runs
the solver itself: `--verify=PATH` names it, else `ALANG_SMT`, else `z3`
on the `PATH`; `--timeout=S` gives it S seconds for each claim (10).
It says how many it proved (`5 of 5 claims proved; their checks are left
out of prog.dfasm`), and:

- A claim that does not hold is a compile error, with the values for
  which it does not hold:

      error: line 1: the prover finds that this claim does not hold: ensures (at the end), for x = 255

- A claim that is not proved is a warning, and the program checks it when
  it runs, as without a proof. With `--strict` it is an error: every
  claim must be proved.
- The check of a claim that is proved is left out of the code: an index,
  the ends of a part, a divisor, an `assert`; an `ensures` or an
  `invariant` when all of its claims are proved (every way out, the first
  turn and each turn). A `requires` is checked where its function starts,
  so its check is left out only when every call of the function is one
  that the prover saw and proved: not when the function is used as a
  value, called by a closure or a coroutine, an `export fn` or `main`.
- The compiler (`parser --proofs=ANSWERS prog.al prog.dfasm`, which
  `alang-verify` runs) makes the claims again and takes the answers of
  the solver only when they are those of its own claims, by their number
  and a hash of their text: answers for another version of the program,
  or of another compiler, are an error. `--proofs` and
  `--no-contract-check` do not go together, since a proof takes the
  contracts that it does not prove as checked.

Without a build with the proofs the program checks every contract when it
runs, unless `--no-contract-check` is given. A proof holds within what the
prover follows (above): memory seen as two types at once is the one way
in which a proved index may still be wrong.

## Secrets and time

A function says which of its parameters hold a secret, with `secret` after
its results (with `requires` and `ensures`); for a slice, a pointer or a
string what it holds is secret (its address and length are not), for a
number its value. The compiler then checks that the time the program
takes does not depend on a secret, so that whoever measures it learns
nothing about the key:

    fn same(p: [u8], key: [u8]) (r: i64) secret key {
        let d: i64 = 0
        for i in 0..key.len {
            mut d = d | (p[i] ^ key[i])
        }
        mut r = 0
        // whether it was the key is the answer that the client gets
        if public(d == 0) {
            mut r = 1
        }
    }

Each of these is a compile error when it depends on a secret:

| | why it takes another time |
|---|---|
| `if`, `while`, `match`, the end of a `for`, `?` | another way through the code |
| the left side of `&&` and `||` (not in a kernel fn, which computes both sides) | the right side runs for some values only |
| an index, an address of a load or a store | the cache tells which memory is read |
| `/`, `%` | division takes longer for some numbers |
| `make`, `__malloc`, `__alloca`, a view or a part of a secret size | |
| a secret into a channel, `yield`, a coroutine, a call through a function value, `print`, the builtins of strings, a builtin that the checker does not know | the checker does not follow it there |

Arithmetic, `<<` and `>>`, `&`, `|`, `^`, the comparisons as values (the
assembler writes `cset`, no branch), loads and stores at public addresses
and the builtins of system calls with public lengths take the same time for
every value. A check of a contract that holds is no leak.

`public(E)` is the value of `E`, and no secret: the place where the
program says that a value may be known, such as a tag that is sent,
whether a key was right, the length of a key. As an argument of a call it
says that what the call reads and writes there is public: the output of a
cipher, a public key, what a test prints. Where the protocol lets a value
be known is the programmer's decision; the compiler checks everything
else.

    error: line 5: an if on a secret, in bigger
      bigger has a secret in x from check (line 9)
      check says secret k

The compiler follows the secrets through the whole program, at compile
time and without a solver:

- A value computed from a secret is a secret. The argument of a secret
  parameter is a secret in the caller too.
- A generic function is checked in each of its copies ("Generic
  functions"), as a function of its own: `secret k` of `fn pick<T:
  Numeric>(k: T, ...)` holds in `pick<i64>` and `pick<f64>`, and an error
  names the copy (`an if on a secret, in pick<i64>`).
- A function is checked for each way in which its callers give it secrets
  (which arguments, which bytes of their memory); its results and the
  memory of its arguments hold secrets after the call when it puts them
  there, and its callers see that.
- Memory is followed by the bytes that hold a secret: the variables whose
  addresses come from each other (a view, an address plus a number, in
  this order) share their memory, each at its offset when the source says
  it; an access at an offset that is not known is anywhere in the memory
  of its variable (a view, a part, an allocation of a known size). So the
  counters of a hash beside its secret state stay public.
- A field of a struct in memory holds a secret in every struct of that
  type once one goes into it; what it points to is followed by its bytes,
  as a variable's memory is (a key in one word of the block, a count in
  the next); a global too. A copy of a length that the source does not
  say makes all of the block secret from where it starts. A struct type is one place for the checker: one secret in one
  `Buf` would be one in every `Buf`, which is why the libraries make the
  output of a cipher public before it goes into a buffer.
- Within a function the order of its statements does not count, and a
  name has one meaning: a variable that is ever a secret is one.

The libraries say what is secret and where the protocols make a value
public: `lib/secure.al` (X25519, ChaCha20-Poly1305, the keys of a
connection), `lib/mlkem.al`, `lib/aes.al`, `lib/tls.al` with
`lib/p256.al`, `lib/p384.al` (its secret key, `secret d` of
`p384_sign` and `p384_public`; the candidates of a nonce that are passed
over and whether a key is one are public) and `lib/mldsa.al` (the seed
of a key, its secret key and
`rnd` of a signature; public are `rho`, the tests that pass over a number
of the hash that is too large, the challenge, the hints, which are made
only in a try that passed the other checks as FIPS 204 does, and the
signature; the nonce of P-256 that is passed over), `lib/ed25519.al` (the secret of a key
and of a signature), `lib/rsa.al` (the private exponent of a signature,
and the PEM and DER it is read from, their shape public) with
`lib/dkim.al` (the key of a signer), the hashes and HMAC, the key of `lib/blake2b.al`,
`lib/argon2.al` (the password, the secret and the tag; the blocks that
its second half reads by their data are public, as RFC 9106 has it),
`lib/totp.al` (the key of one-time passwords: the code is shown, and
whether a code was right is public) with `lib/base32.al` (the text that
`b32_into` reads),
`lib/bls12381.al` and `lib/ristretto255.al` (the scalars of a product),
`lib/bbs.al` (the secret key, the signature, the messages and the random
scalars of a proof) and `lib/zkp.al` (the numbers and blindings of
commitments, the secrets of proofs, their random scalars); the daemon its
token, the server of `lib/llm` its API key. A program without
`secret` is not checked, and its build takes no longer.

## Imports

`import "path"` at the top level reads another file in its place, as if
its text stood there. A path that begins with `/` is that file. Any other
path is looked for, in this order:

1. next to the file that imports, in its folder (`import "util.al"` in
   `src/main.al` is `src/util.al`, `import "../common.al"` the folder
   above);
2. in the folder the compiler runs in, the top of the project
   (`import "src/util.al"`);
3. in `$ALANG_HOME`, the alang repository (`import "lib/json.al"`), which
   `~/.alang/env.sh` sets.

The first file that is there is read; when there is none, the error names
the path. A file is read once: a later `import` of the same file, also by
another path (`util.al` from `src/`, `src/util.al` from the top), is
skipped, so libraries may import what they need (`lib/http.al` imports
`lib/buf.al`, and so may the program). Imports were relative to the
folder the compiler runs in only, so a project needed a link `lib` to the
libraries; such a link still works, since step 2 finds it.

## Functions of the host

A program can call functions that it does not contain and that its host
gives it: JavaScript for a program in a web page, another object file for
one that a linker puts together. `extern fn` declares one, without a
body. `export fn` is a function that the host may call by its name:

    extern fn set_title(text: string)
    extern fn measure(text: string, size: f64) (r: f64)

    export fn on_resize(width: i64, height: i64)
    {
        set_title(__str_cat("Width ", __str_fmt_int(width)))
    }

A call of an `extern fn` is checked like any other: the number of the
arguments, whole numbers that go into float parameters, slices. The
parameters and the result may be whole numbers, floats, `bool`, `string`
and slices of numbers; of a struct give the fields, or its address (`*T`).
`export` and `extern` are names everywhere else. `repeatable` behind the
declaration says that the function gives the same result for the same
arguments, so that a node of a graph that says `memo` may call it ("The
store in a graph"):

    extern fn blur(pixels: [f32], width: i64) (r: i64) repeatable

`needs(...)` behind it says what the host of a node that calls it must
have: `extern fn amx_matmul(a: i64, b: i64) (r: i64) needs(mlx)` in
`lib/mlx.al`, `needs(web)` for the functions of a page in `lib/web.al`
("The hosts that a node needs").

On the web (`dfvm-as --exec --target=web`, see "The web" in
`dfvm/ASSEMBLY.md`) JavaScript gets and gives its own values: a string
for a `string`, a typed array for a slice, `true` for a `bool`. An array
that JavaScript passes to an `export fn` is lent for the time of the
call; a string belongs to the program from then on, which may give it
back with `__release(s, __str_len(s) + 1)`. A function value or a closure
goes to JavaScript as a number; the program keeps an `export fn` by which
it comes back:

    extern fn after(ms: i64, f: i64)
    export fn call(f: i64, x: i64) { let r: i64 = __call_fn(f, x) }

    after(500, |t| set_title("half a second later"))

`lib/web.al` has the functions for the page: elements, events, timers,
drawing, text and bytes that the browser keeps, `fetch` and WebSocket.

For the other targets a program with an `extern fn` goes through an
object file (`dfvm-as --object`) and the linker. The symbol of a function
`NAME` is `dfvm.NAME`, and its arguments are on the stack (see "The
machine code" in `dfvm/ASSEMBLY.md`).

On iOS (`--target=ios`, `--target=ios-simulator`), and on macOS with
`--libc`, `extern fn` and `export fn` are functions of C named `NAME`,
with the types of C: `int64_t` for `i64`, `double` for `f64`, `bool`,
`const char *` for a `string`, and a pointer and an `int64_t` length for
a slice. A string that C gives the program is copied; one that the
program gives C, and every slice, is lent. An app calls `main` as
`alang_main(argc, argv)`. `lib/ios.al` has the screen of an app, which
the Swift package `ios/AlangKit` draws with SwiftUI, and the events of
the app's life; an extension of the app links its part `AlangCore`,
without a screen (see "iOS" and "Functions of C" in `dfvm/ASSEMBLY.md`).

## Strings and characters

A string literal takes the escapes `\a \b \f \n \r \t \v \\ \' \"`,
`\xHH` (a byte), `\NNN` (a byte in octal), `\uXXXX` and `\UXXXXXXXX` (a
code point, written as UTF-8). A string cannot hold a zero byte. A
character literal `'a'`, `'\n'`, `'é'` is the whole number of its code
point. `format("n = {n}")` makes a string of a text and values
("Formatting").

## What the compiler rejects

The compiler writes messages on the standard error, ends with status 1 and
writes no output file when there is an error:

    error: line 12: expected an expression, not: )
    error: lib/shapes.al: line 7: unknown function: are

The second one is about an imported file. After an error it goes on, so one
run shows the errors of several places. Besides syntax that this document
does not have, these are errors:

- a call of a function that neither the file nor an imported one has. A
  function of another object file is declared with `extern fn`;
- a function, a global or a struct, or a field, parameter or result of one
  of them, that is there twice;
- `mut` of a name that is no variable, or of something that is no place,
  such as a field of the result of a call;
- a field that a struct does not have, a field given twice in a struct
  value, a struct that holds itself, and the address of a variable;
- an expression as a statement whose value nothing uses, such as `x + 1`
  or `x == 2`, also a line that begins with `-`, `(` or `[` below the
  line it was meant to go on with ("Lines"). A call may drop its result;
- a value of one type where another one goes ("Types"), a number in the
  source that is too large for its type, and a name that is no type;
- a variable that is used behind its block, and a `let` of a name that is
  there already ("Variables");
- `let NAME` without a type and without a value;
- a name that is a word of the language ("Words of the language");
- a pattern of a `match` that can never be reached, and a `match` without
  an arm for every value (`_`, or every variant, or `true` and `false`);
- `break` and `continue` outside of a loop, and `yield` in a `fn`;
- a value that may be memory of a region going where it would outlive
  the region ("Regions"), and a region in a kernel fn;
- `frame([T], N)` outside a kernel fn, anywhere but as the value of a
  `let`, with an `N` that is no number or with more than 4096 bytes, and
  a slice of `frame()` used in another way than `s[i]` and `s.len`
  ("Kernel functions");
- a parameter of `main` other than one slice of strings, and a result of
  `main` that is no whole number ("The function main");
- a Result that nothing looks at, such as a call as a statement that gives
  one ("Errors: Result and `?`");
- a `?` behind a value that is no Result or Option, and a `?` in a
  function whose one result is not such a Result (an Option): `main`, a
  coroutine, a kernel fn, a function with no result or with several
  ("Errors: Result and `?`");
- a pattern of another type than its value, a variant with another
  number of values than it holds, a struct pattern without `..` that
  leaves a field out or names a field that the struct does not have, a
  float or an empty range as a pattern, a name with a capital letter that
  is no variant, alternatives (`|`) that take other names, a `let ...
  else` whose `else` does not leave, and a `let` of a pattern that not
  every value fits ("if and match");
- an enum or a struct named `Option` or `Result`, and a variant `Some`,
  `None`, `Ok` or `Err` of the program's own ("The prelude");
- a `test fn` with parameters, a result or type parameters, and
  `--test` with `--no-contract-check` ("Tests");
- a contract that is no `bool`, an `ensures` of a coroutine, a contract in
  another place than its own, a name that it does not see, `old(X)`
  outside an `ensures`, and `assert` with more or less than one value or
  as a value ("Contracts");
- a time that depends on a secret, `secret` with a name that is no
  parameter, and `public` with more or less than one value ("Secrets and
  time");
- a call of a generic function whose arguments and place do not give
  every type parameter, or give one two types, a generic function as a
  value where no function type gives its types, and type parameters on a
  `kernel fn` or an `export fn` ("Generic functions");
- an operation on a value of a type parameter that its constraints do not
  give, a type for a type parameter that its constraints do not take, and
  a constraint that is not `Numeric`, `Comparable`, `Hashable` or
  `Display` ("Constraints of type parameters");
- `NAME<...>` of a struct or an enum without type parameters, or with
  another number of types, a value of one copy where another is wanted,
  and a struct that holds larger copies of itself without end ("Generic
  structs and enums").
- `x.f()` of a type without a function `f` in an impl block, or whose `f`
  has no `self`, a method that takes `self: *T` on a value with no
  address, `T::f` that the block of `T` does not have, `self` of another
  type than the block's or its address, and an impl block of a type that
  is not a struct or an enum of the program, of a generic one without its
  type parameters, or with anything but `fn` in it ("Methods");
- `hash(x)` of a value that is not a whole number, a `bool` or a string,
  and `region_arena()` outside a region block or in a closure;
- a `select` with two arms `_` or `after`, or both, an arm whose
  channel is no channel, and a send to a `stream<T>` parameter;
- a `format` or `buf_format` whose text is no string literal, a name in
  its braces that the function does not see, a value that has no text, a
  spec that does not fit its value, a lone `{` or `}`, and more or fewer
  values after the text than `{}` in it ("Formatting");

Statements behind `return`, `break` or `continue` in the same block never
run; that is a warning, and the program compiles.

## Grammar (EBNF)
