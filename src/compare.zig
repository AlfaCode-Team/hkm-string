//! Comparison and fuzzy matching: `strcmp` and friends, `strnatcmp`,
//! `levenshtein`, `similar_text`, `soundex`, `metaphone`.
//!
//! The `str*cmp` family returns `std.math.Order` instead of PHP's signed int.
//! PHP's own return value is only documented as "< 0, 0, > 0" and callers write
//! `if (strcmp($a, $b) == 0)` — a line that is wrong as often as it is right in
//! other languages. `.eq` cannot be misread.
//!
//! The four algorithms at the bottom are ports of php-src: `strnatcmp.c`,
//! `levenshtein.c`, `soundex.c`, `metaphone.c`, and `php_similar_str` from
//! `string.c`. They are transcriptions, including the parts that look wrong —
//! see each one's note.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Order = std.math.Order;

/// `strcmp($string1, $string2)` — binary-safe byte comparison.
pub fn strcmp(a: []const u8, b: []const u8) Order {
    return std.mem.order(u8, a, b);
}

/// `strncmp($string1, $string2, $length)` — the first `length` bytes only.
pub fn strncmp(a: []const u8, b: []const u8, length: usize) Order {
    return std.mem.order(u8, a[0..@min(length, a.len)], b[0..@min(length, b.len)]);
}

/// `strcasecmp($string1, $string2)` — ASCII case-insensitive.
pub fn strcasecmp(a: []const u8, b: []const u8) Order {
    return std.ascii.orderIgnoreCase(a, b);
}

/// `strncasecmp($string1, $string2, $length)`.
pub fn strncasecmp(a: []const u8, b: []const u8, length: usize) Order {
    return std.ascii.orderIgnoreCase(a[0..@min(length, a.len)], b[0..@min(length, b.len)]);
}

// ── natural order ───────────────────────────────────────────────────────────

/// `strnatcmp($string1, $string2)` — "img12" sorts after "img2".
pub fn strnatcmp(a: []const u8, b: []const u8) Order {
    return natcmp(a, b, false);
}

/// `strnatcasecmp($string1, $string2)`.
pub fn strnatcasecmp(a: []const u8, b: []const u8) Order {
    return natcmp(a, b, true);
}

/// A port of `strnatcmp_ex` from php-src `ext/standard/strnatcmp.c`
/// (Martin Pool's original, as PHP modified it).
///
/// Two transcribed quirks worth knowing before you rely on an ordering:
///
///   * Leading zeros are skipped ONCE, at the very start of each string, not at
///     every number within it.
///   * A run of digits where EITHER side starts with '0' is compared as a
///     fraction (left-aligned, first difference wins); otherwise the longer run
///     wins. So "1.5" vs "1.10" orders the way a version number should and
///     "a05" vs "a5" does not.
///
/// The C original walks off the end of each string onto its NUL terminator and
/// relies on `isspace('\0')` being false; this reads a 0 byte for any index at
/// or past the end, which is the same thing without the out-of-bounds read.
fn natcmp(a: []const u8, b: []const u8, fold: bool) Order {
    if (a.len == 0 or b.len == 0) {
        return std.math.order(a.len, b.len);
    }

    var ai: usize = 0;
    var bi: usize = 0;
    var ca = at(a, ai);
    var cb = at(b, bi);

    // Skip leading zeros — once, before the loop, exactly as php-src does.
    while (ca == '0' and ai + 1 < a.len and std.ascii.isDigit(a[ai + 1])) {
        ai += 1;
        ca = at(a, ai);
    }
    while (cb == '0' and bi + 1 < b.len and std.ascii.isDigit(b[bi + 1])) {
        bi += 1;
        cb = at(b, bi);
    }

    while (true) {
        while (isSpace(ca)) {
            ai += 1;
            ca = at(a, ai);
        }
        while (isSpace(cb)) {
            bi += 1;
            cb = at(b, bi);
        }

        if (std.ascii.isDigit(ca) and std.ascii.isDigit(cb)) {
            const fractional = (ca == '0' or cb == '0');
            const result = if (fractional)
                compareLeft(a, &ai, b, &bi)
            else
                compareRight(a, &ai, b, &bi);
            if (result != .eq) return result;
            if (ai == a.len and bi == b.len) return .eq;
            if (ai == a.len) return .lt;
            if (bi == b.len) return .gt;
            ca = at(a, ai);
            cb = at(b, bi);
        }

        const xa = if (fold) std.ascii.toUpper(ca) else ca;
        const xb = if (fold) std.ascii.toUpper(cb) else cb;
        if (xa < xb) return .lt;
        if (xa > xb) return .gt;

        ai += 1;
        bi += 1;
        if (ai >= a.len and bi >= b.len) return .eq;
        if (ai >= a.len) return .lt;
        if (bi >= b.len) return .gt;
        ca = at(a, ai);
        cb = at(b, bi);
    }
}

