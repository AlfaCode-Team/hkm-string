//! `number_format` — the one PHP string function that is really a float
//! formatter.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// `number_format($num, $decimals, $decimal_separator, $thousands_separator)`.
///
/// Rounding is HALF UP (away from zero), which is PHP's and not the IEEE
/// default: `number_format(2.5, 0)` is `'3'`, where a half-to-even formatter
/// says `'2'`.
///
/// This DISAGREES with `sprintf('%.Nf')` on purpose, because PHP disagrees with
/// itself there: `sprintf('%.2f', 1.125)` is `'1.12'` (half to even, from
/// `zend_dtoa`) and `number_format(1.125, 2)` is `'1.13'` (half away from zero,
/// from `_php_math_round`). Both are in the parity suite as
/// `sprintf.tie.f2` and `number_format.tie`, so neither can drift into the
/// other.
///
/// Verified against PHP 8.6 for the awkward cases:
///
///   * `number_format(-0.004, 2)` is `'0.00'` — a value that rounds to zero
///     loses its minus sign rather than printing `-0.00`.
///   * A NEGATIVE `decimals` rounds to that power of ten and then prints no
///     decimals at all: `number_format(1234.5678, -2)` is `'1,200'`.
///   * NAN and INF come back as `'nan'` and `'inf'`, ungrouped, because PHP
///     bails out as soon as the first rendered byte is not a digit.
///
/// Pass `""` for `thousands_separator` to group nothing.
pub fn number_format(
    allocator: Allocator,
    num: f64,
    decimals: isize,
    decimal_separator: []const u8,
    thousands_separator: []const u8,
) Allocator.Error![]u8 {
    if (std.math.isNan(num)) return allocator.dupe(u8, "nan");
    if (std.math.isInf(num)) return allocator.dupe(u8, if (num < 0) "-inf" else "inf");

    var value = @abs(num);
    var is_negative = std.math.signbit(num);

    // A negative `decimals` rounds to a power of ten, then formats with none.
    const dec: usize = if (decimals < 0) blk: {
        const scale = std.math.pow(f64, 10, @floatFromInt(-decimals));
        value = @round(value / scale) * scale;
        break :blk 0;
    } else @intCast(decimals);

    // Render the magnitude. Zig's fixed-precision float formatting already
    // rounds half away from zero, which is the rule PHP wants.
    var stack: [512]u8 = undefined;
    var fixed: std.Io.Writer = .fixed(&stack);
    // A f64 needs at most 309 integral digits; 512 covers that plus 17 of
    // precision. Anything greedier falls back to the heap.
    var heap: ?[]u8 = null;
    defer if (heap) |h| allocator.free(h);
    const rendered: []const u8 = blk: {
        if (fixed.print("{d:.[1]}", .{ value, dec })) {
            break :blk fixed.buffered();
        } else |_| {
            // Only an absurd `decimals` overruns 512 bytes; pay for the heap.
            heap = try std.fmt.allocPrint(allocator, "{d:.[1]}", .{ value, dec });
            break :blk heap.?;
        }
    };

    // Split magnitude into integral and fractional halves.
    const point = std.mem.indexOfScalar(u8, rendered, '.');
    const integral = rendered[0 .. point orelse rendered.len];
    const fraction = if (point) |p| rendered[p + 1 ..] else "";

    // A value that rounded away to nothing is not negative any more.
    if (is_negative) {
        var all_zero = true;
        for (rendered) |c| {
            if (c != '0' and c != '.') all_zero = false;
        }
        if (all_zero) is_negative = false;
    }

    const groups = if (thousands_separator.len == 0 or integral.len == 0) 0 else (integral.len - 1) / 3;
    const total = @as(usize, @intFromBool(is_negative)) +
        integral.len + groups * thousands_separator.len +
        (if (dec > 0) decimal_separator.len + dec else 0);

    var out = try allocator.alloc(u8, total);
    errdefer allocator.free(out);
    var at: usize = 0;

    if (is_negative) {
        out[at] = '-';
        at += 1;
    }

    // The first group is whatever is left over above a multiple of three.
    const lead = integral.len - groups * 3;
    @memcpy(out[at..][0..lead], integral[0..lead]);
    at += lead;
    var g: usize = 0;
    while (g < groups) : (g += 1) {
        @memcpy(out[at..][0..thousands_separator.len], thousands_separator);
        at += thousands_separator.len;
        const start = lead + g * 3;
        @memcpy(out[at..][0..3], integral[start..][0..3]);
        at += 3;
    }

    if (dec > 0) {
        @memcpy(out[at..][0..decimal_separator.len], decimal_separator);
        at += decimal_separator.len;
        // The renderer may hand back fewer places than asked for; pad with '0'
        // exactly as php-src does.
        const copy = @min(dec, fraction.len);
        @memcpy(out[at..][0..copy], fraction[0..copy]);
        at += copy;
        @memset(out[at..][0 .. dec - copy], '0');
        at += dec - copy;
    }

    std.debug.assert(at == out.len);
    return out;
}

const t = std.testing;

test "number_format against PHP 8.6" {
    const a = t.allocator;
    const Case = struct { n: f64, d: isize, dp: []const u8, ts: []const u8, want: []const u8 };
    const cases = [_]Case{
        .{ .n = 1234.5678, .d = 2, .dp = ".", .ts = ",", .want = "1,234.57" },
        .{ .n = 1234.5678, .d = 0, .dp = ".", .ts = ",", .want = "1,235" },
        .{ .n = 0.5, .d = 0, .dp = ".", .ts = ",", .want = "1" },
        .{ .n = 1.5, .d = 0, .dp = ".", .ts = ",", .want = "2" },
        .{ .n = 2.5, .d = 0, .dp = ".", .ts = ",", .want = "3" },
        .{ .n = -0.004, .d = 2, .dp = ".", .ts = ",", .want = "0.00" },
        .{ .n = -1234.5678, .d = 2, .dp = ".", .ts = ",", .want = "-1,234.57" },
        .{ .n = 1234567.891, .d = 2, .dp = ",", .ts = " ", .want = "1 234 567,89" },
        .{ .n = 1234.5678, .d = -2, .dp = ".", .ts = ",", .want = "1,200" },
        .{ .n = 0, .d = 2, .dp = ".", .ts = ",", .want = "0.00" },
        .{ .n = -0.0, .d = 2, .dp = ".", .ts = ",", .want = "0.00" },
        .{ .n = 1000, .d = 0, .dp = ".", .ts = "", .want = "1000" },
        .{ .n = 999.95, .d = 1, .dp = ".", .ts = ",", .want = "1,000.0" },
        .{ .n = 1234.5678, .d = 3, .dp = ".", .ts = "'", .want = "1'234.568" },
        .{ .n = 100, .d = 2, .dp = ".", .ts = ",", .want = "100.00" },
        .{ .n = 1e21, .d = 2, .dp = ".", .ts = ",", .want = "1,000,000,000,000,000,000,000.00" },
    };
    for (cases) |c| {
        const got = try number_format(a, c.n, c.d, c.dp, c.ts);
        defer a.free(got);
        try t.expectEqualStrings(c.want, got);
    }

    const nan = try number_format(a, std.math.nan(f64), 2, ".", ",");
    defer a.free(nan);
    try t.expectEqualStrings("nan", nan);

    const inf = try number_format(a, std.math.inf(f64), 2, ".", ",");
    defer a.free(inf);
    try t.expectEqualStrings("inf", inf);
}
