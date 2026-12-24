//! The three digests PHP ships in its string extension: `md5`, `sha1`,
//! `crc32`.
//!
//! NOT FOR PASSWORDS AND NOT FOR SIGNATURES. MD5 and SHA-1 are both broken for
//! collision resistance and CRC-32 is a checksum, not a hash. They are here
//! because ported code computes cache keys, ETags and legacy database columns
//! with them. For anything an attacker touches, reach past this file into
//! `std.crypto`.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// `md5($string)` — 32 lowercase hex characters.
pub fn md5(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    return hex(allocator, &md5_raw(s));
}

/// `md5($string, binary: true)` — the 16 raw bytes, by value.
pub fn md5_raw(s: []const u8) [16]u8 {
    var out: [16]u8 = undefined;
    std.crypto.hash.Md5.hash(s, &out, .{});
    return out;
}

/// `sha1($string)` — 40 lowercase hex characters.
pub fn sha1(allocator: Allocator, s: []const u8) Allocator.Error![]u8 {
    return hex(allocator, &sha1_raw(s));
}

/// `sha1($string, binary: true)` — the 20 raw bytes, by value.
pub fn sha1_raw(s: []const u8) [20]u8 {
    var out: [20]u8 = undefined;
    std.crypto.hash.Sha1.hash(s, &out, .{});
    return out;
}

/// `crc32($string)` — the CRC-32 PHP returns, as an integer.
///
/// This is CRC-32/ISO-HDLC, the same polynomial and reflection zlib uses, so it
/// agrees with PHP's `crc32()` byte for byte. PHP prints it with `%u`; it is a
/// `u32` here, which is the same number without the signedness trap.
pub fn crc32(s: []const u8) u32 {
    return std.hash.Crc32.hash(s);
}

fn hex(allocator: Allocator, bytes: []const u8) Allocator.Error![]u8 {
    const digits = "0123456789abcdef";
    const out = try allocator.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0x0F];
    }
    return out;
}

const t = std.testing;

test "digests match PHP" {
    const a = t.allocator;
    const m = try md5(a, "apple");
    defer a.free(m);
    try t.expectEqualStrings("1f3870be274f6c49b3e31a0c6728957f", m);

    const s1 = try sha1(a, "apple");
    defer a.free(s1);
    try t.expectEqualStrings("d0be2dc421be4fcd0172e5afceea3970e2f3d940", s1);

    const empty = try md5(a, "");
    defer a.free(empty);
    try t.expectEqualStrings("d41d8cd98f00b204e9800998ecf8427e", empty);

    try t.expectEqual(@as(u32, 2191738434), crc32("The quick brown fox jumped over the lazy dog."));
    try t.expectEqual(@as(u32, 0), crc32(""));
}
