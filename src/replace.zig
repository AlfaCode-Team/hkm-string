//! Replacement: `str_replace`, `str_ireplace`, `strtr`, `str_rot13`,
//! `str_increment`, `str_decrement`.
//!
//! ## The `_counted` and `_many` suffixes
//!
//! PHP's `str_replace` takes a by-reference `$count` and accepts arrays for
//! `$search`/`$replace`. Zig has neither by-reference out-params in a natural
//! position nor overloading, so the extras are spelled in the name:
//!
//!   * plain      — PHP's REQUIRED arguments only, the shape you reach for.
//!   * `_counted` — adds the `&$count` out-parameter.
//!   * `_many`    — PHP's array form: searches applied in order, each over the
//!     whole result of the previous one.
//!
//! That ordering matters and is PHP's, not a simplification: with
//! `['a','b'] => ['b','c']` the subject `'a'` comes out `'c'`, because the
//! second pass sees what the first produced.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// `str_replace($search, $replace, $subject)`.
pub fn str_replace(
    allocator: Allocator,
    search: []const u8,
    replace: []const u8,
    subject: []const u8,
) Allocator.Error![]u8 {
    return replaceAlloc(allocator, search, replace, subject, null, false);
}

/// `str_replace($search, $replace, $subject, $count)`.
pub fn str_replace_counted(
    allocator: Allocator,
    search: []const u8,
    replace: []const u8,
    subject: []const u8,
    count: *usize,
) Allocator.Error![]u8 {
    return replaceAlloc(allocator, search, replace, subject, count, false);
}

/// `str_ireplace($search, $replace, $subject)` — ASCII case-insensitive.
pub fn str_ireplace(
    allocator: Allocator,
    search: []const u8,
    replace: []const u8,
    subject: []const u8,
) Allocator.Error![]u8 {
    return replaceAlloc(allocator, search, replace, subject, null, true);
}

/// `str_ireplace($search, $replace, $subject, $count)`.
pub fn str_ireplace_counted(
    allocator: Allocator,
    search: []const u8,
    replace: []const u8,
    subject: []const u8,
    count: *usize,
) Allocator.Error![]u8 {
    return replaceAlloc(allocator, search, replace, subject, count, true);
}

/// `str_replace([$a, $b], [$x, $y], $subject)`.
///
/// When `replaces` is shorter than `searches` the missing entries are the empty
/// string — PHP deletes rather than erroring.
pub fn str_replace_many(
    allocator: Allocator,
    searches: []const []const u8,
    replaces: []const []const u8,
    subject: []const u8,
) Allocator.Error![]u8 {
    return replaceManyAlloc(allocator, searches, replaces, subject, null, false);
}

/// `str_replace([$a, $b], [$x, $y], $subject, $count)`.
pub fn str_replace_many_counted(
    allocator: Allocator,
    searches: []const []const u8,
    replaces: []const []const u8,
    subject: []const u8,
    count: *usize,
) Allocator.Error![]u8 {
    return replaceManyAlloc(allocator, searches, replaces, subject, count, false);
}

/// `str_ireplace([$a, $b], [$x, $y], $subject)`.
pub fn str_ireplace_many(
    allocator: Allocator,
    searches: []const []const u8,
    replaces: []const []const u8,
    subject: []const u8,
) Allocator.Error![]u8 {
    return replaceManyAlloc(allocator, searches, replaces, subject, null, true);
}

/// `str_ireplace([$a, $b], [$x, $y], $subject, $count)`.
pub fn str_ireplace_many_counted(
    allocator: Allocator,
    searches: []const []const u8,
    replaces: []const []const u8,
    subject: []const u8,
    count: *usize,
) Allocator.Error![]u8 {
    return replaceManyAlloc(allocator, searches, replaces, subject, count, true);
}

fn findFrom(haystack: []const u8, from: usize, needle: []const u8, fold: bool) ?usize {
    return if (fold)
        std.ascii.findIgnoreCasePos(haystack, from, needle)
    else
        std.mem.indexOfPos(u8, haystack, from, needle);
}

