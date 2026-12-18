---
name: Bug Report
about: Report a compiler or runtime bug
title: "[BUG] "
labels: bug
---

## Description

A clear description of the bug.

## Reproducer

```alang
// Minimal .al source that triggers the bug
fn main() (r: i32) {
    mut r = 0
}
```

## Expected Output

```
What you expected to happen
```

## Actual Output

```
What actually happened (error message, crash, wrong output)
```

## Environment

- **OS**: macOS / Linux / FreeBSD
- **Architecture**: aarch64 / x86-64
- **Compiler version**: `git rev-parse HEAD`
- **Tool**: compiler (parser) / DFVM assembler (dfvm-as) / dfvmd / interpreter (--run-dfvm)

## Additional Context

Any other relevant information.
