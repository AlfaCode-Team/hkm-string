//! Shared vocabulary: the PHP constants, and the offset arithmetic that every
//! other file in this library defers to.
//!
//! PHP's offset rules are not obvious and they are not uniform across the
//! function set, so they live here ONCE and are called rather than re-derived.
//! Getting `substr('abc', -5, 2)` wrong in one place and right in another is
//! exactly the bug this file exists to prevent.

const std = @import("std");

// ── PHP constants ───────────────────────────────────────────────────────────
// Spelled the way PHP spells them so a port reads the same. They are real enum
// values, not integers, so a wrong one is a compile error rather than a silent
// mode switch.

pub const PadType = enum { left, right, both };
pub const STR_PAD_LEFT: PadType = .left;
pub const STR_PAD_RIGHT: PadType = .right;
pub const STR_PAD_BOTH: PadType = .both;

/// Which quotes `htmlspecialchars` converts. PHP 8.1 changed the default from
/// `ENT_COMPAT` to `ENT_QUOTES | ENT_SUBSTITUTE`; this library has no default
/// at all — the argument is always explicit.
pub const Quotes = enum { compat, quotes, noquotes };
pub const ENT_COMPAT: Quotes = .compat;
pub const ENT_QUOTES: Quotes = .quotes;
pub const ENT_NOQUOTES: Quotes = .noquotes;

/// `str_word_count` return shape.
pub const WordCountFormat = enum { count, words, positions };

/// The default character class PHP trims: space, form feed, tab, newline,
/// carriage return, vertical tab and NUL.
///
/// PHP'S ONLINE MANUAL IS WRONG ABOUT THIS. It documents the default as
/// `" \n\r\t\v\x00"`, omitting the form feed; php-src's own comment above
/// `php_trim_int` reads `' \f\t\n\r\v\0'`, and PHP 8.6.1 does strip
/// `\x0C`. This constant follows the code, not the manual — the parity suite
/// is what caught it.
///
/// It is also not `std.ascii.whitespace`, which has no NUL.
pub const TRIM_DEFAULT = " \t\n\r\x00\x0B\x0C";

/// `addcslashes`/`stripcslashes` and `htmlspecialchars` share no state; this is
/// just the set `quotemeta` escapes.
pub const QUOTEMETA_CHARS = ".\\+*?[^]$()";

// ── offset arithmetic ───────────────────────────────────────────────────────

/// PHP's rule for a start offset into a string of `len` bytes.
///
/// A non-negative offset is used as-is and clamped to `len`. A negative offset
/// counts back from the end and clamps at 0 — `substr('abc', -99)` is `'abc'`,
/// not an error.
pub fn startOffset(len: usize, offset: isize) usize {
    if (offset >= 0) {
        const o: usize = @intCast(offset);
        return @min(o, len);
    }
    const back: usize = @intCast(-offset);
    return if (back >= len) 0 else len - back;
}

/// PHP's rule for the LENGTH argument of `substr` and friends, applied after
/// `start` has already been resolved.
///
/// `null` means "to the end". A negative length means "stop that many bytes
/// before the end", which can select nothing at all — PHP yields `''` there
/// rather than erroring, so this returns 0.
pub fn spanLength(len: usize, start: usize, length: ?isize) usize {
    const remaining = len - start;
    const l = length orelse return remaining;
    if (l >= 0) {
        const u: usize = @intCast(l);
        return @min(u, remaining);
    }
    const drop: usize = @intCast(-l);
    return if (drop >= remaining) 0 else remaining - drop;
}

/// The offset argument shared by `strpos`, `stripos`, `substr_count` and
/// `str_contains`-adjacent searches.
///
/// PHP THROWS for an offset past the end of the string, where `substr` merely
/// clamps. Mirroring that distinction matters: a port that silently clamps
/// turns a caught `ValueError` into a wrong answer.
pub fn searchOffset(len: usize, offset: isize) error{OffsetOutOfRange}!usize {
    if (offset >= 0) {
        const o: usize = @intCast(offset);
        if (o > len) return error.OffsetOutOfRange;
        return o;
    }
    const back: usize = @intCast(-offset);
    if (back > len) return error.OffsetOutOfRange;
    return len - back;
}

/// True when `c` is in `set`. The hot path of every trim and span function.
pub fn inSet(c: u8, set: []const u8) bool {
    return std.mem.indexOfScalar(u8, set, c) != null;
}

/// A 256-bit membership table, built once when a set is scanned repeatedly.
/// `strspn` over a 2-byte set is faster with a linear scan; over a 60-byte
/// charlist it is not, and the callers that care use this.
pub const CharSet = struct {
    bits: [256]bool,

    pub fn init(set: []const u8) CharSet {
        var cs: CharSet = .{ .bits = @splat(false) };
        for (set) |c| cs.bits[c] = true;
        return cs;
    }

    /// PHP's `..` range syntax, as `addcslashes` and `ctype`-style charlists
    /// accept it: "a..z" means the 26 letters. A trailing or leading ".." is
    /// taken literally, which is what PHP does.
    pub fn initRanged(set: []const u8) CharSet {
        var cs: CharSet = .{ .bits = @splat(false) };
        var i: usize = 0;
        while (i < set.len) {
            if (i + 3 < set.len and set[i + 1] == '.' and set[i + 2] == '.' and set[i + 3] >= set[i]) {
                var c: usize = set[i];
                while (c <= set[i + 3]) : (c += 1) cs.bits[c] = true;
                i += 4;
            } else {
                cs.bits[set[i]] = true;
                i += 1;
            }
        }
        return cs;
    }

    pub fn has(cs: *const CharSet, c: u8) bool {
        return cs.bits[c];
    }
};

test "startOffset clamps both directions" {
    try std.testing.expectEqual(@as(usize, 0), startOffset(3, -99));
    try std.testing.expectEqual(@as(usize, 1), startOffset(3, -2));
    try std.testing.expectEqual(@as(usize, 3), startOffset(3, 99));
    try std.testing.expectEqual(@as(usize, 2), startOffset(3, 2));
}

test "spanLength honours a negative length" {
    // substr('abcdef', 1, -2) === 'bcd'
    try std.testing.expectEqual(@as(usize, 3), spanLength(6, 1, -2));
    // substr('abc', 1, -5) === ''
    try std.testing.expectEqual(@as(usize, 0), spanLength(3, 1, -5));
    try std.testing.expectEqual(@as(usize, 2), spanLength(3, 1, null));
}

test "searchOffset rejects what substr would clamp" {
    try std.testing.expectError(error.OffsetOutOfRange, searchOffset(3, 4));
    try std.testing.expectError(error.OffsetOutOfRange, searchOffset(3, -4));
    try std.testing.expectEqual(@as(usize, 3), try searchOffset(3, 3));
}

test "CharSet understands PHP's .. ranges" {
    const cs = CharSet.initRanged("a..f0..3");
    try std.testing.expect(cs.has('a'));
    try std.testing.expect(cs.has('f'));
    try std.testing.expect(!cs.has('g'));
    try std.testing.expect(cs.has('3'));
    try std.testing.expect(!cs.has('4'));
}
