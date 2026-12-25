//! Pratt parser. It stops at the first error.
//!
//! Newlines are not significant, with two exceptions that avoid gluing
//! statements together: `(` and `-` continue the previous expression only when
//! they are on the same line, and `return` takes a value only from its own line.

const std = @import("std");
const Lexer = @import("lexer.zig").Lexer;
const Token = @import("lexer.zig").Token;
const TokenKind = @import("lexer.zig").TokenKind;
const Node = @import("ast.zig").Node;

/// Limits recursion so deeply nested input cannot overflow the stack.
const max_depth = 200;

const Error = error{ ParseFailed, OutOfMemory };

const ParseError = struct {
    line: usize,
    column: usize,
    message: []const u8,
};

const Result = union(enum) {
    ok: *const Node,
    err: ParseError,
};

/// Binding power, from loosest to tightest.
const Precedence = enum(u8) {
    lowest,
    assignment,
    equality,
    comparison,
    sum,
    product,
    prefix,
    call,
};

fn precedenceOf(kind: TokenKind) Precedence {
    return switch (kind) {
        .assign => .assignment,
        .eq, .not_eq => .equality,
        .lt, .gt, .lt_eq, .gt_eq => .comparison,
        .plus, .minus => .sum,
        .star, .slash => .product,
        .lparen => .call,
        else => .lowest,
    };
}

/// Parses a whole program into a block node. Everything reachable from the
/// result, including the error message, lives in `arena`.
pub fn parse(arena: std.mem.Allocator, source: []const u8) error{OutOfMemory}!Result {
    var parser = Parser.init(arena, source);
    const program = parser.program() catch |err| switch (err) {
        error.ParseFailed => return .{ .err = parser.failure },
        error.OutOfMemory => return error.OutOfMemory,
    };
    return .{ .ok = program };
}

