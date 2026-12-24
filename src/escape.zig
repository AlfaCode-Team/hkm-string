//! Escaping and markup: the slash family, `quotemeta`, the four HTML
//! functions, and `strip_tags`.
//!
//! ## `strip_tags` is not a sanitiser
//!
//! PHP's own manual says so, and the port does not improve on it. It is a
//! faithful transcription of `php_strip_tags_ex`, nested-tag depth counter and
//! all, so it removes exactly what PHP removes and misses exactly what PHP
//! misses. Use it to flatten markup you already trust. For untrusted HTML,
//! escape with `htmlspecialchars` or run a real parser.

const std = @import("std");
const Allocator = std.mem.Allocator;
const common = @import("common.zig");
const utf8 = @import("utf8.zig");
const entities = @import("entities.zig");

pub const Quotes = common.Quotes;

// ── slashes ─────────────────────────────────────────────────────────────────

/// `addslashes($string)` — backslash-escape `'`, `"`, `\` and NUL.
///
/// NUL becomes the two characters `\0`, not an escaped zero byte. This is for
/// legacy string literals; it is NOT SQL escaping, and has never been safe as
/// such on a connection whose charset allows a multi-byte trailing 0x5C.
pub fn addslashes(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (s) |c| switch (c) {
        '\'', '"', '\\' => try out.appendSlice(allocator, &.{ '\\', c }),
        0 => try out.appendSlice(allocator, "\\0"),
        else => try out.append(allocator, c),
    };
    return out.toOwnedSlice(allocator);
}

/// `stripslashes($string)` — the inverse.
///
/// `\0` becomes a NUL byte; any other `\x` becomes `x`, so `\n` here is the
/// letter n, NOT a newline — that is `stripcslashes`. A trailing lone
/// backslash is dropped.
pub fn stripslashes(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] != '\\') {
            try out.append(allocator, s[i]);
            continue;
        }
        i += 1;
        if (i >= s.len) break; // trailing backslash: dropped
        try out.append(allocator, if (s[i] == '0') 0 else s[i]);
    }
    return out.toOwnedSlice(allocator);
}

/// `addcslashes($string, $characters)` — C-style escaping of a chosen set.
///
/// `characters` takes PHP's `..` ranges. Characters in the set that are also
/// outside printable ASCII become `\n`, `\t`, `\r`, `\a`, `\v`, `\b`, `\f` or a
/// three-digit octal escape; printable ones just get a backslash.
///
/// Mind the trap PHP's manual warns about: `addcslashes($s, '0..9')` escapes
/// the DIGIT zero, producing a literal `\0` that `stripcslashes` will read back
/// as a NUL byte. An invalid range such as `'z..A'` is taken as three literal
/// characters, which is also what PHP does (with a warning).
pub fn addcslashes(allocator: Allocator, s: []const u8, characters: []const u8) Allocator.Error![]u8 {
    const set = common.CharSet.initRanged(characters);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    for (s) |c| {
        if (!set.has(c)) {
            try out.append(allocator, c);
            continue;
        }
        if (c < 32 or c > 126) {
            try out.append(allocator, '\\');
            switch (c) {
                '\n' => try out.append(allocator, 'n'),
                '\t' => try out.append(allocator, 't'),
                '\r' => try out.append(allocator, 'r'),
                0x07 => try out.append(allocator, 'a'),
                0x0B => try out.append(allocator, 'v'),
                0x08 => try out.append(allocator, 'b'),
                0x0C => try out.append(allocator, 'f'),
                else => {
                    var octal: [3]u8 = .{
                        '0' + (c >> 6),
                        '0' + ((c >> 3) & 7),
                        '0' + (c & 7),
                    };
                    try out.appendSlice(allocator, &octal);
                },
            }
        } else {
            try out.appendSlice(allocator, &.{ '\\', c });
        }
    }
    return out.toOwnedSlice(allocator);
}

