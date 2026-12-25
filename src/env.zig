//! A scope: names bound to values, chained to the enclosing scope.

const std = @import("std");
const Value = @import("value.zig").Value;

pub const Env = struct {
    parent: ?*Env,
    /// Names are not copied: they must outlive the scope.
    values: std.StringHashMapUnmanaged(Value) = .empty,
    /// Links the scopes that closures keep alive. Owned by the evaluator.
    next_retained: ?*Env = null,

    pub fn init(parent: ?*Env) Env {
        return .{ .parent = parent };
    }

    pub fn deinit(self: *Env, allocator: std.mem.Allocator) void {
        self.values.deinit(allocator);
    }

    /// Binds a name in this scope, replacing an earlier binding of this scope.
    pub fn define(self: *Env, allocator: std.mem.Allocator, name: []const u8, value: Value) error{OutOfMemory}!void {
        try self.values.put(allocator, name, value);
    }

    /// Changes the nearest binding. Returns false when the name is unbound.
    pub fn assign(self: *Env, name: []const u8, value: Value) bool {
        var scope: ?*Env = self;
        while (scope) |env| : (scope = env.parent) {
            if (env.values.getPtr(name)) |slot| {
                slot.* = value;
                return true;
            }
        }
        return false;
    }

    pub fn get(self: *const Env, name: []const u8) ?Value {
        var scope: ?*const Env = self;
        while (scope) |env| : (scope = env.parent) {
            if (env.values.get(name)) |value| return value;
        }
        return null;
    }
};

test "lookup walks to the parent scope" {
    const allocator = std.testing.allocator;
    var outer = Env.init(null);
    defer outer.deinit(allocator);
    var inner = Env.init(&outer);
    defer inner.deinit(allocator);

    try outer.define(allocator, "x", .{ .int = 1 });
    try std.testing.expectEqual(@as(i64, 1), inner.get("x").?.int);
    try std.testing.expect(inner.get("y") == null);
}

test "define shadows and assign updates the nearest binding" {
    const allocator = std.testing.allocator;
    var outer = Env.init(null);
    defer outer.deinit(allocator);
    var inner = Env.init(&outer);
    defer inner.deinit(allocator);

    try outer.define(allocator, "x", .{ .int = 1 });
    try std.testing.expect(inner.assign("x", .{ .int = 2 }));
    try std.testing.expectEqual(@as(i64, 2), outer.get("x").?.int);

    try inner.define(allocator, "x", .{ .int = 3 });
    try std.testing.expect(inner.assign("x", .{ .int = 4 }));
    try std.testing.expectEqual(@as(i64, 4), inner.get("x").?.int);
    try std.testing.expectEqual(@as(i64, 2), outer.get("x").?.int);

    try std.testing.expect(!inner.assign("missing", .nil));
}
