//! Tree-walking evaluator. Conditions must be booleans, and arithmetic that
//! mixes an int and a float produces a float.

const std = @import("std");
const Node = @import("ast.zig").Node;
const parse = @import("parser.zig").parse;
const Value = @import("value.zig").Value;
const Env = @import("env.zig").Env;

/// Both limits turn runaway input into an error instead of a stack overflow.
const max_call_depth = 500;
const max_eval_depth = 5000;

/// `Return` unwinds a function body and never leaves `run`.
const Error = error{ Runtime, Return, OutOfMemory };

const Builtin = @FieldType(Value, "builtin");

const RuntimeError = struct {
    line: usize,
    column: usize,
    message: []const u8,
};

const Result = union(enum) {
    ok: Value,
    err: RuntimeError,
};

/// Keeps global bindings between calls to `run`. The trees passed to `run`
/// must stay alive until `deinit`.
pub const Evaluator = struct {
    gpa: std.mem.Allocator,
    /// Strings and error messages built at run time.
    arena: std.heap.ArenaAllocator,
    global: *Env,
    /// Closed scopes that a closure may still reach.
    retained: ?*Env = null,
    /// Number of closures created so far.
    closures: usize = 0,
    call_depth: usize = 0,
    eval_depth: usize = 0,
    return_value: Value = .nil,
    failure: RuntimeError = undefined,

    pub fn init(gpa: std.mem.Allocator) error{OutOfMemory}!Evaluator {
        const global = try gpa.create(Env);
        errdefer gpa.destroy(global);
        global.* = Env.init(null);
        errdefer global.deinit(gpa);
        for (std.enums.values(Builtin)) |builtin| {
            try global.define(gpa, @tagName(builtin), .{ .builtin = builtin });
        }
        return .{ .gpa = gpa, .arena = .init(gpa), .global = global };
    }

    pub fn deinit(self: *Evaluator) void {
        while (self.retained) |env| {
            self.retained = env.next_retained;
            self.destroyScope(env);
        }
        self.destroyScope(self.global);
        self.arena.deinit();
    }

    /// Runs a program and returns the value of its last statement. After an
    /// error, the bindings made before it remain.
    pub fn run(self: *Evaluator, program: *const Node) error{OutOfMemory}!Result {
        self.call_depth = 0;
        self.eval_depth = 0;

        const value = self.statements(program.data.block, self.global) catch |err| switch (err) {
            error.Runtime => return .{ .err = self.failure },
            error.Return => self.return_value,
            error.OutOfMemory => return error.OutOfMemory,
        };
        return .{ .ok = value };
    }

    fn fail(self: *Evaluator, node: *const Node, comptime format: []const u8, args: anytype) Error {
        self.failure = .{
            .line = node.line,
            .column = node.column,
            .message = try std.fmt.allocPrint(self.arena.allocator(), format, args),
        };
        return error.Runtime;
    }

    fn createScope(self: *Evaluator, parent: *Env) error{OutOfMemory}!*Env {
        const env = try self.gpa.create(Env);
        env.* = Env.init(parent);
        return env;
    }

    fn destroyScope(self: *Evaluator, env: *Env) void {
        env.deinit(self.gpa);
        self.gpa.destroy(env);
    }

    /// Frees a scope unless a closure was created while it was open.
    fn closeScope(self: *Evaluator, env: *Env, closures_before: usize) void {
        if (self.closures == closures_before) return self.destroyScope(env);
        env.next_retained = self.retained;
        self.retained = env;
    }

    fn statements(self: *Evaluator, nodes: []const *const Node, env: *Env) Error!Value {
        var value: Value = .nil;
        for (nodes) |node| value = try self.eval(node, env);
        return value;
    }

    fn eval(self: *Evaluator, node: *const Node, env: *Env) Error!Value {
        if (self.eval_depth >= max_eval_depth) return self.fail(node, "expression is nested too deeply", .{});
        self.eval_depth += 1;
        defer self.eval_depth -= 1;

        switch (node.data) {
            .int => |v| return .{ .int = v },
            .float => |v| return .{ .float = v },
            .boolean => |v| return .{ .boolean = v },
            .string => |v| return .{ .string = v },
            .identifier => |name| return env.get(name) orelse
                self.fail(node, "undefined name: {s}", .{name}),
            .unary => |unary| return self.negate(node, try self.eval(unary.operand, env)),
            .binary => |binary| {
                const left = try self.eval(binary.left, env);
                const right = try self.eval(binary.right, env);
                return self.binaryOp(node, left, right);
            },
            .let => |let| {
                const value = try self.eval(let.value, env);
                try env.define(self.gpa, let.name, value);
                return .nil;
            },
            .assign => |assign| {
                const value = try self.eval(assign.value, env);
                if (!env.assign(assign.name, value)) {
                    return self.fail(node, "undefined name: {s}", .{assign.name});
                }
                return value;
            },
            .if_expr => |if_expr| {
                if (try self.condition(if_expr.condition, env)) return self.eval(if_expr.then, env);
                if (if_expr.otherwise) |otherwise| return self.eval(otherwise, env);
                return .nil;
            },
            .while_expr => |while_expr| {
                while (try self.condition(while_expr.condition, env)) {
                    _ = try self.eval(while_expr.body, env);
                }
                return .nil;
            },
            .block => |nodes| {
                const closures_before = self.closures;
                const scope = try self.createScope(env);
                defer self.closeScope(scope, closures_before);
                return self.statements(nodes, scope);
            },
            .call => return self.call(node, env),
            .function => |function| {
                self.closures += 1;
                return .{ .function = .{ .params = function.params, .body = function.body, .env = env } };
            },
            .return_expr => |expr| {
                self.return_value = if (expr) |value| try self.eval(value, env) else .nil;
                return error.Return;
            },
        }
    }

    fn condition(self: *Evaluator, node: *const Node, env: *Env) Error!bool {
        const value = try self.eval(node, env);
        if (value != .boolean) return self.fail(node, "condition must be a boolean, found {t}", .{value});
        return value.boolean;
    }

    fn call(self: *Evaluator, node: *const Node, env: *Env) Error!Value {
        const data = node.data.call;
        const callee = try self.eval(data.callee, env);
        if (callee == .builtin) return self.callBuiltin(node, callee.builtin, env);
        if (callee != .function) return self.fail(node, "cannot call a value of type {t}", .{callee});

        const function = callee.function;
        if (data.args.len != function.params.len) {
            return self.fail(node, "wrong number of arguments: expected {d}, found {d}", .{ function.params.len, data.args.len });
        }
        if (self.call_depth >= max_call_depth) return self.fail(node, "maximum call depth exceeded", .{});

        const closures_before = self.closures;
        const scope = try self.createScope(function.env);
        defer self.closeScope(scope, closures_before);

        // Arguments are evaluated in the caller scope.
        for (function.params, data.args) |param, arg| {
            const value = try self.eval(arg, env);
            try scope.define(self.gpa, param, value);
        }

        self.call_depth += 1;
        defer self.call_depth -= 1;

        return self.statements(function.body.data.block, scope) catch |err| switch (err) {
            error.Return => self.return_value,
            else => err,
        };
    }

    fn callBuiltin(self: *Evaluator, node: *const Node, builtin: Builtin, env: *Env) Error!Value {
        const args = node.data.call.args;
        switch (builtin) {
            .len => {
                if (args.len != 1) return self.fail(node, "wrong number of arguments for len: expected 1, found {d}", .{args.len});
                const value = try self.eval(args[0], env);
                if (value != .string) return self.fail(args[0], "len expects a string, found {t}", .{value});
                return .{ .int = @intCast(value.string.len) };
            },
        }
    }

    fn negate(self: *Evaluator, node: *const Node, operand: Value) Error!Value {
        return switch (operand) {
            .int => |v| .{ .int = std.math.negate(v) catch return self.fail(node, "integer overflow", .{}) },
            .float => |v| .{ .float = -v },
            else => self.fail(node, "cannot negate a value of type {t}", .{operand}),
        };
    }

    fn binaryOp(self: *Evaluator, node: *const Node, left: Value, right: Value) Error!Value {
        const op = node.data.binary.op;

        if (op == .eq) return .{ .boolean = equal(left, right) };
        if (op == .not_eq) return .{ .boolean = !equal(left, right) };

        if (left == .int and right == .int) return self.intOp(node, left.int, right.int);

        if (toFloat(left)) |a| {
            if (toFloat(right)) |b| return self.floatOp(node, a, b);
        }

        if (op == .add and left == .string and right == .string) {
            const joined = try std.mem.concat(self.arena.allocator(), u8, &.{ left.string, right.string });
            return .{ .string = joined };
        }

        return self.fail(node, "unsupported operand types for {t}: {t} and {t}", .{ op, left, right });
    }

    fn intOp(self: *Evaluator, node: *const Node, a: i64, b: i64) Error!Value {
        const math = std.math;
        const result = switch (node.data.binary.op) {
            .add => math.add(i64, a, b),
            .sub => math.sub(i64, a, b),
            .mul => math.mul(i64, a, b),
            // Truncates toward zero.
            .div => math.divTrunc(i64, a, b),
            .lt => return .{ .boolean = a < b },
            .gt => return .{ .boolean = a > b },
            .lt_eq => return .{ .boolean = a <= b },
            .gt_eq => return .{ .boolean = a >= b },
            .eq, .not_eq => unreachable,
        };
        return .{ .int = result catch |err| switch (err) {
            error.Overflow => return self.fail(node, "integer overflow", .{}),
            error.DivisionByZero => return self.fail(node, "division by zero", .{}),
        } };
    }

    fn floatOp(self: *Evaluator, node: *const Node, a: f64, b: f64) Error!Value {
        const result = switch (node.data.binary.op) {
            .add => a + b,
            .sub => a - b,
            .mul => a * b,
            .div => if (b == 0) return self.fail(node, "division by zero", .{}) else a / b,
            .lt => return .{ .boolean = a < b },
            .gt => return .{ .boolean = a > b },
            .lt_eq => return .{ .boolean = a <= b },
            .gt_eq => return .{ .boolean = a >= b },
            .eq, .not_eq => unreachable,
        };
        if (!std.math.isFinite(result)) return self.fail(node, "float overflow", .{});
        return .{ .float = result };
    }
};

