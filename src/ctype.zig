//! The `ctype_*` predicates.
//!
//! Each answers "is EVERY byte in this class?", and an EMPTY STRING IS FALSE —
//! PHP's rule, and the one that trips people up, because `ctype_digit('')` being
//! false is the opposite of what "all characters are digits" means vacuously.
//!
//! ASCII only, like PHP's with the C locale.
//!
//! Note `ctype_digit` is not a number check: it is false for `'-1'`, `'1.5'` and
//! `' 1'`. For "is this a number", parse it.

const std = @import("std");

fn all(s: []const u8, comptime pred: fn (u8) bool) bool {
    if (s.len == 0) return false;
    for (s) |c| {
        if (!pred(c)) return false;
    }
    return true;
}

/// `ctype_alnum($text)` — letters and digits.
pub fn ctype_alnum(s: []const u8) bool {
    return all(s, std.ascii.isAlphanumeric);
}

/// `ctype_alpha($text)` — letters.
pub fn ctype_alpha(s: []const u8) bool {
    return all(s, std.ascii.isAlphabetic);
}

/// `ctype_cntrl($text)` — control characters.
pub fn ctype_cntrl(s: []const u8) bool {
    return all(s, std.ascii.isControl);
}

/// `ctype_digit($text)` — decimal digits ONLY. False for `'-1'` and `'1.5'`.
pub fn ctype_digit(s: []const u8) bool {
    return all(s, std.ascii.isDigit);
}

/// `ctype_graph($text)` — printable, excluding space.
pub fn ctype_graph(s: []const u8) bool {
    return all(s, isGraph);
}

/// `ctype_lower($text)` — lowercase letters.
pub fn ctype_lower(s: []const u8) bool {
    return all(s, std.ascii.isLower);
}

/// `ctype_print($text)` — printable, space included.
pub fn ctype_print(s: []const u8) bool {
    return all(s, isPrint);
}

/// `ctype_punct($text)` — printable, neither alphanumeric nor space.
pub fn ctype_punct(s: []const u8) bool {
    return all(s, isPunct);
}

/// `ctype_space($text)` — space, \t, \n, \v, \f, \r.
pub fn ctype_space(s: []const u8) bool {
    return all(s, isSpace);
}

/// `ctype_upper($text)` — uppercase letters.
pub fn ctype_upper(s: []const u8) bool {
    return all(s, std.ascii.isUpper);
}

/// `ctype_xdigit($text)` — hexadecimal digits, either case.
pub fn ctype_xdigit(s: []const u8) bool {
    return all(s, std.ascii.isHex);
}

fn isGraph(c: u8) bool {
    return c > 0x20 and c < 0x7F;
}

fn isPrint(c: u8) bool {
    return c >= 0x20 and c < 0x7F;
}

fn isPunct(c: u8) bool {
    return isGraph(c) and !std.ascii.isAlphanumeric(c);
}

fn isSpace(c: u8) bool {
    return c == ' ' or (c >= '\t' and c <= '\r');
}

const t = std.testing;

test "every ctype predicate is false for an empty string" {
    try t.expect(!ctype_alnum(""));
    try t.expect(!ctype_alpha(""));
    try t.expect(!ctype_cntrl(""));
    try t.expect(!ctype_digit(""));
    try t.expect(!ctype_graph(""));
    try t.expect(!ctype_lower(""));
    try t.expect(!ctype_print(""));
    try t.expect(!ctype_punct(""));
    try t.expect(!ctype_space(""));
    try t.expect(!ctype_upper(""));
    try t.expect(!ctype_xdigit(""));
}

test "ctype_digit is not a number check" {
    try t.expect(ctype_digit("0123"));
    try t.expect(!ctype_digit("-1"));
    try t.expect(!ctype_digit("1.5"));
    try t.expect(!ctype_digit(" 1"));
}

test "the rest of the classes" {
    try t.expect(ctype_alnum("abc123"));
    try t.expect(!ctype_alnum("abc 123"));
    try t.expect(ctype_alpha("Hello"));
    try t.expect(ctype_cntrl("\n\r\t"));
    try t.expect(ctype_graph("arf12!"));
    try t.expect(!ctype_graph("arf 12"));
    try t.expect(ctype_print("arf 12"));
    try t.expect(!ctype_print("arf\n"));
    try t.expect(ctype_punct("!?-.,"));
    try t.expect(!ctype_punct("!a"));
    try t.expect(ctype_space(" \t\n\r\x0B\x0C"));
    try t.expect(ctype_lower("abc"));
    try t.expect(!ctype_lower("aBc"));
    try t.expect(ctype_upper("ABC"));
    try t.expect(ctype_xdigit("AB10"));
    try t.expect(!ctype_xdigit("AG10"));
}
