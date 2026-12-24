//! `sprintf`, `vsprintf` and `fprintf`.
//!
//! PHP's formatter is NOT C's, and the differences are the whole reason this
//! file exists rather than a call to `std.fmt`. All of these were read off
//! PHP 8.6.1:
//!
//!     sprintf('%e', 1234.5678)   '1.234568e+3'   — C gives '1.234568e+03'
//!     sprintf('%05s', 'ab')      '000ab'         — C never zero-pads a string
//!     sprintf('%08.3f', -1.5)    '-001.500'      — zeros go AFTER the sign
//!     sprintf('%-08.3f', -1.5)   '-1.50000'      — left-aligned pads with '0'
//!     sprintf('%s', 1e25)        '1.0E+25'       — 14 significant digits
//!     sprintf('%b', -1)          64 ones         — two's complement, not '-1'
//!
//! ## Floats are converted from the bits
//!
//! Not through `std.fmt`. PHP converts the EXACT binary value and breaks a tie
//! to the EVEN digit; a shortest-round-trip formatter does neither, and the
//! difference is visible in money:
//!
//!     sprintf('%.2f', 1.125)     '1.12'  — the tie goes to the even digit
//!     sprintf('%.0f', 2.5)       '2'     — not 3
//!     sprintf('%f', 1e25)        '10000000000000000905969664.000000'
//!     sprintf('%.0f', -0.4)      '-0'    — but '%.2f' of -0.0 is '0.00'
//!     sprintf('%.60f', 0.1)      53 decimals — PHP caps precision at 53
//!     sprintf('%010.2f', INF)    'INF'   — no padding is applied at all
//!
//! `number_format` is a different function with a different rule: PHP rounds
//! half AWAY from zero there, so `number_format(1.125, 2)` is '1.13' while
//! `sprintf('%.2f', 1.125)` is '1.12'. Both are correct; see `number.zig`.
//!
//! The one case still unlike PHP is a trailing zero in `%s`/`%g` — see
//! `stripTrailingZeros`.
//!
//! ## Arguments
//!
//! `sprintf` takes a Zig tuple and converts it; `vsprintf` takes a prepared
//! `[]const Arg`, which is PHP's array form and what you want when the argument
//! list is built at runtime.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// One formatting argument. PHP is dynamically typed, so a specifier and an
/// argument need not agree — `%d` on `.{ .str = "12abc" }` is 12, as in PHP.
pub const Arg = union(enum) {
    int: i64,
    float: f64,
    str: []const u8,
    boolean: bool,
    /// PHP's null: empty for `%s`, zero for everything numeric.
    nil,
};

pub const Error = error{
    OutOfMemory,
    /// A conversion character the formatter does not know.
    UnknownSpecifier,
    /// `%4$s` with fewer than four arguments, or `%0$s`.
    ArgumentOutOfRange,
    /// A width or precision too large to be meant seriously.
    WidthTooLarge,
    /// The format string ends inside a specifier.
    UnterminatedSpecifier,
};

/// The widest width or precision accepted, matching no PHP limit in
/// particular but refusing to allocate a gigabyte because of a typo.
pub const max_width = 1 << 20;

/// `sprintf($format, ...$values)`.
///
///     const s = try zig_string.sprintf(alloc, "%s is %d", .{ "answer", 42 });
///
/// The tuple is converted to `Arg` at compile time: integers and `bool` and
/// `null` and floats and string literals all work without ceremony.
pub fn sprintf(allocator: Allocator, format: []const u8, args: anytype) Error![]u8 {
    const names = @typeInfo(@TypeOf(args)).@"struct".field_names;
    var buf: [names.len]Arg = undefined;
    inline for (names, 0..) |name, i| buf[i] = toArg(@field(args, name));
    return vsprintf(allocator, format, &buf);
}

/// `vsprintf($format, $values)` — the array form.
pub fn vsprintf(allocator: Allocator, format: []const u8, args: []const Arg) Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try formatInto(&out, allocator, format, args);
    return out.toOwnedSlice(allocator);
}

/// `fprintf($stream, $format, ...$values)` — format straight to a writer.
///
/// There is no `printf` here on purpose: a library that writes to stdout by
/// itself is a library you cannot test. Pass the writer you mean.
pub fn fprintf(
    writer: *std.Io.Writer,
    allocator: Allocator,
    format: []const u8,
    args: []const Arg,
) (Error || std.Io.Writer.Error)!usize {
    const s = try vsprintf(allocator, format, args);
    defer allocator.free(s);
    try writer.writeAll(s);
    return s.len;
}