const Parser = struct {
    arena: std.mem.Allocator,
    lexer: Lexer,
    current: Token,
    previous_line: usize = 1,
    depth: usize = 0,
    function_depth: usize = 0,
    failure: ParseError = undefined,

    fn init(arena: std.mem.Allocator, source: []const u8) Parser {
        var lexer = Lexer.init(source);
        const first = lexer.next();
        return .{ .arena = arena, .lexer = lexer, .current = first };
    }

    fn advance(self: *Parser) Token {
        const token = self.current;
        self.previous_line = token.line;
        self.current = self.lexer.next();
        return token;
    }

    fn match(self: *Parser, kind: TokenKind) bool {
        if (self.current.kind != kind) return false;
        _ = self.advance();
        return true;
    }

    fn expect(self: *Parser, kind: TokenKind, what: []const u8) Error!Token {
        if (self.current.kind != kind) return self.unexpected(what);
        return self.advance();
    }

    fn fail(self: *Parser, token: Token, comptime format: []const u8, args: anytype) Error {
        self.failure = .{
            .line = token.line,
            .column = token.column,
            .message = try std.fmt.allocPrint(self.arena, format, args),
        };
        return error.ParseFailed;
    }

    /// Reports the current token. Lexer errors take priority over `what`.
    fn unexpected(self: *Parser, what: []const u8) Error {
        const token = self.current;
        return switch (token.kind) {
            .illegal => self.fail(token, "invalid character: {s}", .{token.lexeme}),
            .invalid_number => self.fail(token, "invalid number: {s}", .{token.lexeme}),
            .invalid_escape => self.fail(token, "invalid escape in string: {s}", .{token.lexeme}),
            .unterminated_string => self.fail(token, "unterminated string", .{}),
            .eof => self.fail(token, "expected {s}, found end of input", .{what}),
            else => self.fail(token, "expected {s}, found '{s}'", .{ what, token.lexeme }),
        };
    }

    fn create(self: *Parser, token: Token, data: @FieldType(Node, "data")) Error!*const Node {
        const node = try self.arena.create(Node);
        node.* = .{ .line = token.line, .column = token.column, .data = data };
        return node;
    }

    fn program(self: *Parser) Error!*const Node {
        const start = self.current;
        const statements = try self.statementsUntil(.eof);
        return self.create(start, .{ .block = statements });
    }

    fn statementsUntil(self: *Parser, end: TokenKind) Error![]const *const Node {
        var statements: std.ArrayList(*const Node) = .empty;
        while (true) {
            while (self.match(.semicolon)) {}
            if (self.current.kind == end or self.current.kind == .eof) break;
            try statements.append(self.arena, try self.statement());
        }
        return statements.items;
    }

    fn statement(self: *Parser) Error!*const Node {
        return switch (self.current.kind) {
            .kw_let => self.letStatement(),
            .kw_return => self.returnStatement(),
            else => self.expression(.lowest),
        };
    }

    fn letStatement(self: *Parser) Error!*const Node {
        const keyword = self.advance();
        const name = try self.expect(.ident, "a name after 'let'");
        _ = try self.expect(.assign, "'='");
        const value = try self.expression(.lowest);
        return self.create(keyword, .{ .let = .{
            .name = try self.arena.dupe(u8, name.lexeme),
            .value = value,
        } });
    }

    fn returnStatement(self: *Parser) Error!*const Node {
        if (self.function_depth == 0) return self.fail(self.current, "'return' outside of a function", .{});

        const keyword = self.advance();
        const bare = self.current.line != keyword.line or switch (self.current.kind) {
            .semicolon, .rbrace, .eof => true,
            else => false,
        };
        const value = if (bare) null else try self.expression(.lowest);
        return self.create(keyword, .{ .return_expr = value });
    }

    fn expression(self: *Parser, minimum: Precedence) Error!*const Node {
        try self.enter();
        defer self.depth -= 1;

        var left = try self.prefix();
        while (@backingInt(precedenceOf(self.current.kind)) > @backingInt(minimum)) {
            const starts_new_line = self.current.line != self.previous_line;
            if (starts_new_line and (self.current.kind == .lparen or self.current.kind == .minus)) break;
            left = try self.infix(left);
        }
        return left;
    }

    fn enter(self: *Parser) Error!void {
        if (self.depth >= max_depth) return self.fail(self.current, "expression is nested too deeply", .{});
        self.depth += 1;
    }

    fn prefix(self: *Parser) Error!*const Node {
        switch (self.current.kind) {
            .int => {
                const token = self.advance();
                const value = std.fmt.parseInt(i64, token.lexeme, 10) catch
                    return self.fail(token, "integer literal is too large: {s}", .{token.lexeme});
                return self.create(token, .{ .int = value });
            },
            .float => {
                const token = self.advance();
                const value = std.fmt.parseFloat(f64, token.lexeme) catch unreachable;
                if (!std.math.isFinite(value)) return self.fail(token, "float literal is too large", .{});
                return self.create(token, .{ .float = value });
            },
            .string => {
                const token = self.advance();
                return self.create(token, .{ .string = try self.decode(token.lexeme) });
            },
            .kw_true, .kw_false => {
                const token = self.advance();
                return self.create(token, .{ .boolean = token.kind == .kw_true });
            },
            .ident => {
                const token = self.advance();
                return self.create(token, .{ .identifier = try self.arena.dupe(u8, token.lexeme) });
            },
            .minus => {
                const token = self.advance();
                const operand = try self.expression(.prefix);
                return self.create(token, .{ .unary = .{ .op = .negate, .operand = operand } });
            },
            .lparen => {
                _ = self.advance();
                const inner = try self.expression(.lowest);
                _ = try self.expect(.rparen, "')'");
                return inner;
            },
            .lbrace => return self.block(),
            .kw_if => return self.ifExpression(),
            .kw_while => return self.whileExpression(),
            .kw_fn => return self.function(),
            else => return self.unexpected("an expression"),
        }
    }

    fn infix(self: *Parser, left: *const Node) Error!*const Node {
        const token = self.advance();
        return switch (token.kind) {
            .assign => self.assignment(token, left),
            .lparen => self.call(token, left),
            else => {
                const right = try self.expression(precedenceOf(token.kind));
                return self.create(token, .{ .binary = .{
                    .op = switch (token.kind) {
                        .plus => .add,
                        .minus => .sub,
                        .star => .mul,
                        .slash => .div,
                        .eq => .eq,
                        .not_eq => .not_eq,
                        .lt => .lt,
                        .gt => .gt,
                        .lt_eq => .lt_eq,
                        .gt_eq => .gt_eq,
                        else => unreachable,
                    },
                    .left = left,
                    .right = right,
                } });
            },
        };
    }

    fn assignment(self: *Parser, token: Token, target: *const Node) Error!*const Node {
        if (target.data != .identifier) return self.fail(token, "only a name can be assigned to", .{});

        // Parsing at `.lowest` makes assignment right associative.
        const value = try self.expression(.lowest);
        return self.create(token, .{ .assign = .{ .name = target.data.identifier, .value = value } });
    }

    fn call(self: *Parser, token: Token, callee: *const Node) Error!*const Node {
        var args: std.ArrayList(*const Node) = .empty;
        if (!self.match(.rparen)) {
            while (true) {
                try args.append(self.arena, try self.expression(.lowest));
                if (!self.match(.comma)) break;
            }
            _ = try self.expect(.rparen, "')' or ','");
        }
        return self.create(token, .{ .call = .{ .callee = callee, .args = args.items } });
    }

    fn block(self: *Parser) Error!*const Node {
        const brace = try self.expect(.lbrace, "'{'");
        const statements = try self.statementsUntil(.rbrace);
        _ = try self.expect(.rbrace, "'}'");
        return self.create(brace, .{ .block = statements });
    }

    fn ifExpression(self: *Parser) Error!*const Node {
        // `else if` chains recurse here without going through `expression`.
        try self.enter();
        defer self.depth -= 1;

        const keyword = self.advance();
        const condition = try self.expression(.lowest);
        const then = try self.block();

        var otherwise: ?*const Node = null;
        if (self.match(.kw_else)) {
            otherwise = if (self.current.kind == .kw_if) try self.ifExpression() else try self.block();
        }

        return self.create(keyword, .{ .if_expr = .{
            .condition = condition,
            .then = then,
            .otherwise = otherwise,
        } });
    }

    fn whileExpression(self: *Parser) Error!*const Node {
        const keyword = self.advance();
        const condition = try self.expression(.lowest);
        const body = try self.block();
        return self.create(keyword, .{ .while_expr = .{ .condition = condition, .body = body } });
    }

    fn function(self: *Parser) Error!*const Node {
        const keyword = self.advance();
        _ = try self.expect(.lparen, "'(' after 'fn'");

        var params: std.ArrayList([]const u8) = .empty;
        if (!self.match(.rparen)) {
            while (true) {
                const param = try self.expect(.ident, "a parameter name");
                for (params.items) |existing| {
                    if (std.mem.eql(u8, existing, param.lexeme)) {
                        return self.fail(param, "duplicate parameter: {s}", .{param.lexeme});
                    }
                }
                try params.append(self.arena, try self.arena.dupe(u8, param.lexeme));
                if (!self.match(.comma)) break;
            }
            _ = try self.expect(.rparen, "')' or ','");
        }

        self.function_depth += 1;
        defer self.function_depth -= 1;
        const body = try self.block();

        return self.create(keyword, .{ .function = .{ .params = params.items, .body = body } });
    }

    /// Removes the quotes and resolves escapes already validated by the lexer.
    fn decode(self: *Parser, lexeme: []const u8) Error![]const u8 {
        const body = lexeme[1 .. lexeme.len - 1];
        const out = try self.arena.alloc(u8, body.len);
        var len: usize = 0;
        var i: usize = 0;
        while (i < body.len) : (i += 1) {
            var c = body[i];
            if (c == '\\') {
                i += 1;
                c = switch (body[i]) {
                    'n' => '\n',
                    't' => '\t',
                    'r' => '\r',
                    '0' => 0,
                    else => body[i],
                };
            }
            out[len] = c;
            len += 1;
        }
        return out[0..len];
    }
};

