// examples/agent/tools.al: tools that the agents of this folder have: the
// time, arithmetic, and the files of one folder to read.
//
//   tools_clock(a)              now: the date and the time (UTC)
//   tools_calculator(a)         calculate: + - * / % ^ ( ) and sqrt, abs,
//                               floor, ceil, round, min, max
//   tools_reader(a, folder)     read_file: a text file of the folder
//
// A tool is a name, a text that tells the model when to call it, its
// arguments, and a function that writes the result into a buffer
// (lib/agent.al).

import "lib/agent.al"

// --- now ---

fn tools_two(b: *Buf, n: i64) {
    if n < 10 { buf_byte(b, '0') }
    buf_num(b, n)
}

// The time t (seconds since 1970, UTC) as 2026-12-24 09:30:05 UTC
// (Thursday).
fn tools_date(b: *Buf, t: i64) {
    let days: i64 = t / 86400
    let rest: i64 = t % 86400
    // the date of a day number: the day in an era of 400 years, the year
    // in it, the day in a year that begins with March
    let z: i64 = days + 719468
    let era: i64 = z / 146097
    let doe: i64 = z - era * 146097
    let yoe: i64 = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let doy: i64 = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp: i64 = (5 * doy + 2) / 153
    let day: i64 = doy - (153 * mp + 2) / 5 + 1
    let month: i64 = mp + 3
    if month > 12 { mut month = month - 12 }
    let year: i64 = yoe + era * 400
    if month <= 2 { mut year = year + 1 }
    buf_num(b, year)
    buf_byte(b, '-')
    tools_two(b, month)
    buf_byte(b, '-')
    tools_two(b, day)
    buf_byte(b, ' ')
    tools_two(b, rest / 3600)
    buf_byte(b, ':')
    tools_two(b, rest % 3600 / 60)
    buf_byte(b, ':')
    tools_two(b, rest % 60)
    buf_str(b, " UTC (")
    // 1970-01-01 was a Thursday
    let names: [string] = ["Thursday", "Friday", "Saturday", "Sunday", "Monday", "Tuesday", "Wednesday"]
    buf_str(b, names[days % 7])
    buf_byte(b, ')')
    free(names)
}

fn tools_clock(a: *Agent) {
    a.tool("now", "The date and the time of day right now, in UTC, with the day of the week. Call this whenever an answer depends on today's date or the time: you do not know them otherwise.", "",
        |args: *ToolArgs, out: *Buf| (ok: bool) {
            tools_date(out, time_now_s())
            mut ok = true
        })
}

// --- calculate ---

// An expression that is being read: its text, how far, and what was
// wrong with it.
struct Calc {
    s: [u8],
    at: i64,
    bad: string
}

impl Calc {
    // The next byte that is no space, or 0 at the end.
    fn peek(self: *Calc) (r: i64) {
        while self.at < self.s.len && (self.s[self.at] == ' ' || self.s[self.at] == '\t') {
            mut self.at = self.at + 1
        }
        mut r = 0
        if self.at < self.s.len { mut r = self.s[self.at] }
    }

    fn number(self: *Calc) (r: f64) {
        let whole: f64 = 0.0
        let scale: f64 = 1.0
        let digits: i64 = 0
        let point: bool = false
        let go: bool = true
        while go && self.at < self.s.len {
            let c: i64 = self.s[self.at]
            if c >= '0' && c <= '9' {
                mut whole = whole * 10.0 + f64(c - '0')
                if point { mut scale = scale * 10.0 }
                mut digits = digits + 1
                mut self.at = self.at + 1
            } else if c == '.' && !point {
                mut point = true
                mut self.at = self.at + 1
            } else {
                mut go = false
            }
        }
        if digits == 0 { mut self.bad = "a number is expected" }
        mut r = whole / scale
    }

    // A number, an expression in parentheses, or a function of one or
    // two values.
    fn atom(self: *Calc) (r: f64) {
        let c: i64 = self.peek()
        mut r = 0.0
        if c == '(' {
            mut self.at = self.at + 1
            mut r = self.sum()
            if self.peek() == ')' { mut self.at = self.at + 1 } else { mut self.bad = "a ) is missing" }
        } else if c >= 'a' && c <= 'z' {
            let from: i64 = self.at
            while self.at < self.s.len && self.s[self.at] >= 'a' && self.s[self.at] <= 'z' {
                mut self.at = self.at + 1
            }
            let name: [u8] = self.s[from..self.at]
            if self.peek() != '(' {
                mut self.bad = "a ( is expected behind the name of a function"
                return
            }
            mut self.at = self.at + 1
            let x: f64 = self.sum()
            let y: f64 = 0.0
            let two_values: bool = self.peek() == ','
            if two_values {
                mut self.at = self.at + 1
                mut y = self.sum()
            }
            if self.peek() == ')' { mut self.at = self.at + 1 } else { mut self.bad = "a ) is missing" }
            if llm_same(name, "sqrt") {
                if x < 0.0 { mut self.bad = "the square root of a negative number" } else { mut r = sqrt(x) }
            } else if llm_same(name, "abs") {
                mut r = x
                if x < 0.0 { mut r = 0.0 - x }
            } else if llm_same(name, "floor") || llm_same(name, "ceil") || llm_same(name, "round") {
                let whole: f64 = f64(i64(x))
                mut r = whole
                if llm_same(name, "floor") && whole > x { mut r = whole - 1.0 }
                if llm_same(name, "ceil") && whole < x { mut r = whole + 1.0 }
                if llm_same(name, "round") {
                    if x - whole >= 0.5 { mut r = whole + 1.0 }
                    if whole - x >= 0.5 { mut r = whole - 1.0 }
                }
            } else if llm_same(name, "min") && two_values {
                mut r = x
                if y < x { mut r = y }
            } else if llm_same(name, "max") && two_values {
                mut r = x
                if y > x { mut r = y }
            } else {
                mut self.bad = "the functions are sqrt, abs, floor, ceil, round, min(a, b) and max(a, b)"
            }
        } else {
            mut r = self.number()
        }
    }

