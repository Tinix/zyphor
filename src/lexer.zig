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
    kw_let,
    kw_if,
    kw_fn,
    assign,
    eq,
    not_eq,
    lt,
    gt,
    lt_eq,
    gt_eq,
    float,
    string,
    comma,
    semicolon,
    lbrace,
    rbrace,
    kw_else,
    kw_return,
    kw_true,
    kw_false,
    kw_while,
    invalid_number,
    invalid_escape,
    unterminated_string,
};

pub const Token = struct {
    kind: TokenKind,
    /// Source text of the token. Strings keep their quotes and escapes.
    lexeme: []const u8,
    /// 1-based line of the first byte.
    line: usize,
    /// 1-based column of the first byte, counted in bytes.
    column: usize,
};

const keywords = std.StaticStringMap(TokenKind).initComptime(.{
    .{ "let", .kw_let },
    .{ "if", .kw_if },
    .{ "else", .kw_else },
    .{ "fn", .kw_fn },
    .{ "return", .kw_return },
    .{ "true", .kw_true },
    .{ "false", .kw_false },
    .{ "while", .kw_while },
});

fn isIdentChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

pub const Lexer = struct {
    source: []const u8,
    pos: usize = 0,
    line: usize = 1,
    line_start: usize = 0,

    pub fn init(source: []const u8) Lexer {
        return .{ .source = source };
    }

    pub fn next(self: *Lexer) Token {
        self.skipTrivia();

        const start = self.pos;
        const line = self.line;
        const column = start - self.line_start + 1;
        const kind = self.scan();

        return .{ .kind = kind, .lexeme = self.source[start..self.pos], .line = line, .column = column };
    }

    fn scan(self: *Lexer) TokenKind {
        const c = self.advance() orelse return .eof;

        return switch (c) {
            '0'...'9' => self.number(),
            'a'...'z', 'A'...'Z', '_' => self.identifier(),
            '"' => self.string(),
            '=' => if (self.match('=')) .eq else .assign,
            '!' => if (self.match('=')) .not_eq else .illegal,
            '<' => if (self.match('=')) .lt_eq else .lt,
            '>' => if (self.match('=')) .gt_eq else .gt,
            '+' => .plus,
            '-' => .minus,
            '*' => .star,
            '/' => .slash,
            '(' => .lparen,
            ')' => .rparen,
            '{' => .lbrace,
            '}' => .rbrace,
            ',' => .comma,
            ';' => .semicolon,
            else => self.illegal(c),
        };
    }

    fn peek(self: Lexer, offset: usize) ?u8 {
        const index = self.pos + offset;
        return if (index < self.source.len) self.source[index] else null;
    }

    fn advance(self: *Lexer) ?u8 {
        const c = self.peek(0) orelse return null;
        self.pos += 1;
        return c;
    }

    fn match(self: *Lexer, expected: u8) bool {
        if (self.peek(0) != expected) return false;
        self.pos += 1;
        return true;
    }

    fn skipDigits(self: *Lexer) void {
        while (self.peek(0)) |c| : (self.pos += 1) {
            if (!std.ascii.isDigit(c)) return;
        }
    }

    fn number(self: *Lexer) TokenKind {
        var kind: TokenKind = .int;
        self.skipDigits();

        // A dot is part of the number only when a digit follows it.
        if (self.peek(0) == '.' and std.ascii.isDigit(self.peek(1) orelse 0)) {
            self.pos += 1;
            self.skipDigits();
            kind = .float;
        }

        // Reject input such as "12abc" instead of splitting it in two tokens.
        while (self.peek(0)) |c| : (self.pos += 1) {
            if (!isIdentChar(c)) break;
            kind = .invalid_number;
        }

        return kind;
    }

    fn identifier(self: *Lexer) TokenKind {
        const start = self.pos - 1;
        while (self.peek(0)) |c| : (self.pos += 1) {
            if (!isIdentChar(c)) break;
        }
        return keywords.get(self.source[start..self.pos]) orelse .ident;
    }

    /// Scans up to the closing quote. Strings cannot span lines.
    fn string(self: *Lexer) TokenKind {
        var kind: TokenKind = .string;
        while (self.peek(0)) |c| {
            if (c == '\n') break;
            self.pos += 1;
            if (c == '"') return kind;
            if (c != '\\') continue;

            const escaped = self.peek(0) orelse break;
            if (escaped == '\n') break;
            self.pos += 1;
            switch (escaped) {
                'n', 't', 'r', '0', '"', '\\' => {},
                else => kind = .invalid_escape,
            }
        }
        return .unterminated_string;
    }

    /// Consumes a whole UTF-8 sequence so the lexeme stays printable.
    fn illegal(self: *Lexer, first: u8) TokenKind {
        const len = std.unicode.utf8ByteSequenceLength(first) catch 1;
        self.pos = @min(self.pos + len - 1, self.source.len);
        return .illegal;
    }

    fn skipTrivia(self: *Lexer) void {
        while (self.peek(0)) |c| {
            switch (c) {
                ' ', '\t', '\r' => self.pos += 1,
                '\n' => {
                    self.pos += 1;
                    self.line += 1;
                    self.line_start = self.pos;
                },
                '#' => while (self.peek(0)) |skipped| : (self.pos += 1) {
                    if (skipped == '\n') break;
                },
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

    _ = lexer.next();

    const second = lexer.next();
    try std.testing.expectEqual(TokenKind.ident, second.kind);
    try std.testing.expectEqualStrings("_bar", second.lexeme);
}

test "keywords" {
    var lexer = Lexer.init("let foo if fn");

    try std.testing.expectEqual(TokenKind.kw_let, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.kw_if, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.kw_fn, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}

test "comparison operators" {
    var lexer = Lexer.init("= == != < >");

    try std.testing.expectEqual(TokenKind.assign, lexer.next().kind);

    const eq = lexer.next();
    try std.testing.expectEqual(TokenKind.eq, eq.kind);
    try std.testing.expectEqualStrings("==", eq.lexeme);

    const not_eq = lexer.next();
    try std.testing.expectEqual(TokenKind.not_eq, not_eq.kind);
    try std.testing.expectEqualStrings("!=", not_eq.lexeme);

    try std.testing.expectEqual(TokenKind.lt, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.gt, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}

test "lone bang is illegal" {
    var lexer = Lexer.init("!");

    try std.testing.expectEqual(TokenKind.illegal, lexer.next().kind);
}

test "operators without spaces" {
    var lexer = Lexer.init("a==b!=c");

    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.eq, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.not_eq, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}

test "let statement" {
    var lexer = Lexer.init("let x=5");

    try std.testing.expectEqual(TokenKind.kw_let, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.assign, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.int, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}

test "less and greater than or equal" {
    var lexer = Lexer.init("< <= > >=");

    try std.testing.expectEqual(TokenKind.lt, lexer.next().kind);

    const lt_eq = lexer.next();
    try std.testing.expectEqual(TokenKind.lt_eq, lt_eq.kind);
    try std.testing.expectEqualStrings("<=", lt_eq.lexeme);

    try std.testing.expectEqual(TokenKind.gt, lexer.next().kind);

    const gt_eq = lexer.next();
    try std.testing.expectEqual(TokenKind.gt_eq, gt_eq.kind);
    try std.testing.expectEqualStrings(">=", gt_eq.lexeme);

    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}

test "comparisons without spaces" {
    var lexer = Lexer.init("a<=b>=c<d>e");

    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.lt_eq, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.gt_eq, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.lt, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.gt, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.ident, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}

fn expectKinds(source: []const u8, expected: []const TokenKind) !void {
    var lexer = Lexer.init(source);
    for (expected) |kind| {
        try std.testing.expectEqual(kind, lexer.next().kind);
    }
    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}

test "floats" {
    var lexer = Lexer.init("3.14+0.5");

    const first = lexer.next();
    try std.testing.expectEqual(TokenKind.float, first.kind);
    try std.testing.expectEqualStrings("3.14", first.lexeme);

    try std.testing.expectEqual(TokenKind.plus, lexer.next().kind);
    try std.testing.expectEqual(TokenKind.float, lexer.next().kind);
}

test "dot without digits on both sides is illegal" {
    try expectKinds("1.", &.{ .int, .illegal });
    try expectKinds(".5", &.{ .illegal, .int });
}

test "letters glued to a number" {
    try expectKinds("12abc 1.5x", &.{ .invalid_number, .invalid_number });
}

test "strings keep quotes and escapes" {
    var lexer = Lexer.init(
        \\"hi \"you\"\n" "" "# not a comment"
    );

    const first = lexer.next();
    try std.testing.expectEqual(TokenKind.string, first.kind);
    try std.testing.expectEqualStrings(
        \\"hi \"you\"\n"
    , first.lexeme);

    try std.testing.expectEqualStrings("\"\"", lexer.next().lexeme);
    try std.testing.expectEqualStrings("\"# not a comment\"", lexer.next().lexeme);
    try std.testing.expectEqual(TokenKind.eof, lexer.next().kind);
}

test "bad strings" {
    try expectKinds("\"open", &.{.unterminated_string});
    try expectKinds("\"open\\", &.{.unterminated_string});
    try expectKinds("\"open\nx", &.{ .unterminated_string, .ident });
    try expectKinds("\"a\\qb\" 1", &.{ .invalid_escape, .int });
}

test "punctuation" {
    try expectKinds(",;{}", &.{ .comma, .semicolon, .lbrace, .rbrace });
}

test "all keywords" {
    try expectKinds("let if else fn return true false while lettuce", &.{
        .kw_let,  .kw_if,    .kw_else,  .kw_fn, .kw_return,
        .kw_true, .kw_false, .kw_while, .ident,
    });
}

test "comments run to the end of the line" {
    try expectKinds("# first\n1 # second\n# third", &.{.int});
}

test "line and column" {
    var lexer = Lexer.init("let x = 1\r\n  # note\n\tx \"s\"");
    const expected = [_][2]usize{ .{ 1, 1 }, .{ 1, 5 }, .{ 1, 7 }, .{ 1, 9 }, .{ 3, 2 }, .{ 3, 4 }, .{ 3, 7 } };

    for (expected) |position| {
        const token = lexer.next();
        try std.testing.expectEqual(position[0], token.line);
        try std.testing.expectEqual(position[1], token.column);
    }
}

test "non ASCII character is one illegal token" {
    var lexer = Lexer.init("ñ 1");

    const bad = lexer.next();
    try std.testing.expectEqual(TokenKind.illegal, bad.kind);
    try std.testing.expectEqualStrings("ñ", bad.lexeme);
    try std.testing.expectEqual(@as(usize, 4), lexer.next().column);
}