/// The byte at `i`, or 0 past the end — standing in for the C NUL terminator.
fn at(s: []const u8, i: usize) u8 {
    return if (i < s.len) s[i] else 0;
}

/// C's `isspace`: space, \t, \n, \v, \f, \r.
fn isSpace(c: u8) bool {
    return c == ' ' or (c >= '\t' and c <= '\r');
}

/// The longest run of digits wins; failing that, the first difference does —
/// but only once both runs are known to be the same length, so it is held in a
/// bias until then.
fn compareRight(a: []const u8, ai: *usize, b: []const u8, bi: *usize) Order {
    var bias: Order = .eq;
    while (true) : ({
        ai.* += 1;
        bi.* += 1;
    }) {
        const a_done = ai.* >= a.len or !std.ascii.isDigit(a[ai.*]);
        const b_done = bi.* >= b.len or !std.ascii.isDigit(b[bi.*]);
        if (a_done and b_done) return bias;
        if (a_done) return .lt;
        if (b_done) return .gt;
        if (a[ai.*] < b[bi.*]) {
            if (bias == .eq) bias = .lt;
        } else if (a[ai.*] > b[bi.*]) {
            if (bias == .eq) bias = .gt;
        }
    }
}

/// Left-aligned (fractional) digits: the first difference wins outright.
fn compareLeft(a: []const u8, ai: *usize, b: []const u8, bi: *usize) Order {
    while (true) : ({
        ai.* += 1;
        bi.* += 1;
    }) {
        const a_done = ai.* >= a.len or !std.ascii.isDigit(a[ai.*]);
        const b_done = bi.* >= b.len or !std.ascii.isDigit(b[bi.*]);
        if (a_done and b_done) return .eq;
        if (a_done) return .lt;
        if (b_done) return .gt;
        if (a[ai.*] < b[bi.*]) return .lt;
        if (a[ai.*] > b[bi.*]) return .gt;
    }
}

// ── edit distance ───────────────────────────────────────────────────────────

/// `levenshtein($string1, $string2)` — unit insert, replace and delete costs.
pub fn levenshtein(allocator: Allocator, a: []const u8, b: []const u8) Allocator.Error!usize {
    return levenshtein_cost(allocator, a, b, 1, 1, 1);
}

/// `levenshtein($string1, $string2, $insertion_cost, $replacement_cost, $deletion_cost)`.
///
/// Deletion is charged for walking `a`, insertion for walking `b`, which is the
/// orientation php-src uses — with asymmetric costs the argument order matters.
pub fn levenshtein_cost(
    allocator: Allocator,
    a: []const u8,
    b: []const u8,
    cost_ins: usize,
    cost_rep: usize,
    cost_del: usize,
) Allocator.Error!usize {
    if (a.len == 0) return b.len * cost_ins;
    if (b.len == 0) return a.len * cost_del;

    const row = try allocator.alloc(usize, (b.len + 1) * 2);
    defer allocator.free(row);
    var p1 = row[0 .. b.len + 1];
    var p2 = row[b.len + 1 ..];

    for (p1, 0..) |*v, i| v.* = i * cost_ins;

    for (a) |ca| {
        p2[0] = p1[0] + cost_del;
        for (b, 0..) |cb, j| {
            var c0 = p1[j] + (if (ca == cb) @as(usize, 0) else cost_rep);
            c0 = @min(c0, p1[j + 1] + cost_del);
            c0 = @min(c0, p2[j] + cost_ins);
            p2[j + 1] = c0;
        }
        std.mem.swap([]usize, &p1, &p2);
    }
    return p1[b.len];
}