fn replaceAlloc(
    allocator: Allocator,
    search: []const u8,
    replace: []const u8,
    subject: []const u8,
    count: ?*usize,
    fold: bool,
) Allocator.Error![]u8 {
    // An empty search is a no-op in PHP, not an error and not an infinite loop.
    if (search.len == 0) {
        if (count) |c| c.* = 0;
        return allocator.dupe(u8, subject);
    }

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var n: usize = 0;
    var at: usize = 0;
    while (findFrom(subject, at, search, fold)) |hit| {
        try out.appendSlice(allocator, subject[at..hit]);
        try out.appendSlice(allocator, replace);
        at = hit + search.len;
        n += 1;
    }
    try out.appendSlice(allocator, subject[at..]);
    if (count) |c| c.* = n;
    return out.toOwnedSlice(allocator);
}

fn replaceManyAlloc(
    allocator: Allocator,
    searches: []const []const u8,
    replaces: []const []const u8,
    subject: []const u8,
    count: ?*usize,
    fold: bool,
) Allocator.Error![]u8 {
    var total: usize = 0;
    var current = try allocator.dupe(u8, subject);
    errdefer allocator.free(current);

    for (searches, 0..) |search, i| {
        const replace = if (i < replaces.len) replaces[i] else "";
        var pass: usize = 0;
        const next = try replaceAlloc(allocator, search, replace, current, &pass, fold);
        allocator.free(current);
        current = next;
        total += pass;
    }
    if (count) |c| c.* = total;
    return current;
}

/// `strtr($string, $from, $to)` — byte-for-byte translation.
///
/// Only the first `min(from.len, to.len)` pairs are used, exactly as PHP does;
/// a longer `from` simply has its tail ignored rather than mapping to nothing.
pub fn strtr(allocator: Allocator, s: []const u8, from: []const u8, to: []const u8) Allocator.Error![]u8 {
    const pairs = @min(from.len, to.len);
    var map: [256]u8 = undefined;
    for (&map, 0..) |*m, i| m.* = @intCast(i);
    for (from[0..pairs], to[0..pairs]) |f, tc| map[f] = tc;

    const out = try allocator.alloc(u8, s.len);
    for (s, out) |c, *o| o.* = map[c];
    return out;
}

