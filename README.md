# Zyphor

**Zyphor** is an experimental programming language written in [Zig](https://ziglang.org). Right now it is a small REPL skeleton: the goal is to learn how a language works by building one from scratch, one piece at a time.

> **Project status: experimental, on hold.**
> Development is paused for now because of work commitments, and it will be picked up again later.
> Zyphor is a learning and experimentation project. It is not meant to replace any existing language or tool.

## Overview

Zyphor is being developed in Zig, a modern systems programming language known for its performance and simplicity. The goal is to explore the design and implementation of a custom language, starting with a basic REPL and growing it step by step into a lexer, a parser and an evaluator.

This project is still in its infancy, so expect frequent changes, rewrites and dead ends.

## Current State

| Component | File | Status |
|-----------|------|--------|
| REPL | `src/main.zig` | Working. Reads a line, echoes it back, and quits on `exit`. |
| Lexer | `src/lexer.zig` | Planned. The file exists but is still empty. |
| Parser / AST | `src/parser.zig` | Planned. The file exists but is still empty. |
| Evaluator | `src/evaluator.zig` | Planned. The file exists but is still empty. |

Right now the REPL does **not** interpret any code yet. It only prints back what you type.

### Example session

```text
Welcome to Zyphor Lang
> 1 + 2
Executing: 1 + 2
> exit
```

## Roadmap

- [x] Project setup with `build.zig`
- [x] Basic REPL loop (read a line, echo it, exit with `exit`)
- [ ] **Lexer**: turn input strings into tokens
- [ ] **Parser**: turn tokens into an Abstract Syntax Tree (AST)
- [ ] **Evaluator**: execute parsed expressions (arithmetic first)
- [ ] Variables and scopes
- [ ] Functions
- [ ] Useful error messages (line and column)
- [ ] Tests for each stage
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

### Run

```sh
zig build run
```

You can also run the compiled binary directly:

```sh
./zig-out/bin/zyphor
```

Type `exit` to leave the REPL.

## Project Structure

```text
zyphor/
├── build.zig        # Build script
├── LICENSE
├── README.md
└── src/
    ├── main.zig     # REPL entry point
    ├── lexer.zig    # Tokenizer (planned)
    ├── parser.zig   # Parser and AST (planned)
    └── evaluator.zig # Evaluator (planned)
```

## Design Notes

The syntax and semantics of Zyphor are **not decided yet** (TBD). Open questions to explore:

- Typing: static, dynamic, or something in between.
- Paradigm: imperative, functional, or a mix.
- Syntax style: C-like, ML-like, Lisp-like, or something new.
- Execution model: tree-walking interpreter, bytecode VM, or compiler.
- Memory model: how values are allocated and freed.

Decisions will be written here as they are made.

## Contributing

Since this is an experimental project and it is currently on hold, there is no rush. Issues, ideas and feedback are welcome, but replies may take a while.

## License

Copyright (C) 2026 Daniel Tinivella.

Zyphor is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License version 3 (GPL-3.0-only). See [LICENSE](LICENSE) for details.

"Zyphor" and the Zyphor logo are trademarks of Daniel Tinivella and are not covered by the software license.
