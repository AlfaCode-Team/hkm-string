//! Byte-level encodings: `bin2hex`, `hex2bin`, `base64_*`, the two URL
//! encoders, `quoted_printable_*` and `convert_uu*`.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// `bin2hex($string)` — lowercase hex, two bytes out per byte in.
pub fn bin2hex(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const hex = "0123456789abcdef";
    const out = try allocator.alloc(u8, s.len * 2);
    for (s, 0..) |c, i| {
        out[i * 2] = hex[c >> 4];
        out[i * 2 + 1] = hex[c & 0x0F];
    }
    return out;
}

/// `hex2bin($string)` — the inverse.
///
/// An odd-length subject is `error.OddLength` and a non-hex byte is
/// `error.NotHex`; PHP returns `false` and raises a warning for both.
pub fn hex2bin(allocator: Allocator, s: []const u8) error{ OutOfMemory, OddLength, NotHex }![]u8 {
    if (s.len % 2 != 0) return error.OddLength;
    const out = try allocator.alloc(u8, s.len / 2);
    errdefer allocator.free(out);
    for (out, 0..) |*o, i| {
        const hi = try nibble(s[i * 2]);
        const lo = try nibble(s[i * 2 + 1]);
        o.* = (hi << 4) | lo;
    }
    return out;
}

fn nibble(c: u8) error{NotHex}!u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => error.NotHex,
    };
}

/// `base64_encode($string)` — standard alphabet, padded.
pub fn base64_encode(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const enc = std.base64.standard.Encoder;
    const out = try allocator.alloc(u8, enc.calcSize(s.len));
    _ = enc.encode(out, s);
    return out;
}

/// `base64_decode($string, strict: true)` — reject anything outside the
/// alphabet.
pub fn base64_decode(allocator: Allocator, s: []const u8) error{ OutOfMemory, InvalidBase64 }![]u8 {
    const dec = std.base64.standard.Decoder;
    const size = dec.calcSizeForSlice(s) catch return error.InvalidBase64;
    const out = try allocator.alloc(u8, size);
    errdefer allocator.free(out);
    dec.decode(out, s) catch return error.InvalidBase64;
    return out;
}

/// `base64_decode($string)` with PHP's DEFAULT, non-strict behaviour: bytes
/// outside the alphabet are SKIPPED rather than rejected.
///
/// This is the form PHP uses unless you pass `strict: true`, and it is why a
/// base64 payload that has picked up newlines in transit still decodes.
pub fn base64_decode_loose(allocator: Allocator, s: []const u8) error{ OutOfMemory, InvalidBase64 }![]u8 {
    var filtered: std.ArrayList(u8) = .empty;
    defer filtered.deinit(allocator);
    for (s) |c| {
        if (std.ascii.isAlphanumeric(c) or c == '+' or c == '/' or c == '=') {
            try filtered.append(allocator, c);
        }
    }
    // Re-pad: dropping stray bytes can leave a length that is not a multiple
    // of four, which the strict decoder refuses.
    while (filtered.items.len % 4 != 0) try filtered.append(allocator, '=');
    return base64_decode(allocator, filtered.items);
}

/// `urlencode($string)` — `application/x-www-form-urlencoded`.
///
/// Space becomes `+` and `~` IS escaped. Use this for query-string values;
/// `rawurlencode` for path segments.
pub fn urlencode(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    return percentEncode(allocator, s, "-_.", true);
}

/// `rawurlencode($string)` — RFC 3986.
///
/// Space becomes `%20` and `~` is left alone.
pub fn rawurlencode(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    return percentEncode(allocator, s, "-_.~", false);
}

fn percentEncode(
    allocator: Allocator,
    s: []const u8,
    unreserved: []const u8,
    plus_for_space: bool,
) Allocator.Error![]u8 {
    const hex = "0123456789ABCDEF";
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (s) |c| {
        if (std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, unreserved, c) != null) {
            try out.append(allocator, c);
        } else if (c == ' ' and plus_for_space) {
            try out.append(allocator, '+');
        } else {
            try out.appendSlice(allocator, &.{ '%', hex[c >> 4], hex[c & 0x0F] });
        }
    }
    return out.toOwnedSlice(allocator);
}

