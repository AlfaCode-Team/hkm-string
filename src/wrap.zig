//! Line and chunk shaping: `wordwrap`, `nl2br`, `chunk_split`,
//! `str_word_count`, `count_chars`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const common = @import("common.zig");

/// `wordwrap($string, $width, $break, $cut_long_words)`.
///
/// This is a faithful port of PHP's `php_wordwrap`, quirks included, because
/// the quirks are what a ported template depends on:
///
///   * An EXISTING occurrence of the break string resets the line, so wrapping
///     already-wrapped text is close to idempotent.
///   * With `cut_long_words = false` a word longer than `width` overruns rather
///     than being split — no column guarantee is being made here.
///   * The break is inserted IN PLACE of the space it breaks at; the space is
///     not kept.
///
/// `width` of 0 with `cut_long_words` set is `error.ZeroWidth` — PHP's
/// `ValueError`, and without it the loop would not terminate.
pub fn wordwrap(
    allocator: Allocator,
    s: []const u8,
    width: usize,
    brk: []const u8,
    cut_long_words: bool,
) error{ OutOfMemory, ZeroWidth, EmptyBreak }![]u8 {
    if (brk.len == 0) return error.EmptyBreak;
    if (width == 0 and cut_long_words) return error.ZeroWidth;
    if (s.len == 0) return allocator.alloc(u8, 0);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var laststart: usize = 0;
    var lastspace: usize = 0;
    var current: usize = 0;
    while (current < s.len) : (current += 1) {
        // An existing break: copy through it and start a fresh line.
        if (s[current] == brk[0] and
            current + brk.len < s.len and
            std.mem.eql(u8, s[current..][0..brk.len], brk))
        {
            try out.appendSlice(allocator, s[laststart .. current + brk.len]);
            current += brk.len - 1;
            laststart = current + 1;
            lastspace = current + 1;
        } else if (s[current] == ' ') {
            if (current - laststart >= width) {
                try out.appendSlice(allocator, s[laststart..current]);
                try out.appendSlice(allocator, brk);
                laststart = current + 1;
            }
            lastspace = current;
        } else if (current - laststart >= width and cut_long_words and laststart >= lastspace) {
            try out.appendSlice(allocator, s[laststart..current]);
            try out.appendSlice(allocator, brk);
            laststart = current;
            lastspace = current;
        } else if (current - laststart >= width and laststart < lastspace) {
            try out.appendSlice(allocator, s[laststart..lastspace]);
            try out.appendSlice(allocator, brk);
            laststart = lastspace + 1;
            lastspace = lastspace + 1;
        }
    }
    if (laststart != current) try out.appendSlice(allocator, s[laststart..current]);
    return out.toOwnedSlice(allocator);
}

