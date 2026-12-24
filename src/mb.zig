//! The `mb_*` family, UTF-8 only.
//!
//! ## What "UTF-8 only" means here
//!
//! PHP's mbstring carries an encoding argument and a global internal encoding.
//! This library has neither: every function takes and returns UTF-8, and
//! `mb_convert_encoding`, `mb_internal_encoding` and `mb_detect_encoding` are
//! deliberately ABSENT rather than half-implemented. Transcoding is a different
//! problem from string handling and belongs in a library that owns it.
//!
//! Offsets and lengths are in CODE POINTS, as PHP's are — not grapheme
//! clusters. `mb_strlen("é")` is 1 for U+00E9 and 2 for "e" + U+0301, in PHP
//! and here alike.
//!
//! Malformed input never fails: an invalid byte run counts as one character,
//! matching `mb_strlen`, and converts to U+FFFD where a conversion is needed.
//! Use `mb_check_encoding` when you need to know.

const std = @import("std");
const Allocator = std.mem.Allocator;
const utf8 = @import("utf8.zig");
const casemap = @import("casemap.zig");
const common = @import("common.zig");

pub const PadType = common.PadType;

/// `mb_strlen($string)` — length in code points.
pub fn mb_strlen(s: []const u8) usize {
    return utf8.countCodepoints(s);
}

/// `mb_check_encoding($value, 'UTF-8')` — is every byte part of a valid
/// sequence?
pub fn mb_check_encoding(s: []const u8) bool {
    var i: usize = 0;
    while (i < s.len) {
        const st = utf8.step(s, i);
        if (st.cp == null) return false;
        i += st.len;
    }
    return true;
}

/// `mb_substr($string, $start)` — from character `start` to the end, as a VIEW.
pub fn mb_substr(s: []const u8, start: isize) []const u8 {
    return mb_substr_len(s, start, null);
}

/// `mb_substr($string, $start, $length)` — as a VIEW into `s`.
///
/// Negative `start` counts back from the end and negative `length` stops that
/// many characters before it, exactly as `substr` does with bytes.
pub fn mb_substr_len(s: []const u8, start: isize, length: ?isize) []const u8 {
    const total = mb_strlen(s);
    const from = common.startOffset(total, start);
    const span = common.spanLength(total, from, length);
    const byte_start = utf8.byteOffsetOf(s, from);
    const byte_end = utf8.byteOffsetOf(s, from + span);
    return s[byte_start..byte_end];
}

/// `mb_strpos($haystack, $needle)` — the CHARACTER offset of the first match.
///
/// Note the difference from `strpos`, which answers in bytes. Mixing the two is
/// how a substring ends up cut mid-character.
pub fn mb_strpos(haystack: []const u8, needle: []const u8) ?usize {
    const byte_at = std.mem.indexOf(u8, haystack, needle) orelse return null;
    return mb_strlen(haystack[0..byte_at]);
}

/// `mb_stripos($haystack, $needle)` — ASCII-case-insensitive `mb_strpos`.
///
/// Folding is ASCII-only, as `stripos` is; for full Unicode folding, lowercase
/// both sides with `mb_strtolower` first.
pub fn mb_stripos(haystack: []const u8, needle: []const u8) ?usize {
    const byte_at = std.ascii.findIgnoreCase(haystack, needle) orelse return null;
    return mb_strlen(haystack[0..byte_at]);
}

/// `mb_strrpos($haystack, $needle)` — character offset of the LAST match.
pub fn mb_strrpos(haystack: []const u8, needle: []const u8) ?usize {
    const byte_at = std.mem.lastIndexOf(u8, haystack, needle) orelse return null;
    return mb_strlen(haystack[0..byte_at]);
}

/// `mb_strripos($haystack, $needle)`.
pub fn mb_strripos(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len == 0) return mb_strlen(haystack);
    if (needle.len > haystack.len) return null;
    var i: usize = haystack.len - needle.len;
    while (true) : (i -= 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i..][0..needle.len], needle)) {
            return mb_strlen(haystack[0..i]);
        }
        if (i == 0) return null;
    }
}

/// `mb_substr_count($haystack, $needle)` — non-overlapping occurrences.
pub fn mb_substr_count(haystack: []const u8, needle: []const u8) error{EmptyNeedle}!usize {
    if (needle.len == 0) return error.EmptyNeedle;
    var n: usize = 0;
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, haystack, i, needle)) |at| {
        n += 1;
        i = at + needle.len;
    }
    return n;
}