// ── similar_text ────────────────────────────────────────────────────────────

/// `similar_text($string1, $string2)` — the number of matching characters.
///
/// A port of php-src's `php_similar_char`: find the longest common substring,
/// then recurse into the segments on each side of it. It is a GREEDY heuristic,
/// not an edit distance, and it is asymmetric — `similar_text($a, $b)` and
/// `similar_text($b, $a)` can differ. That is PHP's behaviour and is kept.
pub fn similar_text(a: []const u8, b: []const u8) usize {
    return similarChar(a, b);
}

/// `similar_text($string1, $string2, $percent)` — the count and PHP's percent,
/// which is `count * 2 / (len1 + len2) * 100`.
pub fn similar_text_percent(a: []const u8, b: []const u8, percent: *f64) usize {
    const sim = similarChar(a, b);
    if (a.len + b.len == 0) {
        percent.* = 0;
    } else {
        percent.* = @as(f64, @floatFromInt(sim)) * 2.0 / @as(f64, @floatFromInt(a.len + b.len)) * 100.0;
    }
    return sim;
}

const SimilarRun = struct { pos1: usize, pos2: usize, max: usize, count: usize };

fn similarStr(a: []const u8, b: []const u8) SimilarRun {
    var run: SimilarRun = .{ .pos1 = 0, .pos2 = 0, .max = 0, .count = 0 };
    const shortest = @min(a.len, b.len);
    for (0..a.len) |p| {
        for (0..b.len) |q| {
            var l: usize = 0;
            while (p + l < a.len and q + l < b.len and a[p + l] == b[q + l]) l += 1;
            if (l > run.max) {
                run.max = l;
                run.count += 1;
                run.pos1 = p;
                run.pos2 = q;
                if (l == shortest) return run;
            }
        }
    }
    return run;
}

fn similarChar(a: []const u8, b: []const u8) usize {
    const run = similarStr(a, b);
    var sum = run.max;
    if (sum == 0) return 0;
    // The `count > 1` guard is php-src's; without it the left recursion runs
    // for a first-try match and the totals come out higher than PHP's.
    if (run.pos1 > 0 and run.pos2 > 0 and run.count > 1) {
        sum += similarChar(a[0..run.pos1], b[0..run.pos2]);
    }
    if (run.pos1 + run.max < a.len and run.pos2 + run.max < b.len) {
        sum += similarChar(a[run.pos1 + run.max ..], b[run.pos2 + run.max ..]);
    }
    return sum;
}

// ── soundex ─────────────────────────────────────────────────────────────────

/// `soundex($string)` — the four-character American Soundex key.
///
/// Returned by value: the answer is always exactly four bytes, so there is
/// nothing to allocate or free. A subject with no ASCII letters gives "0000",
/// as PHP's does.
pub fn soundex(s: []const u8) [4]u8 {
    //                      A    B    C    D    E    F    G    H    I    J    K    L    M
    const table = [26]u8{
        0,   '1', '2', '3', 0,   '1', '2', 0, 0,   '2', '2', '4', '5',
        //  N    O    P    Q    R    S    T    U    V    W    X    Y    Z
        '5', 0,   '1', '2', '6', '2', '3', 0, '1', 0,   '2', 0,   '2',
    };

    var out: [4]u8 = @splat('0');
    var n: usize = 0;
    var last: u8 = 0xFF; // a value no table entry can hold
    for (s) |raw| {
        const c = std.ascii.toUpper(raw);
        if (c < 'A' or c > 'Z') continue;
        if (n == 0) {
            out[0] = c;
            n = 1;
            last = table[c - 'A'];
        } else {
            const code = table[c - 'A'];
            if (code != last) {
                if (code != 0) {
                    out[n] = code;
                    n += 1;
                    if (n == 4) break;
                }
                last = code;
            }
        }
    }
    return out;
}