/// `stripcslashes($string)` — decode C escapes, including `\xHH` and `\NNN`.
///
/// An unrecognised escape loses its backslash: `\q` becomes `q`.
pub fn stripcslashes(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] != '\\' or i + 1 >= s.len) {
            try out.append(allocator, s[i]);
            continue;
        }
        i += 1;
        switch (s[i]) {
            'n' => try out.append(allocator, '\n'),
            't' => try out.append(allocator, '\t'),
            'r' => try out.append(allocator, '\r'),
            'a' => try out.append(allocator, 0x07),
            'v' => try out.append(allocator, 0x0B),
            'b' => try out.append(allocator, 0x08),
            'f' => try out.append(allocator, 0x0C),
            '\\' => try out.append(allocator, '\\'),
            'x' => {
                if (i + 1 < s.len and std.ascii.isHex(s[i + 1])) {
                    var v: u8 = hexVal(s[i + 1]);
                    i += 1;
                    if (i + 1 < s.len and std.ascii.isHex(s[i + 1])) {
                        v = v * 16 + hexVal(s[i + 1]);
                        i += 1;
                    }
                    try out.append(allocator, v);
                } else {
                    // Not a hex escape after all: fall through to the octal
                    // reader, exactly as php-src's switch does.
                    try out.append(allocator, 'x');
                }
            },
            '0'...'7' => {
                var v: u16 = 0;
                var digits: usize = 0;
                while (digits < 3 and i < s.len and s[i] >= '0' and s[i] <= '7') : (digits += 1) {
                    v = v * 8 + (s[i] - '0');
                    i += 1;
                }
                i -= 1; // the loop above stepped one past the last digit
                try out.append(allocator, @truncate(v));
            },
            else => try out.append(allocator, s[i]),
        }
    }
    return out.toOwnedSlice(allocator);
}

fn hexVal(c: u8) u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => 0,
    };
}

/// `quotemeta($string)` — backslash-escape `. \ + * ? [ ^ ] $ ( )`.
///
/// Note what is NOT in that set: `{`, `}`, `|`, `/` and `-`. It is not enough
/// to make a string safe inside a PCRE pattern; it predates PCRE.
pub fn quotemeta(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (s) |c| {
        if (std.mem.indexOfScalar(u8, common.QUOTEMETA_CHARS, c) != null) {
            try out.append(allocator, '\\');
        }
        try out.append(allocator, c);
    }
    return out.toOwnedSlice(allocator);
}

// ── HTML ────────────────────────────────────────────────────────────────────

/// `htmlspecialchars($string, $flags)` — the five characters that matter.
///
/// The subject is treated as UTF-8 and INVALID SEQUENCES BECOME U+FFFD, which
/// is PHP 8.1+'s default (`ENT_SUBSTITUTE`) and verified against 8.6.1:
/// `htmlspecialchars("a\xFFb")` is `"a\u{FFFD}b"`. The replacement is the raw
/// three bytes, not an entity. Invalid runs collapse per `utf8.step` — see that
/// file for why "one invalid byte, one replacement" is wrong.
///
/// The apostrophe is written `&#039;`, not `&apos;`: that named form is
/// HTML5-only and PHP's HTML 4.01 default does not emit it.
pub fn htmlspecialchars(allocator: Allocator, s: []const u8, quotes: Quotes) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < s.len) {
        const st = utf8.step(s, i);
        const bytes = s[i..][0..st.len];
        i += st.len;

        const cp = st.cp orelse {
            try out.appendSlice(allocator, "\u{FFFD}");
            continue;
        };
        if (try appendSpecial(&out, allocator, cp, quotes)) continue;
        try out.appendSlice(allocator, bytes);
    }
    return out.toOwnedSlice(allocator);
}

/// Emit the entity for one of the five special characters; false when `cp` is
/// not one of them (or the flags say to leave that quote alone).
fn appendSpecial(
    out: *std.ArrayList(u8),
    allocator: Allocator,
    cp: u21,
    quotes: Quotes,
) Allocator.Error!bool {
    switch (cp) {
        '&' => try out.appendSlice(allocator, "&amp;"),
        '<' => try out.appendSlice(allocator, "&lt;"),
        '>' => try out.appendSlice(allocator, "&gt;"),
        '"' => {
            if (quotes == .noquotes) return false;
            try out.appendSlice(allocator, "&quot;");
        },
        '\'' => {
            if (quotes != .quotes) return false;
            try out.appendSlice(allocator, "&#039;");
        },
        else => return false,
    }
    return true;
}