/// `mb_str_split($string, $length)` — chunks of `length` CODE POINTS.
///
/// Only the outer array is allocated; the chunks are views into `s`. Free with
/// `allocator.free(parts)` and nothing else.
pub fn mb_str_split(
    allocator: Allocator,
    s: []const u8,
    length: usize,
) error{ OutOfMemory, InvalidLength }![][]const u8 {
    if (length == 0) return error.InvalidLength;

    var parts: std.ArrayList([]const u8) = .empty;
    errdefer parts.deinit(allocator);

    var i: usize = 0;
    while (i < s.len) {
        const start = i;
        var taken: usize = 0;
        while (taken < length and i < s.len) : (taken += 1) i += utf8.step(s, i).len;
        try parts.append(allocator, s[start..i]);
    }
    return parts.toOwnedSlice(allocator);
}

/// Which way `mb_convert_case` converts.
pub const CaseMode = enum { upper, lower, title };
pub const MB_CASE_UPPER: CaseMode = .upper;
pub const MB_CASE_LOWER: CaseMode = .lower;
pub const MB_CASE_TITLE: CaseMode = .title;

/// `mb_strtoupper($string)` — full Unicode uppercasing.
///
/// The mapping table is generated from this PHP's own mbstring by
/// `tools/gen-case.php`, so `mb_strtoupper("ß")` is `"SS"` — two characters
/// from one, which is why this cannot be done in place.
pub fn mb_strtoupper(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    return convert(allocator, s, .upper);
}

/// `mb_strtolower($string)` — full Unicode lowercasing.
pub fn mb_strtolower(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    return convert(allocator, s, .lower);
}

/// `mb_convert_case($string, $mode)`.
///
/// `.title` uppercases the first cased character of each word and lowercases
/// the rest, where a word is a run broken by any character that has no case
/// mapping either way — which is PHP's rule and treats digits and punctuation
/// as breaks.
pub fn mb_convert_case(allocator: Allocator, s: []const u8, mode: CaseMode) Allocator.Error![]u8 {
    return convert(allocator, s, mode);
}

fn convert(allocator: Allocator, s: []const u8, mode: CaseMode) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var at_word_start = true;
    var i: usize = 0;
    while (i < s.len) {
        const st = utf8.step(s, i);
        const bytes = s[i..][0..st.len];
        i += st.len;

        const cp = st.cp orelse {
            try out.appendSlice(allocator, "\u{FFFD}");
            at_word_start = true;
            continue;
        };

        const want: CaseMode = switch (mode) {
            .upper, .lower => mode,
            .title => if (at_word_start) .upper else .lower,
        };
        const table = if (want == .upper) &casemap.to_upper else &casemap.to_lower;

        if (mode == .title) {
            // A character with no mapping in EITHER direction is uncased, so
            // it ends the word.
            const cased = lookup(&casemap.to_upper, cp) != null or lookup(&casemap.to_lower, cp) != null;
            at_word_start = !cased;
        }

        if (lookup(table, cp)) |mapped| {
            for (mapped) |m| try utf8.encodeInto(&out, allocator, m);
        } else {
            try out.appendSlice(allocator, bytes);
        }
    }
    return out.toOwnedSlice(allocator);
}

/// Binary search of a generated mapping table, which is ordered by code point.
fn lookup(table: []const casemap.Mapping, cp: u21) ?[]const u21 {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (table[mid].from == cp) return table[mid].to;
        if (table[mid].from < cp) lo = mid + 1 else hi = mid;
    }
    return null;
}

/// `mb_str_pad($string, $length, $pad_string, $pad_type)` — PHP 8.3's
/// character-aware `str_pad`.
///
/// `length` counts CODE POINTS, which is the whole point: `str_pad` on a string
/// with any multi-byte character pads to the wrong visible width.
pub fn mb_str_pad(
    allocator: Allocator,
    s: []const u8,
    length: usize,
    pad_string: []const u8,
    pad_type: PadType,
) error{ OutOfMemory, EmptyPadString }![]u8 {
    if (pad_string.len == 0) return error.EmptyPadString;
    const have = mb_strlen(s);
    if (length <= have) return allocator.dupe(u8, s);

    const total = length - have;
    const left: usize = switch (pad_type) {
        .left => total,
        .right => 0,
        .both => total / 2,
    };
    const right = total - left;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try appendPad(&out, allocator, pad_string, left);
    try out.appendSlice(allocator, s);
    try appendPad(&out, allocator, pad_string, right);
    return out.toOwnedSlice(allocator);
}

