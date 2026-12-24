//! Searching: `strpos` and its six siblings, `strstr`, `strrchr`, `strpbrk`,
//! `strspn`, `strcspn`, `substr_count`, the `str_*with` trio, and `strtok`.
//!
//! PHP returns `false` for "not found", which is why callers forever get
//! `0 == false` wrong. Here the answer is `?usize` or `?[]const u8`: there is no
//! value that is both a position and a failure, so the bug cannot be written.
//!
//! Nothing in this file allocates. The `strstr` family returns views into the
//! haystack.

const std = @import("std");
const common = @import("common.zig");

pub const OffsetError = error{OffsetOutOfRange};

// ── forward search ──────────────────────────────────────────────────────────

/// `strpos($haystack, $needle)` — byte offset of the first occurrence, or null.
pub fn strpos(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len == 0) return 0;
    return std.mem.indexOf(u8, haystack, needle);
}

/// `strpos($haystack, $needle, $offset)`.
///
/// A negative offset counts back from the end. An offset outside the string is
/// `error.OffsetOutOfRange`, which is PHP 8's `ValueError` — it is NOT clamped,
/// because a caller that passed a bad offset wants to hear about it.
pub fn strpos_at(haystack: []const u8, needle: []const u8, offset: isize) OffsetError!?usize {
    const start = try common.searchOffset(haystack.len, offset);
    if (needle.len == 0) return start;
    const found = std.mem.indexOfPos(u8, haystack, start, needle) orelse return null;
    return found;
}

/// `stripos($haystack, $needle)` — case-insensitive `strpos`. ASCII folding.
pub fn stripos(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len == 0) return 0;
    return std.ascii.findIgnoreCase(haystack, needle);
}

/// `stripos($haystack, $needle, $offset)`.
pub fn stripos_at(haystack: []const u8, needle: []const u8, offset: isize) OffsetError!?usize {
    const start = try common.searchOffset(haystack.len, offset);
    if (needle.len == 0) return start;
    return std.ascii.findIgnoreCasePos(haystack, start, needle);
}

// ── reverse search ──────────────────────────────────────────────────────────

/// `strrpos($haystack, $needle)` — byte offset of the LAST occurrence, or null.
pub fn strrpos(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len == 0) return haystack.len;
    return std.mem.lastIndexOf(u8, haystack, needle);
}

/// `strrpos($haystack, $needle, $offset)`.
///
/// The offset here does NOT mean what it means in `strpos`, and the difference
/// is PHP's, not an accident of this port:
///
///   * offset >= 0 — the match must START at or after `offset`.
///   * offset <  0 — the match must START at or before `len + offset`, UNLESS
///     the needle is longer than `|offset|`, in which case the whole string is
///     searched. That second clause looks like a bug and is load-bearing:
///     `strrpos('abcabc', 'bc', -1)` is 4 in PHP, not 1.
pub fn strrpos_at(haystack: []const u8, needle: []const u8, offset: isize) OffsetError!?usize {
    if (offset > @as(isize, @intCast(haystack.len)) or offset < -@as(isize, @intCast(haystack.len))) {
        return error.OffsetOutOfRange;
    }
    if (needle.len == 0) {
        return if (offset >= 0) haystack.len else haystack.len - @as(usize, @intCast(-offset));
    }

    var lo: usize = 0;
    var hi: usize = haystack.len;
    if (offset >= 0) {
        lo = @intCast(offset);
    } else {
        const back: usize = @intCast(-offset);
        if (back >= needle.len) hi = haystack.len - back + needle.len;
    }
    if (hi < lo or hi - lo < needle.len) return null;
    const found = lastIndexWithin(haystack[lo..hi], needle, false) orelse return null;
    return found + lo;
}

/// `strripos($haystack, $needle)` — case-insensitive `strrpos`.
pub fn strripos(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len == 0) return haystack.len;
    return lastIndexWithin(haystack, needle, true);
}