/// Writes a tree as an S-expression to keep the tests short.
fn dump(writer: *std.Io.Writer, node: *const Node) std.Io.Writer.Error!void {
    switch (node.data) {
        .int => |v| try writer.print("{d}", .{v}),
        .float => |v| try writer.print("{d}", .{v}),
        .boolean => |v| try writer.print("{}", .{v}),
        .string => |v| try writer.print("\"{s}\"", .{v}),
        .identifier => |v| try writer.writeAll(v),
        .unary => |v| {
            try writer.print("({t} ", .{v.op});
            try dump(writer, v.operand);
            try writer.writeAll(")");
        },
        .binary => |v| {
            try writer.print("({t} ", .{v.op});
            try dump(writer, v.left);
            try writer.writeAll(" ");
            try dump(writer, v.right);
            try writer.writeAll(")");
        },
        inline .let, .assign => |v, tag| {
            try writer.print("({t} {s} ", .{ tag, v.name });
            try dump(writer, v.value);
            try writer.writeAll(")");
        },
        .if_expr => |v| {
            try writer.writeAll("(if ");
            try dump(writer, v.condition);
            try writer.writeAll(" ");
            try dump(writer, v.then);
            if (v.otherwise) |otherwise| {
                try writer.writeAll(" ");
                try dump(writer, otherwise);
            }
            try writer.writeAll(")");
        },
        .while_expr => |v| {
            try writer.writeAll("(while ");
            try dump(writer, v.condition);
            try writer.writeAll(" ");
            try dump(writer, v.body);
            try writer.writeAll(")");
        },
        .block => |statements| {
            try writer.writeAll("{");
            for (statements, 0..) |child, i| {
                if (i > 0) try writer.writeAll(" ");
                try dump(writer, child);
            }
            try writer.writeAll("}");
        },
        .call => |v| {
            try writer.writeAll("(call ");
            try dump(writer, v.callee);
            for (v.args) |arg| {
                try writer.writeAll(" ");
                try dump(writer, arg);
            }
            try writer.writeAll(")");
        },
        .function => |v| {
            try writer.writeAll("(fn (");
            for (v.params, 0..) |param, i| {
                if (i > 0) try writer.writeAll(" ");
                try writer.writeAll(param);
            }
            try writer.writeAll(") ");
            try dump(writer, v.body);
            try writer.writeAll(")");
        },
        .return_expr => |v| {
            try writer.writeAll("(return");
            if (v) |value| {
                try writer.writeAll(" ");
                try dump(writer, value);
            }
            try writer.writeAll(")");
        },
    }
}

