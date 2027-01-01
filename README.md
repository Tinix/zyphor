<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <img src="assets/logo-light.svg" alt="Zyphor" width="360">
  </picture>
</p>

<p align="center">A programming language written in Zig · created by Daniel Tinivella</p>

**Zyphor** is an experimental programming language written in [Zig](https://ziglang.org). It is a small tree-walking interpreter with a REPL: the goal is to learn how a language works by building one from scratch, one piece at a time.

Website: [zyphor-lang.org](https://zyphor-lang.org)

> **Project status: experimental, work in progress.**
> Zyphor is a learning and experimentation project. It is not meant to replace any existing language or tool.

## Overview

Zyphor is being developed in Zig, a modern systems programming language known for its performance and simplicity. The goal is to explore the design and implementation of a custom language. A lexer, a parser and an evaluator are in place, and the language grows from there step by step.

This project is still in its infancy, so expect frequent changes, rewrites and dead ends.

## Current State

| Component | File | Status |
|-----------|------|--------|
| REPL and file runner | `src/main.zig` | Working |
| Lexer | `src/lexer.zig` | Working, with line and column on every token |
| AST | `src/ast.zig` | Working |
| Parser | `src/parser.zig` | Working (Pratt parser) |
| Values and scopes | `src/value.zig`, `src/env.zig` | Working |
| Evaluator | `src/evaluator.zig` | Working (tree-walking) |

## Syntax

The syntax below is what the interpreter accepts today. It is not final.

```text
# Comments start with "#" and run to the end of the line.

let answer = 42               # int (64-bit, signed)
let ratio = 2.5               # float (64-bit)
let ready = true              # bool: true or false
let name = "Zy" + "phor"      # string, "+" joins two strings

answer = answer + 1           # assignment changes an existing binding

if answer > 40 {
    "big"
} else if answer == 40 {
    "exact"
} else {
    "small"
}

let i = 0
while i < 3 {
    i = i + 1
}

let add = fn(a, b) {
    return a + b              # "return" is optional on the last expression
}
add(1, 2)
```

### Operators

From the tightest to the loosest binding:

| Operators | Meaning |
|-----------|---------|
| `f(a, b)` | Call |
| `-x` | Negation |
| `*` `/` | Product and quotient |
| `+` `-` | Sum and difference |
| `<` `>` `<=` `>=` | Comparison of numbers |
| `==` `!=` | Equality |
| `=` | Assignment (right associative) |

### Rules

- Almost everything is an expression. A block `{ }`, `if` and a function body produce the value of their last expression. `let` and `while` produce `nil`.
- Every block opens a new scope. Functions are values and remember the scope where they were created.
- Conditions of `if` and `while` must be booleans.
- Mixing an int and a float produces a float. Dividing two ints truncates toward zero.
- Division by zero, int overflow and float overflow are errors.
- Strings support the escapes `\n`, `\t`, `\r`, `\0`, `\"` and `\\`, and cannot span lines.
- Statements need no separator. `;` can be used to separate them.
- A line that starts with `(` or `-` begins a new expression instead of continuing the previous one. `return` takes a value only from its own line.

### Built-in functions

| Function | Result |
|----------|--------|
| `len(string)` | Length of the string in bytes, as an int |

`len("tinix")` is `5` and `len("ñ")` is `2`, because `ñ` takes two bytes in UTF-8. Any other type, or a wrong number of arguments, is an error. Built-in functions are values bound in the global scope, so a `let` can shadow or replace them.

### Limits

- Function calls can nest 500 deep, and expressions have a maximum nesting depth.
- There are no logical operators (`and`, `or`, `not`), no `%`, no collections and no `print` yet.
- Strings built at run time are released only when the program or the REPL session ends.

## Roadmap

- [x] Project setup with `build.zig`
- [x] Basic REPL loop (read a line, print the result, exit with `exit`)
- [x] **Lexer**: turn input strings into tokens
- [x] **Parser**: turn tokens into an Abstract Syntax Tree (AST)
- [x] **Evaluator**: execute parsed expressions
- [x] Variables and scopes
- [x] Functions
- [x] Useful error messages (line and column)
- [x] Tests for each stage
- [ ] **Custom syntax**: decide and document the language design (see [Design Notes](#design-notes))

## Getting Started

### Prerequisites

- **Zig 0.17.1** or newer: the version this project is developed and tested with (pinned in `build.zig.zon`). You can download it from [ziglang.org](https://ziglang.org/download/).

> Zig is still pre-1.0 and its API changes between releases. Older versions will not build this project.

### Build

```sh
git clone https://github.com/tinix/zyphor.git
cd zyphor
zig build
```

### Test

```sh
zig build test
```

This runs the unit tests of every module and checks the output of each program in `examples/`.

### Run

Start the REPL:

```sh
zig build run
```

Run a file:

```sh
zig build run -- examples/factorial.zy
```

You can also use the compiled binary directly:

```sh
./zig-out/bin/zyphor
./zig-out/bin/zyphor examples/factorial.zy
```

Running a file prints the value of its last expression, unless it is `nil`. Errors are reported as `file:line:column: error: message` and the exit status is 1.

### REPL

The REPL reads one line at a time, so a block or a function has to fit on one line. Bindings stay available for the whole session, errors do not end it, and `exit` leaves it. The number in the prompt increases with every input line.

```text
Welcome to Zyphor Lang
zy(1)> let square = fn(n) { n * n }
zy(2)> square(12)
144
zy(3)> 1 / 0
error: 1:3: division by zero
zy(4)> exit
```

## Project Structure

```text
zyphor/
├── assets/           # Logos used in this README
├── build.zig         # Build script
├── examples/         # Sample programs
├── LICENSE
├── README.md
└── src/
    ├── main.zig      # REPL and file runner
    ├── lexer.zig     # Tokenizer
    ├── ast.zig       # Syntax tree
    ├── parser.zig    # Parser
    ├── value.zig     # Runtime values
    ├── env.zig       # Scopes
    └── evaluator.zig # Evaluator
```

## Design Notes

The goal is an Elixir-flavoured syntax. It is still being designed: the current braces-based syntax and its semantics are a first working version, not a final decision. Open questions to explore:

- Typing: static, dynamic, or something in between.
- Paradigm: imperative, functional, or a mix.
- Syntax details: how far to follow Elixir.
- Execution model: tree-walking interpreter, bytecode VM, or compiler.
- Memory model: how values are allocated and freed.

Decisions will be written here as they are made.

## Contributing

This is an experimental project. Issues, ideas and feedback are welcome, but replies may take a while.

## Built with Zig

<img src="assets/zig-mark.svg" alt="Zig" width="24"> Zyphor is written in [Zig](https://ziglang.org).

The Zig logo is by the Zig Software Foundation, licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), from [ziglang/logo](https://github.com/ziglang/logo).

## License

Copyright (c) 2026-2027 Daniel Tinivella.

Zyphor is released under the BSD 3-Clause License. See [LICENSE](LICENSE) for details.

"Zyphor" and the Zyphor logo are trademarks of Daniel Tinivella and are not covered by the software license.