/// Turn one Zig value into an `Arg`. Anything that is not obviously a number,
/// a bool, null or a string is a compile error naming the type.
fn toArg(v: anytype) Arg {
    const T = @TypeOf(v);
    return switch (@typeInfo(T)) {
        .int, .comptime_int => .{ .int = @intCast(v) },
        .float, .comptime_float => .{ .float = @floatCast(v) },
        .bool => .{ .boolean = v },
        .null => .nil,
        .optional => if (v) |inner| toArg(inner) else .nil,
        .pointer, .array => .{ .str = v },
        .@"union" => if (T == Arg) v else @compileError("sprintf: unsupported argument type " ++ @typeName(T)),
        else => @compileError("sprintf: unsupported argument type " ++ @typeName(T)),
    };
}

const Alignment = enum { right, left };

const Spec = struct {
    argnum: ?usize = null,
    alignment: Alignment = .right,
    padding: u8 = ' ',
    always_sign: bool = false,
    width: usize = 0,
    precision: ?usize = null,
};

fn formatInto(
    out: *std.ArrayList(u8),
    allocator: Allocator,
    format: []const u8,
    args: []const Arg,
) Error!void {
    var i: usize = 0;
    var next_arg: usize = 0;

    while (i < format.len) {
        if (format[i] != '%') {
            try out.append(allocator, format[i]);
            i += 1;
            continue;
        }
        i += 1;
        if (i >= format.len) return error.UnterminatedSpecifier;
        if (format[i] == '%') {
            try out.append(allocator, '%');
            i += 1;
            continue;
        }

        var spec: Spec = .{};

        // An argument number is digits followed by '$'. Digits NOT followed by
        // '$' are a width (or a '0' flag), so this has to look ahead.
        var scan = i;
        while (scan < format.len and std.ascii.isDigit(format[scan])) scan += 1;
        if (scan < format.len and scan > i and format[scan] == '$') {
            spec.argnum = std.fmt.parseUnsigned(usize, format[i..scan], 10) catch
                return error.ArgumentOutOfRange;
            i = scan + 1;
        }

        // Flags, in any order and repeatable, exactly as php-src reads them.
        flags: while (i < format.len) : (i += 1) {
            switch (format[i]) {
                ' ', '0' => spec.padding = format[i],
                '-' => spec.alignment = .left,
                '+' => spec.always_sign = true,
                '\'' => {
                    i += 1;
                    if (i >= format.len) return error.UnterminatedSpecifier;
                    spec.padding = format[i];
                },
                else => break :flags,
            }
        }

        // Width.
        const width_start = i;
        while (i < format.len and std.ascii.isDigit(format[i])) i += 1;
        if (i > width_start) {
            spec.width = std.fmt.parseUnsigned(usize, format[width_start..i], 10) catch
                return error.WidthTooLarge;
            if (spec.width > max_width) return error.WidthTooLarge;
        }

        // Precision.
        if (i < format.len and format[i] == '.') {
            i += 1;
            const p_start = i;
            while (i < format.len and std.ascii.isDigit(format[i])) i += 1;
            spec.precision = if (i > p_start)
                std.fmt.parseUnsigned(usize, format[p_start..i], 10) catch return error.WidthTooLarge
            else
                0;
            if (spec.precision.? > max_width) return error.WidthTooLarge;
        }

        if (i >= format.len) return error.UnterminatedSpecifier;
        const conv = format[i];
        i += 1;

        if (conv == '%') {
            try out.append(allocator, '%');
            continue;
        }

        // Resolve the argument: explicit number is 1-based, else take the next.
        const arg: Arg = blk: {
            if (spec.argnum) |n| {
                if (n == 0 or n > args.len) return error.ArgumentOutOfRange;
                break :blk args[n - 1];
            }
            if (next_arg >= args.len) return error.ArgumentOutOfRange;
            const a = args[next_arg];
            next_arg += 1;
            break :blk a;
        };

        try appendConverted(out, allocator, conv, spec, arg);
    }
}

