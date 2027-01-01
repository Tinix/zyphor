const std = @import("std");
const Node = @import("ast.zig").Node;
const Env = @import("env.zig").Env;

pub const Value = union(enum) {
    nil,
    int: i64,
    float: f64,
    boolean: bool,
    string: []const u8,
    function: struct {
        params: []const []const u8,
        body: *const Node,
        env: *Env,
    },
    builtin: enum { len },

    pub fn format(self: Value, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .nil => try writer.writeAll("nil"),
            .int => |v| try writer.print("{d}", .{v}),
            .float => |v| {
                try writer.print("{d}", .{v});
                if (@trunc(v) == v) try writer.writeAll(".0");
            },
            .boolean => |v| try writer.print("{}", .{v}),
            .string => |v| try writer.print("\"{s}\"", .{v}),
            .function => try writer.writeAll("<fn>"),
            .builtin => |v| try writer.print("<builtin {t}>", .{v}),
        }
    }
};

fn expectFormat(value: Value, expected: []const u8) !void {
    var buffer: [512]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try value.format(&writer);
    try std.testing.expectEqualStrings(expected, writer.buffered());
}

test "formatting" {
    try expectFormat(.nil, "nil");
    try expectFormat(.{ .int = -7 }, "-7");
    try expectFormat(.{ .float = 3 }, "3.0");
    try expectFormat(.{ .float = -0.5 }, "-0.5");
    try expectFormat(.{ .boolean = true }, "true");
    try expectFormat(.{ .string = "hi" }, "\"hi\"");
    try expectFormat(.{ .builtin = .len }, "<builtin len>");
}