// ── metaphone ───────────────────────────────────────────────────────────────

/// `metaphone($string, $max_phonemes)` — the original (traditional) Metaphone.
///
/// DEPRECATED IN PHP 8.6, which tells you to reach for a userland phonetic
/// library. It is here so a port can keep producing byte-identical keys for
/// rows already in a database; do not reach for it in new work.
///
/// Pass `max_phonemes = 0` for no limit, as PHP's default does. A port of
/// php-src `ext/standard/metaphone.c`, which is in turn Michael G Schwern's
/// Text::Metaphone. The C code reads one past the end onto the NUL terminator;
/// this returns 0 for any index at or past the end instead, and like PHP it
/// therefore stops at an embedded NUL byte.
pub fn metaphone(allocator: Allocator, word: []const u8, max_phonemes: usize) Allocator.Error![]u8 {
    const SH = 'X';
    const TH = '0';

    const E = struct {
        /// php-src's `_codes`, "stolen directly out of the book": a bitmask per
        /// letter, read through the five predicates below.
        //                        a   b  c   d  e  f  g   h  i  j  k  l  m  n  o  p  q  r  s  t  u  v  w  x  y  z
        const codes = [26]u8{ 1, 16, 4, 16, 9, 2, 4, 16, 9, 2, 0, 2, 2, 2, 1, 4, 0, 2, 4, 4, 1, 0, 0, 0, 8, 0 };
        fn encode(c: u8) u8 {
            return if (c >= 'A' and c <= 'Z') codes[c - 'A'] else 0;
        }
        fn isVowel(c: u8) bool {
            return encode(c) & 1 != 0;
        }
        /// C, G, P, S, T — these form diphthongs before H.
        fn affectsH(c: u8) bool {
            return encode(c) & 4 != 0;
        }
        /// E, I, Y — these make C and G soft.
        fn makesSoft(c: u8) bool {
            return encode(c) & 8 != 0;
        }
        /// B, D, H — these stop GH becoming F.
        fn noGhToF(c: u8) bool {
            return encode(c) & 16 != 0;
        }
        fn isBreak(c: u8) bool {
            return !std.ascii.isAlphabetic(c);
        }
    };
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    // Every read is bounds-checked and yields 0 past the end, standing in for
    // the C terminator that the original relies on.
    const W = struct {
        w: []const u8,
        fn raw(self: @This(), i: usize) u8 {
            return if (i < self.w.len) self.w[i] else 0;
        }
        fn up(self: @This(), i: usize) u8 {
            return std.ascii.toUpper(self.raw(i));
        }
    };
    const w: W = .{ .w = word };

    var i: usize = 0;

    // Find the first letter; a subject with none produces nothing at all.
    while (true) {
        const c = w.raw(i);
        if (c == 0) return out.toOwnedSlice(allocator);
        if (std.ascii.isAlphabetic(c)) break;
        i += 1;
    }

    // The first phoneme is special-cased. Note that several branches neither
    // emit nor advance: that is deliberate, the main loop re-reads the letter.
    switch (w.up(i)) {
        'A' => {
            if (w.up(i + 1) == 'E') {
                try out.append(allocator, 'E');
                i += 2;
            } else {
                try out.append(allocator, 'A');
                i += 1;
            }
        },
        'G', 'K', 'P' => {
            if (w.up(i + 1) == 'N') {
                try out.append(allocator, 'N');
                i += 2;
            }
        },
        'W' => {
            const next = w.up(i + 1);
            if (next == 'R') {
                try out.append(allocator, 'R');
                i += 2;
            } else if (next == 'H' or E.isVowel(next)) {
                try out.append(allocator, 'W');
                i += 2;
            }
        },
        'X' => {
            try out.append(allocator, 'S');
            i += 1;
        },
        'E', 'I', 'O', 'U' => |v| {
            try out.append(allocator, v);
            i += 1;
        },
        else => {},
    }

    while (w.raw(i) != 0 and (max_phonemes == 0 or out.items.len < max_phonemes)) : (i += 1) {
        if (!std.ascii.isAlphabetic(w.raw(i))) continue;

        const curr = w.up(i);
        const prev = if (i >= 1) w.up(i - 1) else 0;

        // Duplicates collapse — except CC.
        if (curr == prev and curr != 'C') continue;

        var skip: usize = 0;
        switch (curr) {
            'B' => if (prev != 'M') try out.append(allocator, 'B'),
            'C' => {
                const next = w.up(i + 1);
                if (E.makesSoft(next)) {
                    if (next == 'I' and w.up(i + 2) == 'A') {
                        try out.append(allocator, SH);
                    } else if (prev == 'S') {
                        // dropped: -SCI-, -SCE-, -SCY- are handled in S
                    } else {
                        try out.append(allocator, 'S');
                    }
                } else if (next == 'H') {
                    try out.append(allocator, SH);
                    skip += 1;
                } else {
                    try out.append(allocator, 'K');
                }
            },
            'D' => {
                if (w.up(i + 1) == 'G' and E.makesSoft(w.up(i + 2))) {
                    try out.append(allocator, 'J');
                    skip += 1;
                } else {
                    try out.append(allocator, 'T');
                }
            },
            'G' => {
                const next = w.up(i + 1);
                if (next == 'H') {
                    const back3 = if (i >= 3) w.up(i - 3) else 0;
                    const back4 = if (i >= 4) w.up(i - 4) else 0;
                    if (!(E.noGhToF(back3) or back4 == 'H')) {
                        try out.append(allocator, 'F');
                        skip += 1;
                    }
                } else if (next == 'N') {
                    const after = w.up(i + 2);
                    if (E.isBreak(after) or (after == 'E' and w.up(i + 3) == 'D')) {
                        // dropped: -GN, -GNED
                    } else {
                        try out.append(allocator, 'K');
                    }
                } else if (E.makesSoft(next) and prev != 'G') {
                    try out.append(allocator, 'J');
                } else {
                    try out.append(allocator, 'K');
                }
            },
            'H' => if (E.isVowel(w.up(i + 1)) and !E.affectsH(prev)) try out.append(allocator, 'H'),
            'K' => if (prev != 'C') try out.append(allocator, 'K'),
            'P' => try out.append(allocator, if (w.up(i + 1) == 'H') 'F' else 'P'),
            'Q' => try out.append(allocator, 'K'),
            'S' => {
                const next = w.up(i + 1);
                if (next == 'I' and (w.up(i + 2) == 'O' or w.up(i + 2) == 'A')) {
                    try out.append(allocator, SH);
                } else if (next == 'H') {
                    try out.append(allocator, SH);
                    skip += 1;
                } else {
                    try out.append(allocator, 'S');
                }
            },
            'T' => {
                const next = w.up(i + 1);
                if (next == 'I' and (w.up(i + 2) == 'O' or w.up(i + 2) == 'A')) {
                    try out.append(allocator, SH);
                } else if (next == 'H') {
                    try out.append(allocator, TH);
                    skip += 1;
                } else if (!(next == 'C' and w.up(i + 2) == 'H')) {
                    try out.append(allocator, 'T');
                }
            },
            'V' => try out.append(allocator, 'F'),
            'W' => if (E.isVowel(w.up(i + 1))) try out.append(allocator, 'W'),
            'X' => {
                try out.append(allocator, 'K');
                try out.append(allocator, 'S');
            },
            'Y' => if (E.isVowel(w.up(i + 1))) try out.append(allocator, 'Y'),
            'Z' => try out.append(allocator, 'S'),
            'F', 'J', 'L', 'M', 'N', 'R' => try out.append(allocator, curr),
            else => {},
        }
        i += skip;
    }

    return out.toOwnedSlice(allocator);
}