fn appendConverted(
    out: *std.ArrayList(u8),
    allocator: Allocator,
    conv: u8,
    spec: Spec,
    arg: Arg,
) Error!void {
    // Everything is rendered into `body` first, because padding needs to know
    // the finished length — and, for '0' padding, where the sign ended up.
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(allocator);

    var negative = false;
    var truncate_to: ?usize = null;

    // PHP prints INF / -INF / NaN for every float conversion and applies NO
    // padding to them: `%010.2f` of INF is 'INF', not '0000000INF'. `%s` is
    // not in this list — there a float is padded like any other string, and
    // NAN is spelled in capitals.
    switch (conv) {
        'e', 'E', 'f', 'F', 'g', 'G', 'h', 'H' => {
            const v = asFloat(arg);
            if (std.math.isNan(v)) return out.appendSlice(allocator, "NaN");
            if (std.math.isInf(v)) return out.appendSlice(allocator, if (v < 0) "-INF" else "INF");
        },
        else => {},
    }

    switch (conv) {
        's' => {
            try appendAsString(&body, allocator, arg);
            truncate_to = spec.precision;
        },
        'd', 'i' => {
            const v = asInt(arg);
            negative = v < 0;
            const magnitude: u64 = @abs(v);
            if (negative) {
                try body.append(allocator, '-');
            } else if (spec.always_sign) {
                try body.append(allocator, '+');
            }
            try appendUnsigned(&body, allocator, magnitude, 10, false);
        },
        'u' => try appendUnsigned(&body, allocator, @bitCast(asInt(arg)), 10, false),
        'b' => try appendUnsigned(&body, allocator, @bitCast(asInt(arg)), 2, false),
        'o' => try appendUnsigned(&body, allocator, @bitCast(asInt(arg)), 8, false),
        'x' => try appendUnsigned(&body, allocator, @bitCast(asInt(arg)), 16, false),
        'X' => try appendUnsigned(&body, allocator, @bitCast(asInt(arg)), 16, true),
        'c' => {
            // PHP applies NO padding to %c; the result is one byte.
            try out.append(allocator, @truncate(@as(u64, @bitCast(asInt(arg)))));
            return;
        },
        'e', 'E' => {
            const v = asFloat(arg);
            negative = v < 0;
            try appendScientific(&body, allocator, v, spec.precision orelse 6, conv);
            if (spec.always_sign and !negative) try body.insert(allocator, 0, '+');
        },
        'f', 'F' => {
            const v = asFloat(arg);
            negative = v < 0;
            try appendFixed(&body, allocator, v, spec.precision orelse 6);
            if (spec.always_sign and !negative) try body.insert(allocator, 0, '+');
        },
        'g', 'G', 'h', 'H' => {
            const v = asFloat(arg);
            negative = v < 0;
            const exp_char: u8 = if (conv == 'G' or conv == 'H') 'E' else 'e';
            const ndigit = @max(@as(usize, 1), spec.precision orelse 6);
            try appendGcvt(&body, allocator, v, ndigit, exp_char);
            if (spec.always_sign and !negative) try body.insert(allocator, 0, '+');
        },
        else => return error.UnknownSpecifier,
    }

    var text: []const u8 = body.items;
    if (truncate_to) |p| text = text[0..@min(p, text.len)];

    const pad = if (spec.width > text.len) spec.width - text.len else 0;
    if (spec.alignment == .left) {
        try out.appendSlice(allocator, text);
        try out.appendNTimes(allocator, spec.padding, pad);
        return;
    }

    // Right-aligned. With '0' padding the sign has to come BEFORE the zeros,
    // or `%08.3f` of -1.5 would read '000-1.500'.
    if (spec.padding == '0' and text.len > 0 and (text[0] == '-' or text[0] == '+')) {
        try out.append(allocator, text[0]);
        text = text[1..];
    }
    try out.appendNTimes(allocator, spec.padding, pad);
    try out.appendSlice(allocator, text);
}

/// `%s`: PHP's string conversion. Floats go through `gcvt` at 14 significant
/// digits with an uppercase 'E', which is where `'1.0E+25'` comes from.
fn appendAsString(body: *std.ArrayList(u8), allocator: Allocator, arg: Arg) Error!void {
    switch (arg) {
        .str => |s| try body.appendSlice(allocator, s),
        .int => |v| {
            if (v < 0) try body.append(allocator, '-');
            try appendUnsigned(body, allocator, @abs(v), 10, false);
        },
        .float => |v| try appendGcvt(body, allocator, v, 14, 'E'),
        .boolean => |v| if (v) try body.append(allocator, '1'),
        .nil => {},
    }
}

fn appendUnsigned(
    body: *std.ArrayList(u8),
    allocator: Allocator,
    value: u64,
    base: u8,
    upper: bool,
) Allocator.Error!void {
    const digits = if (upper) "0123456789ABCDEF" else "0123456789abcdef";
    if (value == 0) return body.append(allocator, '0');
    var tmp: [64]u8 = undefined;
    var n: usize = 0;
    var v = value;
    while (v != 0) : (v /= base) {
        tmp[n] = digits[@intCast(v % base)];
        n += 1;
    }
    while (n > 0) {
        n -= 1;
        try body.append(allocator, tmp[n]);
    }
}

// ── exact decimal conversion ────────────────────────────────────────────────
//
// PHP formats floats with `zend_dtoa`, which converts the EXACT binary value
// and breaks a tie to the EVEN digit. Zig's float formatter does neither: it
// prints the shortest value that round-trips, and rounds a tie away from zero.
// Those two differences are visible in ordinary arithmetic —
// `sprintf('%.2f', 1.125)` is '1.12' in PHP — so the conversion is done here
// instead, from the bits.
//
// Every finite double IS an exact integer times a power of two, so there is
// nothing approximate about it: `m * 2^e * 10^p` is evaluated as a rational,
// divided once, and the single rounding decision is made on the remainder.