/// `urldecode($string)` — `+` becomes a space.
pub fn urldecode(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    return percentDecode(allocator, s, true);
}

/// `rawurldecode($string)` — `+` stays a `+`.
pub fn rawurldecode(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    return percentDecode(allocator, s, false);
}

fn percentDecode(allocator: Allocator, s: []const u8, plus_for_space: bool) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '+' and plus_for_space) {
            try out.append(allocator, ' ');
        } else if (c == '%' and i + 2 < s.len) {
            const hi = nibble(s[i + 1]) catch {
                try out.append(allocator, c);
                continue;
            };
            const lo = nibble(s[i + 2]) catch {
                try out.append(allocator, c);
                continue;
            };
            // A malformed escape is left verbatim, as PHP's decoder does.
            try out.append(allocator, (hi << 4) | lo);
            i += 2;
        } else {
            try out.append(allocator, c);
        }
    }
    return out.toOwnedSlice(allocator);
}

/// `quoted_printable_encode($string)` — RFC 2045, 76-column soft breaks.
pub fn quoted_printable_encode(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    const hex = "0123456789ABCDEF";
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var column: usize = 0;
    for (s, 0..) |c, i| {
        const last = i + 1 == s.len;
        const literal = (c >= 33 and c <= 126 and c != '=') or
            ((c == ' ' or c == '\t') and !last and s[i + 1] != '\r' and s[i + 1] != '\n');

        if (c == '\r' or c == '\n') {
            try out.append(allocator, c);
            column = 0;
            continue;
        }
        const width: usize = if (literal) 1 else 3;
        if (column + width > 75) {
            try out.appendSlice(allocator, "=\r\n");
            column = 0;
        }
        if (literal) {
            try out.append(allocator, c);
        } else {
            try out.appendSlice(allocator, &.{ '=', hex[c >> 4], hex[c & 0x0F] });
        }
        column += width;
    }
    return out.toOwnedSlice(allocator);
}

/// `quoted_printable_decode($string)` — soft line breaks vanish, `=XX` decodes.
///
/// A malformed `=` sequence is passed through verbatim rather than rejected,
/// which is what PHP's decoder does with real-world mail.
pub fn quoted_printable_decode(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] != '=') {
            try out.append(allocator, s[i]);
            continue;
        }
        // Soft line break: "=\r\n", "=\n" or "=\r".
        if (i + 2 < s.len and s[i + 1] == '\r' and s[i + 2] == '\n') {
            i += 2;
            continue;
        }
        if (i + 1 < s.len and (s[i + 1] == '\n' or s[i + 1] == '\r')) {
            i += 1;
            continue;
        }
        if (i + 2 < s.len) {
            const hi = nibble(s[i + 1]) catch {
                try out.append(allocator, '=');
                continue;
            };
            const lo = nibble(s[i + 2]) catch {
                try out.append(allocator, '=');
                continue;
            };
            try out.append(allocator, (hi << 4) | lo);
            i += 2;
            continue;
        }
        try out.append(allocator, '=');
    }
    return out.toOwnedSlice(allocator);
}

/// `convert_uuencode($string)` — classic uuencode, terminated with the
/// backtick line and a newline, as PHP emits it.
pub fn convert_uuencode(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < s.len) {
        const n = @min(@as(usize, 45), s.len - i);
        try out.append(allocator, uuChar(@intCast(n)));
        var j: usize = 0;
        while (j < n) : (j += 3) {
            const b0 = s[i + j];
            const b1 = if (j + 1 < n) s[i + j + 1] else 0;
            const b2 = if (j + 2 < n) s[i + j + 2] else 0;
            try out.append(allocator, uuChar(b0 >> 2));
            try out.append(allocator, uuChar(((b0 << 4) | (b1 >> 4)) & 0x3F));
            try out.append(allocator, uuChar(((b1 << 2) | (b2 >> 6)) & 0x3F));
            try out.append(allocator, uuChar(b2 & 0x3F));
        }
        try out.append(allocator, '\n');
        i += n;
    }
    try out.appendSlice(allocator, "`\n");
    return out.toOwnedSlice(allocator);
}