fn appendPad(
    out: *std.ArrayList(u8),
    allocator: Allocator,
    pad: []const u8,
    characters: usize,
) Allocator.Error!void {
    var written: usize = 0;
    while (written < characters) {
        var i: usize = 0;
        while (i < pad.len and written < characters) : (written += 1) {
            const st = utf8.step(pad, i);
            try out.appendSlice(allocator, pad[i..][0..st.len]);
            i += st.len;
        }
    }
}

/// Reverse a string by CODE POINT.
///
/// NOT A PHP FUNCTION — mbstring has no `mb_strrev`. It is here because
/// `strrev` reverses bytes and therefore mangles anything non-ASCII, and the
/// first thing anyone wants after finding that out is this. Note that it still
/// breaks combining sequences and emoji made of several code points: reversing
/// text is a bad idea in general, and this only makes it less bad.
pub fn mb_strrev(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const out = try allocator.alloc(u8, s.len);
    errdefer allocator.free(out);
    var write: usize = out.len;
    var i: usize = 0;
    while (i < s.len) {
        const st = utf8.step(s, i);
        write -= st.len;
        @memcpy(out[write..][0..st.len], s[i..][0..st.len]);
        i += st.len;
    }
    return out;
}

const t = std.testing;

test "mb_strlen counts characters, not bytes" {
    try t.expectEqual(@as(usize, 5), mb_strlen("Grüße"));
    try t.expectEqual(@as(usize, 7), "Grüße".len);
    try t.expectEqual(@as(usize, 1), mb_strlen("😀"));
    try t.expectEqual(@as(usize, 0), mb_strlen(""));
}

test "mb_substr slices on character boundaries" {
    try t.expectEqualStrings("üße", mb_substr("Grüße", 2));
    try t.expectEqualStrings("ße", mb_substr("Grüße", -2));
    try t.expectEqualStrings("rü", mb_substr_len("Grüße", 1, 2));
    try t.expectEqualStrings("rüß", mb_substr_len("Grüße", 1, -1));
    try t.expectEqualStrings("", mb_substr("Grüße", 99));
}

test "mb_strpos answers in characters where strpos answers in bytes" {
    try t.expectEqual(@as(?usize, 3), mb_strpos("Grüße", "ß"));
    try t.expectEqual(@as(?usize, 4), std.mem.indexOf(u8, "Grüße", "ß"));
    try t.expectEqual(@as(?usize, null), mb_strpos("Grüße", "x"));
    try t.expectEqual(@as(?usize, 5), mb_strrpos("abcabc", "c"));
    try t.expectEqual(@as(?usize, 4), mb_strrpos("Grüße", "e"));
}

test "mb case conversion handles one-to-many" {
    const a = t.allocator;
    const up = try mb_strtoupper(a, "Grüße");
    defer a.free(up);
    try t.expectEqualStrings("GRÜSSE", up);

    const down = try mb_strtolower(a, "GRÜSSE");
    defer a.free(down);
    try t.expectEqualStrings("grüsse", down);

    const greek = try mb_strtoupper(a, "αβγ");
    defer a.free(greek);
    try t.expectEqualStrings("ΑΒΓ", greek);

    const cyr = try mb_strtolower(a, "ПРИВЕТ");
    defer a.free(cyr);
    try t.expectEqualStrings("привет", cyr);
}

test "mb_convert_case title mode" {
    const a = t.allocator;
    const r = try mb_convert_case(a, "mary had a LITTLE lamb", .title);
    defer a.free(r);
    try t.expectEqualStrings("Mary Had A Little Lamb", r);
}

test "mb_str_split and mb_str_pad count characters" {
    const a = t.allocator;
    const parts = try mb_str_split(a, "Grüße", 2);
    defer a.free(parts);
    try t.expectEqual(@as(usize, 3), parts.len);
    try t.expectEqualStrings("Gr", parts[0]);
    try t.expectEqualStrings("üß", parts[1]);
    try t.expectEqualStrings("e", parts[2]);

    const padded = try mb_str_pad(a, "ü", 5, "-", .both);
    defer a.free(padded);
    try t.expectEqualStrings("--ü--", padded);
    try t.expectEqual(@as(usize, 5), mb_strlen(padded));
}

test "mb_check_encoding and mb_strrev" {
    const a = t.allocator;
    try t.expect(mb_check_encoding("Grüße"));
    try t.expect(!mb_check_encoding("a\xFFb"));
    try t.expect(mb_check_encoding(""));

    const rev = try mb_strrev(a, "Grüße");
    defer a.free(rev);
    try t.expectEqualStrings("eßürG", rev);
}