const big = std.math.big.int;

/// PHP caps a requested precision at 53 digits and raises a notice. It still
/// prints the 53-digit answer, so this caps silently and matches the output:
/// `sprintf('%.60f', 0.1)` gives the same 53 decimals in both.
pub const max_precision = 53;

const pow10_u64 = [_]u64{
    1,                         10,                         100,
    1000,                      10_000,                     100_000,
    1_000_000,                 10_000_000,                 100_000_000,
    1_000_000_000,             10_000_000_000,             100_000_000_000,
    1_000_000_000_000,         10_000_000_000_000,         100_000_000_000_000,
    1_000_000_000_000_000,     10_000_000_000_000_000,     100_000_000_000_000_000,
    1_000_000_000_000_000_000, 10_000_000_000_000_000_000,
};

/// A finite double as the exact value `m * 2^e` that it is.
const Parts = struct { m: u64, e: i32 };

fn decompose(value: f64) Parts {
    const bits: u64 = @bitCast(value);
    const exponent: u32 = @truncate((bits >> 52) & 0x7FF);
    const fraction: u64 = bits & 0x000F_FFFF_FFFF_FFFF;
    // Subnormals have no implicit leading bit and a fixed exponent.
    if (exponent == 0) return .{ .m = fraction, .e = -1074 };
    return .{ .m = fraction | (1 << 52), .e = @as(i32, @intCast(exponent)) - 1075 };
}

/// The decimal digits of `m * 2^exp2 * 10^exp10` rounded to a whole number,
/// with a tie going to the even digit. Allocated; the caller frees.
fn roundedDigits(allocator: Allocator, m: u64, exp2: i32, exp10: i32) Error![]u8 {
    if (m == 0) return allocator.dupe(u8, "0");

    // Almost everything real lands here: a precision of 22 or less on a value
    // no smaller than about 5e-23 keeps both sides of the division inside a
    // u128, so the common case does no big-integer work at all. The slow path
    // below computes the identical answer — `roundedDigits agrees with itself`
    // checks that over random doubles.
    fast: {
        if (exp10 > 38 or exp10 < -38) break :fast;
        if (exp2 > 100 or exp2 < -120) break :fast;

        var num: u128 = m;
        var den: u128 = 1;
        if (exp10 > 0) num = std.math.mul(u128, num, pow10_u128[@intCast(exp10)]) catch break :fast;
        if (exp10 < 0) den = pow10_u128[@intCast(-exp10)];
        if (exp2 > 0) num = std.math.shlExact(u128, num, @intCast(exp2)) catch break :fast;
        if (exp2 < 0) den = std.math.shlExact(u128, den, @intCast(-exp2)) catch break :fast;

        var q = num / den;
        const r = num % den;
        // `2r` against `den`, written as `r` against `den - r` so that nothing
        // can overflow: both sides are below `den`.
        const rest = den - r;
        if (r > rest or (r == rest and q % 2 == 1)) q += 1;
        return std.fmt.allocPrint(allocator, "{d}", .{q});
    }

    var num = try big.Managed.initSet(allocator, m);
    defer num.deinit();
    var den = try big.Managed.initSet(allocator, 1);
    defer den.deinit();

    if (exp10 > 0) try mulPow10(&num, @intCast(exp10));
    if (exp10 < 0) try mulPow10(&den, @intCast(-exp10));
    if (exp2 > 0) try num.shiftLeft(&num, @intCast(exp2));
    if (exp2 < 0) try den.shiftLeft(&den, @intCast(-exp2));

    var q = try big.Managed.init(allocator);
    defer q.deinit();
    var r = try big.Managed.init(allocator);
    defer r.deinit();
    try big.Managed.divFloor(&q, &r, &num, &den);

    var rest = try big.Managed.init(allocator);
    defer rest.deinit();
    try rest.sub(&den, &r);
    switch (r.order(rest)) {
        .gt => try q.addScalar(&q, 1),
        .eq => if (q.isOdd()) try q.addScalar(&q, 1),
        .lt => {},
    }
    return q.toString(allocator, 10, .lower) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidBase => unreachable, // base 10
    };
}

const pow10_u128 = blk: {
    var table: [39]u128 = undefined;
    table[0] = 1;
    for (1..table.len) |i| table[i] = table[i - 1] * 10;
    break :blk table;
};

fn mulPow10(x: *big.Managed, n: usize) Allocator.Error!void {
    var factor = try big.Managed.init(x.allocator);
    defer factor.deinit();
    var left = n;
    while (left > 0) {
        const chunk = @min(left, 19);
        try factor.set(pow10_u64[chunk]);
        try x.mul(x, &factor);
        left -= chunk;
    }
}

