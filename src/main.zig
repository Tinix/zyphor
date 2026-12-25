const std = @import("std");
const Io = std.Io;
const parse = @import("parser.zig").parse;
const Evaluator = @import("evaluator.zig").Evaluator;

/// Longest line the REPL accepts, newline included.
const max_line = 64 * 1024;
/// Largest source file accepted.
const max_file = 1024 * 1024;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;

    var stderr_buffer: [1024]u8 = undefined;
    var stderr_file_writer: Io.File.Writer = .init(.stderr(), io, &stderr_buffer);
    const stderr = &stderr_file_writer.interface;

    switch (args.len) {
        1 => {
            var stdin_buffer: [max_line]u8 = undefined;
            var stdin_file_reader: Io.File.Reader = .init(.stdin(), io, &stdin_buffer);
            try repl(init.gpa, &stdin_file_reader.interface, stdout);
        },
        2 => {
            const path = args[1];
            const source = Io.Dir.cwd().readFileAlloc(io, path, init.gpa, .limited(max_file)) catch |err| {
                try stderr.print("zyphor: cannot read '{s}': {t}\n", .{ path, err });
                try stderr.flush();
                std.process.exit(1);
            };
            defer init.gpa.free(source);

            const succeeded = try runSource(init.gpa, path, source, stdout, stderr);
            try stdout.flush();
            try stderr.flush();
            if (!succeeded) std.process.exit(1);
        },
        else => {
            try stderr.writeAll("usage: zyphor [file.zy]\n");
            try stderr.flush();
            std.process.exit(2);
        },
    }
}

/// Runs a whole file and prints the value of its last statement, unless it is
/// nil. Returns false after reporting an error.
fn runSource(
    gpa: std.mem.Allocator,
    path: []const u8,
    source: []const u8,
    output: *Io.Writer,
    errors: *Io.Writer,
) !bool {
    var tree = std.heap.ArenaAllocator.init(gpa);
    defer tree.deinit();
    var evaluator = try Evaluator.init(gpa);
    defer evaluator.deinit();

    const program = switch (try parse(tree.allocator(), source)) {
        .ok => |program| program,
        .err => |err| {
            try errors.print("{s}:{d}:{d}: error: {s}\n", .{ path, err.line, err.column, err.message });
            return false;
        },
    };

    switch (try evaluator.run(program)) {
        .ok => |value| if (value != .nil) try output.print("{f}\n", .{value}),
        .err => |err| {
            try errors.print("{s}:{d}:{d}: error: {s}\n", .{ path, err.line, err.column, err.message });
            return false;
        },
    }
    return true;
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

    var line_number: usize = 1;
    while (true) : (line_number += 1) {
        try output.print("zy({d})> ", .{line_number});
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
    try expectSession("1 + 2\nlet x = 1.5\n\nx * 2\n", "Welcome to Zyphor Lang\nzy(1)> 3\nzy(2)> zy(3)> zy(4)> 3.0\nzy(5)> \n");
}

test "repl keeps going after errors" {
    try expectSession(
        "1 +\n  y\n1 / 0\n2\n",
        "Welcome to Zyphor Lang\n" ++
            "zy(1)> error: 1:4: expected an expression, found end of input\n" ++
            "zy(2)> error: 1:3: undefined name: y\n" ++
            "zy(3)> error: 1:3: division by zero\n" ++
            "zy(4)> 2\nzy(5)> \n",
    );
}

test "repl keeps functions from earlier lines" {
    try expectSession(
        "let twice = fn(s) { s + s }\ntwice(\"ab\")\n",
        "Welcome to Zyphor Lang\nzy(1)> zy(2)> \"abab\"\nzy(3)> \n",
    );
}

test "repl counts a line that is too long" {
    var buffer: [8]u8 = undefined;
    var source = Io.Reader.fixed("1111111111111111\n2\n");
    var limited = source.limited(.unlimited, &buffer);
    var output = Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();

    try repl(std.testing.allocator, &limited.interface, &output.writer);
    try std.testing.expectEqualStrings(
        "Welcome to Zyphor Lang\nzy(1)> error: line is too long\nzy(2)> 2\nzy(3)> \n",
        output.written(),
    );
}

test "repl stops at exit" {
    try expectSession("  exit  \n1\n", "Welcome to Zyphor Lang\nzy(1)> \n");
}

fn expectFile(source: []const u8, succeeds: bool, expected_output: []const u8, expected_errors: []const u8) !void {
    var output = Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    var errors = Io.Writer.Allocating.init(std.testing.allocator);
    defer errors.deinit();

    const succeeded = try runSource(std.testing.allocator, "test.zy", source, &output.writer, &errors.writer);
    try std.testing.expectEqual(succeeds, succeeded);
    try std.testing.expectEqualStrings(expected_output, output.written());
    try std.testing.expectEqualStrings(expected_errors, errors.written());
}

test "a file prints its last value" {
    try expectFile("# sum\nlet a = 2\nlet b = 3\na + b\n", true, "5\n", "");
    try expectFile("let a = 2\n", true, "", "");
}

test "a file reports errors with its name" {
    try expectFile("let a = 1\na / 0\n", false, "", "test.zy:2:3: error: division by zero\n");
    try expectFile("let = 1", false, "", "test.zy:1:5: error: expected a name after 'let', found '='\n");
}

test {
    _ = @import("lexer.zig");
    _ = @import("ast.zig");
    _ = @import("parser.zig");
    _ = @import("value.zig");
    _ = @import("env.zig");
    _ = @import("evaluator.zig");
}