const t = std.testing;

test "strcmp family returns an Order" {
    try t.expectEqual(Order.eq, strcmp("abc", "abc"));
    try t.expectEqual(Order.lt, strcmp("abc", "abd"));
    try t.expectEqual(Order.lt, strcmp("abc", "abcd"));
    try t.expectEqual(Order.eq, strncmp("abcdef", "abcxyz", 3));
    try t.expectEqual(Order.eq, strcasecmp("HeLLo", "hello"));
    try t.expectEqual(Order.eq, strncasecmp("HeLLo!", "hello?", 5));
}

test "strnatcmp sorts the way PHP's manual says it does" {
    // PHP's manual example set, in natural order.
    const ordered = [_][]const u8{ "img1", "img2", "img10", "img12" };
    for (ordered[0 .. ordered.len - 1], ordered[1..]) |a, b| {
        try t.expectEqual(Order.lt, strnatcmp(a, b));
        try t.expectEqual(Order.gt, strnatcmp(b, a));
    }
    try t.expectEqual(Order.eq, strnatcmp("img12", "img12"));
    try t.expectEqual(Order.eq, strnatcasecmp("IMG12", "img12"));
    // Plain strcmp puts img10 before img2; natural order does not.
    try t.expectEqual(Order.lt, strcmp("img10", "img2"));
}