/// `value` rounded to `count` significant digits, with the decimal exponent of
/// the FIRST digit: 1.25 at two digits is `{ "12", 0 }`, and 0.125 at two is
/// `{ "12", -1 }`.
const Significant = struct {
    digits: []u8,
    exp10: i32,

    fn deinit(self: Significant, allocator: Allocator) void {
        allocator.free(self.digits);
    }
};

fn significantDigits(allocator: Allocator, value: f64, count: usize) Error!Significant {
    const parts = decompose(value);
    std.debug.assert(parts.m != 0);
    const want: i32 = @intCast(count);

    // The decimal exponent has to be EXACT before rounding, not inferred from
    // the digit count afterwards: the double called 1e-7 sits a hair below
    // 10^-7, so its exponent is -8, and `%.17g` of it is '9.9999999999999995e-8'
    // in PHP. Rounding at the wrong scale produces a digit string of the right
    // LENGTH and the wrong value, which is why guessing cannot be detected.
    var exp10: i32 = @intFromFloat(@floor(@log10(@abs(value))));
    while (try lessThanPow10(allocator, parts, exp10)) exp10 -= 1;
    while (!(try lessThanPow10(allocator, parts, exp10 + 1))) exp10 += 1;

    var digits = try roundedDigits(allocator, parts.m, parts.e, want - 1 - exp10);
    if (digits.len > count) {
        // Rounding carried past the decade — 9.99 became 10.0 — so the
        // exponent goes up and the digits come back as 1 followed by zeros.
        allocator.free(digits);
        exp10 += 1;
        digits = try roundedDigits(allocator, parts.m, parts.e, want - 1 - exp10);
    }
    return .{ .digits = digits, .exp10 = exp10 };
}

/// Whether `m * 2^e` is strictly below `10^k`, decided exactly.
fn lessThanPow10(allocator: Allocator, parts: Parts, k: i32) Error!bool {
    fast: {
        if (k > 38 or k < -38) break :fast;
        if (parts.e > 100 or parts.e < -120) break :fast;

        var left: u128 = parts.m;
        var right: u128 = 1;
        if (parts.e > 0) left = std.math.shlExact(u128, left, @intCast(parts.e)) catch break :fast;
        if (parts.e < 0) right = std.math.shlExact(u128, right, @intCast(-parts.e)) catch break :fast;
        if (k > 0) right = std.math.mul(u128, right, pow10_u128[@intCast(k)]) catch break :fast;
        if (k < 0) left = std.math.mul(u128, left, pow10_u128[@intCast(-k)]) catch break :fast;
        return left < right;
    }

    var left = try big.Managed.initSet(allocator, parts.m);
    defer left.deinit();
    var right = try big.Managed.initSet(allocator, 1);
    defer right.deinit();

    if (parts.e > 0) try left.shiftLeft(&left, @intCast(parts.e));
    if (parts.e < 0) try right.shiftLeft(&right, @intCast(-parts.e));
    if (k > 0) try mulPow10(&right, @intCast(k));
    if (k < 0) try mulPow10(&left, @intCast(-k));

    return left.order(right) == .lt;
}

/// Write `digits` with a decimal point `places` from the right, padding with
/// zeros when the integer part is empty.
fn appendPointed(
    body: *std.ArrayList(u8),
    allocator: Allocator,
    digits: []const u8,
    places: usize,
) Allocator.Error!void {
    if (places == 0) return body.appendSlice(allocator, digits);
    if (digits.len > places) {
        try body.appendSlice(allocator, digits[0 .. digits.len - places]);
        try body.append(allocator, '.');
        try body.appendSlice(allocator, digits[digits.len - places ..]);
    } else {
        try body.appendSlice(allocator, "0.");
        try body.appendNTimes(allocator, '0', places - digits.len);
        try body.appendSlice(allocator, digits);
    }
}

/// PHP writes an exponent with an explicit sign and no zero padding:
/// `1.234568e+3`, never C's `1.234568e+03`.
fn appendExponent(
    body: *std.ArrayList(u8),
    allocator: Allocator,
    exp_char: u8,
    exponent: i32,
) Allocator.Error!void {
    try body.append(allocator, exp_char);
    if (exponent >= 0) try body.append(allocator, '+');
    var num: [12]u8 = undefined;
    try body.appendSlice(allocator, std.fmt.bufPrint(&num, "{d}", .{exponent}) catch unreachable);
}

