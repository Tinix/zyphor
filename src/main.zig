const std = @import("std");
const Io = std.Io;
const parse = @import("parser.zig").parse;
const Evaluator = @import("evaluator.zig").Evaluator;

/// Longest line the REPL accepts, newline included.
const max_line = 64 * 1024;

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;

    var stdin_buffer: [max_line]u8 = undefined;
    var stdin_file_reader: Io.File.Reader = .init(.stdin(), io, &stdin_buffer);
    const stdin = &stdin_file_reader.interface;

    try repl(init.gpa, stdin, stdout);
}

/// Reads one line at a time until `exit` or the end of the input. Errors in the
/// code are printed and the session goes on.
fn repl(gpa: std.mem.Allocator, input: *Io.Reader, output: *Io.Writer) !void {
    // Functions point into their syntax trees, so trees live for the session.
    var trees = std.heap.ArenaAllocator.init(gpa);
    defer trees.deinit();
    var evaluator = try Evaluator.init(gpa);
    defer evaluator.deinit();

    try output.writeAll("Welcome to Zyphor Lang\n");

    while (true) {
        try output.writeAll("> ");
        try output.flush();

        const line = input.takeDelimiter('\n') catch |err| switch (err) {
            error.ReadFailed => return err,
            error.StreamTooLong => {
                try output.writeAll("error: line is too long\n");
                _ = input.discardDelimiterInclusive('\n') catch |discard_err| switch (discard_err) {
                    error.ReadFailed => return discard_err,
                    error.EndOfStream => break,
                };
                continue;
            },
        } orelse break;

        if (std.mem.eql(u8, std.mem.trim(u8, line, " \t\r"), "exit")) break;

        const program = switch (try parse(trees.allocator(), line)) {
            .ok => |program| program,
            .err => |err| {
                try output.print("error: {d}:{d}: {s}\n", .{ err.line, err.column, err.message });
                continue;
            },
        };

        switch (try evaluator.run(program)) {
            .ok => |value| if (value != .nil) try output.print("{f}\n", .{value}),
            .err => |err| try output.print("error: {d}:{d}: {s}\n", .{ err.line, err.column, err.message }),
        }
    }

    try output.writeAll("\n");
    try output.flush();
}

fn expectSession(input: []const u8, expected: []const u8) !void {
    var reader = Io.Reader.fixed(input);
    var output = Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();

    try repl(std.testing.allocator, &reader, &output.writer);
    try std.testing.expectEqualStrings(expected, output.written());
}

test "repl prints results and hides nil" {
    try expectSession("1 + 2\nlet x = 1.5\n\nx * 2\n", "Welcome to Zyphor Lang\n> 3\n> > > 3.0\n> \n");
}

test "repl keeps going after errors" {
    try expectSession(
        "1 +\n  y\n1 / 0\n2\n",
        "Welcome to Zyphor Lang\n" ++
            "> error: 1:4: expected an expression, found end of input\n" ++
            "> error: 1:3: undefined name: y\n" ++
            "> error: 1:3: division by zero\n" ++
            "> 2\n> \n",
    );
}

test "repl keeps functions from earlier lines" {
    try expectSession(
        "let twice = fn(s) { s + s }\ntwice(\"ab\")\n",
        "Welcome to Zyphor Lang\n> > \"abab\"\n> \n",
    );
}

test "repl stops at exit" {
    try expectSession("  exit  \n1\n", "Welcome to Zyphor Lang\n> \n");
}

test {
    _ = @import("lexer.zig");
    _ = @import("ast.zig");
    _ = @import("parser.zig");
    _ = @import("value.zig");
    _ = @import("env.zig");
    _ = @import("evaluator.zig");
}