/// `strtr($string, $pairs)` — multi-byte key translation.
///
/// At each position the LONGEST matching key wins and the scan resumes after
/// the replacement, so a replacement is never re-examined. Keys of length 0 are
/// skipped. Equal-length keys are tried in the order given.
pub fn strtr_pairs(
    allocator: Allocator,
    s: []const u8,
    pairs: []const [2][]const u8,
) Allocator.Error![]u8 {
    // Longest key first, insertion order breaking ties.
    const order = try allocator.alloc(usize, pairs.len);
    defer allocator.free(order);
    for (order, 0..) |*o, i| o.* = i;
    const Ctx = struct {
        pairs: []const [2][]const u8,
        fn lessThan(ctx: @This(), a: usize, b: usize) bool {
            return ctx.pairs[a][0].len > ctx.pairs[b][0].len;
        }
    };
    std.mem.sort(usize, order, Ctx{ .pairs = pairs }, Ctx.lessThan);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    outer: while (i < s.len) {
        for (order) |oi| {
            const key = pairs[oi][0];
            if (key.len == 0 or key.len > s.len - i) continue;
            if (std.mem.eql(u8, s[i..][0..key.len], key)) {
                try out.appendSlice(allocator, pairs[oi][1]);
                i += key.len;
                continue :outer;
            }
        }
        try out.append(allocator, s[i]);
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

/// `str_rot13($string)` — the self-inverse ASCII letter rotation.
pub fn str_rot13(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const out = try allocator.alloc(u8, s.len);
    for (s, out) |c, *o| o.* = switch (c) {
        'a'...'m', 'A'...'M' => c + 13,
        'n'...'z', 'N'...'Z' => c - 13,
        else => c,
    };
    return out;
}

pub const IncrementError = error{ OutOfMemory, NotAlphanumeric, CannotDecrement };

/// `str_increment($string)` — PHP 8.3's alphanumeric successor.
///
/// `'a' → 'b'`, `'z' → 'aa'`, `'Az' → 'Ba'`, `'a9' → 'b0'`, `'9' → '10'`.
/// An empty or non-alphanumeric subject is `error.NotAlphanumeric`, which is
/// PHP's `ValueError`.
pub fn str_increment(allocator: Allocator, s: []const u8) IncrementError![]u8 {
    try requireAlnum(s);

    var buf = try allocator.alloc(u8, s.len + 1);
    errdefer allocator.free(buf);
    @memcpy(buf[1..], s);

    var carry = true;
    var pos: usize = s.len; // index into buf, walking right to left
    while (carry and pos >= 1) : (pos -= 1) {
        const ch = buf[pos];
        switch (ch) {
            'z' => buf[pos] = 'a',
            'Z' => buf[pos] = 'A',
            '9' => buf[pos] = '0',
            else => {
                buf[pos] = ch + 1;
                carry = false;
            },
        }
    }
    if (!carry) {
        const out = try allocator.dupe(u8, buf[1..]);
        allocator.free(buf);
        return out;
    }

    // The carry fell off the front: widen with a digit or a letter matching
    // whatever kind the leading character is now.
    buf[0] = switch (buf[1]) {
        '0' => '1',
        'a' => 'a',
        'A' => 'A',
        else => unreachable,
    };
    return buf;
}

/// `str_decrement($string)` — PHP 8.3's alphanumeric predecessor.
///
/// `'b' → 'a'`, `'10' → '9'`, `'aa' → 'z'`, `'b0' → 'a9'`. Round-trips with
/// `str_increment` for every value `str_increment` can produce.
///
/// `'a'`, `'A'` and `'0'` have no predecessor and give `error.CannotDecrement`
/// (PHP's `ValueError`); so does any string that borrows past its first
/// character while that character is the lowest of its kind — `'00'`, for
/// instance. Non-alphanumeric input is `error.NotAlphanumeric`.
pub fn str_decrement(allocator: Allocator, s: []const u8) IncrementError![]u8 {
    try requireAlnum(s);

    const buf = try allocator.dupe(u8, s);
    errdefer allocator.free(buf);

    var carry = true;
    var pos: usize = s.len;
    while (carry and pos >= 1) : (pos -= 1) {
        const ch = buf[pos - 1];
        switch (ch) {
            'a' => buf[pos - 1] = 'z',
            'A' => buf[pos - 1] = 'Z',
            '0' => buf[pos - 1] = '9',
            else => {
                buf[pos - 1] = ch - 1;
                carry = false;
            },
        }
    }

    // Borrowed off the front, or narrowed to a leading zero: both drop the
    // leading byte, and on a one-byte subject both mean "no predecessor".
    const narrows = carry or (buf.len > 1 and buf[0] == '0');
    if (narrows) {
        if (buf.len == 1) return error.CannotDecrement;
        const out = try allocator.dupe(u8, buf[1..]);
        allocator.free(buf);
        return out;
    }
    return buf;
}

fn requireAlnum(s: []const u8) error{NotAlphanumeric}!void {
    if (s.len == 0) return error.NotAlphanumeric;
    for (s) |c| if (!std.ascii.isAlphanumeric(c)) return error.NotAlphanumeric;
}

const t = std.testing;

test "str_replace counts and handles an empty search" {
    const a = t.allocator;
    var n: usize = 0;
    const r = try str_replace_counted(a, "o", "0", "foo boo", &n);
    defer a.free(r);
    try t.expectEqualStrings("f00 b00", r);
    try t.expectEqual(@as(usize, 4), n);

    const noop = try str_replace_counted(a, "", "x", "abc", &n);
    defer a.free(noop);
    try t.expectEqualStrings("abc", noop);
    try t.expectEqual(@as(usize, 0), n);
}

test "str_ireplace folds case but keeps the replacement verbatim" {
    const a = t.allocator;
    const r = try str_ireplace(a, "WORLD", "there", "Hello World");
    defer a.free(r);
    try t.expectEqualStrings("Hello there", r);
}

test "str_replace_many applies passes in order, seeing earlier output" {
    const a = t.allocator;
    const r = try str_replace_many(a, &.{ "a", "b" }, &.{ "b", "c" }, "a");
    defer a.free(r);
    try t.expectEqualStrings("c", r);

    // A short replace array deletes the surplus searches.
    const d = try str_replace_many(a, &.{ "x", "y" }, &.{"X"}, "xyz");
    defer a.free(d);
    try t.expectEqualStrings("Xz", d);
}

test "strtr byte map ignores the tail of an over-long from" {
    const a = t.allocator;
    const r = try strtr(a, "hello", "el", "ip");
    defer a.free(r);
    try t.expectEqualStrings("hippo", r);

    const short = try strtr(a, "abc", "abc", "x");
    defer a.free(short);
    try t.expectEqualStrings("xbc", short);
}

test "strtr_pairs prefers the longest key and never rescans output" {
    const a = t.allocator;
    const r = try strtr_pairs(a, "Hi all", &.{
        .{ "Hi", "Hello" },
        .{ "Hi all", "Hi everyone" },
    });
    defer a.free(r);
    try t.expectEqualStrings("Hi everyone", r);

    // 'a' -> 'b' must not then be seen by 'b' -> 'c'.
    const once = try strtr_pairs(a, "a", &.{ .{ "a", "b" }, .{ "b", "c" } });
    defer a.free(once);
    try t.expectEqualStrings("b", once);
}

test "str_rot13 is its own inverse" {
    const a = t.allocator;
    const once = try str_rot13(a, "Hello, World! 42");
    defer a.free(once);
    try t.expectEqualStrings("Uryyb, Jbeyq! 42", once);
    const twice = try str_rot13(a, once);
    defer a.free(twice);
    try t.expectEqualStrings("Hello, World! 42", twice);
}

test "str_increment carries across kinds and widens" {
    const a = t.allocator;
    const cases = [_][2][]const u8{
        .{ "a", "b" },
        .{ "z", "aa" },
        .{ "Z", "AA" },
        .{ "9", "10" },
        .{ "Az", "Ba" },
        .{ "a9", "b0" },
        .{ "zz", "aaa" },
        .{ "Zz", "AAa" },
    };
    for (cases) |c| {
        const got = try str_increment(a, c[0]);
        defer a.free(got);
        try t.expectEqualStrings(c[1], got);
    }
    try t.expectError(error.NotAlphanumeric, str_increment(a, ""));
    try t.expectError(error.NotAlphanumeric, str_increment(a, "a-b"));
}

test "str_decrement round-trips str_increment" {
    const a = t.allocator;
    const cases = [_][2][]const u8{
        .{ "b", "a" },
        .{ "aa", "z" },
        .{ "AA", "Z" },
        .{ "10", "9" },
        .{ "Ba", "Az" },
        .{ "b0", "a9" },
        .{ "aaa", "zz" },
    };
    for (cases) |c| {
        const got = try str_decrement(a, c[0]);
        defer a.free(got);
        try t.expectEqualStrings(c[1], got);
    }
    try t.expectError(error.CannotDecrement, str_decrement(a, "a"));
    try t.expectError(error.CannotDecrement, str_decrement(a, "A"));
    try t.expectError(error.CannotDecrement, str_decrement(a, "0"));
    try t.expectError(error.NotAlphanumeric, str_decrement(a, ""));
}