fn toFloat(value: Value) ?f64 {
    return switch (value) {
        .int => |v| @floatFromInt(v),
        .float => |v| v,
        else => null,
    };
}

/// Values of different types are not equal, except an int and a float.
fn equal(left: Value, right: Value) bool {
    if (left == .int and right == .int) return left.int == right.int;
    if (toFloat(left)) |a| {
        if (toFloat(right)) |b| return a == b;
    }
    if (std.meta.activeTag(left) != std.meta.activeTag(right)) return false;

    return switch (left) {
        .nil => true,
        .boolean => |v| v == right.boolean,
        .string => |v| std.mem.eql(u8, v, right.string),
        .function => |v| v.body == right.function.body and v.env == right.function.env,
        .builtin => |v| v == right.builtin,
        .int, .float => unreachable,
    };
}

/// Parses and runs `source`, then compares the printed result or error.
fn expectRun(source: []const u8, expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var evaluator = try Evaluator.init(std.testing.allocator);
    defer evaluator.deinit();

    const program = (try parse(arena.allocator(), source)).ok;

    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    switch (try evaluator.run(program)) {
        .ok => |value| try output.writer.print("{f}", .{value}),
        .err => |err| try output.writer.print("{d}:{d}: {s}", .{ err.line, err.column, err.message }),
    }
    try std.testing.expectEqualStrings(expected, output.written());
}

