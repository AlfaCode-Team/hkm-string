//! UTF-8 decoding with PHP's error recovery.
//!
//! Shared by `htmlspecialchars`/`htmlentities` (which substitute U+FFFD for
//! invalid input by default since PHP 8.1) and by the whole `mb_*` family.
//!
//! The recovery rule is the one PHP uses, and it is NOT "skip one byte":
//! an invalid sequence consumes its MAXIMAL VALID SUBPART. Verified against
//! PHP 8.6.1:
//!
//!     "\xC3"          -> one U+FFFD   (1 byte: truncated lead)
//!     "\xE2\x82"      -> one U+FFFD   (2 bytes: lead + one continuation)
//!     "\xC3\x28"      -> one U+FFFD, then "("   (0x28 is not a continuation)
//!     "\xFF\xFE"      -> TWO U+FFFD   (neither byte can lead)
//!     "\xED\xA0\x80"  -> one U+FFFD   (3 bytes: structurally fine, surrogate)
//!
//! Getting this wrong shows up as one replacement character too many in
//! rendered output, which is the kind of bug that reaches production.

const std = @import("std");

pub const REPLACEMENT: u21 = 0xFFFD;

/// One decoding step: either a code point, or an invalid run to replace.
pub const Step = struct {
    /// null when the bytes at this position are not valid UTF-8.
    cp: ?u21,
    /// How many bytes to advance — never 0, so a loop always terminates.
    len: usize,
};

/// Decode the sequence starting at `i`.
pub fn step(s: []const u8, i: usize) Step {
    const first = s[i];
    const expect: usize = switch (first) {
        0x00...0x7F => return .{ .cp = first, .len = 1 },
        0xC2...0xDF => 2,
        0xE0...0xEF => 3,
        0xF0...0xF4 => 4,
        // 0x80-0xBF is a stray continuation; 0xC0/0xC1 can only start an
        // overlong; 0xF5-0xFF is past the end of Unicode.
        else => return .{ .cp = null, .len = 1 },
    };

    // How many continuation bytes actually follow.
    var have: usize = 0;
    while (have + 1 < expect and i + 1 + have < s.len and isContinuation(s[i + 1 + have])) have += 1;
    if (have + 1 != expect) {
        // Truncated: the maximal valid subpart is the lead plus what followed.
        return .{ .cp = null, .len = 1 + have };
    }

    const cp: u21 = switch (expect) {
        2 => (@as(u21, first & 0x1F) << 6) | cont(s[i + 1]),
        3 => (@as(u21, first & 0x0F) << 12) | (cont(s[i + 1]) << 6) | cont(s[i + 2]),
        4 => (@as(u21, first & 0x07) << 18) | (cont(s[i + 1]) << 12) | (cont(s[i + 2]) << 6) | cont(s[i + 3]),
        else => unreachable,
    };

    // Overlong, surrogate, or beyond U+10FFFF: structurally complete but not a
    // code point, so the whole sequence is the invalid run.
    const minimum: u21 = switch (expect) {
        2 => 0x80,
        3 => 0x800,
        4 => 0x10000,
        else => unreachable,
    };
    if (cp < minimum or (cp >= 0xD800 and cp <= 0xDFFF) or cp > 0x10FFFF) {
        return .{ .cp = null, .len = expect };
    }
    return .{ .cp = cp, .len = expect };
}

fn isContinuation(c: u8) bool {
    return c & 0xC0 == 0x80;
}

fn cont(c: u8) u21 {
    return @as(u21, c & 0x3F);
}

/// Walks a string one code point at a time, reporting invalid runs rather than
/// hiding them.
pub const Iterator = struct {
    s: []const u8,
    i: usize = 0,

    pub fn init(s: []const u8) Iterator {
        return .{ .s = s };
    }

    /// The next code point, or null at the end. Invalid runs come back as
    /// U+FFFD — use `nextStep` when the difference matters.
    pub fn next(self: *Iterator) ?u21 {
        const st = self.nextStep() orelse return null;
        return st.cp orelse REPLACEMENT;
    }

    pub fn nextStep(self: *Iterator) ?Step {
        if (self.i >= self.s.len) return null;
        const st = step(self.s, self.i);
        self.i += st.len;
        return st;
    }

    /// The next code point together with the byte slice it came from.
    pub fn nextSlice(self: *Iterator) ?[]const u8 {
        if (self.i >= self.s.len) return null;
        const st = step(self.s, self.i);
        const from = self.i;
        self.i += st.len;
        return self.s[from..self.i];
    }
};

/// How many code points are in `s`, counting each invalid run as one.
///
/// This is `mb_strlen`'s answer, and it is deliberately total: PHP's
/// `mb_strlen` does not fail on malformed input, it counts the substitutions.
pub fn countCodepoints(s: []const u8) usize {
    var n: usize = 0;
    var it = Iterator.init(s);
    while (it.nextStep()) |_| n += 1;
    return n;
}

/// Byte offset of code point `index`, or `s.len` when it is past the end.
pub fn byteOffsetOf(s: []const u8, index: usize) usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i < s.len and n < index) {
        i += step(s, i).len;
        n += 1;
    }
    return i;
}

/// Append `cp` to `out` as UTF-8. Surrogates and out-of-range values are
/// written as U+FFFD rather than rejected, so callers never have to branch.
pub fn encodeInto(out: *std.ArrayList(u8), allocator: std.mem.Allocator, cp: u21) std.mem.Allocator.Error!void {
    var buf: [4]u8 = undefined;
    const safe: u21 = if (cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF)) REPLACEMENT else cp;
    const n = std.unicode.utf8Encode(safe, &buf) catch unreachable;
    try out.appendSlice(allocator, buf[0..n]);
}

const t = std.testing;

test "step reproduces PHP's maximal-subpart recovery" {
    // Each expectation was read off PHP 8.6.1's htmlspecialchars output.
    try t.expectEqual(Step{ .cp = 'a', .len = 1 }, step("a", 0));
    try t.expectEqual(Step{ .cp = null, .len = 1 }, step("\xC3", 0));
    try t.expectEqual(Step{ .cp = null, .len = 2 }, step("\xE2\x82", 0));
    try t.expectEqual(Step{ .cp = null, .len = 1 }, step("\xC3\x28", 0));
    try t.expectEqual(Step{ .cp = null, .len = 1 }, step("\xFF\xFE", 0));
    try t.expectEqual(Step{ .cp = null, .len = 1 }, step("\xFF\xFE", 1));
    try t.expectEqual(Step{ .cp = null, .len = 3 }, step("\xED\xA0\x80", 0));
    try t.expectEqual(Step{ .cp = 0x1F600, .len = 4 }, step("\xF0\x9F\x98\x80", 0));
    try t.expectEqual(Step{ .cp = 0xFC, .len = 2 }, step("ü", 0));
    // 0xC0 0x80 is the overlong NUL that keeps turning up in exploits.
    try t.expectEqual(Step{ .cp = null, .len = 1 }, step("\xC0\x80", 0));
}

test "counting and offsets" {
    try t.expectEqual(@as(usize, 5), countCodepoints("Grüße"));
    try t.expectEqual(@as(usize, 3), countCodepoints("a\xFF\xFEb"[0..3]));
    try t.expectEqual(@as(usize, 0), countCodepoints(""));

    // 'ü' is two bytes, so code point 3 starts at byte 4.
    try t.expectEqual(@as(usize, 4), byteOffsetOf("Grüße", 3));
    try t.expectEqual(@as(usize, 7), byteOffsetOf("Grüße", 99));
}