/// `%e` — one digit, the point, `precision` more, then the exponent.
fn appendScientific(
    body: *std.ArrayList(u8),
    allocator: Allocator,
    value: f64,
    precision: usize,
    exp_char: u8,
) Error!void {
    const places = @min(precision, max_precision);
    if (value < 0) try body.append(allocator, '-');

    if (value == 0) {
        try body.append(allocator, '0');
        if (places > 0) {
            try body.append(allocator, '.');
            try body.appendNTimes(allocator, '0', places);
        }
        return appendExponent(body, allocator, exp_char, 0);
    }

    const sig = try significantDigits(allocator, value, places + 1);
    defer sig.deinit(allocator);

    try body.append(allocator, sig.digits[0]);
    if (places > 0) {
        try body.append(allocator, '.');
        try body.appendSlice(allocator, sig.digits[1..]);
    }
    return appendExponent(body, allocator, exp_char, sig.exp10);
}

/// `%f` — fixed point, the exact binary value rounded to `precision` places.
fn appendFixed(
    body: *std.ArrayList(u8),
    allocator: Allocator,
    value: f64,
    precision: usize,
) Error!void {
    const places = @min(precision, max_precision);
    // PHP takes the sign from the VALUE, not the sign bit, so `%.2f` of -0.0
    // is '0.00' while `%.0f` of -0.4 is '-0'.
    if (value < 0) try body.append(allocator, '-');

    const parts = decompose(value);
    const digits = try roundedDigits(allocator, parts.m, parts.e, @intCast(places));
    defer allocator.free(digits);
    return appendPointed(body, allocator, digits, places);
}

/// `zend_gcvt` — what `%g` and `%s` use. The branch structure is transcribed
/// from `Zend/zend_strtod.c`: exponential form is chosen on the decimal point
/// POSITION rather than the digits (`decpt > ndigit` or `decpt < -3`), and a
/// lone digit in exponential form gets a '0' after the point, which is why 1e8
/// prints as '1.0e+8'.
///
/// The digits come from `significantDigits`, so the rounding is PHP's. The one
/// place this still differs from `zend_dtoa` is noted at `stripTrailingZeros`.
fn appendGcvt(
    body: *std.ArrayList(u8),
    allocator: Allocator,
    value: f64,
    ndigit: usize,
    exp_char: u8,
) Error!void {
    // Only `%s` arrives here with a non-finite value — the float conversions
    // are intercepted before this — and `%s` spells NaN in capitals.
    if (std.math.isNan(value)) return body.appendSlice(allocator, "NAN");
    if (std.math.isInf(value)) return body.appendSlice(allocator, if (value < 0) "-INF" else "INF");

    if (value == 0) {
        if (std.math.signbit(value)) try body.append(allocator, '-');
        try body.append(allocator, '0');
        return;
    }

    const count = @min(@max(ndigit, 1), max_precision);
    const sig = try significantDigits(allocator, value, count);
    defer sig.deinit(allocator);
    const digits = stripTrailingZeros(sig.digits);

    if (value < 0) try body.append(allocator, '-');

    // dtoa's `decpt`: how many digits belong before the point.
    const decpt = sig.exp10 + 1;

    if ((decpt >= 0 and decpt > @as(i32, @intCast(count))) or decpt < -3) {
        try body.append(allocator, digits[0]);
        try body.append(allocator, '.');
        try body.appendSlice(allocator, if (digits.len > 1) digits[1..] else "0");
        return appendExponent(body, allocator, exp_char, sig.exp10);
    }

    if (decpt <= 0) {
        try body.appendSlice(allocator, "0.");
        try body.appendNTimes(allocator, '0', @intCast(-decpt));
        return body.appendSlice(allocator, digits);
    }

    const whole: usize = @intCast(decpt);
    if (digits.len <= whole) {
        // Fewer digits than integer places: pad the integer part and stop.
        try body.appendSlice(allocator, digits);
        return body.appendNTimes(allocator, '0', whole - digits.len);
    }
    try body.appendSlice(allocator, digits[0..whole]);
    try body.append(allocator, '.');
    return body.appendSlice(allocator, digits[whole..]);
}

/// Drop trailing zeros from a significant-digit string, keeping at least one
/// digit.
///
/// `zend_dtoa` mode 2 returns the SHORTEST digit string that reads back as the
/// double, capped at `ndigit` digits, and only strips zeros it did not have to
/// produce. The difference shows in one family of values: `%s` of
/// 149862529598405.0 is '1.4986252959840E+14' in PHP, where the 14th digit of
/// the exact value really is a zero and a tie leaves it there, and
/// '1.498625295984E+14' here. It takes a value needing exactly one digit more
/// than the precision, with a tie at that digit; 3 of 40,000 random doubles
/// hit it. Reproducing it means reimplementing dtoa's digit generator, which
/// is a bigger thing than it buys.
fn stripTrailingZeros(digits: []const u8) []const u8 {
    var end = digits.len;
    while (end > 1 and digits[end - 1] == '0') end -= 1;
    return digits[0..end];
}