fn expectTree(source: []const u8, expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const program = switch (try parse(arena.allocator(), source)) {
        .ok => |node| node,
        .err => |err| {
            std.debug.print("{d}:{d}: {s}\n", .{ err.line, err.column, err.message });
            return error.UnexpectedParseError;
        },
    };

    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try dump(&output.writer, program);
    try std.testing.expectEqualStrings(expected, output.written());
}

fn expectParseError(source: []const u8, line: usize, column: usize, message: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    switch (try parse(arena.allocator(), source)) {
        .ok => return error.ExpectedParseError,
        .err => |err| {
            try std.testing.expectEqualStrings(message, err.message);
            try std.testing.expectEqual(line, err.line);
            try std.testing.expectEqual(column, err.column);
        },
    }
}

test "arithmetic precedence and associativity" {
    try expectTree("1 + 2 * 3 - 4 / 2", "{(sub (add 1 (mul 2 3)) (div 4 2))}");
    try expectTree("(1 + 2) * 3", "{(mul (add 1 2) 3)}");
    try expectTree("-a * -(b + 1)", "{(mul (negate a) (negate (add b 1)))}");
}

test "comparison binds tighter than equality" {
    try expectTree("1 < 2 == 3 >= 4", "{(eq (lt 1 2) (gt_eq 3 4))}");
    try expectTree("a != b + 1", "{(not_eq a (add b 1))}");
}