/// `strripos($haystack, $needle, $offset)`. Offset rules as `strrpos_at`.
pub fn strripos_at(haystack: []const u8, needle: []const u8, offset: isize) OffsetError!?usize {
    if (offset > @as(isize, @intCast(haystack.len)) or offset < -@as(isize, @intCast(haystack.len))) {
        return error.OffsetOutOfRange;
    }
    if (needle.len == 0) {
        return if (offset >= 0) haystack.len else haystack.len - @as(usize, @intCast(-offset));
    }

    var lo: usize = 0;
    var hi: usize = haystack.len;
    if (offset >= 0) {
        lo = @intCast(offset);
    } else {
        const back: usize = @intCast(-offset);
        if (back >= needle.len) hi = haystack.len - back + needle.len;
    }
    if (hi < lo or hi - lo < needle.len) return null;
    const found = lastIndexWithin(haystack[lo..hi], needle, true) orelse return null;
    return found + lo;
}

/// Rightmost occurrence of `needle` wholly inside `window`.
fn lastIndexWithin(window: []const u8, needle: []const u8, comptime fold: bool) ?usize {
    if (needle.len > window.len) return null;
    var i: usize = window.len - needle.len;
    while (true) : (i -= 1) {
        const candidate = window[i..][0..needle.len];
        const hit = if (fold) std.ascii.eqlIgnoreCase(candidate, needle) else std.mem.eql(u8, candidate, needle);
        if (hit) return i;
        if (i == 0) return null;
    }
}

// ── substring extraction by search ──────────────────────────────────────────

/// `strstr($haystack, $needle)` — the haystack from the first match onward.
pub fn strstr(haystack: []const u8, needle: []const u8) ?[]const u8 {
    const at = strpos(haystack, needle) orelse return null;
    return haystack[at..];
}

/// `strstr($haystack, $needle, before_needle: true)` — the haystack UP TO the
/// first match. Null when there is no match; empty when the match is at 0.
pub fn strstr_before(haystack: []const u8, needle: []const u8) ?[]const u8 {
    const at = strpos(haystack, needle) orelse return null;
    return haystack[0..at];
}

/// `strchr()` — PHP's alias of `strstr`.
pub const strchr = strstr;

/// `stristr($haystack, $needle)` — case-insensitive `strstr`.
pub fn stristr(haystack: []const u8, needle: []const u8) ?[]const u8 {
    const at = stripos(haystack, needle) orelse return null;
    return haystack[at..];
}

/// `stristr($haystack, $needle, before_needle: true)`.
pub fn stristr_before(haystack: []const u8, needle: []const u8) ?[]const u8 {
    const at = stripos(haystack, needle) orelse return null;
    return haystack[0..at];
}

/// `strrchr($haystack, $character)` — the haystack from the LAST occurrence of
/// a single byte onward.
///
/// PHP takes a string and uses only its first byte; passing more than one has
/// been deprecated since 8.3. This takes the `u8` that was always meant.
pub fn strrchr(haystack: []const u8, character: u8) ?[]const u8 {
    const at = std.mem.lastIndexOfScalar(u8, haystack, character) orelse return null;
    return haystack[at..];
}

/// `strpbrk($string, $characters)` — the string from the first byte that is in
/// `characters` onward.
pub fn strpbrk(s: []const u8, characters: []const u8) ?[]const u8 {
    const set = common.CharSet.init(characters);
    for (s, 0..) |c, i| {
        if (set.has(c)) return s[i..];
    }
    return null;
}

// ── spans and counts ────────────────────────────────────────────────────────

/// `strspn($string, $characters)` — length of the initial run made up only of
/// bytes from `characters`.
///
/// `characters` is a LITERAL set here: unlike `trim`, `ucwords`, `addcslashes`
/// and `str_word_count`, `strspn` does not go through php-src's `php_charmask`,
/// so `"0..9"` means the four bytes `0`, `.`, `.`, `9` and NOT the ten digits.
/// `strspn('42 is', '0..9 ')` is 0 in PHP, and 0 here. Spell the digits out.
pub fn strspn(s: []const u8, characters: []const u8) usize {
    const set = common.CharSet.init(characters);
    var n: usize = 0;
    while (n < s.len and set.has(s[n])) n += 1;
    return n;
}

