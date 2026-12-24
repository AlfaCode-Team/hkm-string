//! `trim`, `ltrim`, `rtrim`, `chop`.
//!
//! These return a SLICE OF THE INPUT, not a copy, so they take no allocator and
//! cannot fail. PHP has no choice but to return a new string; Zig does, and a
//! view is both faster and what the surrounding code almost always wanted.
//! `allocator.dupe(u8, trim(s, …))` when you need to outlive the subject.

const std = @import("std");
const common = @import("common.zig");

/// The bytes PHP strips by default: space, FF, tab, LF, CR, VT, NUL.
///
/// The form feed is in there even though PHP's manual says it is not — see
/// `common.TRIM_DEFAULT`.
pub const TRIM_DEFAULT = common.TRIM_DEFAULT;

/// `trim($string, $characters)` — strip from both ends.
///
/// `characters` accepts PHP's `..` range syntax: `trim($s, "a..z")`.
pub fn trim(s: []const u8, characters: []const u8) []const u8 {
    const set = common.CharSet.initRanged(characters);
    var start: usize = 0;
    var end: usize = s.len;
    while (start < end and set.has(s[start])) start += 1;
    while (end > start and set.has(s[end - 1])) end -= 1;
    return s[start..end];
}

/// `ltrim($string, $characters)` — strip from the left.
pub fn ltrim(s: []const u8, characters: []const u8) []const u8 {
    const set = common.CharSet.initRanged(characters);
    var start: usize = 0;
    while (start < s.len and set.has(s[start])) start += 1;
    return s[start..];
}

/// `rtrim($string, $characters)` — strip from the right.
pub fn rtrim(s: []const u8, characters: []const u8) []const u8 {
    const set = common.CharSet.initRanged(characters);
    var end: usize = s.len;
    while (end > 0 and set.has(s[end - 1])) end -= 1;
    return s[0..end];
}

/// `chop($string, $characters)` — PHP's alias of `rtrim`.
///
/// Kept because ported code says `chop`, and because a reader who knows Perl
/// expects it to drop ONE trailing character. In PHP it does not: it is rtrim.
pub const chop = rtrim;

const t = std.testing;

test "trim strips PHP's default set, form feed and NUL included" {
    try t.expectEqualStrings("abc", trim(" \t\n\r\x00\x0Babc\x0B\x00\r\n\t ", TRIM_DEFAULT));
    // PHP 8.6.1 strips \x0C too, whatever the manual says.
    try t.expectEqualStrings("abc", trim("\x0Cabc\x0C", TRIM_DEFAULT));
    try t.expectEqualStrings("abc", trim("\x00abc\x00", TRIM_DEFAULT));
}

test "trim accepts a .. range" {
    try t.expectEqualStrings("Hello", trim("xyzHelloxyz", "x..z"));
}

test "one-sided trims and the all-stripped case" {
    try t.expectEqualStrings("abc  ", ltrim("  abc  ", TRIM_DEFAULT));
    try t.expectEqualStrings("  abc", rtrim("  abc  ", TRIM_DEFAULT));
    try t.expectEqualStrings("", trim("     ", TRIM_DEFAULT));
    try t.expectEqualStrings("", trim("", TRIM_DEFAULT));
}

test "the result aliases the subject" {
    const subject = "  abc  ";
    const got = trim(subject, TRIM_DEFAULT);
    try t.expect(got.ptr == subject.ptr + 2);
}
