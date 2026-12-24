//! Building strings from a subject: `str_pad`, `str_repeat`, `strrev`,
//! `str_shuffle`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const common = @import("common.zig");

pub const PadType = common.PadType;

/// `str_pad($string, $length, $pad_string, $pad_type)`.
///
/// Note the PHP behaviour this keeps: when `length` is already <= the subject's
/// length the subject is returned UNCHANGED — `str_pad` never truncates. The
/// result is always a fresh allocation even in that case, so the caller frees
/// one thing on every path.
pub fn str_pad(
    allocator: Allocator,
    s: []const u8,
    length: usize,
    pad_string: []const u8,
    pad_type: PadType,
) error{ OutOfMemory, EmptyPadString }![]u8 {
    if (pad_string.len == 0) return error.EmptyPadString;
    if (length <= s.len) return allocator.dupe(u8, s);

    const total = length - s.len;
    const left: usize = switch (pad_type) {
        .left => total,
        .right => 0,
        .both => total / 2,
    };
    const right = total - left;

    const out = try allocator.alloc(u8, length);
    fill(out[0..left], pad_string);
    @memcpy(out[left..][0..s.len], s);
    fill(out[left + s.len ..], pad_string);
    std.debug.assert(right == out.len - left - s.len);
    return out;
}

/// Tile `pad` across `dest`, cutting the last repeat short — PHP pads with a
/// partial copy rather than overshooting or stopping early.
fn fill(dest: []u8, pad: []const u8) void {
    var i: usize = 0;
    while (i < dest.len) : (i += pad.len) {
        const n = @min(pad.len, dest.len - i);
        @memcpy(dest[i..][0..n], pad[0..n]);
    }
}

/// `str_repeat($string, $times)`. `times` of 0 gives an empty string.
pub fn str_repeat(allocator: Allocator, s: []const u8, times: usize) Allocator.Error![]u8 {
    const out = try allocator.alloc(u8, s.len * times);
    var i: usize = 0;
    while (i < out.len) : (i += s.len) @memcpy(out[i..][0..s.len], s);
    return out;
}

/// `strrev($string)` — bytes reversed.
///
/// BYTES, not characters: `strrev('héllo')` mangles the `é`, in PHP and here
/// alike. `mb_strrev` in `mb.zig` is the codepoint-aware form.
pub fn strrev(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const out = try allocator.alloc(u8, s.len);
    for (s, 0..) |c, i| out[s.len - 1 - i] = c;
    return out;
}

/// `str_shuffle($string)` — a random permutation of the bytes.
///
/// PHP pulls from a global Mt19937; the source is a parameter here, so a test
/// can pass a seeded `std.Random.DefaultPrng` and get a repeatable answer.
pub fn str_shuffle(allocator: Allocator, s: []const u8, random: std.Random) Allocator.Error![]u8 {
    const out = try allocator.dupe(u8, s);
    random.shuffle(u8, out);
    return out;
}

const t = std.testing;

test "str_pad never truncates" {
    const a = t.allocator;
    const same = try str_pad(a, "abcdef", 3, " ", .right);
    defer a.free(same);
    try t.expectEqualStrings("abcdef", same);
}

test "str_pad tiles a multi-byte pad and cuts it short" {
    const a = t.allocator;
    const r = try str_pad(a, "5", 7, "-=", .left);
    defer a.free(r);
    try t.expectEqualStrings("-=-=-=5", r);

    const b = try str_pad(a, "x", 6, "ab", .both);
    defer a.free(b);
    // 5 to spread: 2 left, 3 right.
    try t.expectEqualStrings("abxaba", b);

    try t.expectError(error.EmptyPadString, str_pad(a, "x", 5, "", .left));
}

test "str_repeat and strrev" {
    const a = t.allocator;
    const r = try str_repeat(a, "ab", 3);
    defer a.free(r);
    try t.expectEqualStrings("ababab", r);

    const z = try str_repeat(a, "ab", 0);
    defer a.free(z);
    try t.expectEqualStrings("", z);

    const v = try strrev(a, "Hello");
    defer a.free(v);
    try t.expectEqualStrings("olleH", v);
}

test "str_shuffle is a permutation" {
    const a = t.allocator;
    var prng = std.Random.DefaultPrng.init(0xC0FFEE);
    const r = try str_shuffle(a, "abcdef", prng.random());
    defer a.free(r);
    try t.expectEqual(@as(usize, 6), r.len);
    for ("abcdef") |c| try t.expect(std.mem.indexOfScalar(u8, r, c) != null);
}