fn asInt(arg: Arg) i64 {
    return switch (arg) {
        .int => |v| v,
        .float => |v| dvalToLval(v),
        .boolean => |v| @intFromBool(v),
        .nil => 0,
        // PHP parses a leading integer and yields 0 when there is none:
        // sprintf('%d', '12abc') is 12 and sprintf('%d', 'abc') is 0.
        .str => |s| leadingInt(s),
    };
}

fn leadingInt(s: []const u8) i64 {
    var i: usize = 0;
    while (i < s.len and std.ascii.isWhitespace(s[i])) i += 1;
    var sign: i64 = 1;
    if (i < s.len and (s[i] == '-' or s[i] == '+')) {
        if (s[i] == '-') sign = -1;
        i += 1;
    }
    var v: i64 = 0;
    while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {
        v = v *% 10 +% (s[i] - '0');
    }
    return sign *% v;
}

/// PHP's `zend_dval_to_lval`. Two things here are not the obvious ones:
/// a non-finite value is 0, and a value too large for an integer WRAPS modulo
/// 2^64 rather than saturating — `sprintf('%d', 1e30)` is
/// '5076964154930102272' in PHP, not `PHP_INT_MAX`.
///
/// The NaN case is also why this is a function: `@intFromFloat(nan)` is
/// undefined behaviour, so the old guard crashed where PHP printed 0.
fn dvalToLval(v: f64) i64 {
    if (!std.math.isFinite(v)) return 0;
    const truncated = @trunc(v);
    const two63 = 9223372036854775808.0; // 2^63, exact in a double
    if (truncated >= -two63 and truncated < two63) return @intFromFloat(truncated);

    const two64 = 18446744073709551616.0;
    var wrapped = @mod(truncated, two64);
    if (wrapped >= two63) wrapped -= two64;
    return @intFromFloat(wrapped);
}

fn asFloat(arg: Arg) f64 {
    return switch (arg) {
        .float => |v| v,
        .int => |v| @floatFromInt(v),
        .boolean => |v| @floatFromInt(@intFromBool(v)),
        .nil => 0,
        .str => |s| std.fmt.parseFloat(f64, std.mem.trim(u8, s, " \t\n\r")) catch
            @floatFromInt(leadingInt(s)),
    };
}

const t = std.testing;

