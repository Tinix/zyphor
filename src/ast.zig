//! Abstract syntax tree. Nodes and every slice they hold are allocated in the
//! arena given to the parser, so a tree does not depend on the source buffer.

const std = @import("std");

pub const Node = struct {
    /// Position of the token that produced the node, both 1-based.
    line: usize,
    column: usize,
    data: union(enum) {
        int: i64,
        float: f64,
        boolean: bool,
        /// Escapes are already decoded.
        string: []const u8,
        identifier: []const u8,
        unary: struct {
            op: enum { negate },
            operand: *const Node,
        },
        binary: struct {
            op: enum { add, sub, mul, div, eq, not_eq, lt, gt, lt_eq, gt_eq },
            left: *const Node,
            right: *const Node,
        },
        /// Creates a binding in the current scope.
        let: struct { name: []const u8, value: *const Node },
        /// Changes an existing binding.
        assign: struct { name: []const u8, value: *const Node },
        if_expr: struct {
            condition: *const Node,
            then: *const Node,
            /// A block, or another `if_expr` for `else if`.
            otherwise: ?*const Node,
        },
        while_expr: struct { condition: *const Node, body: *const Node },
        block: []const *const Node,
        call: struct { callee: *const Node, args: []const *const Node },
        function: struct { params: []const []const u8, body: *const Node },
        return_expr: ?*const Node,
    },
};

test "nodes form a tree" {
    const one: Node = .{ .line = 1, .column = 1, .data = .{ .int = 1 } };
    const negated: Node = .{ .line = 1, .column = 1, .data = .{ .unary = .{ .op = .negate, .operand = &one } } };

    try std.testing.expectEqual(@as(i64, 1), negated.data.unary.operand.data.int);
}
