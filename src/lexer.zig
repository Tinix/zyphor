const std = @import("std");

pub const TokenKind = enum {
    int,
    plus,
    minus,
    star,
    slash,
    lparen,
    rparen,
    illegal,
    eof,
};

pub const Token = struct {
    kind: TokenKind,
    lexeme: []const u8,
};

pub const Lexer = struct {
    source: []const u8,
    pos: usize = 0,

    pub fn init(source: []const u8) Lexer {
        return .{ .source = source };
    }

    pub fn next(self: *Lexer) Token {
        if (self.pos >= self.source.len) {
            return .{ .kind = .eof, .lexeme = "" };
        }

        const start = self.pos;
        const c = self.source[self.pos];
        self.pos += 1;

        const kind: TokenKind = switch (c) {
            '+' => .plus,
            '-' => .minus,
            '*' => .star,
            '/' => .slash,
            '(' => .lparen,
            ')' => .rparen,
            else => .illegal,
        };

        return .{ .kind = kind, .lexeme = self.source[start..self.pos] };
    }
};

test "single character tokens" {
    var lexer = Lexer.init("+-*/()");

    try std.testing.expectEqual(TokenKind.plus, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.minus, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.star, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.slash, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.lparen, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.rparen, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}