/// `nl2br($string, $use_xhtml)` — insert a `<br>` BEFORE every line break.
///
/// The line break itself is kept, and `\r\n` / `\n\r` count as one break, not
/// two. `use_xhtml` picks `<br />` over `<br>`.
pub fn nl2br(allocator: Allocator, s: []const u8, use_xhtml: bool) Allocator.Error![]u8 {
    const tag = if (use_xhtml) "<br />" else "<br>";

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        if (c == '\n' or c == '\r') {
            try out.appendSlice(allocator, tag);
            try out.append(allocator, c);
            // A CRLF or LFCR pair is one break.
            if (i + 1 < s.len and (s[i + 1] == '\n' or s[i + 1] == '\r') and s[i + 1] != c) {
                try out.append(allocator, s[i + 1]);
                i += 1;
            }
        } else {
            try out.append(allocator, c);
        }
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

/// `chunk_split($string, $length, $separator)`.
///
/// The separator goes after EVERY chunk including the last, which is why
/// `chunk_split(base64_encode($x), 76, "\r\n")` ends with a blank line — that
/// is the MIME behaviour it exists for, not a bug.
pub fn chunk_split(
    allocator: Allocator,
    s: []const u8,
    length: usize,
    separator: []const u8,
) error{ OutOfMemory, InvalidLength }![]u8 {
    if (length == 0) return error.InvalidLength;
    if (s.len == 0) return allocator.alloc(u8, 0);

    const chunks = (s.len + length - 1) / length;
    const out = try allocator.alloc(u8, s.len + chunks * separator.len);
    var at: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (i += length) {
        const n = @min(length, s.len - i);
        @memcpy(out[at..][0..n], s[i..][0..n]);
        at += n;
        @memcpy(out[at..][0..separator.len], separator);
        at += separator.len;
    }
    std.debug.assert(at == out.len);
    return out;
}

/// A word and where it started, for `str_word_count_positions`.
pub const Word = struct {
    offset: usize,
    word: []const u8,
};

/// `str_word_count($string, 0, $characters)` — how many words.
///
/// PHP's notion of a word: a run of ASCII letters, apostrophes and hyphens,
/// plus any byte in `characters`. Pass `""` for PHP's default. Two edge rules
/// are PHP's and are kept: a leading `'` or `-` on the WHOLE string is skipped,
/// and a trailing `-` on the whole string is dropped — unless `characters`
/// names them explicitly.
pub fn str_word_count(s: []const u8, characters: []const u8) usize {
    var n: usize = 0;
    var it = WordIterator.init(s, characters);
    while (it.next()) |_| n += 1;
    return n;
}

/// `str_word_count($string, 1, $characters)` — the words themselves.
///
/// Only the outer array is allocated; the words are views into `s`.
pub fn str_word_count_words(
    allocator: Allocator,
    s: []const u8,
    characters: []const u8,
) Allocator.Error![][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    errdefer list.deinit(allocator);
    var it = WordIterator.init(s, characters);
    while (it.next()) |w| try list.append(allocator, w.word);
    return list.toOwnedSlice(allocator);
}

/// `str_word_count($string, 2, $characters)` — offset => word.
pub fn str_word_count_positions(
    allocator: Allocator,
    s: []const u8,
    characters: []const u8,
) Allocator.Error![]Word {
    var list: std.ArrayList(Word) = .empty;
    errdefer list.deinit(allocator);
    var it = WordIterator.init(s, characters);
    while (it.next()) |w| try list.append(allocator, w);
    return list.toOwnedSlice(allocator);
}

const WordIterator = struct {
    s: []const u8,
    extra: [256]bool,
    pos: usize,
    end: usize,

    fn init(s: []const u8, characters: []const u8) WordIterator {
        const extra = common.CharSet.initRanged(characters).bits;

        var pos: usize = 0;
        var end: usize = s.len;
        if (s.len > 0) {
            if ((s[0] == '\'' and !extra['\'']) or (s[0] == '-' and !extra['-'])) pos = 1;
            if (s[end - 1] == '-' and !extra['-']) end -= 1;
        }
        return .{ .s = s, .extra = extra, .pos = pos, .end = end };
    }

    fn isWordByte(self: *const WordIterator, c: u8) bool {
        return std.ascii.isAlphabetic(c) or c == '\'' or c == '-' or self.extra[c];
    }

    fn next(self: *WordIterator) ?Word {
        while (self.pos < self.end) {
            const start = self.pos;
            while (self.pos < self.end and self.isWordByte(self.s[self.pos])) self.pos += 1;
            if (self.pos > start) {
                const w: Word = .{ .offset = start, .word = self.s[start..self.pos] };
                self.pos += 1;
                return w;
            }
            self.pos += 1;
        }
        return null;
    }
};

/// `count_chars($string, 0)` — how often each of the 256 byte values occurs.
///
/// Returned by value: 2 KiB on the stack, no allocator, no free.
pub fn count_chars(s: []const u8) [256]usize {
    var counts: [256]usize = @splat(0);
    for (s) |c| counts[c] += 1;
    return counts;
}

/// `count_chars($string, 3)` — the distinct bytes used, ascending.
pub fn count_chars_used(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const counts = count_chars(s);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (counts, 0..) |n, i| {
        if (n != 0) try out.append(allocator, @intCast(i));
    }
    return out.toOwnedSlice(allocator);
}

/// `count_chars($string, 4)` — the byte values NOT used, ascending.
pub fn count_chars_unused(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const counts = count_chars(s);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (counts, 0..) |n, i| {
        if (n == 0) try out.append(allocator, @intCast(i));
    }
    return out.toOwnedSlice(allocator);
}

const t = std.testing;

test "wordwrap breaks at spaces and replaces them" {
    const a = t.allocator;
    const r = try wordwrap(a, "The quick brown fox sat over the lazy dog", 15, "\n", false);
    defer a.free(r);
    try t.expectEqualStrings("The quick brown\nfox sat over\nthe lazy dog", r);
}

test "wordwrap leaves a long word alone unless told to cut" {
    const a = t.allocator;
    // Both subjects and both expectations are PHP's own manual examples.
    const cut = try wordwrap(a, "A very long woooooooooooord.", 8, "\n", true);
    defer a.free(cut);
    try t.expectEqualStrings("A very\nlong\nwooooooo\nooooord.", cut);

    const keep = try wordwrap(a, "A very long woooooooooooooooooord. and something", 8, "\n", false);
    defer a.free(keep);
    try t.expectEqualStrings("A very\nlong\nwoooooooooooooooooord.\nand\nsomething", keep);

    try t.expectError(error.ZeroWidth, wordwrap(a, "x", 0, "\n", true));
}

test "nl2br keeps the break and pairs CRLF" {
    const a = t.allocator;
    const r = try nl2br(a, "a\r\nb\nc\rd", true);
    defer a.free(r);
    try t.expectEqualStrings("a<br />\r\nb<br />\nc<br />\rd", r);

    const html = try nl2br(a, "a\nb", false);
    defer a.free(html);
    try t.expectEqualStrings("a<br>\nb", html);
}

test "chunk_split separates after every chunk, last one included" {
    const a = t.allocator;
    const r = try chunk_split(a, "abcdefg", 3, "-");
    defer a.free(r);
    try t.expectEqualStrings("abc-def-g-", r);
}

test "str_word_count counts PHP's idea of a word" {
    const a = t.allocator;
    const s = "Hello fri3nd, you're looking          good today!";
    try t.expectEqual(@as(usize, 7), str_word_count(s, ""));

    const words = try str_word_count_words(a, s, "");
    defer a.free(words);
    try t.expectEqualStrings("Hello", words[0]);
    try t.expectEqualStrings("fri", words[1]);
    try t.expectEqualStrings("nd", words[2]);
    try t.expectEqualStrings("you're", words[3]);

    // Digits join words when the charlist allows them.
    try t.expectEqual(@as(usize, 6), str_word_count(s, "0..9"));

    const pos = try str_word_count_positions(a, "Hi there", "");
    defer a.free(pos);
    try t.expectEqual(@as(usize, 3), pos[1].offset);
}

test "count_chars reports frequencies and the used set" {
    const a = t.allocator;
    const counts = count_chars("hello");
    try t.expectEqual(@as(usize, 2), counts['l']);
    try t.expectEqual(@as(usize, 0), counts['z']);

    const used = try count_chars_used(a, "hello");
    defer a.free(used);
    try t.expectEqualStrings("ehlo", used);
}