test "int arithmetic" {
    try expectRun("1 + 2 * 3 - 4 / 2", "5");
    try expectRun("-(7 / 2)", "-3");
    try expectRun("-7 / 2", "-3");
}

test "float and mixed arithmetic" {
    try expectRun("1.5 + 2.25", "3.75");
    try expectRun("1 + 2.0", "3.0");
    try expectRun("7 / 2.0", "3.5");
    try expectRun("-0.5 * 4", "-2.0");
}

test "comparisons and equality" {
    try expectRun("1 < 2", "true");
    try expectRun("2 <= 1", "false");
    try expectRun("2.5 > 2", "true");
    try expectRun("3 >= 3", "true");
    try expectRun("1 == 1.0", "true");
    try expectRun("1 != 2", "true");
    try expectRun("true == false", "false");
    try expectRun("\"a\" == \"a\"", "true");
    try expectRun("1 == \"1\"", "false");
}

test "strings" {
    try expectRun("\"foo\" + \"bar\"", "\"foobar\"");
    try expectRun("\"a\" < \"b\"", "1:5: unsupported operand types for lt: string and string");
}

test "let, assignment and scopes" {
    try expectRun("let x = 2 let y = x * 3 y + 1", "7");
    try expectRun("let x = 1", "nil");
    try expectRun("let x = 1 { let x = 2 } x", "1");
    try expectRun("let x = 1 { x = 2 } x", "2");
    try expectRun("{ let inner = 1 } inner", "1:19: undefined name: inner");
    try expectRun("y = 1", "1:3: undefined name: y");
}

test "if and else" {
    try expectRun("if 1 < 2 { 10 } else { 20 }", "10");
    try expectRun("if false { 10 }", "nil");
    try expectRun("let n = 5 if n < 0 { -1 } else if n == 0 { 0 } else { 1 }", "1");
    try expectRun("if 1 { 2 }", "1:4: condition must be a boolean, found int");
}

test "while" {
    try expectRun(
        \\let i = 0
        \\let sum = 0
        \\while i < 10000 {
        \\    i = i + 1
        \\    let step = i
        \\    sum = sum + step
        \\}
        \\sum
    , "50005000");
}

