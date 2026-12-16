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
    ident,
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
        self.skipWhitespace();

        if (self.pos >= self.source.len) {
            return .{ .kind = .eof, .lexeme = "" };
        }

        const start = self.pos;
        const c = self.source[self.pos];
        self.pos += 1;

        if (std.ascii.isDigit(c)) {
          while (self.pos < self.source.len and std.ascii.isDigit(self.source[self.pos]))
            {
                self.pos += 1;
            }
            return .{ .kind = .int, .lexeme = self.source[start..self.pos] };
      }

      if (std.ascii.isAlphabetic(c) or c == '_') {
        while (self.pos < self.source.len and (std.ascii.isAlphanumeric(self.source[self.pos]) or self.source[self.pos] == '_'))

        {
          self.pos += 1;
        }
        return .{ .kind = .ident, .lexeme = self.source[start..self.pos] };

      }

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

    fn skipWhitespace(self: *Lexer) void {
        while (self.pos < self.source.len) {
            switch (self.source[self.pos]) {
                ' ', '\t', '\r', '\n' => self.pos += 1,
                else => return,
            }
        }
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

test "numbers and whitespace" {
    var lexer = Lexer.init("  12 + 345 ");

    const first = lexer.next();
    try std.testing.expectEqual(TokenKind.int, first.kind);
    try std.testing.expectEqualStrings("12", first.lexeme);

    try std.testing.expectEqual(TokenKind.plus, lexer.next().kind);

    const second = lexer.next();
    try std.testing.expectEqual(TokenKind.int, second.kind);
    try std.testing.expectEqualStrings("345", second.lexeme);

    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}

test "identifiers" {
  var lexer = Lexer.init("foo_1 + _bar");

  const first = lexer.next();
  try std.testing.expectEqual(TokenKind.ident, first.kind);
  try std.testing.expectEqualStrings("foo_1", first.lexeme);

  _= lexer.next();

  const second = lexer.next();
  try std.testing.expectEqual(TokenKind.ident, second.kind);
  try std.testing.expectEqualStrings("_bar", second.lexeme);
}
