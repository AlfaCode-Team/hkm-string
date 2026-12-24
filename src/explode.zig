//! Splitting and joining: `explode`, `implode`, `join`, `str_getcsv`.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const ExplodeError = error{ OutOfMemory, EmptySeparator };

/// `explode($separator, $string)` — split on every occurrence.
///
/// Only the OUTER array is allocated; every piece is a view into `s`. Free with
/// `allocator.free(parts)` and nothing else.
///
/// An empty separator is PHP 8's `ValueError`. An empty subject yields ONE
/// empty piece, not zero pieces — `explode(',', '')` is `['']` in PHP, and code
/// that assumed otherwise is the usual source of an off-by-one on import.
pub fn explode(allocator: Allocator, separator: []const u8, s: []const u8) ExplodeError![][]const u8 {
    if (separator.len == 0) return error.EmptySeparator;

    var n: usize = 1;
    var scan: usize = 0;
    while (std.mem.indexOfPos(u8, s, scan, separator)) |at| {
        n += 1;
        scan = at + separator.len;
    }

    const parts = try allocator.alloc([]const u8, n);
    errdefer allocator.free(parts);

    var i: usize = 0;
    var start: usize = 0;
    while (std.mem.indexOfPos(u8, s, start, separator)) |at| {
        parts[i] = s[start..at];
        start = at + separator.len;
        i += 1;
    }
    parts[i] = s[start..];
    return parts;
}

/// `explode($separator, $string, $limit)`.
///
///   * limit > 0 — at most `limit` pieces; the last one holds the whole
///     remainder, separators and all.
///   * limit = 0 — treated as 1, which is PHP's quirk, not a typo here.
///   * limit < 0 — every piece except the last `|limit|`. If that removes them
///     all, the result is an EMPTY array (not `['']`).
pub fn explode_limit(
    allocator: Allocator,
    separator: []const u8,
    s: []const u8,
    limit: isize,
) ExplodeError![][]const u8 {
    if (separator.len == 0) return error.EmptySeparator;

    if (limit > 0 or limit == 0) {
        const max: usize = if (limit == 0) 1 else @intCast(limit);
        var parts: std.ArrayList([]const u8) = .empty;
        errdefer parts.deinit(allocator);
        var start: usize = 0;
        while (parts.items.len + 1 < max) {
            const at = std.mem.indexOfPos(u8, s, start, separator) orelse break;
            try parts.append(allocator, s[start..at]);
            start = at + separator.len;
        }
        try parts.append(allocator, s[start..]);
        return parts.toOwnedSlice(allocator);
    }

    const all = try explode(allocator, separator, s);
    const drop: usize = @intCast(-limit);
    if (drop >= all.len) {
        allocator.free(all);
        return allocator.alloc([]const u8, 0);
    }
    const keep = all.len - drop;
    // Shrink in place rather than allocating a second array.
    if (allocator.resize(all, keep)) return all[0..keep];
    const trimmed = try allocator.dupe([]const u8, all[0..keep]);
    allocator.free(all);
    return trimmed;
}

/// `implode($separator, $array)` — join with a separator between pieces.
pub fn implode(allocator: Allocator, separator: []const u8, pieces: []const []const u8) Allocator.Error![]u8 {
    if (pieces.len == 0) return allocator.alloc(u8, 0);

    var total: usize = separator.len * (pieces.len - 1);
    for (pieces) |p| total += p.len;

    const out = try allocator.alloc(u8, total);
    var at: usize = 0;
    for (pieces, 0..) |p, i| {
        if (i != 0) {
            @memcpy(out[at..][0..separator.len], separator);
            at += separator.len;
        }
        @memcpy(out[at..][0..p.len], p);
        at += p.len;
    }
    return out;
}

/// `join()` — PHP's alias of `implode`.
pub const join = implode;

/// One parsed CSV line. Every field is an owned copy, because unescaping means
/// some of them cannot be views; `deinit` frees the lot.
pub const CsvRow = struct {
    fields: [][]u8,

    pub fn deinit(self: CsvRow, allocator: Allocator) void {
        for (self.fields) |f| allocator.free(f);
        allocator.free(self.fields);
    }
};