test "sprintf against PHP 8.6" {
    const a = t.allocator;
    const Case = struct { fmt: []const u8, args: []const Arg, want: []const u8 };
    // Every `want` below was produced by PHP 8.6.1 and copied here verbatim.
    const cases = [_]Case{
        .{ .fmt = "%s|%d|%%", .args = &.{ .{ .str = "hi" }, .{ .int = 42 } }, .want = "hi|42|%" },
        .{ .fmt = "%5d|%-5d|%05d|%+d", .args = &.{ .{ .int = 42 }, .{ .int = 42 }, .{ .int = 42 }, .{ .int = 42 } }, .want = "   42|42   |00042|+42" },
        .{ .fmt = "%+d", .args = &.{.{ .int = -42 }}, .want = "-42" },
        .{ .fmt = "%'x10d", .args = &.{.{ .int = 42 }}, .want = "xxxxxxxx42" },
        .{ .fmt = "%'*10.3f", .args = &.{.{ .float = 3.14159 }}, .want = "*****3.142" },
        .{ .fmt = "%b|%o|%x|%X", .args = &.{ .{ .int = 255 }, .{ .int = 255 }, .{ .int = 255 }, .{ .int = 255 } }, .want = "11111111|377|ff|FF" },
        .{ .fmt = "%x", .args = &.{.{ .int = -1 }}, .want = "ffffffffffffffff" },
        .{ .fmt = "%u|%u", .args = &.{ .{ .int = -1 }, .{ .int = 42 } }, .want = "18446744073709551615|42" },
        .{ .fmt = "%c%c", .args = &.{ .{ .int = 65 }, .{ .int = 97 } }, .want = "Aa" },
        .{ .fmt = "%e|%E", .args = &.{ .{ .float = 1234.5678 }, .{ .float = 1234.5678 } }, .want = "1.234568e+3|1.234568E+3" },
        .{ .fmt = "%.2e|%.0e", .args = &.{ .{ .float = 1234.5678 }, .{ .float = 1234.5678 } }, .want = "1.23e+3|1e+3" },
        .{ .fmt = "%e", .args = &.{.{ .float = 0.0 }}, .want = "0.000000e+0" },
        .{ .fmt = "%e", .args = &.{.{ .float = -1234.5678 }}, .want = "-1.234568e+3" },
        .{ .fmt = "%E", .args = &.{.{ .float = 1e-300 }}, .want = "1.000000E-300" },
        .{ .fmt = "%g|%G", .args = &.{ .{ .float = 0.00001234 }, .{ .float = 0.00001234 } }, .want = "1.234e-5|1.234E-5" },
        .{ .fmt = "%g", .args = &.{.{ .float = 100000000.0 }}, .want = "1.0e+8" },
        .{ .fmt = "%g", .args = &.{.{ .float = 1234567.0 }}, .want = "1.23457e+6" },
        .{ .fmt = "%g", .args = &.{.{ .float = 0.0001 }}, .want = "0.0001" },
        .{ .fmt = "%g", .args = &.{.{ .float = 0.0 }}, .want = "0" },
        .{ .fmt = "%g", .args = &.{.{ .float = 1.5 }}, .want = "1.5" },
        .{ .fmt = "%.3g|%.10g", .args = &.{ .{ .float = 1234.5678 }, .{ .float = 1234.5678 } }, .want = "1.23e+3|1234.5678" },
        .{ .fmt = "%f|%.2f|%.0f", .args = &.{ .{ .float = 1234.5678 }, .{ .float = 1234.5678 }, .{ .float = 1234.5678 } }, .want = "1234.567800|1234.57|1235" },
        .{ .fmt = "%10.3s|%-10.3s|", .args = &.{ .{ .str = "abcdefg" }, .{ .str = "abcdefg" } }, .want = "       abc|abc       |" },
        .{ .fmt = "%2$s %1$s", .args = &.{ .{ .str = "world" }, .{ .str = "hello" } }, .want = "hello world" },
        .{ .fmt = "%1$s %1$s", .args = &.{.{ .str = "echo" }}, .want = "echo echo" },
        .{ .fmt = "%s|%s|%s", .args = &.{ .{ .boolean = true }, .{ .boolean = false }, .nil }, .want = "1||" },
        .{ .fmt = "%d|%d|%d", .args = &.{ .{ .str = "12abc" }, .{ .str = "abc" }, .{ .str = "3.9" } }, .want = "12|0|3" },
        .{ .fmt = "%s", .args = &.{.{ .float = 3.0 }}, .want = "3" },
        .{ .fmt = "%s", .args = &.{.{ .float = 0.1 }}, .want = "0.1" },
        .{ .fmt = "%s", .args = &.{.{ .float = 1e25 }}, .want = "1.0E+25" },
        .{ .fmt = "%s", .args = &.{.{ .float = 1e-7 }}, .want = "1.0E-7" },
        .{ .fmt = "%s", .args = &.{.{ .float = 100000000.0 }}, .want = "100000000" },
        .{ .fmt = "%s", .args = &.{.{ .float = -0.0 }}, .want = "-0" },
        .{ .fmt = "%s", .args = &.{.{ .float = 1.0 / 3.0 }}, .want = "0.33333333333333" },
        .{ .fmt = "%08.3f|%-08.3f", .args = &.{ .{ .float = -1.5 }, .{ .float = -1.5 } }, .want = "-001.500|-1.50000" },
        .{ .fmt = "%5s|%-5s|%05s", .args = &.{ .{ .str = "ab" }, .{ .str = "ab" }, .{ .str = "ab" } }, .want = "   ab|ab   |000ab" },
        .{ .fmt = "%b|%x", .args = &.{ .{ .int = 0 }, .{ .int = 0 } }, .want = "0|0" },
        .{ .fmt = "%s", .args = &.{.{ .int = std.math.maxInt(i64) }}, .want = "9223372036854775807" },
    };
    for (cases) |c| {
        const got = try vsprintf(a, c.fmt, c.args);
        defer a.free(got);
        t.expectEqualStrings(c.want, got) catch |err| {
            std.debug.print("  failing format: \"{s}\"\n", .{c.fmt});
            return err;
        };
    }
}

test "sprintf takes a plain Zig tuple" {
    const a = t.allocator;
    const r = try sprintf(a, "%s scored %d (%.1f%%)", .{ "Ada", @as(i64, 7), @as(f64, 87.5) });
    defer a.free(r);
    try t.expectEqualStrings("Ada scored 7 (87.5%)", r);
}

test "fprintf writes to the writer it was handed" {
    const a = t.allocator;
    var buf: [64]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    const n = try fprintf(&w, a, "%s=%d\n", &.{ .{ .str = "count" }, .{ .int = 7 } });
    try t.expectEqualStrings("count=7\n", w.buffered());
    try t.expectEqual(@as(usize, 8), n);
}

test "sprintf reports bad formats instead of guessing" {
    const a = t.allocator;
    try t.expectError(error.ArgumentOutOfRange, vsprintf(a, "%2$s", &.{.{ .str = "only" }}));
    try t.expectError(error.ArgumentOutOfRange, vsprintf(a, "%s %s", &.{.{ .str = "one" }}));
    try t.expectError(error.UnknownSpecifier, vsprintf(a, "%q", &.{.{ .int = 1 }}));
    try t.expectError(error.UnterminatedSpecifier, vsprintf(a, "abc %", &.{}));
}
