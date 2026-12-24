//! Substring extraction by position: `substr`, `substr_replace`,
//! `substr_compare`, `str_split`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const common = @import("common.zig");

/// `substr($string, $offset)` — from `offset` to the end, as a VIEW.
///
/// Negative offsets count back from the end; anything out of range clamps to an
/// empty slice rather than failing, which is PHP's behaviour since 8.0.
pub fn substr(s: []const u8, offset: isize) []const u8 {
    const start = common.startOffset(s.len, offset);
    return s[start..];
}

/// `substr($string, $offset, $length)` — as a VIEW.
///
/// A negative `length` stops that many bytes before the end:
/// `substr('abcdef', 1, -2)` is `'bcd'`.
pub fn substr_len(s: []const u8, offset: isize, length: ?isize) []const u8 {
    const start = common.startOffset(s.len, offset);
    const span = common.spanLength(s.len, start, length);
    return s[start..][0..span];
}

/// `substr_replace($string, $replace, $offset, $length)`.
///
/// Splices `replace` over the selected span. Caller owns the result.
pub fn substr_replace(
    allocator: Allocator,
    s: []const u8,
    replace: []const u8,
    offset: isize,
    length: ?isize,
) Allocator.Error![]u8 {
    const start = common.startOffset(s.len, offset);
    const span = common.spanLength(s.len, start, length);

    const out = try allocator.alloc(u8, s.len - span + replace.len);
    @memcpy(out[0..start], s[0..start]);
    @memcpy(out[start..][0..replace.len], replace);
    @memcpy(out[start + replace.len ..], s[start + span ..]);
    return out;
}

/// `substr_compare($haystack, $needle, $offset)` — compare `needle` against the
/// haystack from `offset`, over the needle's whole length.
///
/// Returns `std.math.Order` rather than PHP's signed int: `.lt`, `.eq`, `.gt`.
/// `strcmp(a, b) == 0` is the single most mistyped line in ported code, and
/// `== .eq` cannot be typed wrong.
pub fn substr_compare(
    haystack: []const u8,
    needle: []const u8,
    offset: isize,
) error{OffsetOutOfRange}!std.math.Order {
    const start = try common.searchOffset(haystack.len, offset);
    return std.mem.order(u8, haystack[start..], needle);
}

/// `substr_compare($haystack, $needle, $offset, $length, $case_insensitive)`.
///
/// `length` truncates BOTH sides before comparing — PHP compares at most that
/// many bytes of each.
pub fn substr_compare_len(
    haystack: []const u8,
    needle: []const u8,
    offset: isize,
    length: ?usize,
    case_insensitive: bool,
) error{OffsetOutOfRange}!std.math.Order {
    const start = try common.searchOffset(haystack.len, offset);
    var a = haystack[start..];
    var b = needle;
    if (length) |n| {
        a = a[0..@min(n, a.len)];
        b = b[0..@min(n, b.len)];
    }
    return if (case_insensitive) std.ascii.orderIgnoreCase(a, b) else std.mem.order(u8, a, b);
}

/// `str_split($string, $length)` — the string cut into fixed-size chunks.
///
/// Only the OUTER array is allocated; every chunk is a view into `s`. Free it
/// with `allocator.free(parts)` and nothing else — freeing a chunk is a bug.
///
/// The last chunk is short if the length does not divide evenly. An empty
/// string yields an EMPTY array, which is PHP 8.2's behaviour; 8.1 and earlier
/// yielded one empty chunk.
pub fn str_split(
    allocator: Allocator,
    s: []const u8,
    length: usize,
) error{ OutOfMemory, InvalidLength }![][]const u8 {
    if (length == 0) return error.InvalidLength;
    if (s.len == 0) return allocator.alloc([]const u8, 0);

    const n = (s.len + length - 1) / length;
    const parts = try allocator.alloc([]const u8, n);
    for (parts, 0..) |*part, i| {
        const start = i * length;
        part.* = s[start..@min(start + length, s.len)];
    }
    return parts;
}

const t = std.testing;

test "substr handles every PHP offset shape" {
    try t.expectEqualStrings("cdef", substr("abcdef", 2));
    try t.expectEqualStrings("ef", substr("abcdef", -2));
    try t.expectEqualStrings("abcdef", substr("abcdef", -99));
    try t.expectEqualStrings("", substr("abcdef", 99));
    try t.expectEqualStrings("bcd", substr_len("abcdef", 1, -2));
    try t.expectEqualStrings("bc", substr_len("abcdef", 1, 2));
    try t.expectEqualStrings("", substr_len("abc", 1, -5));
}

test "substr_replace splices, grows and shrinks" {
    const a = t.allocator;
    const grown = try substr_replace(a, "Hello world", "brave new ", 6, 0);
    defer a.free(grown);
    try t.expectEqualStrings("Hello brave new world", grown);

    const cut = try substr_replace(a, "Hello world", "", 5, null);
    defer a.free(cut);
    try t.expectEqualStrings("Hello", cut);

    const tail = try substr_replace(a, "abcdef", "X", -2, null);
    defer a.free(tail);
    try t.expectEqualStrings("abcdX", tail);
}

test "substr_compare returns an Order, not a sign" {
    try t.expectEqual(std.math.Order.eq, try substr_compare_len("Hello world", "world", 6, null, false));
    try t.expectEqual(std.math.Order.eq, try substr_compare_len("Hello WORLD", "world", 6, null, true));
    try t.expectEqual(std.math.Order.eq, try substr_compare_len("Hello world", "wor", 6, 3, false));
    try t.expectError(error.OffsetOutOfRange, substr_compare("abc", "a", 9));
}

test "str_split allocates only the outer array" {
    const a = t.allocator;
    const parts = try str_split(a, "abcdefg", 3);
    defer a.free(parts);
    try t.expectEqual(@as(usize, 3), parts.len);
    try t.expectEqualStrings("abc", parts[0]);
    try t.expectEqualStrings("g", parts[2]);
    try t.expect(parts[0].ptr == @as([]const u8, "abcdefg").ptr);

    const empty = try str_split(a, "", 3);
    defer a.free(empty);
    try t.expectEqual(@as(usize, 0), empty.len);

    try t.expectError(error.InvalidLength, str_split(a, "abc", 0));
}