/// `convert_uudecode($string)` — the inverse.
pub fn convert_uudecode(allocator: Allocator, s: []const u8) error{ OutOfMemory, InvalidUuencode }![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var lines = std.mem.splitScalar(u8, s, '\n');
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '`') break;
        const n: usize = uuValue(line[0]);
        if (n == 0) continue;
        var produced: usize = 0;
        var j: usize = 1;
        while (produced < n) : (j += 4) {
            if (j + 3 >= line.len + 1 or j + 3 > line.len) return error.InvalidUuencode;
            const c0 = uuValue(line[j]);
            const c1 = uuValue(line[j + 1]);
            const c2 = uuValue(line[j + 2]);
            const c3 = uuValue(line[j + 3]);
            const triple = [3]u8{
                @intCast((c0 << 2) | (c1 >> 4)),
                @intCast(((c1 << 4) | (c2 >> 2)) & 0xFF),
                @intCast(((c2 << 6) | c3) & 0xFF),
            };
            const take = @min(@as(usize, 3), n - produced);
            try out.appendSlice(allocator, triple[0..take]);
            produced += take;
        }
    }
    return out.toOwnedSlice(allocator);
}

fn uuChar(v: u8) u8 {
    // 0 is encoded as the backtick, not as a space, which is the variant PHP
    // emits and the only one that survives trailing-whitespace stripping.
    return if (v == 0) '`' else v + 32;
}

fn uuValue(c: u8) u8 {
    return if (c == '`') 0 else (c - 32) & 0x3F;
}

const t = std.testing;

test "bin2hex round-trips hex2bin" {
    const a = t.allocator;
    const hex = try bin2hex(a, "Hi\x00\xFF");
    defer a.free(hex);
    try t.expectEqualStrings("486900ff", hex);

    const bin = try hex2bin(a, "486900FF");
    defer a.free(bin);
    try t.expectEqualStrings("Hi\x00\xFF", bin);

    try t.expectError(error.OddLength, hex2bin(a, "abc"));
    try t.expectError(error.NotHex, hex2bin(a, "zz"));
}

test "base64, strict and loose" {
    const a = t.allocator;
    const enc = try base64_encode(a, "Hello, World!");
    defer a.free(enc);
    try t.expectEqualStrings("SGVsbG8sIFdvcmxkIQ==", enc);

    const dec = try base64_decode(a, enc);
    defer a.free(dec);
    try t.expectEqualStrings("Hello, World!", dec);

    // Newlines picked up in transit: strict refuses, loose copes.
    try t.expectError(error.InvalidBase64, base64_decode(a, "SGVsbG8s\nIFdvcmxkIQ=="));
    const loose = try base64_decode_loose(a, "SGVsbG8s\nIFdvcmxkIQ==");
    defer a.free(loose);
    try t.expectEqualStrings("Hello, World!", loose);
}

test "urlencode and rawurlencode differ on space and tilde" {
    const a = t.allocator;
    const form = try urlencode(a, "a b~c/d");
    defer a.free(form);
    try t.expectEqualStrings("a+b%7Ec%2Fd", form);

    const raw = try rawurlencode(a, "a b~c/d");
    defer a.free(raw);
    try t.expectEqualStrings("a%20b~c%2Fd", raw);

    const back = try urldecode(a, form);
    defer a.free(back);
    try t.expectEqualStrings("a b~c/d", back);

    const raw_back = try rawurldecode(a, "a+b%20c");
    defer a.free(raw_back);
    try t.expectEqualStrings("a+b c", raw_back);
}

test "quoted printable round-trips" {
    const a = t.allocator;
    const enc = try quoted_printable_encode(a, "Grüße = Grüße");
    defer a.free(enc);
    const dec = try quoted_printable_decode(a, enc);
    defer a.free(dec);
    try t.expectEqualStrings("Grüße = Grüße", dec);
}

test "uuencode round-trips" {
    const a = t.allocator;
    const enc = try convert_uuencode(a, "test\ntext text\r\n");
    defer a.free(enc);
    const dec = try convert_uudecode(a, enc);
    defer a.free(dec);
    try t.expectEqualStrings("test\ntext text\r\n", dec);
}
