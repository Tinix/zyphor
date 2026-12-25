const std = @import("std");
const Io = std.Io;
const Lexer = @import("lexer.zig").Lexer;

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;

    var stdin_buffer: [1024]u8 = undefined;
    var stdin_file_reader: Io.File.Reader = .init(.stdin(), io, &stdin_buffer);
    const stdin = &stdin_file_reader.interface;

    try stdout.print("Welcome to Zyphor Lang\n", .{});

    while (true) {
        try stdout.print("> ", .{});
        try stdout.flush();

        const line = try stdin.takeDelimiter('\n') orelse break;
        const input = std.mem.trim(u8, line, " \t\r");
        if (std.mem.eql(u8, input, "exit")) break;
        if (input.len == 0) continue;

        var lexer = Lexer.init(input);
        while (true) {
            const token = lexer.next();
            if (token.kind == .eof) break;

            const problem: ?[]const u8 = switch (token.kind) {
                .illegal => "invalid character",
                .invalid_number => "invalid number",
                .invalid_escape => "invalid escape in string",
                .unterminated_string => "unterminated string",
                else => null,
            };
            if (problem) |message| {
                try stdout.print("error: {d}:{d}: {s}: {s}\n", .{ token.line, token.column, message, token.lexeme });
                break;
            }
            try stdout.print("  {s}  '{s}'\n", .{ @tagName(token.kind), token.lexeme });
        }
    }

    try stdout.print("\n", .{});
    try stdout.flush();
}

test {
    _ = @import("lexer.zig");
    _ = @import("ast.zig");
    _ = @import("parser.zig");
    _ = @import("value.zig");
    _ = @import("env.zig");
    _ = @import("evaluator.zig");
}