/// `strspn($string, $characters, $offset, $length)`.
pub fn strspn_at(s: []const u8, characters: []const u8, offset: isize, length: ?isize) usize {
    const start = common.startOffset(s.len, offset);
    const span = common.spanLength(s.len, start, length);
    return strspn(s[start..][0..span], characters);
}

/// `strcspn($string, $characters)` — length of the initial run containing NONE
/// of the bytes in `characters`.
///
/// A LITERAL set, as in `strspn`: no `..` ranges.
pub fn strcspn(s: []const u8, characters: []const u8) usize {
    const set = common.CharSet.init(characters);
    var n: usize = 0;
    while (n < s.len and !set.has(s[n])) n += 1;
    return n;
}

/// `strcspn($string, $characters, $offset, $length)`.
pub fn strcspn_at(s: []const u8, characters: []const u8, offset: isize, length: ?isize) usize {
    const start = common.startOffset(s.len, offset);
    const span = common.spanLength(s.len, start, length);
    return strcspn(s[start..][0..span], characters);
}

/// `substr_count($haystack, $needle)` — NON-overlapping occurrences.
///
/// `substr_count('aaa', 'aa')` is 1, not 2. An empty needle is PHP 8's
/// `ValueError`.
pub fn substr_count(haystack: []const u8, needle: []const u8) error{EmptyNeedle}!usize {
    if (needle.len == 0) return error.EmptyNeedle;
    var n: usize = 0;
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, haystack, i, needle)) |at| {
        n += 1;
        i = at + needle.len;
    }
    return n;
}

/// `substr_count($haystack, $needle, $offset, $length)`.
pub fn substr_count_at(
    haystack: []const u8,
    needle: []const u8,
    offset: isize,
    length: ?isize,
) error{ EmptyNeedle, OffsetOutOfRange }!usize {
    const start = try common.searchOffset(haystack.len, offset);
    const span = common.spanLength(haystack.len, start, length);
    return substr_count(haystack[start..][0..span], needle);
}

// ── the PHP 8 predicates ────────────────────────────────────────────────────

/// `str_contains($haystack, $needle)`. An empty needle is true, as in PHP.
pub fn str_contains(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    return std.mem.indexOf(u8, haystack, needle) != null;
}

/// `str_starts_with($haystack, $needle)`.
pub fn str_starts_with(haystack: []const u8, needle: []const u8) bool {
    return std.mem.startsWith(u8, haystack, needle);
}

/// `str_ends_with($haystack, $needle)`.
pub fn str_ends_with(haystack: []const u8, needle: []const u8) bool {
    return std.mem.endsWith(u8, haystack, needle);
}

// ── strtok ──────────────────────────────────────────────────────────────────

/// `strtok()`, without the global state.
///
/// PHP's `strtok` keeps its cursor in a process-wide variable, which is why two
/// libraries tokenising at once corrupt each other. Here the cursor is a value
/// you hold:
///
///     var tok = hkm_string.Tokenizer.init("a/b;c");
///     while (tok.strtok("/;")) |piece| { … }
///
/// Semantics are PHP's: runs of delimiters collapse, leading delimiters are
/// skipped, and empty tokens are never produced.
pub const Tokenizer = struct {
    rest: []const u8,

    pub fn init(s: []const u8) Tokenizer {
        return .{ .rest = s };
    }

    /// The next token, or null when the string is exhausted. The delimiter set
    /// may change between calls, exactly as PHP's second form allows.
    pub fn strtok(self: *Tokenizer, delimiters: []const u8) ?[]const u8 {
        const set = common.CharSet.init(delimiters);
        var i: usize = 0;
        while (i < self.rest.len and set.has(self.rest[i])) i += 1;
        if (i >= self.rest.len) {
            self.rest = self.rest[self.rest.len..];
            return null;
        }
        const start = i;
        while (i < self.rest.len and !set.has(self.rest[i])) i += 1;
        const token = self.rest[start..i];
        self.rest = self.rest[i..];
        return token;
    }
};