/// `str_getcsv($string, $separator, $enclosure, $escape)`.
///
/// Pass `escape = null` for the behaviour PHP 8.4 moved to and RFC 4180 always
/// had: a doubled enclosure (`""`) is the only way to embed one. Passing
/// `'\\'` reproduces PHP's historical, deprecated backslash escaping.
pub fn str_getcsv(
    allocator: Allocator,
    s: []const u8,
    separator: u8,
    enclosure: u8,
    escape: ?u8,
) Allocator.Error!CsvRow {
    var fields: std.ArrayList([]u8) = .empty;
    errdefer {
        for (fields.items) |f| allocator.free(f);
        fields.deinit(allocator);
    }

    var field: std.ArrayList(u8) = .empty;
    defer field.deinit(allocator);

    var i: usize = 0;
    var in_quotes = false;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (in_quotes) {
            if (escape != null and c == escape.? and i + 1 < s.len) {
                try field.append(allocator, s[i + 1]);
                i += 1;
            } else if (c == enclosure) {
                if (i + 1 < s.len and s[i + 1] == enclosure) {
                    try field.append(allocator, enclosure);
                    i += 1;
                } else {
                    in_quotes = false;
                }
            } else {
                try field.append(allocator, c);
            }
        } else if (c == enclosure) {
            in_quotes = true;
        } else if (c == separator) {
            try fields.append(allocator, try field.toOwnedSlice(allocator));
        } else {
            try field.append(allocator, c);
        }
    }
    try fields.append(allocator, try field.toOwnedSlice(allocator));

    return .{ .fields = try fields.toOwnedSlice(allocator) };
}

const t = std.testing;

test "explode on an empty subject yields one empty piece" {
    const a = t.allocator;
    const parts = try explode(a, ",", "");
    defer a.free(parts);
    try t.expectEqual(@as(usize, 1), parts.len);
    try t.expectEqualStrings("", parts[0]);
}

test "explode keeps empty pieces and views the subject" {
    const a = t.allocator;
    const subject = "a,,b,";
    const parts = try explode(a, ",", subject);
    defer a.free(parts);
    try t.expectEqual(@as(usize, 4), parts.len);
    try t.expectEqualStrings("a", parts[0]);
    try t.expectEqualStrings("", parts[1]);
    try t.expectEqualStrings("b", parts[2]);
    try t.expectEqualStrings("", parts[3]);
    try t.expect(parts[0].ptr == subject.ptr);

    try t.expectError(error.EmptySeparator, explode(a, "", "abc"));
}

test "explode_limit, positive, zero and negative" {
    const a = t.allocator;
    const three = try explode_limit(a, ",", "a,b,c,d", 2);
    defer a.free(three);
    try t.expectEqual(@as(usize, 2), three.len);
    try t.expectEqualStrings("b,c,d", three[1]);

    const one = try explode_limit(a, ",", "a,b,c", 0);
    defer a.free(one);
    try t.expectEqual(@as(usize, 1), one.len);
    try t.expectEqualStrings("a,b,c", one[0]);

    const dropped = try explode_limit(a, ",", "a,b,c,d", -2);
    defer a.free(dropped);
    try t.expectEqual(@as(usize, 2), dropped.len);
    try t.expectEqualStrings("b", dropped[1]);

    const none = try explode_limit(a, ",", "a,b", -5);
    defer a.free(none);
    try t.expectEqual(@as(usize, 0), none.len);
}

test "implode round-trips explode" {
    const a = t.allocator;
    const parts = try explode(a, "/", "usr/local/bin");
    defer a.free(parts);
    const back = try implode(a, "/", parts);
    defer a.free(back);
    try t.expectEqualStrings("usr/local/bin", back);

    const empty = try implode(a, ",", &.{});
    defer a.free(empty);
    try t.expectEqualStrings("", empty);
}

test "str_getcsv unwraps enclosures and doubled quotes" {
    const a = t.allocator;
    const row = try str_getcsv(a, "a,\"b,c\",\"say \"\"hi\"\"\",", ',', '"', null);
    defer row.deinit(a);
    try t.expectEqual(@as(usize, 4), row.fields.len);
    try t.expectEqualStrings("a", row.fields[0]);
    try t.expectEqualStrings("b,c", row.fields[1]);
    try t.expectEqualStrings("say \"hi\"", row.fields[2]);
    try t.expectEqualStrings("", row.fields[3]);
}