    // -x, and x ^ y, which binds more than the sign before it.
    fn power(self: *Calc) (r: f64) {
        if self.peek() == '-' {
            mut self.at = self.at + 1
            return 0.0 - self.power()
        }
        mut r = self.atom()
        if self.peek() == '^' {
            mut self.at = self.at + 1
            let e: f64 = self.power()
            let n: i64 = i64(e)
            if f64(n) != e || n > 4096 || n < -4096 {
                mut self.bad = "the exponent of ^ is a whole number"
                return
            }
            let base: f64 = r
            let k: i64 = n
            if k < 0 { mut k = 0 - k }
            mut r = 1.0
            for i in 0..k {
                mut r = r * base
            }
            if n < 0 { mut r = 1.0 / r }
        }
    }

    fn product(self: *Calc) (r: f64) {
        mut r = self.power()
        let go: bool = true
        while go && str_len(self.bad) == 0 {
            let c: i64 = self.peek()
            if c == '*' || c == '/' || c == '%' {
                mut self.at = self.at + 1
                let y: f64 = self.power()
                if c == '*' {
                    mut r = r * y
                } else if y == 0.0 {
                    mut self.bad = "a division by zero"
                } else if c == '/' {
                    mut r = r / y
                } else {
                    mut r = r - y * f64(i64(r / y))
                }
            } else {
                mut go = false
            }
        }
    }

    fn sum(self: *Calc) (r: f64) {
        mut r = self.product()
        let go: bool = true
        while go && str_len(self.bad) == 0 {
            let c: i64 = self.peek()
            if c == '+' || c == '-' {
                mut self.at = self.at + 1
                let y: f64 = self.product()
                if c == '+' { mut r = r + y } else { mut r = r - y }
            } else {
                mut go = false
            }
        }
    }
}

// The value of the expression into out, or what is wrong with it: false
// then.
fn tools_calculate(text: string, out: *Buf) (ok: bool) {
    let c = make(Calc)
    mut c.s = llm_lit(text)
    mut c.bad = ""
    let v: f64 = c.sum()
    if str_len(c.bad) == 0 && c.peek() != 0 { mut c.bad = "this is no part of an expression" }
    mut ok = str_len(c.bad) == 0
    if ok {
        let whole: i64 = i64(v)
        if f64(whole) == v && v < 9.0e15 && v > -9.0e15 {
            buf_num(out, whole)
        } else {
            let t: string = str_of_f64(v)
            buf_str(out, t)
            str_free(t)
        }
    } else {
        buf_str(out, c.bad)
        buf_str(out, ", at place ")
        buf_num(out, c.at + 1)
        buf_str(out, " of: ")
        buf_str(out, text)
    }
    free(c)
}

fn tools_calculator(a: *Agent) {
    a.tool("calculate", "Work out an arithmetic expression exactly. Call this for every calculation that is more than adding two small numbers, instead of working it out yourself.",
        "expression: string - numbers with + - * / % ^ and parentheses, and sqrt(x), abs(x), floor(x), ceil(x), round(x), min(a, b), max(a, b), as in (17.5 + 2) * 3 ^ 2",
        |args: *ToolArgs, out: *Buf| (ok: bool) {
            mut ok = tools_calculate(args.str("expression"), out)
        })
}

// --- read_file ---

// true when the path names a file inside a folder: no "/" at its start,
// no part "..", no byte below a space.
fn tools_inside(path: [u8]) (r: bool) {
    mut r = path.len > 0 && path.len < 512 && path[0] != '/'
    let at: i64 = 0
    while at <= path.len && r {
        let e: i64 = at
        while e < path.len && path[e] != '/' {
            mut e = e + 1
        }
        if e - at == 2 && path[at] == '.' && path[at + 1] == '.' { mut r = false }
        mut at = e + 1
    }
    for c in path {
        if c < ' ' { mut r = false }
    }
}

// The agent may read the text files of the folder, and no others: a path
// that leaves the folder is refused.  (A link in the folder that points
// out of it is followed; give the agent a folder without such links.)
fn tools_reader(a: *Agent, folder: string) {
    a.tool("read_file", "Read a text file of the folder that the user has opened to you. Call this when the user asks about the contents of a file, with the path as the user named it.",
        "path: string - the path of the file inside the folder, as in notes/todo.txt",
        |args: *ToolArgs, out: *Buf| (ok: bool) {
            let path: string = args.str("path")
            mut ok = false
            if !tools_inside(llm_lit(path)) {
                buf_str(out, "The path must name a file inside the folder: no / at its start and no .. in it.")
                return
            }
            let whole: string = str_cat(str_cat(folder, "/"), path)
            let bytes: [u8] = os_read_file(whole)
            str_free(whole)
            if bytes.len == 0 {
                buf_str(out, "There is no such file, or it is empty: ")
                buf_str(out, path)
                return
            }
            buf_add(out, bytes)
            free(bytes)
            mut ok = true
        })
}