/// `htmlentities($string, $flags)` — everything `htmlspecialchars` does, plus
/// every code point with an HTML 4.01 name.
///
/// The table is PHP's own, generated by `tools/gen-entities.php` from
/// `get_html_translation_table(HTML_ENTITIES, ENT_QUOTES | ENT_HTML401, 'UTF-8')`
/// — 253 entries. Code points with no HTML 4.01 name are passed through as
/// UTF-8, which is what PHP does; it is the HTML5 table (`ENT_HTML5`, ~1,500
/// entries) that names more, and that table is NOT implemented here.
pub fn htmlentities(allocator: Allocator, s: []const u8, quotes: Quotes) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < s.len) {
        const st = utf8.step(s, i);
        const bytes = s[i..][0..st.len];
        i += st.len;

        const cp = st.cp orelse {
            try out.appendSlice(allocator, "\u{FFFD}");
            continue;
        };
        // The quote flags govern " and ' even though both are in the table.
        if (cp == '"' or cp == '\'') {
            if (try appendSpecial(&out, allocator, cp, quotes)) continue;
            try out.appendSlice(allocator, bytes);
            continue;
        }
        if (findEntity(cp)) |name| {
            try out.append(allocator, '&');
            try out.appendSlice(allocator, name);
            try out.append(allocator, ';');
            continue;
        }
        try out.appendSlice(allocator, bytes);
    }
    return out.toOwnedSlice(allocator);
}

/// The HTML 4.01 name for a code point. The table is sorted by code point, so
/// this is a binary search.
fn findEntity(cp: u21) ?[]const u8 {
    var lo: usize = 0;
    var hi: usize = entities.html401.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const e = entities.html401[mid];
        if (e.cp == cp) return e.name;
        if (e.cp < cp) lo = mid + 1 else hi = mid;
    }
    return null;
}

/// `htmlspecialchars_decode($string, $flags)` — undo only the five.
///
/// All three spellings of the apostrophe are decoded — `&#39;`, `&#039;` and
/// `&#x27;` — which is what PHP 8.6.1 does. `&apos;` is NOT, because it is not
/// in the HTML 4.01 table.
pub fn htmlspecialchars_decode(allocator: Allocator, s: []const u8, quotes: Quotes) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < s.len) {
        if (s[i] != '&') {
            try out.append(allocator, s[i]);
            i += 1;
            continue;
        }
        const rest = s[i..];
        const pairs = [_]struct { ent: []const u8, out: u8, gate: u8 }{
            .{ .ent = "&amp;", .out = '&', .gate = 0 },
            .{ .ent = "&lt;", .out = '<', .gate = 0 },
            .{ .ent = "&gt;", .out = '>', .gate = 0 },
            .{ .ent = "&quot;", .out = '"', .gate = 1 },
            .{ .ent = "&#039;", .out = '\'', .gate = 2 },
            .{ .ent = "&#39;", .out = '\'', .gate = 2 },
            .{ .ent = "&#x27;", .out = '\'', .gate = 2 },
            .{ .ent = "&#X27;", .out = '\'', .gate = 2 },
        };
        var matched = false;
        for (pairs) |p| {
            const allowed = switch (p.gate) {
                0 => true,
                1 => quotes != .noquotes,
                else => quotes == .quotes,
            };
            if (allowed and std.mem.startsWith(u8, rest, p.ent)) {
                try out.append(allocator, p.out);
                i += p.ent.len;
                matched = true;
                break;
            }
        }
        if (!matched) {
            try out.append(allocator, '&');
            i += 1;
        }
    }
    return out.toOwnedSlice(allocator);
}