test "levenshtein, including asymmetric costs" {
    const a = t.allocator;
    try t.expectEqual(@as(usize, 3), try levenshtein(a, "kitten", "sitting"));
    try t.expectEqual(@as(usize, 0), try levenshtein(a, "same", "same"));
    try t.expectEqual(@as(usize, 4), try levenshtein(a, "", "abcd"));
    try t.expectEqual(@as(usize, 4), try levenshtein(a, "abcd", ""));
    // Deletion is charged against the first argument.
    try t.expectEqual(@as(usize, 10), try levenshtein_cost(a, "abcde", "abc", 1, 1, 5));
}

test "similar_text matches PHP's documented counts" {
    // Every expectation here came out of PHP 8.6.1, not out of reasoning.
    try t.expectEqual(@as(usize, 4), similar_text("World", "Word"));
    try t.expectEqual(@as(usize, 1), similar_text("Hello", "World"));
    try t.expectEqual(@as(usize, 3), similar_text("test", "text"));
    try t.expectEqual(@as(usize, 3), similar_text("PHP IS GREAT", "WITH MYSQL"));
    try t.expectEqual(@as(usize, 0), similar_text("abc", "xyz"));

    var pct: f64 = 0;
    _ = similar_text_percent("Hello", "World", &pct);
    try t.expectApproxEqAbs(@as(f64, 20.0), pct, 0.0001);
}

test "soundex matches PHP's manual examples" {
    try t.expectEqualStrings("E460", &soundex("Euler"));
    try t.expectEqualStrings("G200", &soundex("Gauss"));
    try t.expectEqualStrings("H416", &soundex("Hilbert"));
    try t.expectEqualStrings("K530", &soundex("Knuth"));
    try t.expectEqualStrings("L300", &soundex("Lloyd"));
    try t.expectEqualStrings("L222", &soundex("Lukasiewicz"));
    try t.expectEqualStrings("E460", &soundex("Ellery"));
    try t.expectEqualStrings("G200", &soundex("Ghosh"));
    try t.expectEqualStrings("H416", &soundex("Heilbronn"));
    try t.expectEqualStrings("K530", &soundex("Kant"));
    try t.expectEqualStrings("L300", &soundex("Ladd"));
    try t.expectEqualStrings("L222", &soundex("Lissajous"));
    try t.expectEqualStrings("0000", &soundex("123"));
}

test "metaphone matches PHP's output" {
    const a = t.allocator;
    const cases = [_][2][]const u8{
        .{ "Thompson", "0MPSN" },
        .{ "php", "FP" },
        .{ "Wright", "RFT" },
        .{ "knight", "NFT" },
        .{ "School", "SXL" },
        .{ "Science", "SNS" },
        .{ "Xavier", "SFR" },
        .{ "laugh", "LF" },
        .{ "", "" },
    };
    for (cases) |c| {
        const got = try metaphone(a, c[0], 0);
        defer a.free(got);
        try t.expectEqualStrings(c[1], got);
    }

    const capped = try metaphone(a, "Thompson", 2);
    defer a.free(capped);
    try t.expectEqualStrings("0M", capped);
}