test "literals" {
    try expectTree("1 2.5 true false \"a\\\"b\"", "{1 2.5 true false \"a\"b\"}");
    try expectTree("\"x\\ny\\\\\"", "{\"x\ny\\\"}");
}

test "let and assignment" {
    try expectTree("let x = 1; x = y = 2", "{(let x 1) (assign x (assign y 2))}");
}

test "if, else if and else" {
    try expectTree(
        "if a { 1 } else if b { 2 } else { 3 }",
        "{(if a {1} (if b {2} {3}))}",
    );
    try expectTree("if (x < 1) {}", "{(if (lt x 1) {})}");
}

test "while and blocks" {
    try expectTree("while i < 3 { i = i + 1; }", "{(while (lt i 3) {(assign i (add i 1))})}");
    try expectTree("{ let a = 1 a }", "{{(let a 1) a}}");
}

test "functions, calls and return" {
    try expectTree(
        "let add = fn(a, b) { return a + b }; add(1, 2 * 3)",
        "{(let add (fn (a b) {(return (add a b))})) (call add 1 (mul 2 3))}",
    );
    try expectTree("f()(1)", "{(call (call f) 1)}");
    try expectTree("fn() { return; }", "{(fn () {(return)})}");
    try expectTree("fn() { return\n1 }", "{(fn () {(return) 1})}");
}

test "a new line does not continue with '(' or '-'" {
    try expectTree("a\n(b)", "{a b}");
    try expectTree("a\n-b", "{a (negate b)}");
    try expectTree("a +\nb\n* c", "{(add a (mul b c))}");
}

test "owns its strings after the source is gone" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var source = "name".*;
    const result = try parse(arena.allocator(), &source);
    @memset(&source, 'x');

    try std.testing.expectEqualStrings("name", result.ok.data.block[0].data.identifier);
}

test "errors carry line and column" {
    try expectParseError("let = 1", 1, 5, "expected a name after 'let', found '='");
    try expectParseError("let x 1", 1, 7, "expected '=', found '1'");
    try expectParseError("1 +\n", 2, 1, "expected an expression, found end of input");
    try expectParseError("(1", 1, 3, "expected ')', found end of input");
    try expectParseError("if a {\n  1", 2, 4, "expected '}', found end of input");
    try expectParseError("1 = 2", 1, 3, "only a name can be assigned to");
    try expectParseError("return 1", 1, 1, "'return' outside of a function");
    try expectParseError("fn(a, a) {}", 1, 7, "duplicate parameter: a");
    try expectParseError("9223372036854775808", 1, 1, "integer literal is too large: 9223372036854775808");
}

test "lexer errors are reported" {
    try expectParseError("1 @ 2", 1, 3, "invalid character: @");
    try expectParseError("x = \"abc", 1, 5, "unterminated string");
    try expectParseError("\"\\q\"", 1, 1, "invalid escape in string: \"\\q\"");
    try expectParseError("12ab", 1, 1, "invalid number: 12ab");
}

test "deep nesting is an error, not a crash" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    for ([_][]const u8{ "(", "{", "-", "if a {} else " }) |piece| {
        var source: std.ArrayList(u8) = .empty;
        for (0..5000) |_| try source.appendSlice(arena.allocator(), piece);

        const result = try parse(arena.allocator(), source.items);
        try std.testing.expectEqualStrings("expression is nested too deeply", result.err.message);
    }
}
