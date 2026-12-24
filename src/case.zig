//! Case conversion: `strtolower`, `strtoupper`, `ucfirst`, `lcfirst`, `ucwords`.
//!
//! ASCII ONLY, and that is not a shortcut — it is the behaviour being matched.
//! As of PHP 8.2 these five functions are locale-insensitive and touch only
//! A-Z/a-z; `strtoupper('ä')` returns `'ä'` unchanged in PHP 8.2+ exactly as it
//! does here. For anything beyond ASCII the caller wants `mb_strtoupper`, which
//! is in `mb.zig` and says plainly how far it goes.

const std = @import("std");
const Allocator = std.mem.Allocator;
const common = @import("common.zig");

/// `strtolower($string)` — a fresh lowercase copy. Caller owns the result.
pub fn strtolower(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const out = try allocator.alloc(u8, s.len);
    for (s, out) |c, *o| o.* = std.ascii.toLower(c);
    return out;
}

/// `strtoupper($string)` — a fresh uppercase copy. Caller owns the result.
pub fn strtoupper(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const out = try allocator.alloc(u8, s.len);
    for (s, out) |c, *o| o.* = std.ascii.toUpper(c);
    return out;
}

/// `ucfirst($string)` — first byte uppercased, the rest untouched.
pub fn ucfirst(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const out = try allocator.dupe(u8, s);
    if (out.len > 0) out[0] = std.ascii.toUpper(out[0]);
    return out;
}

/// `lcfirst($string)` — first byte lowercased, the rest untouched.
pub fn lcfirst(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const out = try allocator.dupe(u8, s);
    if (out.len > 0) out[0] = std.ascii.toLower(out[0]);
    return out;
}

/// PHP's default `ucwords` delimiters: space, tab, CR, LF, FF, VT.
pub const UCWORDS_DELIMITERS = " \t\r\n\x0C\x0B";

/// `ucwords($string, $separators)` — uppercase the byte after every separator,
/// and the first byte.
///
/// Note what PHP does NOT do: it does not lowercase the rest. `ucwords('hELLO
/// wORLD')` is `'HELLO WORLD'`, not `'Hello World'`. Lowercase first if that is
/// what you meant.
pub fn ucwords(allocator: Allocator, s: []const u8, separators: []const u8) Allocator.Error![]u8 {
    // php-src runs the separator list through php_charmask, so '..' ranges
    // work here just as they do in `trim`.
    const set = common.CharSet.initRanged(separators);
    const out = try allocator.dupe(u8, s);
    var at_boundary = true;
    for (out) |*c| {
        if (at_boundary) c.* = std.ascii.toUpper(c.*);
        at_boundary = set.has(c.*);
    }
    return out;
}

/// The same five functions, rewriting a buffer you already own.
///
/// Not a PHP concept — PHP strings are values and every one of these returns a
/// new one. They are here because the allocating forms above are a waste when
/// the caller is holding a `[]u8` it is free to modify, and because reaching
/// for `std.ascii.lowerString` mid-port breaks the `hkm_string.*` reading.
pub const inplace = struct {
    pub fn strtolower(s: []u8) []u8 {
        for (s) |*c| c.* = std.ascii.toLower(c.*);
        return s;
    }

    pub fn strtoupper(s: []u8) []u8 {
        for (s) |*c| c.* = std.ascii.toUpper(c.*);
        return s;
    }

    pub fn ucfirst(s: []u8) []u8 {
        if (s.len > 0) s[0] = std.ascii.toUpper(s[0]);
        return s;
    }

    pub fn lcfirst(s: []u8) []u8 {
        if (s.len > 0) s[0] = std.ascii.toLower(s[0]);
        return s;
    }

    pub fn ucwords(s: []u8, separators: []const u8) []u8 {
        const set = common.CharSet.initRanged(separators);
        var at_boundary = true;
        for (s) |*c| {
            if (at_boundary) c.* = std.ascii.toUpper(c.*);
            at_boundary = set.has(c.*);
        }
        return s;
    }
};

const t = std.testing;

test "strtolower and strtoupper leave non-ASCII alone, as PHP 8.2+ does" {
    const a = t.allocator;
    const up = try strtoupper(a, "Grüße 42");
    defer a.free(up);
    try t.expectEqualStrings("GRüßE 42", up);

    const lo = try strtolower(a, "ÄBC");
    defer a.free(lo);
    try t.expectEqualStrings("Äbc", lo);
}

test "ucfirst and lcfirst on an empty string" {
    const a = t.allocator;
    const u = try ucfirst(a, "");
    defer a.free(u);
    try t.expectEqualStrings("", u);
}

test "ucwords does not lowercase the remainder" {
    const a = t.allocator;
    const r = try ucwords(a, "hELLO wORLD", UCWORDS_DELIMITERS);
    defer a.free(r);
    try t.expectEqualStrings("HELLO WORLD", r);

    const h = try ucwords(a, "hello|world-again", "|-");
    defer a.free(h);
    try t.expectEqualStrings("Hello|World-Again", h);
}

test "inplace forms rewrite the buffer and hand it back" {
    var buf = "mixed Case".*;
    try t.expectEqualStrings("MIXED CASE", inplace.strtoupper(&buf));
}