const t = std.testing;

test "strpos distinguishes a hit at 0 from a miss" {
    try t.expectEqual(@as(?usize, 0), strpos("abc", "a"));
    try t.expectEqual(@as(?usize, null), strpos("abc", "z"));
    try t.expectEqual(@as(?usize, 0), strpos("abc", ""));
}

test "strpos_at rejects an out-of-range offset the way PHP 8 throws" {
    try t.expectError(error.OffsetOutOfRange, strpos_at("abc", "a", 4));
    try t.expectError(error.OffsetOutOfRange, strpos_at("abc", "a", -4));
    try t.expectEqual(@as(?usize, 3), try strpos_at("abcabc", "a", 1));
    try t.expectEqual(@as(?usize, 3), try strpos_at("abcabc", "a", -3));
}

test "strrpos negative offset keeps PHP's needle-length clause" {
    // strrpos('abcabc', 'bc', -1) === 4 — the needle is longer than |offset|,
    // so the restriction is dropped entirely.
    try t.expectEqual(@as(?usize, 4), try strrpos_at("abcabc", "bc", -1));
    // strrpos('abcabc', 'b', -1) === 4
    try t.expectEqual(@as(?usize, 4), try strrpos_at("abcabc", "b", -1));
    // strrpos('abcabc', 'b', -3) === 1
    try t.expectEqual(@as(?usize, 1), try strrpos_at("abcabc", "b", -3));
    // strrpos('abcabc', 'a', 1) === 3
    try t.expectEqual(@as(?usize, 3), try strrpos_at("abcabc", "a", 1));
}

test "case-insensitive reverse search" {
    try t.expectEqual(@as(?usize, 3), strripos("abcAbc", "AB"));
    try t.expectEqual(@as(?usize, 3), try strripos_at("abcAbc", "a", 1));
}

test "strstr before and after" {
    try t.expectEqualStrings("@example.com", strstr("user@example.com", "@").?);
    try t.expectEqualStrings("user", strstr_before("user@example.com", "@").?);
    try t.expectEqual(@as(?[]const u8, null), strstr("user", "@"));
    try t.expectEqualStrings("bcBC", stristr("abcBC", "bc").?);
    try t.expectEqualStrings("a", stristr_before("abcBC", "BC").?);
}

test "strrchr takes the byte PHP only pretended to take" {
    try t.expectEqualStrings("/file.txt", strrchr("/a/b/file.txt", '/').?);
    try t.expectEqual(@as(?[]const u8, null), strrchr("abc", '/'));
}

test "spans and substr_count" {
    // Digits spelled out: strspn takes no '..' ranges, so "0..9 " would be 0.
    try t.expectEqual(@as(usize, 3), strspn("42 is the answer", "0123456789 "));
    try t.expectEqual(@as(usize, 0), strspn("42 is the answer", "0..9 "));
    try t.expectEqual(@as(usize, 2), strcspn("42 is", " i"));
    try t.expectEqual(@as(usize, 1), try substr_count("aaa", "aa"));
    try t.expectEqual(@as(usize, 2), try substr_count("hello hello", "hello"));
    try t.expectError(error.EmptyNeedle, substr_count("abc", ""));
}

test "Tokenizer collapses delimiter runs" {
    var tok = Tokenizer.init("//a/b;;c//");
    try t.expectEqualStrings("a", tok.strtok("/;").?);
    try t.expectEqualStrings("b", tok.strtok("/;").?);
    try t.expectEqualStrings("c", tok.strtok("/;").?);
    try t.expectEqual(@as(?[]const u8, null), tok.strtok("/;"));
}