/// `html_entity_decode($string, $flags)` — named HTML 4.01 references plus
/// numeric ones, `&#169;` and `&#xA9;` alike.
///
/// An unknown or unterminated reference is left EXACTLY as it was: PHP leaves
/// `&nosuch;` and `&#169` (no semicolon) alone, and so does this.
pub fn html_entity_decode(allocator: Allocator, s: []const u8, quotes: Quotes) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < s.len) {
        if (s[i] != '&') {
            try out.append(allocator, s[i]);
            i += 1;
            continue;
        }
        const semi = std.mem.indexOfScalarPos(u8, s, i, ';') orelse {
            try out.append(allocator, '&');
            i += 1;
            continue;
        };
        const body = s[i + 1 .. semi];
        if (body.len == 0 or body.len > 32) {
            try out.append(allocator, '&');
            i += 1;
            continue;
        }

        const cp: ?u21 = if (body[0] == '#') numeric: {
            if (body.len < 2) break :numeric null;
            const digits = if (body[1] == 'x' or body[1] == 'X') body[2..] else body[1..];
            const base: u8 = if (body[1] == 'x' or body[1] == 'X') 16 else 10;
            if (digits.len == 0) break :numeric null;
            const v = std.fmt.parseUnsigned(u21, digits, base) catch break :numeric null;
            break :numeric v;
        } else named: {
            for (entities.html401) |e| {
                if (std.mem.eql(u8, e.name, body)) break :named e.cp;
            }
            break :named null;
        };

        if (cp) |value| {
            // The quote flags gate the two quote characters even here.
            const gated = (value == '"' and quotes == .noquotes) or
                (value == '\'' and quotes != .quotes);
            if (!gated) {
                try utf8.encodeInto(&out, allocator, value);
                i = semi + 1;
                continue;
            }
        }
        try out.append(allocator, '&');
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

// ── strip_tags ──────────────────────────────────────────────────────────────

/// `strip_tags($string)` — remove every tag.
pub fn strip_tags(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    return stripTagsImpl(allocator, s, null);
}

/// `strip_tags($string, $allowed_tags)` — keep the named tags verbatim.
///
/// `allowed` is PHP's string form, e.g. `"<b><br>"`. Matching is
/// case-insensitive and an allowed tag keeps its ORIGINAL case and attributes:
/// with `"<b>"`, the input `<B class=x>` comes through as `<B class=x>`.
pub fn strip_tags_allowed(allocator: Allocator, s: []const u8, allowed: []const u8) Allocator.Error![]u8 {
    return stripTagsImpl(allocator, s, allowed);
}

/// A transcription of `php_strip_tags_ex` from php-src `ext/standard/string.c`.
///
/// The five states are PHP's: 0 outside a tag, 1 inside one, 2 inside `<?…?>`,
/// 3 inside `<!…>`, 4 inside `<!--…-->`. `depth` counts nested `<`, which is
/// why `strip_tags('<<b>>x')` is `'x'` and not `'>x'`, and `in_q` is why a `>`
/// inside a quoted attribute does not end the tag.
///
/// Every read past the end yields 0, standing in for the NUL terminator the C
/// version relies on. A NUL byte in the subject is DROPPED, as it is in PHP.
fn stripTagsImpl(allocator: Allocator, s: []const u8, allowed: ?[]const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    // The allow-list is compared lowercased, so normalise it once.
    var allow_lower: ?[]u8 = null;
    defer if (allow_lower) |a| allocator.free(a);
    if (allowed) |a| {
        const buf = try allocator.alloc(u8, a.len);
        for (a, buf) |c, *o| o.* = std.ascii.toLower(c);
        allow_lower = buf;
    }

    // The tag under construction, buffered only when there is an allow-list.
    var tag: std.ArrayList(u8) = .empty;
    defer tag.deinit(allocator);

    const S = struct {
        s: []const u8,
        fn at(self: @This(), i: usize) u8 {
            return if (i < self.s.len) self.s[i] else 0;
        }
    };
    const src: S = .{ .s = s };

    var state: u8 = 0;
    var depth: isize = 0;
    var in_q: u8 = 0;
    var br: isize = 0;
    var lc: u8 = 0;
    var is_xml = false;
    var p: usize = 0;

    while (p < s.len) : (p += 1) {
        const c = s[p];
        switch (state) {
            0 => switch (c) {
                0 => {},
                '<' => {
                    if (in_q != 0) continue;
                    if (std.ascii.isWhitespace(src.at(p + 1))) {
                        try out.append(allocator, c);
                        continue;
                    }
                    lc = '<';
                    state = 1;
                    if (allow_lower != null) try tag.append(allocator, '<');
                },
                '>' => {
                    if (depth != 0) {
                        depth -= 1;
                        continue;
                    }
                    if (in_q != 0) continue;
                    try out.append(allocator, c);
                },
                else => try out.append(allocator, c),
            },
            1 => switch (c) {
                0 => {},
                '<' => {
                    if (in_q != 0) continue;
                    if (std.ascii.isWhitespace(src.at(p + 1))) {
                        if (allow_lower != null) try tag.append(allocator, c);
                        continue;
                    }
                    depth += 1;
                },
                '>' => {
                    if (depth != 0) {
                        depth -= 1;
                        continue;
                    }
                    if (in_q != 0) continue;
                    lc = '>';
                    if (is_xml and p >= 1 and s[p - 1] == '-') continue;
                    in_q = 0;
                    state = 0;
                    is_xml = false;
                    if (allow_lower) |allow| {
                        try tag.append(allocator, '>');
                        if (try tagIsAllowed(allocator, tag.items, allow)) {
                            try out.appendSlice(allocator, tag.items);
                        }
                        tag.clearRetainingCapacity();
                    }
                },
                '"', '\'' => {
                    if (p != 0 and (in_q == 0 or c == in_q)) {
                        in_q = if (in_q != 0) 0 else c;
                    }
                    if (allow_lower != null) try tag.append(allocator, c);
                },
                '!' => {
                    if (p >= 1 and s[p - 1] == '<') {
                        state = 3;
                        lc = c;
                    } else if (allow_lower != null) {
                        try tag.append(allocator, c);
                    }
                },
                '?' => {
                    if (p >= 1 and s[p - 1] == '<') {
                        br = 0;
                        state = 2;
                    } else if (allow_lower != null) {
                        try tag.append(allocator, c);
                    }
                },
                else => if (allow_lower != null) try tag.append(allocator, c),
            },
            2 => switch (c) {
                '(' => if (lc != '"' and lc != '\'') {
                    lc = '(';
                    br += 1;
                },
                ')' => if (lc != '"' and lc != '\'') {
                    lc = ')';
                    br -= 1;
                },
                '>' => {
                    if (depth != 0) {
                        depth -= 1;
                        continue;
                    }
                    if (in_q != 0) continue;
                    if (br == 0 and p >= 1 and lc != '"' and s[p - 1] == '?') {
                        in_q = 0;
                        state = 0;
                        tag.clearRetainingCapacity();
                    }
                },
                '"', '\'' => {
                    if (p >= 1 and s[p - 1] != '\\') {
                        if (lc == c) {
                            lc = 0;
                        } else if (lc != '\\') {
                            lc = c;
                        }
                        if (p != 0 and (in_q == 0 or c == in_q)) {
                            in_q = if (in_q != 0) 0 else c;
                        }
                    }
                },
                'l', 'L' => {
                    // "<?xml" is markup, not script: drop back to state 1.
                    if (p > 4 and
                        (s[p - 1] == 'm' or s[p - 1] == 'M') and
                        (s[p - 2] == 'x' or s[p - 2] == 'X') and
                        s[p - 3] == '?' and s[p - 4] == '<')
                    {
                        state = 1;
                        is_xml = true;
                    }
                },
                else => {},
            },
            3 => switch (c) {
                '>' => {
                    if (depth != 0) {
                        depth -= 1;
                        continue;
                    }
                    if (in_q != 0) continue;
                    in_q = 0;
                    state = 0;
                    tag.clearRetainingCapacity();
                },
                '"', '\'' => {
                    if (p != 0 and s[p - 1] != '\\' and (in_q == 0 or c == in_q)) {
                        in_q = if (in_q != 0) 0 else c;
                    }
                },
                '-' => {
                    if (p >= 2 and s[p - 1] == '-' and s[p - 2] == '!') state = 4;
                },
                'E', 'e' => {
                    // The <!DOCTYPE exception.
                    if (p > 6 and
                        (s[p - 1] == 'p' or s[p - 1] == 'P') and
                        (s[p - 2] == 'y' or s[p - 2] == 'Y') and
                        (s[p - 3] == 't' or s[p - 3] == 'T') and
                        (s[p - 4] == 'c' or s[p - 4] == 'C') and
                        (s[p - 5] == 'o' or s[p - 5] == 'O') and
                        (s[p - 6] == 'd' or s[p - 6] == 'D'))
                    {
                        state = 1;
                    }
                },
                else => {},
            },
            4 => {
                if (c == '>' and in_q == 0 and p >= 2 and s[p - 1] == '-' and s[p - 2] == '-') {
                    in_q = 0;
                    state = 0;
                    tag.clearRetainingCapacity();
                }
            },
            else => unreachable,
        }
    }
    return out.toOwnedSlice(allocator);
}

/// `php_tag_find`: normalise the buffered tag to a lowercase `<name>` and look
/// for it as a SUBSTRING of the allow-list — which is why `"<b>"` also allows
/// nothing else, but `"<b"` would allow `<br>` too. That is PHP's behaviour.
fn tagIsAllowed(allocator: Allocator, tag: []const u8, allow: []const u8) Allocator.Error!bool {
    if (tag.len == 0) return false;

    var norm: std.ArrayList(u8) = .empty;
    defer norm.deinit(allocator);

    var state: u8 = 0;
    for (tag, 0..) |raw, i| {
        const c = std.ascii.toLower(raw);
        if (c == '<') {
            try norm.append(allocator, c);
        } else if (c == '>') {
            break;
        } else if (!std.ascii.isWhitespace(c)) {
            if (state == 0) state = 1;
            const prev = if (i > 0) tag[i - 1] else 0;
            const next = if (i + 1 < tag.len) tag[i + 1] else 0;
            if (c != '/' or (prev != '<' and next != '>')) try norm.append(allocator, c);
        } else if (state == 1) {
            break;
        }
    }
    try norm.append(allocator, '>');
    return std.mem.indexOf(u8, allow, norm.items) != null;
}

const t = std.testing;

test "addslashes and stripslashes round-trip, PHP's way" {
    const a = t.allocator;
    const esc = try addslashes(a, "O'\"\\\x00");
    defer a.free(esc);
    try t.expectEqualStrings("O\\'\\\"\\\\\\0", esc);

    const back = try stripslashes(a, esc);
    defer a.free(back);
    try t.expectEqualStrings("O'\"\\\x00", back);

    // A trailing lone backslash is dropped, and \\ is one backslash.
    const trailing = try stripslashes(a, "a\\");
    defer a.free(trailing);
    try t.expectEqualStrings("a", trailing);

    const pair = try stripslashes(a, "a\\\\0b");
    defer a.free(pair);
    try t.expectEqualStrings("a\\0b", pair);
}

test "addcslashes and stripcslashes against PHP 8.6" {
    const a = t.allocator;
    const esc = try addcslashes(a, "foo[bar]\n\t\x01\xFF", "A..Z\n\t\x01\xFF");
    defer a.free(esc);
    try t.expectEqualStrings("foo[bar]\\n\\t\\001\\377", esc);

    // '0..9' escapes the digit zero — the trap PHP's manual calls out.
    const digits = try addcslashes(a, "abc09", "0..9");
    defer a.free(digits);
    try t.expectEqualStrings("abc\\0\\9", digits);

    // An invalid range is three literal characters: 'z', '.' and 'A'.
    const bad = try addcslashes(a, "zoo['.']", "z..A");
    defer a.free(bad);
    try t.expectEqualStrings("\\zoo['\\.']", bad);

    const letters = try addcslashes(a, "zoo['.']", "a..z");
    defer a.free(letters);
    try t.expectEqualStrings("\\z\\o\\o['.']", letters);

    const dec = try stripcslashes(a, "a\\n\\t\\x41\\101\\q");
    defer a.free(dec);
    try t.expectEqualStrings("a\n\tAAq", dec);
}

test "quotemeta escapes exactly PHP's set" {
    const a = t.allocator;
    const r = try quotemeta(a, "1+1=2. (really?) [yes] $5 ^a*b\\\\c");
    defer a.free(r);
    try t.expectEqualStrings("1\\+1=2\\. \\(really\\?\\) \\[yes\\] \\$5 \\^a\\*b\\\\\\\\c", r);
}

test "htmlspecialchars, all three quote modes" {
    const a = t.allocator;
    const full = try htmlspecialchars(a, "<a href=\"x\">O'k & co</a>", .quotes);
    defer a.free(full);
    try t.expectEqualStrings("&lt;a href=&quot;x&quot;&gt;O&#039;k &amp; co&lt;/a&gt;", full);

    const compat = try htmlspecialchars(a, "\"'", .compat);
    defer a.free(compat);
    try t.expectEqualStrings("&quot;'", compat);

    const none = try htmlspecialchars(a, "\"'", .noquotes);
    defer a.free(none);
    try t.expectEqualStrings("\"'", none);
}

test "htmlspecialchars substitutes invalid UTF-8 like PHP 8.1+" {
    const a = t.allocator;
    const r = try htmlspecialchars(a, "a\xFFb", .quotes);
    defer a.free(r);
    try t.expectEqualStrings("a\u{FFFD}b", r);

    // Two unusable bytes are two replacements; a truncated sequence is one.
    const two = try htmlspecialchars(a, "\xFF\xFE", .quotes);
    defer a.free(two);
    try t.expectEqualStrings("\u{FFFD}\u{FFFD}", two);

    const one = try htmlspecialchars(a, "\xE2\x82", .quotes);
    defer a.free(one);
    try t.expectEqualStrings("\u{FFFD}", one);
}

test "htmlentities and the decoders" {
    const a = t.allocator;
    const enc = try htmlentities(a, "Grüße & <co>", .quotes);
    defer a.free(enc);
    try t.expectEqualStrings("Gr&uuml;&szlig;e &amp; &lt;co&gt;", enc);

    const dec = try htmlspecialchars_decode(a, "&lt;p&gt;&amp;&quot;&#039;&apos;", .quotes);
    defer a.free(dec);
    try t.expectEqualStrings("<p>&\"'&apos;", dec);

    const apos = try htmlspecialchars_decode(a, "&#39;|&#039;|&#x27;", .quotes);
    defer a.free(apos);
    try t.expectEqualStrings("'|'|'", apos);

    const full = try html_entity_decode(a, "&copy; &#169; &#xA9; &nosuch; &amp; &#169", .quotes);
    defer a.free(full);
    try t.expectEqualStrings("© © © &nosuch; & &#169", full);
}

test "strip_tags matches PHP, depth counter and all" {
    const a = t.allocator;
    const Case = struct { in: []const u8, allow: ?[]const u8, want: []const u8 };
    const cases = [_]Case{
        .{ .in = "<p>Hi <b>there</b><!-- c --><br/></p>", .allow = "<b><br>", .want = "Hi <b>there</b><br/>" },
        .{ .in = "a <? echo 1 ?> b <SCRIPT>x</SCRIPT>", .allow = null, .want = "a  b x" },
        .{ .in = "a < b > c", .allow = null, .want = "a < b > c" },
        .{ .in = "a <b c", .allow = null, .want = "a " },
        .{ .in = "<a title=\">\">x</a>", .allow = null, .want = "x" },
        .{ .in = "<a title='>'>x</a>", .allow = null, .want = "x" },
        .{ .in = "<<b>>x", .allow = null, .want = "x" },
        .{ .in = "<B>x</b>", .allow = "<b>", .want = "<B>x</b>" },
    };
    for (cases) |c| {
        const got = if (c.allow) |allow|
            try strip_tags_allowed(a, c.in, allow)
        else
            try strip_tags(a, c.in);
        defer a.free(got);
        try t.expectEqualStrings(c.want, got);
    }
}