test "functions and return" {
    try expectRun("let add = fn(a, b) { a + b } add(2, 3)", "5");
    try expectRun("let f = fn(n) { if n > 0 { return 1 } return 0 } f(5) + f(-5)", "1");
    try expectRun("let f = fn() { while true { return 42 } } f()", "42");
    try expectRun("let f = fn() { return } f()", "nil");
    try expectRun("fn(x) { x * x }(4)", "16");
}

test "recursion" {
    try expectRun("let fact = fn(n) { if n <= 1 { return 1 } n * fact(n - 1) } fact(10)", "3628800");
    try expectRun("let sum = fn(n) { if n == 0 { return 0 } return n + sum(n - 1) } sum(499)", "124750");
}

test "closures keep their scope alive" {
    try expectRun(
        \\let counter = fn() {
        \\    let count = 0
        \\    fn() { count = count + 1 }
        \\}
        \\let next = counter()
        \\next()
        \\next()
    , "2");
    try expectRun("let f = 0 { let hidden = 7 f = fn() { hidden } } f()", "7");
}

test "call errors" {
    try expectRun("let x = 1 x()", "1:12: cannot call a value of type int");
    try expectRun("let f = fn(a) { a } f()", "1:22: wrong number of arguments: expected 1, found 0");
    try expectRun("let f = fn() { f() } f()", "1:17: maximum call depth exceeded");
}

test "len returns the length in bytes" {
    try expectRun("len(\"tinix\")", "5");
    try expectRun("len(\"tinix\") == 5", "true");
    try expectRun("len(\"\")", "0");
    try expectRun("len(\"ñ\")", "2");
    try expectRun("len(\"a\\n\")", "2");
    try expectRun("let str = \"ti\" len(str + \"nix\")", "5");
}

test "len errors" {
    try expectRun("len(42)", "1:5: len expects a string, found int");
    try expectRun("let x = true\nlen(x)", "2:5: len expects a string, found boolean");
    try expectRun("len()", "1:4: wrong number of arguments for len: expected 1, found 0");
    try expectRun("len(\"a\", \"b\")", "1:4: wrong number of arguments for len: expected 1, found 2");
    try expectRun("len(missing)", "1:5: undefined name: missing");
}

test "built-ins are values" {
    try expectRun("len", "<builtin len>");
    try expectRun("let size = len size(\"abc\")", "3");
    try expectRun("len == len", "true");
    try expectRun("let apply = fn(f, x) { f(x) } apply(len, \"abcd\")", "4");
    try expectRun("{ let len = 1 len } len(\"ab\")", "2");
}

fn initEvaluator(gpa: std.mem.Allocator) !void {
    var evaluator = try Evaluator.init(gpa);
    evaluator.deinit();
}

test "init frees everything when an allocation fails" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, initEvaluator, .{});
}

test "division by zero" {
    try expectRun("1 / 0", "1:3: division by zero");
    try expectRun("1.0 / 0", "1:5: division by zero");
    try expectRun("let f = fn(x) {\n  10 / x\n}\nf(0)", "2:6: division by zero");
}

test "overflow" {
    try expectRun("9223372036854775807 + 1", "1:21: integer overflow");
    try expectRun("-9223372036854775807 - 2", "1:22: integer overflow");
    try expectRun("4611686018427387904 * 2", "1:21: integer overflow");
    try expectRun("let min = -9223372036854775807 - 1 min / -1", "1:40: integer overflow");
    try expectRun("let min = -9223372036854775807 - 1; -min", "1:37: integer overflow");
    try expectRun("let x = 10000000000.0 while true { x = x * x }", "1:42: float overflow");
}

test "very long expression is an error, not a crash" {
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(std.testing.allocator);
    try source.append(std.testing.allocator, '1');
    for (0..20000) |_| try source.appendSlice(std.testing.allocator, "+1");

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var evaluator = try Evaluator.init(std.testing.allocator);
    defer evaluator.deinit();

    const result = try evaluator.run((try parse(arena.allocator(), source.items)).ok);
    try std.testing.expectEqualStrings("expression is nested too deeply", result.err.message);
}

test "globals survive between runs and after an error" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var evaluator = try Evaluator.init(std.testing.allocator);
    defer evaluator.deinit();

    _ = try evaluator.run((try parse(arena.allocator(), "let x = 1")).ok);
    const failed = try evaluator.run((try parse(arena.allocator(), "x = 2 1 / 0")).ok);
    try std.testing.expectEqualStrings("division by zero", failed.err.message);

    const result = try evaluator.run((try parse(arena.allocator(), "x")).ok);
    try std.testing.expectEqual(@as(i64, 2), result.ok.int);
}
