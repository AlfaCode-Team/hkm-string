//! `String` — an owning, growable string, with the whole PHP surface as
//! methods.
//!
//! ```zig
//! var s = try hkm_string.String.from(allocator, "  Hello, World  ");
//! defer s.deinit();
//!
//! s.trim(hkm_string.TRIM_DEFAULT);             // no allocation, cannot fail
//! s.strtoupper();                       // no allocation, cannot fail
//! try s.str_replace("WORLD", "ZIG");
//! try s.append("!");
//!
//! std.debug.print("{f} ({d} bytes)\n", .{ s, s.len() });
//! ```
//!
//! # Why this exists
//!
//! `[]const u8` is a *borrowed view*: it says nothing about who allocated the
//! bytes or who frees them, so every function that produces a string has to
//! take an allocator and every caller has to remember a `defer`. That is the
//! right trade for a library of pure functions, and the free functions in this
//! package keep it. It is the wrong trade for a value you are going to build
//! up, hand around and change.
//!
//! A `String` carries its allocator and owns its bytes, so:
//!
//!   * one `defer s.deinit()` covers every operation that follows it, however
//!     many of them there are;
//!   * a chain of transformations allocates once per step instead of once per
//!     step *plus* a `defer` per step;
//!   * the operations that need no new bytes at all — `trim`, `substr`,
//!     `strtoupper`, `strrev`, `str_rot13`, `truncate` — are performed in the
//!     buffer it already has, and are infallible. The free functions cannot do
//!     that: they have no buffer to write into.
//!
//! # The rules
//!
//! **1. A method PHP returns a *string* from changes this String in place.**
//! `s.strtoupper()` upper-cases `s`; it does not hand back a new string. To
//! keep the original, `clone()` it first. This is the single rule that makes
//! the method set predictable, and it is why a pipeline reads top to bottom
//! with no temporaries.
//!
//! **2. A method PHP returns a *number, boolean, position or order* from
//! returns it,** and leaves the string alone: `s.strlen()`, `s.strpos("x")`,
//! `s.ctype_digit()`, `s.strcmp(other)`. The digests are in this group and
//! return fixed-size arrays by value — `s.md5()` is `[32]u8`, `s.crc32()` is
//! `u32` — so they neither allocate nor overwrite `s`.
//!
//! **3. A failing method changes nothing.** Every allocating method builds the
//! new bytes first and only then releases the old ones, so a method that
//! returns `error.OutOfMemory` — or `error.OddLength`, or `error.EmptyNeedle`
//! — leaves the String exactly as it was. There is no half-transformed state
//! to recover from.
//!
//! **4. Anything string-shaped is accepted as an argument.** Methods take
//! `anytype` for their byte arguments and run it through `bytesOf`, so a
//! literal, a `[]const u8`, a `[]u8` and another `String` are all the same
//! thing to a call site: `try s.str_replace(old, new)` compiles whether `old`
//! is `"a"` or another String. Anything that is not bytes is a compile error
//! naming the type you passed.
//!
//! **5. Views borrow, and borrowing ends at the next mutation.** `slice()`,
//! and the methods that answer with a piece of the subject — `strstr`,
//! `strpbrk`, `explode`, `str_split` — return memory owned by the String. Any
//! method that changes it can reallocate, and every such view is then dangling.
//! Treat a view as valid until the next mutating call, the same way you treat
//! `ArrayList.items`.
//!
//! # Going back to `[]const u8`
//!
//! `slice()` borrows the bytes for as long as the String lives and you free
//! nothing. `toOwnedSlice()` hands the allocation over and empties the String,
//! which is how a String becomes the return value of a function whose caller
//! wants plain bytes. `cStr()` adds a NUL past the end and keeps ownership,
//! for passing to C.
//!
//! The free functions in this package still take `[]const u8` and are not
//! going to change: pass them `s.slice()`.

const std = @import("std");
const Allocator = std.mem.Allocator;

const case_mod = @import("case.zig");
const common = @import("common.zig");
const compare_mod = @import("compare.zig");
const ctype_mod = @import("ctype.zig");
const encode_mod = @import("encode.zig");
const escape_mod = @import("escape.zig");
const explode_mod = @import("explode.zig");
const hash_mod = @import("hash.zig");
const mb_mod = @import("mb.zig");
const number_mod = @import("number.zig");
const pad_mod = @import("pad.zig");
const replace_mod = @import("replace.zig");
const search_mod = @import("search.zig");
const sprintf_mod = @import("sprintf.zig");
const substr_mod = @import("substr.zig");
const trim_mod = @import("trim.zig");
const utf8 = @import("utf8.zig");
const wrap_mod = @import("wrap.zig");

const String = @This();

/// The live bytes. `bytes.len` IS the length of the string; the allocation
/// behind it may be longer, which is what `capacity` records. Read it freely;
/// write through `sliceMut()` if you mean to, and remember that any method
/// that grows the string may move it.
bytes: []u8 = &.{},

/// How many bytes the allocation holds. Never less than `bytes.len`.
capacity: usize = 0,

/// The allocator every method here allocates and frees with. A String may not
/// outlive it, and `clone()` uses the same one — `cloneIn()` is how a String
/// moves to a different allocator.
allocator: Allocator,

pub const PadType = common.PadType;
pub const Quotes = common.Quotes;
pub const CaseMode = mb_mod.CaseMode;
pub const Order = std.math.Order;
pub const Word = wrap_mod.Word;
pub const CsvRow = explode_mod.CsvRow;
pub const Arg = sprintf_mod.Arg;

// ── accepting anything string-shaped ────────────────────────────────────────

/// The bytes of any string-shaped value: a literal, a slice of `u8`, or another
/// `String` (by value or by pointer). Anything else is a compile error that
/// names the type.
///
/// This is what lets `s.str_replace(a, b)` take literals and Strings
/// interchangeably. It is `inline` and resolves at compile time, so it costs
/// nothing at runtime.
pub inline fn bytesOf(value: anytype) []const u8 {
    const T = @TypeOf(value);
    if (T == String) return value.bytes;
    if (T == *String or T == *const String) return value.bytes;

    switch (@typeInfo(T)) {
        .pointer => |p| switch (p.size) {
            .slice => if (p.child == u8) return value,
            .one => {
                const child = @typeInfo(p.child);
                if (child == .array and child.array.child == u8) return value;
            },
            else => {},
        },
        .array => |arr| if (arr.child == u8) return &value,
        else => {},
    }

    @compileError("expected bytes — a string literal, a []const u8, or a String — but got " ++ @typeName(T));
}

/// Several string-shaped values at once, for the `_many` methods. Returns a
/// comptime-sized array, so the result must be bound to a `const` and then
/// sliced: `const parts = String.bytesOfEach(.{ a, b });`
pub inline fn bytesOfEach(values: anytype) [@typeInfo(@TypeOf(values)).@"struct".field_names.len][]const u8 {
    const names = @typeInfo(@TypeOf(values)).@"struct".field_names;
    var out: [names.len][]const u8 = undefined;
    inline for (names, 0..) |name, i| out[i] = bytesOf(@field(values, name));
    return out;
}

// ── lifecycle ───────────────────────────────────────────────────────────────

/// An empty String. Allocates nothing — a String that is never written to
/// never touches the allocator, so this is cheap enough to use as a field
/// default or a loop-local.
pub fn init(allocator: Allocator) String {
    return .{ .allocator = allocator };
}

/// An empty String with room for `capacity` bytes already reserved.
pub fn initCapacity(allocator: Allocator, capacity: usize) Allocator.Error!String {
    var self = init(allocator);
    errdefer self.deinit();
    try self.ensureTotalCapacity(capacity);
    return self;
}

/// A String holding a COPY of `value`. The source is not referenced
/// afterwards, so a literal, a stack buffer or a slice you are about to free
/// are all fine.
pub fn from(allocator: Allocator, value: anytype) Allocator.Error!String {
    const src = bytesOf(value);
    const buf = try allocator.alloc(u8, src.len);
    @memcpy(buf, src);
    return .{ .bytes = buf, .capacity = buf.len, .allocator = allocator };
}

/// A String that ADOPTS an existing allocation, with no copy. `owned` must
/// have come from `allocator`, and must not be freed by anyone else: this
/// String frees it in `deinit`.
///
/// This is the seam for everything that already returns owned bytes — any free
/// function in this package, `ArrayList.toOwnedSlice`, a read from a file.
pub fn adopt(allocator: Allocator, owned: []u8) String {
    return .{ .bytes = owned, .capacity = owned.len, .allocator = allocator };
}

/// A String holding a copy of a NUL-terminated C string, not including the NUL.
pub fn fromCStr(allocator: Allocator, c_string: [*:0]const u8) Allocator.Error!String {
    return from(allocator, std.mem.span(c_string));
}

/// A String built with Zig's own format language — the one `std.debug.print`
/// uses, checked at compile time.
///
///     var s = try String.fromFmt(a, "{s}:{d}", .{ host, port });
pub fn fromFmt(allocator: Allocator, comptime fmt: []const u8, args: anytype) Allocator.Error!String {
    const buf = try std.fmt.allocPrint(allocator, fmt, args);
    return adopt(allocator, buf);
}

/// A String built with PHP's `sprintf` grammar — `%05.2f`, `%'x10s`, `%2$s`,
/// checked at runtime.
pub fn fromSprintf(allocator: Allocator, format_string: []const u8, args: anytype) sprintf_mod.Error!String {
    const buf = try sprintf_mod.sprintf(allocator, format_string, args);
    return adopt(allocator, buf);
}

/// A String of `value` repeated `times` times.
pub fn fromRepeat(allocator: Allocator, value: anytype, times: usize) Allocator.Error!String {
    const buf = try pad_mod.str_repeat(allocator, bytesOf(value), times);
    return adopt(allocator, buf);
}

/// `implode($separator, $pieces)` as a constructor: the pieces joined into a
/// new String. Each piece may be any string-shaped value.
pub fn implode(allocator: Allocator, separator: anytype, pieces: []const []const u8) Allocator.Error!String {
    const buf = try explode_mod.implode(allocator, bytesOf(separator), pieces);
    return adopt(allocator, buf);
}

/// `join` — PHP's alias for `implode`, and the same function here.
pub const join = implode;

/// `number_format($num, $decimals, $decimal_separator, $thousands_separator)`
/// as a constructor.
pub fn number_format(
    allocator: Allocator,
    num: f64,
    decimals: isize,
    decimal_separator: anytype,
    thousands_separator: anytype,
) Allocator.Error!String {
    const buf = try number_mod.number_format(
        allocator,
        num,
        decimals,
        bytesOf(decimal_separator),
        bytesOf(thousands_separator),
    );
    return adopt(allocator, buf);
}

/// Release the bytes. Safe on a String that never allocated, and safe to call
/// once on a String that was emptied by `toOwnedSlice`.
pub fn deinit(self: *String) void {
    self.allocator.free(self.allocation());
    self.* = init(self.allocator);
}

/// An independent copy, allocated from the same allocator. The copy's capacity
/// is its length — slack is not carried over.
pub fn clone(self: String) Allocator.Error!String {
    return from(self.allocator, self.bytes);
}

/// An independent copy belonging to a DIFFERENT allocator. Use it to move a
/// String built in a scratch arena into one that outlives the arena.
pub fn cloneIn(self: String, allocator: Allocator) Allocator.Error!String {
    return from(allocator, self.bytes);
}

/// Hand the bytes over and leave the String empty. The returned slice is
/// exactly `len()` bytes, owned by the caller, and freed with the same
/// allocator the String used.
///
/// This is how a function that builds a String returns plain bytes.
pub fn toOwnedSlice(self: *String) Allocator.Error![]u8 {
    const allocator = self.allocator;
    const want = self.bytes.len;

    if (self.capacity == want) {
        const out = self.bytes;
        self.* = init(allocator);
        return out;
    }
    if (allocator.remap(self.allocation(), want)) |shrunk| {
        self.* = init(allocator);
        return shrunk[0..want];
    }

    const out = try allocator.alloc(u8, want);
    @memcpy(out, self.bytes);
    self.deinit();
    self.allocator = allocator;
    return out;
}

/// Hand the bytes over as a NUL-terminated allocation and leave the String
/// empty — `toOwnedSlice` for a caller that needs a C string.
pub fn toOwnedSliceSentinel(self: *String) Allocator.Error![:0]u8 {
    const allocator = self.allocator;
    const out = try allocator.allocSentinel(u8, self.bytes.len, 0);
    @memcpy(out, self.bytes);
    self.deinit();
    self.allocator = allocator;
    return out;
}

// ── reading ─────────────────────────────────────────────────────────────────

/// The bytes, borrowed. Valid until the next mutating method. This is the
/// argument to pass to the free functions in this package, and to anything
/// else that wants a `[]const u8`.
pub fn slice(self: String) []const u8 {
    return self.bytes;
}

/// The bytes, borrowed and writable. Changing their VALUES is fine and is what
/// `inplace` does; changing the length behind the String's back is not.
pub fn sliceMut(self: String) []u8 {
    return self.bytes;
}

/// `strlen($string)` — the length in BYTES. For characters, `mb_strlen`.
pub fn len(self: String) usize {
    return self.bytes.len;
}

/// `strlen($string)`, spelled PHP's way.
pub const strlen = len;

/// Whether the string holds no bytes.
pub fn isEmpty(self: String) bool {
    return self.bytes.len == 0;
}

/// The byte at `index`, or `null` if the index is past the end. PHP's
/// `$s[$i]` with the out-of-range warning turned into something checkable.
pub fn at(self: String, index: usize) ?u8 {
    if (index >= self.bytes.len) return null;
    return self.bytes[index];
}

/// A NUL-terminated view of the bytes, for passing to C. Ownership stays with
/// the String; the NUL lives one byte past the end and is not counted in
/// `len()`. Invalidated by the next mutating call, like any other view.
pub fn cStr(self: *String) Allocator.Error![:0]const u8 {
    try self.ensureTotalCapacity(self.bytes.len + 1);
    self.bytes.ptr[self.bytes.len] = 0;
    return self.bytes.ptr[0..self.bytes.len :0];
}

/// Writes the bytes, for `{f}` in Zig's format language:
/// `std.debug.print("{f}", .{s})`.
pub fn format(self: String, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.writeAll(self.bytes);
}

/// Byte-for-byte equality with anything string-shaped.
pub fn eql(self: String, other: anytype) bool {
    return std.mem.eql(u8, self.bytes, bytesOf(other));
}

/// ASCII case-insensitive equality. Not Unicode case folding — `Grüße` and
/// `GRÜSSE` are not equal here; compare `mb_strtolower`ed copies for that.
pub fn eqlIgnoreCase(self: String, other: anytype) bool {
    return std.ascii.eqlIgnoreCase(self.bytes, bytesOf(other));
}

/// A hash of the bytes, for hand-rolled lookup tables. For a `std.HashMap`
/// keyed by String, use `MapContext` instead of writing this yourself.
pub fn hash(self: String) u64 {
    return std.hash.Wyhash.hash(0, self.bytes);
}

/// Lets a `String` be a hash-map key:
///
///     var seen: std.HashMapUnmanaged(String, void, String.MapContext, 80) = .empty;
///
/// The map borrows each key's bytes, so a key must not be mutated or
/// deinitialised while it is in the map.
pub const MapContext = struct {
    pub fn hash(_: MapContext, key: String) u64 {
        return std.hash.Wyhash.hash(0, key.bytes);
    }
    pub fn eql(_: MapContext, a: String, b: String) bool {
        return std.mem.eql(u8, a.bytes, b.bytes);
    }
};

// ── the buffer ──────────────────────────────────────────────────────────────

/// The whole allocation, including the slack past `bytes.len`. Internal, and
/// the only place that reconstructs the slice the allocator handed out.
fn allocation(self: String) []u8 {
    return self.bytes.ptr[0..self.capacity];
}

/// Release the old bytes and take `new` as the content. Every allocating
/// method ends here, which is what makes rule 3 hold: `new` is already built
/// before anything is freed.
fn become(self: *String, new: []u8) void {
    const old = self.allocation();
    self.bytes = new;
    self.capacity = new.len;
    self.allocator.free(old);
}

/// Reserve room for at least `capacity` bytes. Never shrinks.
pub fn ensureTotalCapacity(self: *String, capacity: usize) Allocator.Error!void {
    if (self.capacity >= capacity) return;

    var better = self.capacity;
    while (better < capacity) better +|= better / 2 + 8;

    const length = self.bytes.len;
    if (self.allocator.remap(self.allocation(), better)) |grown| {
        self.bytes = grown[0..length];
        self.capacity = better;
        return;
    }

    const grown = try self.allocator.alloc(u8, better);
    @memcpy(grown[0..length], self.bytes);
    self.allocator.free(self.allocation());
    self.bytes = grown[0..length];
    self.capacity = better;
}

/// Reserve room for `extra` more bytes than are currently held.
pub fn ensureUnusedCapacity(self: *String, extra: usize) Allocator.Error!void {
    return self.ensureTotalCapacity(self.bytes.len +| extra);
}

/// Give back the slack, so the allocation is exactly `len()` bytes.
pub fn shrinkToFit(self: *String) void {
    if (self.capacity == self.bytes.len) return;
    const length = self.bytes.len;
    if (self.allocator.remap(self.allocation(), length)) |fitted| {
        self.bytes = fitted[0..length];
        self.capacity = length;
    }
}

/// Empty the string, KEEPING the allocation for the next thing written into
/// it. The loop-friendly reset: clear, build, use, repeat.
pub fn clear(self: *String) void {
    self.bytes.len = 0;
}

/// Empty the string and release the allocation.
pub fn clearAndFree(self: *String) void {
    self.allocator.free(self.allocation());
    self.bytes = &.{};
    self.capacity = 0;
}

/// Keep the first `length` bytes and drop the rest. A `length` past the end
/// does nothing. No allocation, cannot fail.
pub fn truncate(self: *String, length: usize) void {
    if (length < self.bytes.len) self.bytes.len = length;
}

/// Replace the whole content with a copy of `value`.
pub fn set(self: *String, value: anytype) Allocator.Error!void {
    const src = bytesOf(value);
    try self.ensureTotalCapacity(src.len);
    @memcpy(self.bytes.ptr[0..src.len], src);
    self.bytes.len = src.len;
}

/// Append a copy of `value` to the end.
pub fn append(self: *String, value: anytype) Allocator.Error!void {
    const src = bytesOf(value);
    if (src.len == 0) return;
    try self.ensureUnusedCapacity(src.len);
    @memcpy(self.bytes.ptr[self.bytes.len..][0..src.len], src);
    self.bytes.len += src.len;
}

/// Append one byte.
pub fn appendByte(self: *String, byte: u8) Allocator.Error!void {
    try self.ensureUnusedCapacity(1);
    self.bytes.ptr[self.bytes.len] = byte;
    self.bytes.len += 1;
}

/// Append one byte `times` times.
pub fn appendByteNTimes(self: *String, byte: u8, times: usize) Allocator.Error!void {
    if (times == 0) return;
    try self.ensureUnusedCapacity(times);
    @memset(self.bytes.ptr[self.bytes.len..][0..times], byte);
    self.bytes.len += times;
}

/// Append one Unicode code point, UTF-8 encoded. A surrogate or an
/// out-of-range value is encoded as U+FFFD, the same substitution the rest of
/// this library makes for undecodable input.
pub fn appendCodepoint(self: *String, cp: u21) Allocator.Error!void {
    var buf: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(cp, &buf) catch blk: {
        break :blk std.unicode.utf8Encode(utf8.REPLACEMENT, &buf) catch unreachable;
    };
    try self.append(buf[0..n]);
}

/// Append using Zig's format language, checked at compile time.
pub fn appendFmt(self: *String, comptime fmt: []const u8, args: anytype) Allocator.Error!void {
    const piece = try std.fmt.allocPrint(self.allocator, fmt, args);
    defer self.allocator.free(piece);
    try self.append(piece);
}

/// Append using PHP's `sprintf` grammar, checked at runtime.
pub fn appendSprintf(self: *String, format_string: []const u8, args: anytype) sprintf_mod.Error!void {
    const piece = try sprintf_mod.sprintf(self.allocator, format_string, args);
    defer self.allocator.free(piece);
    try self.append(piece);
}

/// Put a copy of `value` at the FRONT.
pub fn prepend(self: *String, value: anytype) Allocator.Error!void {
    return self.insert(0, value);
}

/// Insert a copy of `value` so that it begins at byte `index`. An index at or
/// past the end appends. Nothing is overwritten.
pub fn insert(self: *String, index: usize, value: anytype) Allocator.Error!void {
    const src = bytesOf(value);
    if (src.len == 0) return;
    const at_index = @min(index, self.bytes.len);

    try self.ensureUnusedCapacity(src.len);
    const old_len = self.bytes.len;
    self.bytes.len = old_len + src.len;
    std.mem.copyBackwards(
        u8,
        self.bytes[at_index + src.len ..],
        self.bytes[at_index..old_len],
    );
    @memcpy(self.bytes[at_index..][0..src.len], src);
}

/// Delete `count` bytes starting at `index`. A range past the end is clamped;
/// nothing is reallocated and nothing can fail.
pub fn remove(self: *String, index: usize, count: usize) void {
    if (index >= self.bytes.len or count == 0) return;
    const n = @min(count, self.bytes.len - index);
    std.mem.copyForwards(u8, self.bytes[index..], self.bytes[index + n ..]);
    self.bytes.len -= n;
}

/// Replace `count` bytes starting at `index` with a copy of `value`. The
/// in-place twin of `substr_replace`, taking a plain unsigned range.
pub fn replaceRange(self: *String, index: usize, count: usize, value: anytype) Allocator.Error!void {
    const src = bytesOf(value);
    const start = @min(index, self.bytes.len);
    const n = @min(count, self.bytes.len - start);

    if (src.len > n) {
        try self.ensureUnusedCapacity(src.len - n);
        const old_len = self.bytes.len;
        self.bytes.len = old_len + (src.len - n);
        std.mem.copyBackwards(
            u8,
            self.bytes[start + src.len ..],
            self.bytes[start + n .. old_len],
        );
    } else if (src.len < n) {
        std.mem.copyForwards(
            u8,
            self.bytes[start + src.len ..],
            self.bytes[start + n ..],
        );
        self.bytes.len -= n - src.len;
    }
    @memcpy(self.bytes[start..][0..src.len], src);
}

/// Keep only the bytes `view` covers. `view` MUST be a slice of this String's
/// own bytes — it is how the view-returning methods become mutations:
///
///     s.keep(hkm_string.trim(s.slice(), hkm_string.TRIM_DEFAULT));
///
/// No allocation, cannot fail.
pub fn keep(self: *String, view: []const u8) void {
    std.debug.assert(@intFromPtr(view.ptr) >= @intFromPtr(self.bytes.ptr));
    std.debug.assert(@intFromPtr(view.ptr) + view.len <= @intFromPtr(self.bytes.ptr) + self.bytes.len);

    const offset = @intFromPtr(view.ptr) - @intFromPtr(self.bytes.ptr);
    if (offset != 0) std.mem.copyForwards(u8, self.bytes[0..view.len], self.bytes[offset..][0..view.len]);
    self.bytes.len = view.len;
}

// ── case (in place, no allocation) ──────────────────────────────────────────
//
// ASCII only, exactly like PHP's own: PHP 8.2 removed the locale dependency
// from these, so `strtoupper('ä')` leaves the bytes alone. For code points
// past ASCII use the `mb_` methods, which do allocate because `ß` → `SS`
// changes the length.

/// `strtolower($string)` — A-Z only, in place.
pub fn strtolower(self: *String) void {
    _ = case_mod.inplace.strtolower(self.bytes);
}

/// `strtoupper($string)` — a-z only, in place.
pub fn strtoupper(self: *String) void {
    _ = case_mod.inplace.strtoupper(self.bytes);
}

/// `ucfirst($string)` — upper-case the first byte, in place.
pub fn ucfirst(self: *String) void {
    _ = case_mod.inplace.ucfirst(self.bytes);
}

/// `lcfirst($string)` — lower-case the first byte, in place.
pub fn lcfirst(self: *String) void {
    _ = case_mod.inplace.lcfirst(self.bytes);
}

/// `ucwords($string, $separators)` — upper-case the byte after each separator,
/// in place. `separators` understands PHP's `a..z` range syntax, because
/// php-src runs it through `php_charmask`. Pass `UCWORDS_DELIMITERS` for
/// PHP's default.
pub fn ucwords(self: *String, separators: anytype) void {
    _ = case_mod.inplace.ucwords(self.bytes, bytesOf(separators));
}

// ── trimming (in place, no allocation) ──────────────────────────────────────

/// `trim($string, $characters)` — strip from both ends, in place. `characters`
/// understands `a..z` ranges; `TRIM_DEFAULT` is PHP's default set.
pub fn trim(self: *String, characters: anytype) void {
    self.keep(trim_mod.trim(self.bytes, bytesOf(characters)));
}

/// `ltrim($string, $characters)` — strip from the left, in place.
pub fn ltrim(self: *String, characters: anytype) void {
    self.keep(trim_mod.ltrim(self.bytes, bytesOf(characters)));
}

/// `rtrim($string, $characters)` — strip from the right, in place.
pub fn rtrim(self: *String, characters: anytype) void {
    self.keep(trim_mod.rtrim(self.bytes, bytesOf(characters)));
}

/// `chop` — PHP's alias for `rtrim`.
pub const chop = rtrim;

// ── searching (queries) ─────────────────────────────────────────────────────
//
// Positions are `?usize`: `null` is "not found" and cannot be confused with a
// hit at offset 0, which is the bug PHP's `false` return invites. The methods
// that answer with part of the subject return a VIEW into this String's bytes,
// valid until the next mutation.

/// `strpos($haystack, $needle)` — first occurrence, or `null`.
pub fn strpos(self: String, needle: anytype) ?usize {
    return search_mod.strpos(self.bytes, bytesOf(needle));
}

/// `strpos($haystack, $needle, $offset)`. A negative offset counts from the
/// end; one past the end is `error.OffsetOutOfRange`, as PHP 8 throws.
pub fn strpos_at(self: String, needle: anytype, offset: isize) search_mod.OffsetError!?usize {
    return search_mod.strpos_at(self.bytes, bytesOf(needle), offset);
}

/// `stripos($haystack, $needle)` — ASCII case-insensitive.
pub fn stripos(self: String, needle: anytype) ?usize {
    return search_mod.stripos(self.bytes, bytesOf(needle));
}

/// `stripos($haystack, $needle, $offset)`.
pub fn stripos_at(self: String, needle: anytype, offset: isize) search_mod.OffsetError!?usize {
    return search_mod.stripos_at(self.bytes, bytesOf(needle), offset);
}

/// `strrpos($haystack, $needle)` — last occurrence, or `null`.
pub fn strrpos(self: String, needle: anytype) ?usize {
    return search_mod.strrpos(self.bytes, bytesOf(needle));
}

/// `strrpos($haystack, $needle, $offset)`. PHP's negative-offset rule here is
/// not the one the other search functions use — see `search.zig`.
pub fn strrpos_at(self: String, needle: anytype, offset: isize) search_mod.OffsetError!?usize {
    return search_mod.strrpos_at(self.bytes, bytesOf(needle), offset);
}

/// `strripos($haystack, $needle)`.
pub fn strripos(self: String, needle: anytype) ?usize {
    return search_mod.strripos(self.bytes, bytesOf(needle));
}

/// `strripos($haystack, $needle, $offset)`.
pub fn strripos_at(self: String, needle: anytype, offset: isize) search_mod.OffsetError!?usize {
    return search_mod.strripos_at(self.bytes, bytesOf(needle), offset);
}

/// `strstr($haystack, $needle)` — from the match to the end, as a view.
pub fn strstr(self: String, needle: anytype) ?[]const u8 {
    return search_mod.strstr(self.bytes, bytesOf(needle));
}

/// `strstr($haystack, $needle, true)` — everything BEFORE the match.
pub fn strstr_before(self: String, needle: anytype) ?[]const u8 {
    return search_mod.strstr_before(self.bytes, bytesOf(needle));
}

/// `strchr` — PHP's alias for `strstr`.
pub const strchr = strstr;

/// `stristr($haystack, $needle)` — case-insensitive `strstr`.
pub fn stristr(self: String, needle: anytype) ?[]const u8 {
    return search_mod.stristr(self.bytes, bytesOf(needle));
}

/// `stristr($haystack, $needle, true)`.
pub fn stristr_before(self: String, needle: anytype) ?[]const u8 {
    return search_mod.stristr_before(self.bytes, bytesOf(needle));
}

/// `strrchr($haystack, $character)` — from the LAST occurrence of one byte to
/// the end. PHP takes a string and uses only its first character; this takes
/// the byte, so there is nothing to get wrong.
pub fn strrchr(self: String, character: u8) ?[]const u8 {
    return search_mod.strrchr(self.bytes, character);
}

/// `strpbrk($string, $characters)` — from the first byte in the set to the end.
pub fn strpbrk(self: String, characters: anytype) ?[]const u8 {
    return search_mod.strpbrk(self.bytes, bytesOf(characters));
}

/// `strspn($string, $characters)` — how many leading bytes are all in the set.
///
/// `characters` is a LITERAL set: `strspn` is one of the few PHP functions
/// that does not run its character list through `php_charmask`, so `'0..9'`
/// means the three bytes `0`, `.` and `9`.
pub fn strspn(self: String, characters: anytype) usize {
    return search_mod.strspn(self.bytes, bytesOf(characters));
}

/// `strspn($string, $characters, $offset, $length)`.
pub fn strspn_at(self: String, characters: anytype, offset: isize, length: ?isize) usize {
    return search_mod.strspn_at(self.bytes, bytesOf(characters), offset, length);
}

/// `strcspn($string, $characters)` — how many leading bytes are all OUTSIDE
/// the set. A literal set, like `strspn`.
pub fn strcspn(self: String, characters: anytype) usize {
    return search_mod.strcspn(self.bytes, bytesOf(characters));
}

/// `strcspn($string, $characters, $offset, $length)`.
pub fn strcspn_at(self: String, characters: anytype, offset: isize, length: ?isize) usize {
    return search_mod.strcspn_at(self.bytes, bytesOf(characters), offset, length);
}

/// `substr_count($haystack, $needle)` — non-overlapping occurrences.
pub fn substr_count(self: String, needle: anytype) error{EmptyNeedle}!usize {
    return search_mod.substr_count(self.bytes, bytesOf(needle));
}

/// `substr_count($haystack, $needle, $offset, $length)`.
pub fn substr_count_at(
    self: String,
    needle: anytype,
    offset: isize,
    length: ?isize,
) error{ EmptyNeedle, OffsetOutOfRange }!usize {
    return search_mod.substr_count_at(self.bytes, bytesOf(needle), offset, length);
}

/// `str_contains($haystack, $needle)`. An empty needle is true, as in PHP.
pub fn str_contains(self: String, needle: anytype) bool {
    return search_mod.str_contains(self.bytes, bytesOf(needle));
}

/// `str_starts_with($haystack, $needle)`.
pub fn str_starts_with(self: String, needle: anytype) bool {
    return search_mod.str_starts_with(self.bytes, bytesOf(needle));
}

/// `str_ends_with($haystack, $needle)`.
pub fn str_ends_with(self: String, needle: anytype) bool {
    return search_mod.str_ends_with(self.bytes, bytesOf(needle));
}

/// A `strtok` tokenizer over these bytes. Stateless as to the String: the
/// tokenizer holds its own cursor, so there is no hidden global to reset.
pub fn tokenizer(self: String) search_mod.Tokenizer {
    return search_mod.Tokenizer.init(self.bytes);
}

// ── substrings ──────────────────────────────────────────────────────────────

/// `substr($string, $offset)` — keep from `offset` to the end, in place. A
/// negative offset counts from the end. Out-of-range offsets CLAMP, as PHP's
/// `substr` does; no allocation and nothing to fail.
pub fn substr(self: *String, offset: isize) void {
    self.keep(substr_mod.substr(self.bytes, offset));
}

/// `substr($string, $offset, $length)` — keep that window, in place. A
/// negative `length` stops that many bytes from the end; `null` means "to the
/// end".
pub fn substr_len(self: *String, offset: isize, length: ?isize) void {
    self.keep(substr_mod.substr_len(self.bytes, offset, length));
}

/// `substr_replace($string, $replace, $offset, $length)` — splice `replace`
/// into the window, PHP's signed-offset rules and all. For a plain unsigned
/// range, `replaceRange` does the same thing without the arithmetic.
pub fn substr_replace(self: *String, replace: anytype, offset: isize, length: ?isize) Allocator.Error!void {
    const out = try substr_mod.substr_replace(
        self.allocator,
        self.bytes,
        bytesOf(replace),
        offset,
        length,
    );
    self.become(out);
}

/// `substr_compare($haystack, $needle, $offset)` — compare from `offset` on.
pub fn substr_compare(self: String, needle: anytype, offset: isize) error{OffsetOutOfRange}!Order {
    return substr_mod.substr_compare(self.bytes, bytesOf(needle), offset);
}

/// `substr_compare($haystack, $needle, $offset, $length, $case_insensitive)`.
pub fn substr_compare_len(
    self: String,
    needle: anytype,
    offset: isize,
    length: ?usize,
    case_insensitive: bool,
) error{OffsetOutOfRange}!Order {
    return substr_mod.substr_compare_len(self.bytes, bytesOf(needle), offset, length, case_insensitive);
}

/// `str_split($string, $length)` — fixed-size chunks, as VIEWS into this
/// String. Only the returned array is allocated:
///
///     const parts = try s.str_split(3);
///     defer s.allocator.free(parts);
///
/// An empty string gives an empty array, as PHP 8.2 settled it.
pub fn str_split(self: String, length: usize) error{ OutOfMemory, InvalidLength }![][]const u8 {
    return substr_mod.str_split(self.allocator, self.bytes, length);
}

// ── building ────────────────────────────────────────────────────────────────

/// `str_pad($string, $length, $pad_string, $pad_type)`. Never truncates: a
/// `length` at or below the current one leaves the string alone. A multi-byte
/// pad is tiled and cut, exactly as PHP tiles it.
pub fn str_pad(
    self: *String,
    length: usize,
    pad_string: anytype,
    pad_type: PadType,
) error{ OutOfMemory, EmptyPadString }!void {
    const out = try pad_mod.str_pad(self.allocator, self.bytes, length, bytesOf(pad_string), pad_type);
    self.become(out);
}

/// `str_repeat($string, $times)` — repeat these bytes in place. `times` of 0
/// empties the string, as PHP's does.
pub fn str_repeat(self: *String, times: usize) Allocator.Error!void {
    if (times == 1) return;
    if (times == 0) {
        self.clear();
        return;
    }
    const out = try pad_mod.str_repeat(self.allocator, self.bytes, times);
    self.become(out);
}

/// `strrev($string)` — reverse the BYTES, in place. Not code points: PHP's
/// `strrev` is byte-wise too, and `mb_strrev` is the one that keeps UTF-8
/// intact.
pub fn strrev(self: *String) void {
    std.mem.reverse(u8, self.bytes);
}

/// `str_shuffle($string)` — shuffle the bytes in place with the random source
/// you name. PHP uses a global CSPRNG; passing the source makes a shuffle
/// reproducible in a test.
pub fn str_shuffle(self: *String, random: std.Random) void {
    random.shuffle(u8, self.bytes);
}

// ── splitting ───────────────────────────────────────────────────────────────

/// `explode($separator, $string)` — the pieces, as VIEWS into this String.
/// Only the returned array is allocated; free it and nothing else:
///
///     const parts = try s.explode("/");
///     defer s.allocator.free(parts);
///
/// An empty separator is `error.EmptySeparator`, as PHP 8 throws. Exploding an
/// empty string gives ONE empty piece, which is PHP's answer and surprises
/// people.
pub fn explode(self: String, separator: anytype) explode_mod.ExplodeError![][]const u8 {
    return explode_mod.explode(self.allocator, bytesOf(separator), self.bytes);
}

/// `explode($separator, $string, $limit)`. A positive limit caps the count and
/// puts the remainder in the last piece; a negative one drops that many pieces
/// from the end; zero behaves as 1.
pub fn explode_limit(self: String, separator: anytype, limit: isize) explode_mod.ExplodeError![][]const u8 {
    return explode_mod.explode_limit(self.allocator, bytesOf(separator), self.bytes, limit);
}

/// `str_getcsv($string, $separator, $enclosure, $escape)` — one CSV record.
/// Unlike the other splitters each field is its own allocation, because
/// unescaping `""` rewrites bytes; `CsvRow.deinit` frees the lot.
///
/// Pass `escape = null` for RFC 4180 behaviour, which is where PHP 8.4 landed.
pub fn str_getcsv(
    self: String,
    separator: u8,
    enclosure: u8,
    escape: ?u8,
) Allocator.Error!CsvRow {
    return explode_mod.str_getcsv(self.allocator, self.bytes, separator, enclosure, escape);
}

// ── replacement ─────────────────────────────────────────────────────────────

/// `str_replace($search, $replace, $subject)` — every occurrence, in place.
pub fn str_replace(self: *String, search_for: anytype, replace_with: anytype) Allocator.Error!void {
    const out = try replace_mod.str_replace(
        self.allocator,
        bytesOf(search_for),
        bytesOf(replace_with),
        self.bytes,
    );
    self.become(out);
}

/// `str_replace($search, $replace, $subject, $count)` — and how many were
/// replaced.
pub fn str_replace_counted(
    self: *String,
    search_for: anytype,
    replace_with: anytype,
    count: *usize,
) Allocator.Error!void {
    const out = try replace_mod.str_replace_counted(
        self.allocator,
        bytesOf(search_for),
        bytesOf(replace_with),
        self.bytes,
        count,
    );
    self.become(out);
}

/// `str_ireplace($search, $replace, $subject)` — ASCII case-insensitive.
pub fn str_ireplace(self: *String, search_for: anytype, replace_with: anytype) Allocator.Error!void {
    const out = try replace_mod.str_ireplace(
        self.allocator,
        bytesOf(search_for),
        bytesOf(replace_with),
        self.bytes,
    );
    self.become(out);
}

/// `str_ireplace($search, $replace, $subject, $count)`.
pub fn str_ireplace_counted(
    self: *String,
    search_for: anytype,
    replace_with: anytype,
    count: *usize,
) Allocator.Error!void {
    const out = try replace_mod.str_ireplace_counted(
        self.allocator,
        bytesOf(search_for),
        bytesOf(replace_with),
        self.bytes,
        count,
    );
    self.become(out);
}

/// `str_replace([$a, $b], [$x, $y], $subject)` — the array form, applied in
/// order, each pass seeing the previous pass's output. A `replaces` shorter
/// than `searches` treats the missing ones as `''`, as PHP does.
pub fn str_replace_many(
    self: *String,
    searches: []const []const u8,
    replaces: []const []const u8,
) Allocator.Error!void {
    const out = try replace_mod.str_replace_many(self.allocator, searches, replaces, self.bytes);
    self.become(out);
}

/// `str_replace([$a, $b], [$x, $y], $subject, $count)`.
pub fn str_replace_many_counted(
    self: *String,
    searches: []const []const u8,
    replaces: []const []const u8,
    count: *usize,
) Allocator.Error!void {
    const out = try replace_mod.str_replace_many_counted(self.allocator, searches, replaces, self.bytes, count);
    self.become(out);
}

/// `str_ireplace([$a, $b], [$x, $y], $subject)`.
pub fn str_ireplace_many(
    self: *String,
    searches: []const []const u8,
    replaces: []const []const u8,
) Allocator.Error!void {
    const out = try replace_mod.str_ireplace_many(self.allocator, searches, replaces, self.bytes);
    self.become(out);
}

/// `str_ireplace([$a, $b], [$x, $y], $subject, $count)`.
pub fn str_ireplace_many_counted(
    self: *String,
    searches: []const []const u8,
    replaces: []const []const u8,
    count: *usize,
) Allocator.Error!void {
    const out = try replace_mod.str_ireplace_many_counted(self.allocator, searches, replaces, self.bytes, count);
    self.become(out);
}

/// `strtr($string, $from, $to)` — byte-for-byte translation. Pairs past the
/// shorter of the two lists are ignored, as in PHP.
pub fn strtr(self: *String, from_characters: anytype, to_characters: anytype) Allocator.Error!void {
    const out = try replace_mod.strtr(self.allocator, self.bytes, bytesOf(from_characters), bytesOf(to_characters));
    self.become(out);
}

/// `strtr($string, $pairs)` — the array form. The LONGEST matching key wins,
/// and replaced text is never rescanned, so `strtr` cannot loop on itself the
/// way a chain of `str_replace` calls can.
pub fn strtr_pairs(self: *String, pairs: []const [2][]const u8) Allocator.Error!void {
    const out = try replace_mod.strtr_pairs(self.allocator, self.bytes, pairs);
    self.become(out);
}

/// `str_rot13($string)` — in place, no allocation. Its own inverse.
pub fn str_rot13(self: *String) void {
    for (self.bytes) |*b| {
        const c = b.*;
        if (c >= 'a' and c <= 'z') {
            b.* = 'a' + (c - 'a' + 13) % 26;
        } else if (c >= 'A' and c <= 'Z') {
            b.* = 'A' + (c - 'A' + 13) % 26;
        }
    }
}

/// `str_increment($string)` — Perl-style alphanumeric increment: `a9` → `b0`,
/// `Az` → `Ba`, `zz` → `aaa`. Non-alphanumeric input is
/// `error.NotAlphanumeric`, as PHP 8.3 throws.
pub fn str_increment(self: *String) replace_mod.IncrementError!void {
    const out = try replace_mod.str_increment(self.allocator, self.bytes);
    self.become(out);
}

/// `str_decrement($string)` — the inverse, which PHP refuses where it would
/// have to borrow past the front: `error.CannotDecrement`.
pub fn str_decrement(self: *String) replace_mod.IncrementError!void {
    const out = try replace_mod.str_decrement(self.allocator, self.bytes);
    self.become(out);
}

// ── wrapping and counting ───────────────────────────────────────────────────

/// `wordwrap($string, $width, $break, $cut_long_words)`.
pub fn wordwrap(
    self: *String,
    width: usize,
    brk: anytype,
    cut_long_words: bool,
) error{ OutOfMemory, ZeroWidth, EmptyBreak }!void {
    const out = try wrap_mod.wordwrap(self.allocator, self.bytes, width, bytesOf(brk), cut_long_words);
    self.become(out);
}

/// `nl2br($string, $use_xhtml)` — insert `<br />` (or `<br>`) BEFORE each
/// newline, keeping the newline. `\r\n` counts as one break.
pub fn nl2br(self: *String, use_xhtml: bool) Allocator.Error!void {
    const out = try wrap_mod.nl2br(self.allocator, self.bytes, use_xhtml);
    self.become(out);
}

/// `chunk_split($string, $length, $separator)` — a separator after every
/// `length` bytes, including the last chunk.
pub fn chunk_split(self: *String, length: usize, separator: anytype) error{ OutOfMemory, InvalidLength }!void {
    const out = try wrap_mod.chunk_split(self.allocator, self.bytes, length, bytesOf(separator));
    self.become(out);
}

/// `str_word_count($string, 0, $characters)` — how many words. `characters`
/// adds bytes to the word set and understands `a..z` ranges.
pub fn str_word_count(self: String, characters: anytype) usize {
    return wrap_mod.str_word_count(self.bytes, bytesOf(characters));
}

/// `str_word_count($string, 1, $characters)` — the words, as VIEWS. Free the
/// returned array, nothing else.
pub fn str_word_count_words(self: String, characters: anytype) Allocator.Error![][]const u8 {
    return wrap_mod.str_word_count_words(self.allocator, self.bytes, bytesOf(characters));
}

/// `str_word_count($string, 2, $characters)` — each word with its byte offset.
pub fn str_word_count_positions(self: String, characters: anytype) Allocator.Error![]Word {
    return wrap_mod.str_word_count_positions(self.allocator, self.bytes, bytesOf(characters));
}

/// `count_chars($string, 0)` — how many times each byte value occurs, as a
/// 256-entry array. No allocation.
pub fn count_chars(self: String) [256]usize {
    return wrap_mod.count_chars(self.bytes);
}

/// `count_chars($string, 3)` — the distinct bytes used, ascending.
pub fn count_chars_used(self: String) Allocator.Error![]u8 {
    return wrap_mod.count_chars_used(self.allocator, self.bytes);
}

/// `count_chars($string, 4)` — the byte values NOT used, ascending.
pub fn count_chars_unused(self: String) Allocator.Error![]u8 {
    return wrap_mod.count_chars_unused(self.allocator, self.bytes);
}

// ── comparison (queries) ────────────────────────────────────────────────────
//
// `std.math.Order` rather than a signed int, so `.lt`/`.eq`/`.gt` cannot be
// read the wrong way round.

/// `strcmp($a, $b)` — byte order.
pub fn strcmp(self: String, other: anytype) Order {
    return compare_mod.strcmp(self.bytes, bytesOf(other));
}

/// `strncmp($a, $b, $length)` — byte order over the first `length` bytes.
pub fn strncmp(self: String, other: anytype, length: usize) Order {
    return compare_mod.strncmp(self.bytes, bytesOf(other), length);
}

/// `strcasecmp($a, $b)` — ASCII case-insensitive byte order.
pub fn strcasecmp(self: String, other: anytype) Order {
    return compare_mod.strcasecmp(self.bytes, bytesOf(other));
}

/// `strncasecmp($a, $b, $length)`.
pub fn strncasecmp(self: String, other: anytype, length: usize) Order {
    return compare_mod.strncasecmp(self.bytes, bytesOf(other), length);
}

/// `strnatcmp($a, $b)` — "natural" order, so `img12` sorts after `img2`.
pub fn strnatcmp(self: String, other: anytype) Order {
    return compare_mod.strnatcmp(self.bytes, bytesOf(other));
}

/// `strnatcasecmp($a, $b)`.
pub fn strnatcasecmp(self: String, other: anytype) Order {
    return compare_mod.strnatcasecmp(self.bytes, bytesOf(other));
}

/// `levenshtein($a, $b)` — edit distance with unit costs. Allocates a working
/// row and frees it before returning.
pub fn levenshtein(self: String, other: anytype) Allocator.Error!usize {
    return compare_mod.levenshtein(self.allocator, self.bytes, bytesOf(other));
}

/// `levenshtein($a, $b, $cost_ins, $cost_rep, $cost_del)`.
pub fn levenshtein_cost(
    self: String,
    other: anytype,
    cost_ins: usize,
    cost_rep: usize,
    cost_del: usize,
) Allocator.Error!usize {
    return compare_mod.levenshtein_cost(self.allocator, self.bytes, bytesOf(other), cost_ins, cost_rep, cost_del);
}

/// `similar_text($a, $b)` — PHP's longest-common-substring recursion. Not a
/// distance and not symmetric in the way you would hope; it is kept because
/// PHP's answer is the answer people compare against.
pub fn similar_text(self: String, other: anytype) usize {
    return compare_mod.similar_text(self.bytes, bytesOf(other));
}

/// `similar_text($a, $b, $percent)` — the count, with the percentage written
/// through the pointer.
pub fn similar_text_percent(self: String, other: anytype, percent: *f64) usize {
    return compare_mod.similar_text_percent(self.bytes, bytesOf(other), percent);
}

/// `soundex($string)` — four bytes by value, no allocation. An input with no
/// letters gives four NULs, which is PHP's empty answer.
pub fn soundex(self: String) [4]u8 {
    return compare_mod.soundex(self.bytes);
}

/// `metaphone($string, $max_phonemes)` — REPLACES the string with its
/// metaphone key. `max_phonemes` of 0 means no cap.
pub fn metaphone(self: *String, max_phonemes: usize) Allocator.Error!void {
    const out = try compare_mod.metaphone(self.allocator, self.bytes, max_phonemes);
    self.become(out);
}

// ── escaping and markup ─────────────────────────────────────────────────────

/// `addslashes($string)` — backslash before `'`, `"`, `\` and NUL.
pub fn addslashes(self: *String) Allocator.Error!void {
    const out = try escape_mod.addslashes(self.allocator, self.bytes);
    self.become(out);
}

/// `stripslashes($string)` — the inverse, including PHP's quirk that `\0`
/// becomes a NUL byte.
pub fn stripslashes(self: *String) Allocator.Error!void {
    const out = try escape_mod.stripslashes(self.allocator, self.bytes);
    self.become(out);
}

/// `addcslashes($string, $characters)` — C-style escaping of a named set.
/// `characters` understands `a..z` ranges.
pub fn addcslashes(self: *String, characters: anytype) Allocator.Error!void {
    const out = try escape_mod.addcslashes(self.allocator, self.bytes, bytesOf(characters));
    self.become(out);
}

/// `stripcslashes($string)` — undo C-style escaping, octal and `\x` included.
pub fn stripcslashes(self: *String) Allocator.Error!void {
    const out = try escape_mod.stripcslashes(self.allocator, self.bytes);
    self.become(out);
}

/// `quotemeta($string)` — backslash before `. \ + * ? [ ^ ] $ ( )`.
pub fn quotemeta(self: *String) Allocator.Error!void {
    const out = try escape_mod.quotemeta(self.allocator, self.bytes);
    self.become(out);
}

/// `htmlspecialchars($string, $flags)` — `& < > "` and, with `ENT_QUOTES`,
/// `'`. Invalid UTF-8 is replaced with U+FFFD, which is PHP 8.1's default
/// (`ENT_SUBSTITUTE`) rather than its old empty-string answer.
pub fn htmlspecialchars(self: *String, quotes: Quotes) Allocator.Error!void {
    const out = try escape_mod.htmlspecialchars(self.allocator, self.bytes, quotes);
    self.become(out);
}

/// `htmlspecialchars_decode($string, $flags)`.
pub fn htmlspecialchars_decode(self: *String, quotes: Quotes) Allocator.Error!void {
    const out = try escape_mod.htmlspecialchars_decode(self.allocator, self.bytes, quotes);
    self.become(out);
}

/// `htmlentities($string, $flags)` — every HTML 4.01 named reference, 253 of
/// them, from the table generated out of PHP itself.
pub fn htmlentities(self: *String, quotes: Quotes) Allocator.Error!void {
    const out = try escape_mod.htmlentities(self.allocator, self.bytes, quotes);
    self.become(out);
}

/// `html_entity_decode($string, $flags)` — named, decimal and hex references.
pub fn html_entity_decode(self: *String, quotes: Quotes) Allocator.Error!void {
    const out = try escape_mod.html_entity_decode(self.allocator, self.bytes, quotes);
    self.become(out);
}

/// `strip_tags($string)`.
///
/// **This is not a sanitiser**, and PHP's own manual says so. It is a faithful
/// port of `php_strip_tags_ex`, which means it reproduces that function's
/// blind spots too. Escape output; do not filter input with this.
pub fn strip_tags(self: *String) Allocator.Error!void {
    const out = try escape_mod.strip_tags(self.allocator, self.bytes);
    self.become(out);
}

/// `strip_tags($string, $allowed_tags)` — the `'<a><b>'` form.
pub fn strip_tags_allowed(self: *String, allowed: anytype) Allocator.Error!void {
    const out = try escape_mod.strip_tags_allowed(self.allocator, self.bytes, bytesOf(allowed));
    self.become(out);
}

// ── encodings ───────────────────────────────────────────────────────────────

/// `bin2hex($string)` — lower-case hex, two bytes out per byte in.
pub fn bin2hex(self: *String) Allocator.Error!void {
    const out = try encode_mod.bin2hex(self.allocator, self.bytes);
    self.become(out);
}

/// `hex2bin($string)` — the inverse. An odd length is `error.OddLength` and a
/// non-hex byte is `error.NotHex`; PHP warns and returns `false` for both.
pub fn hex2bin(self: *String) error{ OutOfMemory, OddLength, NotHex }!void {
    const out = try encode_mod.hex2bin(self.allocator, self.bytes);
    self.become(out);
}

/// `base64_encode($string)`.
pub fn base64_encode(self: *String) Allocator.Error!void {
    const out = try encode_mod.base64_encode(self.allocator, self.bytes);
    self.become(out);
}

/// `base64_decode($string, true)` — STRICT: anything outside the alphabet is
/// `error.InvalidBase64`.
pub fn base64_decode(self: *String) error{ OutOfMemory, InvalidBase64 }!void {
    const out = try encode_mod.base64_decode(self.allocator, self.bytes);
    self.become(out);
}

/// `base64_decode($string)` — PHP's NON-strict default, which skips whitespace
/// and other stray bytes instead of refusing them.
pub fn base64_decode_loose(self: *String) error{ OutOfMemory, InvalidBase64 }!void {
    const out = try encode_mod.base64_decode_loose(self.allocator, self.bytes);
    self.become(out);
}

/// `urlencode($string)` — the `application/x-www-form-urlencoded` one, where a
/// space becomes `+`.
pub fn urlencode(self: *String) Allocator.Error!void {
    const out = try encode_mod.urlencode(self.allocator, self.bytes);
    self.become(out);
}

/// `urldecode($string)` — `+` becomes a space.
pub fn urldecode(self: *String) Allocator.Error!void {
    const out = try encode_mod.urldecode(self.allocator, self.bytes);
    self.become(out);
}

/// `rawurlencode($string)` — RFC 3986, where a space becomes `%20`. This is
/// the one to use in a path segment.
pub fn rawurlencode(self: *String) Allocator.Error!void {
    const out = try encode_mod.rawurlencode(self.allocator, self.bytes);
    self.become(out);
}

/// `rawurldecode($string)` — leaves `+` alone.
pub fn rawurldecode(self: *String) Allocator.Error!void {
    const out = try encode_mod.rawurldecode(self.allocator, self.bytes);
    self.become(out);
}

/// `quoted_printable_encode($string)`.
pub fn quoted_printable_encode(self: *String) Allocator.Error!void {
    const out = try encode_mod.quoted_printable_encode(self.allocator, self.bytes);
    self.become(out);
}

/// `quoted_printable_decode($string)`.
pub fn quoted_printable_decode(self: *String) Allocator.Error!void {
    const out = try encode_mod.quoted_printable_decode(self.allocator, self.bytes);
    self.become(out);
}

/// `convert_uuencode($string)`.
pub fn convert_uuencode(self: *String) Allocator.Error!void {
    const out = try encode_mod.convert_uuencode(self.allocator, self.bytes);
    self.become(out);
}

/// `convert_uudecode($string)`.
pub fn convert_uudecode(self: *String) error{ OutOfMemory, InvalidUuencode }!void {
    const out = try encode_mod.convert_uudecode(self.allocator, self.bytes);
    self.become(out);
}

// ── digests (queries, no allocation) ────────────────────────────────────────
//
// These answer with a fixed-size array BY VALUE rather than rewriting the
// string, because a String that has become its own hash is almost never what
// anyone wanted. `std.mem.eql` or `eql` compares them; `&h` passes them on.
//
// MD5 and SHA-1 are both broken for anything adversarial, and CRC-32 was never
// a hash. Use them for checksums and for parity with PHP, never for passwords,
// signatures or deduplicating anything an attacker can choose.

const hex_digits = "0123456789abcdef";

fn hexOf(comptime n: usize, raw: []const u8) [n]u8 {
    var out: [n]u8 = undefined;
    for (raw, 0..) |b, i| {
        out[i * 2] = hex_digits[b >> 4];
        out[i * 2 + 1] = hex_digits[b & 0x0F];
    }
    return out;
}

/// `md5($string)` — 32 lower-case hex digits, by value.
pub fn md5(self: String) [32]u8 {
    return hexOf(32, &hash_mod.md5_raw(self.bytes));
}

/// `md5($string, true)` — the 16 raw bytes.
pub fn md5_raw(self: String) [16]u8 {
    return hash_mod.md5_raw(self.bytes);
}

/// `sha1($string)` — 40 lower-case hex digits, by value.
pub fn sha1(self: String) [40]u8 {
    return hexOf(40, &hash_mod.sha1_raw(self.bytes));
}

/// `sha1($string, true)` — the 20 raw bytes.
pub fn sha1_raw(self: String) [20]u8 {
    return hash_mod.sha1_raw(self.bytes);
}

/// `crc32($string)` — CRC-32/ISO-HDLC, the same number PHP prints.
pub fn crc32(self: String) u32 {
    return hash_mod.crc32(self.bytes);
}

// ── multibyte ───────────────────────────────────────────────────────────────
//
// UTF-8 in, UTF-8 out. Undecodable bytes are read as U+FFFD by PHP's
// maximal-subpart rule rather than rejected, so none of these can fail on
// malformed input.

/// `mb_strlen($string)` — the length in CODE POINTS.
pub fn mb_strlen(self: String) usize {
    return mb_mod.mb_strlen(self.bytes);
}

/// `mb_check_encoding($string, 'UTF-8')` — whether every byte decodes.
pub fn mb_check_encoding(self: String) bool {
    return mb_mod.mb_check_encoding(self.bytes);
}

/// `mb_substr($string, $start)` — keep from code point `start` on, in place.
pub fn mb_substr(self: *String, start: isize) void {
    self.keep(mb_mod.mb_substr(self.bytes, start));
}

/// `mb_substr($string, $start, $length)` — a window measured in code points.
pub fn mb_substr_len(self: *String, start: isize, length: ?isize) void {
    self.keep(mb_mod.mb_substr_len(self.bytes, start, length));
}

/// `mb_strpos($haystack, $needle)` — the position in CODE POINTS.
pub fn mb_strpos(self: String, needle: anytype) ?usize {
    return mb_mod.mb_strpos(self.bytes, bytesOf(needle));
}

/// `mb_stripos($haystack, $needle)` — ASCII-only case folding, as PHP's is for
/// the comparison it does here.
pub fn mb_stripos(self: String, needle: anytype) ?usize {
    return mb_mod.mb_stripos(self.bytes, bytesOf(needle));
}

/// `mb_strrpos($haystack, $needle)`.
pub fn mb_strrpos(self: String, needle: anytype) ?usize {
    return mb_mod.mb_strrpos(self.bytes, bytesOf(needle));
}

/// `mb_strripos($haystack, $needle)`.
pub fn mb_strripos(self: String, needle: anytype) ?usize {
    return mb_mod.mb_strripos(self.bytes, bytesOf(needle));
}

/// `mb_substr_count($haystack, $needle)`.
pub fn mb_substr_count(self: String, needle: anytype) error{EmptyNeedle}!usize {
    return mb_mod.mb_substr_count(self.bytes, bytesOf(needle));
}

/// `mb_str_split($string, $length)` — chunks of `length` CODE POINTS, as
/// views. Free the returned array, nothing else.
pub fn mb_str_split(self: String, length: usize) error{ OutOfMemory, InvalidLength }![][]const u8 {
    return mb_mod.mb_str_split(self.allocator, self.bytes, length);
}

/// `mb_strtolower($string)` — full Unicode lower-casing, in place.
pub fn mb_strtolower(self: *String) Allocator.Error!void {
    const out = try mb_mod.mb_strtolower(self.allocator, self.bytes);
    self.become(out);
}

/// `mb_strtoupper($string)` — full Unicode upper-casing. The length can grow:
/// `ß` upper-cases to `SS`, which is why this allocates where `strtoupper`
/// does not.
pub fn mb_strtoupper(self: *String) Allocator.Error!void {
    const out = try mb_mod.mb_strtoupper(self.allocator, self.bytes);
    self.become(out);
}

/// `mb_convert_case($string, $mode)` — `MB_CASE_UPPER`, `MB_CASE_LOWER` or
/// `MB_CASE_TITLE`.
pub fn mb_convert_case(self: *String, mode: CaseMode) Allocator.Error!void {
    const out = try mb_mod.mb_convert_case(self.allocator, self.bytes, mode);
    self.become(out);
}

/// `mb_str_pad($string, $length, $pad_string, $pad_type)` — padding measured
/// in code points, so a column of these lines up.
pub fn mb_str_pad(
    self: *String,
    length: usize,
    pad_string: anytype,
    pad_type: PadType,
) error{ OutOfMemory, EmptyPadString }!void {
    const out = try mb_mod.mb_str_pad(self.allocator, self.bytes, length, bytesOf(pad_string), pad_type);
    self.become(out);
}

/// Reverse by CODE POINT, keeping every character intact. PHP has no
/// `mb_strrev`; this is the function people write when they find out what
/// `strrev` does to UTF-8.
pub fn mb_strrev(self: *String) Allocator.Error!void {
    const out = try mb_mod.mb_strrev(self.allocator, self.bytes);
    self.become(out);
}

/// A code-point iterator over these bytes.
pub fn codepoints(self: String) utf8.Iterator {
    return .{ .s = self.bytes };
}

// ── character classes (queries) ─────────────────────────────────────────────
//
// An EMPTY string is false for every one of these, which is PHP 8's behaviour
// and the opposite of the vacuous-truth answer a reasonable person expects.

/// `ctype_alnum($string)`.
pub fn ctype_alnum(self: String) bool {
    return ctype_mod.ctype_alnum(self.bytes);
}

/// `ctype_alpha($string)`.
pub fn ctype_alpha(self: String) bool {
    return ctype_mod.ctype_alpha(self.bytes);
}

/// `ctype_cntrl($string)`.
pub fn ctype_cntrl(self: String) bool {
    return ctype_mod.ctype_cntrl(self.bytes);
}

/// `ctype_digit($string)` — every byte is `0`-`9`. Note that this is not "is a
/// number": `'-1'` and `'1.5'` are both false.
pub fn ctype_digit(self: String) bool {
    return ctype_mod.ctype_digit(self.bytes);
}

/// `ctype_graph($string)`.
pub fn ctype_graph(self: String) bool {
    return ctype_mod.ctype_graph(self.bytes);
}

/// `ctype_lower($string)`.
pub fn ctype_lower(self: String) bool {
    return ctype_mod.ctype_lower(self.bytes);
}

/// `ctype_print($string)`.
pub fn ctype_print(self: String) bool {
    return ctype_mod.ctype_print(self.bytes);
}

/// `ctype_punct($string)`.
pub fn ctype_punct(self: String) bool {
    return ctype_mod.ctype_punct(self.bytes);
}

/// `ctype_space($string)`.
pub fn ctype_space(self: String) bool {
    return ctype_mod.ctype_space(self.bytes);
}

/// `ctype_upper($string)`.
pub fn ctype_upper(self: String) bool {
    return ctype_mod.ctype_upper(self.bytes);
}

/// `ctype_xdigit($string)`.
pub fn ctype_xdigit(self: String) bool {
    return ctype_mod.ctype_xdigit(self.bytes);
}

// ── tests ───────────────────────────────────────────────────────────────────

const t = std.testing;

test "String is a type, not a namespace" {
    // `src/String.zig` IS the struct: the file's own fields are the type's
    // fields, so `hkm_string.String` can be annotated, nested, stored and passed like
    // any other. The risk this guards against is someone turning the file into
    // a namespace holding `pub const String = struct {…}`, which would still
    // compile here but would make the public name `hkm_string.String.String`.
    const info = @typeInfo(String);
    try t.expectEqual(std.builtin.TypeId.@"struct", @as(std.builtin.TypeId, info));
    try t.expectEqual(@as(usize, 3), info.@"struct".field_names.len);
    try t.expect(@sizeOf(String) > 0);

    // Annotated, and built from a decl literal.
    var annotated: String = .init(t.allocator);
    defer annotated.deinit();
    try t.expectEqual(String, @TypeOf(annotated));

    // Plain struct-initialisation syntax.
    var literal = String{ .allocator = t.allocator };
    defer literal.deinit();
    try t.expect(literal.isEmpty());

    // A field of another struct, and an element of a container.
    const Holder = struct { value: String, maybe: ?String = null };
    const held: Holder = .{ .value = annotated };
    try t.expectEqual(String, @TypeOf(held.value));

    var many: std.ArrayList(String) = .empty;
    defer many.deinit(t.allocator);
    try many.append(t.allocator, literal);
    try t.expectEqual(@as(usize, 1), many.items.len);
}

test "init allocates nothing and deinit is safe on it" {
    var s = String.init(t.allocator);
    defer s.deinit();

    try t.expect(s.isEmpty());
    try t.expectEqual(@as(usize, 0), s.len());
    try t.expectEqual(@as(usize, 0), s.capacity);
    try t.expectEqualStrings("", s.slice());
}

test "from copies, so the source can go away" {
    var buf: [5]u8 = "hello".*;
    var s = try String.from(t.allocator, &buf);
    defer s.deinit();

    @memset(&buf, 'x');
    try t.expectEqualStrings("hello", s.slice());
}

test "adopt takes an allocation over, with no copy" {
    const owned = try t.allocator.dupe(u8, "owned");
    var s = String.adopt(t.allocator, owned);
    defer s.deinit();

    try t.expectEqual(owned.ptr, s.bytes.ptr);
    try t.expectEqualStrings("owned", s.slice());
}

test "adopt pairs with the free functions" {
    const upper = try case_mod.strtoupper(t.allocator, "shout");
    var s = String.adopt(t.allocator, upper);
    defer s.deinit();
    try t.expectEqualStrings("SHOUT", s.slice());
}

test "bytesOf accepts literals, slices and Strings alike" {
    var other = try String.from(t.allocator, "needle");
    defer other.deinit();

    const as_slice: []const u8 = "needle";

    var hay = try String.from(t.allocator, "a needle here");
    defer hay.deinit();

    try t.expectEqual(@as(?usize, 2), hay.strpos("needle"));
    try t.expectEqual(@as(?usize, 2), hay.strpos(as_slice));
    try t.expectEqual(@as(?usize, 2), hay.strpos(other));
    try t.expectEqual(@as(?usize, 2), hay.strpos(&other));
}

test "clone is independent; cloneIn moves allocator" {
    var a = try String.from(t.allocator, "original");
    defer a.deinit();

    var b = try a.clone();
    defer b.deinit();

    a.strtoupper();
    try t.expectEqualStrings("ORIGINAL", a.slice());
    try t.expectEqualStrings("original", b.slice());

    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var c = try b.cloneIn(arena.allocator());
    try t.expectEqualStrings("original", c.slice());
}

test "toOwnedSlice hands the bytes over and empties the String" {
    var s = try String.from(t.allocator, "hand");
    defer s.deinit();
    try s.append("over");

    const owned = try s.toOwnedSlice();
    defer t.allocator.free(owned);

    try t.expectEqualStrings("handover", owned);
    try t.expectEqual(@as(usize, 8), owned.len);
    try t.expect(s.isEmpty());
    try t.expectEqual(@as(usize, 0), s.capacity);
}

test "toOwnedSliceSentinel produces a C string" {
    var s = try String.from(t.allocator, "argv");
    defer s.deinit();

    const z = try s.toOwnedSliceSentinel();
    defer t.allocator.free(z);

    try t.expectEqualStrings("argv", z);
    try t.expectEqual(@as(u8, 0), z.ptr[4]);
    try t.expect(s.isEmpty());
}

test "cStr keeps ownership and does not change the length" {
    var s = try String.from(t.allocator, "path");
    defer s.deinit();

    const z = try s.cStr();
    try t.expectEqualStrings("path", z);
    try t.expectEqual(@as(usize, 4), s.len());
    try t.expectEqual(@as(u8, 0), s.bytes.ptr[4]);

    var back = try String.fromCStr(t.allocator, z.ptr);
    defer back.deinit();
    try t.expectEqualStrings("path", back.slice());
}

test "format writes the bytes for {f}" {
    var s = try String.from(t.allocator, "Grüße");
    defer s.deinit();

    var buf: [64]u8 = undefined;
    const printed = try std.fmt.bufPrint(&buf, "[{f}] {d}", .{ s, s.len() });
    try t.expectEqualStrings("[Grüße] 7", printed);
}

test "eql and eqlIgnoreCase" {
    var s = try String.from(t.allocator, "Hello");
    defer s.deinit();
    var same = try String.from(t.allocator, "hello");
    defer same.deinit();

    try t.expect(s.eql("Hello"));
    try t.expect(!s.eql(same));
    try t.expect(s.eqlIgnoreCase(same));

    var copy = try s.clone();
    defer copy.deinit();
    try t.expectEqual(s.hash(), copy.hash());
}

test "String works as a hash map key" {
    var map: std.HashMapUnmanaged(String, u32, String.MapContext, 80) = .empty;
    defer map.deinit(t.allocator);

    var key = try String.from(t.allocator, "count");
    defer key.deinit();
    try map.put(t.allocator, key, 7);

    var lookup = try String.from(t.allocator, "count");
    defer lookup.deinit();
    try t.expectEqual(@as(?u32, 7), map.get(lookup));
}

// ── the buffer ──────────────────────────────────────────────────────────────

test "append grows, clear keeps the allocation" {
    var s = String.init(t.allocator);
    defer s.deinit();

    for (0..50) |i| try s.appendFmt("{d},", .{i});
    try t.expect(s.str_starts_with("0,1,2,"));
    try t.expect(s.str_ends_with("49,"));

    const kept = s.capacity;
    s.clear();
    try t.expect(s.isEmpty());
    try t.expectEqual(kept, s.capacity);

    s.clearAndFree();
    try t.expectEqual(@as(usize, 0), s.capacity);
}

test "appendByte, appendByteNTimes, appendCodepoint" {
    var s = String.init(t.allocator);
    defer s.deinit();

    try s.appendByte('[');
    try s.appendByteNTimes('-', 3);
    try s.appendCodepoint('é');
    try s.appendCodepoint(0xD800); // a surrogate, substituted
    try s.appendByte(']');

    try t.expectEqualStrings("[---é\u{FFFD}]", s.slice());
}

test "appendSprintf uses PHP's grammar" {
    var s = try String.from(t.allocator, "total: ");
    defer s.deinit();
    try s.appendSprintf("%'*10s|%05.2f", .{ "right", 3.14159 });
    try t.expectEqualStrings("total: *****right|03.14", s.slice());
}

test "insert, prepend and remove" {
    var s = try String.from(t.allocator, "world");
    defer s.deinit();

    try s.prepend("hello ");
    try t.expectEqualStrings("hello world", s.slice());

    try s.insert(5, ",");
    try t.expectEqualStrings("hello, world", s.slice());

    try s.insert(999, "!");
    try t.expectEqualStrings("hello, world!", s.slice());

    s.remove(5, 1);
    try t.expectEqualStrings("hello world!", s.slice());

    s.remove(5, 999); // clamped
    try t.expectEqualStrings("hello", s.slice());

    s.remove(99, 1); // past the end, a no-op
    try t.expectEqualStrings("hello", s.slice());
}

test "replaceRange shorter, longer and the same" {
    var s = try String.from(t.allocator, "abcdefgh");
    defer s.deinit();

    try s.replaceRange(2, 3, "X"); // shorter
    try t.expectEqualStrings("abXfgh", s.slice());

    try s.replaceRange(2, 1, "CDE"); // longer
    try t.expectEqualStrings("abCDEfgh", s.slice());

    try s.replaceRange(0, 2, "AB"); // same length
    try t.expectEqualStrings("ABCDEfgh", s.slice());

    try s.replaceRange(6, 99, ""); // clamped, and a deletion
    try t.expectEqualStrings("ABCDEf", s.slice());
}

test "set replaces the whole content, reusing the buffer" {
    var s = try String.from(t.allocator, "a long initial value");
    defer s.deinit();
    const before = s.capacity;

    try s.set("short");
    try t.expectEqualStrings("short", s.slice());
    try t.expectEqual(before, s.capacity);
}

test "truncate, shrinkToFit and at" {
    var s = try String.from(t.allocator, "abcdef");
    defer s.deinit();
    try s.ensureTotalCapacity(100);

    s.truncate(3);
    try t.expectEqualStrings("abc", s.slice());
    s.truncate(99); // past the end, a no-op
    try t.expectEqualStrings("abc", s.slice());

    s.shrinkToFit();
    try t.expectEqual(@as(usize, 3), s.capacity);

    try t.expectEqual(@as(?u8, 'a'), s.at(0));
    try t.expectEqual(@as(?u8, null), s.at(3));
}

// ── the rules ───────────────────────────────────────────────────────────────

test "rule 1: a string-returning PHP function changes the String in place" {
    var s = try String.from(t.allocator, "  Hello, World  ");
    defer s.deinit();

    s.trim(common.TRIM_DEFAULT);
    try t.expectEqualStrings("Hello, World", s.slice());

    s.strtoupper();
    try t.expectEqualStrings("HELLO, WORLD", s.slice());

    try s.str_replace("WORLD", "ZIG");
    try t.expectEqualStrings("HELLO, ZIG", s.slice());

    try s.append("!");
    try t.expectEqualStrings("HELLO, ZIG!", s.slice());
}

test "rule 2: a non-string PHP function answers and leaves the String alone" {
    var s = try String.from(t.allocator, "The quick brown fox");
    defer s.deinit();

    try t.expectEqual(@as(usize, 19), s.strlen());
    try t.expectEqual(@as(?usize, 4), s.strpos("quick"));
    try t.expectEqual(@as(?usize, null), s.strpos("cat"));
    try t.expect(s.str_contains("brown"));
    try t.expectEqual(Order.lt, s.strcmp("The quick brown fox!"));
    try t.expectEqual(@as(usize, 4), s.str_word_count(""));
    try t.expectEqualStrings("The quick brown fox", s.slice());
}

test "rule 3: a failing method leaves the String exactly as it was" {
    var failing = std.testing.FailingAllocator.init(t.allocator, .{ .fail_index = 1 });
    const a = failing.allocator();

    var s = try String.from(a, "keep me"); // allocation 0 succeeds
    defer s.deinit();

    try t.expectError(error.OutOfMemory, s.str_replace("keep", "drop"));
    try t.expectEqualStrings("keep me", s.slice());
    try t.expectEqual(@as(usize, 7), s.len());
}

test "rule 3 holds for the checked errors too" {
    var s = try String.from(t.allocator, "abc"); // odd length for hex2bin
    defer s.deinit();

    try t.expectError(error.OddLength, s.hex2bin());
    try t.expectEqualStrings("abc", s.slice());

    var dashed = try String.from(t.allocator, "a-b");
    defer dashed.deinit();
    try t.expectError(error.NotAlphanumeric, dashed.str_increment());
    try t.expectEqualStrings("a-b", dashed.slice());

    var csv = try String.from(t.allocator, "a,b");
    defer csv.deinit();
    try t.expectError(error.EmptySeparator, csv.explode(""));
    try t.expectEqualStrings("a,b", csv.slice());
}

test "rule 5: a view survives until the next mutation" {
    var s = try String.from(t.allocator, "key=value");
    defer s.deinit();

    const value = s.strstr("=").?;
    try t.expectEqualStrings("=value", value);
    try t.expectEqualStrings("key", s.strstr_before("=").?);

    // The view points into the String's own bytes, not a copy.
    try t.expectEqual(s.bytes.ptr + 3, value.ptr);
}

// ── in place, no allocation ─────────────────────────────────────────────────

test "the infallible transformations need no allocator at all" {
    var s = try String.from(t.allocator, "\t Hello \n");
    defer s.deinit();
    const buffer = s.bytes.ptr;

    s.trim(common.TRIM_DEFAULT);
    s.strtolower();
    s.ucfirst();
    try t.expectEqualStrings("Hello", s.slice());

    s.strrev();
    try t.expectEqualStrings("olleH", s.slice());
    s.strrev();

    s.str_rot13();
    try t.expectEqualStrings("Uryyb", s.slice());
    s.str_rot13();
    try t.expectEqualStrings("Hello", s.slice());

    s.substr(1);
    try t.expectEqualStrings("ello", s.slice());
    s.substr_len(0, -1);
    try t.expectEqualStrings("ell", s.slice());

    // Not one of those moved the allocation.
    try t.expectEqual(buffer, s.bytes.ptr);
}

test "keep turns any view of our own bytes into a mutation" {
    var s = try String.from(t.allocator, "  padded  ");
    defer s.deinit();

    s.keep(trim_mod.trim(s.slice(), common.TRIM_DEFAULT));
    try t.expectEqualStrings("padded", s.slice());
}

test "ucwords honours PHP's a..z ranges" {
    var s = try String.from(t.allocator, "hello|world here");
    defer s.deinit();
    s.ucwords("|");
    try t.expectEqualStrings("Hello|World here", s.slice());
}

// ── allocating transformations ──────────────────────────────────────────────

test "padding, repetition and wrapping" {
    var s = try String.from(t.allocator, "7");
    defer s.deinit();

    try s.str_pad(3, "0", .left);
    try t.expectEqualStrings("007", s.slice());

    try s.str_repeat(2);
    try t.expectEqualStrings("007007", s.slice());

    try s.str_repeat(0);
    try t.expect(s.isEmpty());

    try s.set("A very long woooooooooooord.");
    try s.wordwrap(8, "\n", true);
    try t.expectEqualStrings("A very\nlong\nwooooooo\nooooord.", s.slice());
}

test "escaping and encoding round trips" {
    var s = try String.from(t.allocator, "<b>5 > 3 & \"ok\"</b>");
    defer s.deinit();

    try s.htmlspecialchars(.quotes);
    try t.expectEqualStrings("&lt;b&gt;5 &gt; 3 &amp; &quot;ok&quot;&lt;/b&gt;", s.slice());
    try s.htmlspecialchars_decode(.quotes);
    try t.expectEqualStrings("<b>5 > 3 & \"ok\"</b>", s.slice());

    try s.strip_tags();
    try t.expectEqualStrings("5 > 3 & \"ok\"", s.slice());

    try s.base64_encode();
    try t.expectEqualStrings("NSA+IDMgJiAib2si", s.slice());
    try s.base64_decode();
    try t.expectEqualStrings("5 > 3 & \"ok\"", s.slice());

    try s.set("a b/c");
    try s.rawurlencode();
    try t.expectEqualStrings("a%20b%2Fc", s.slice());
    try s.rawurldecode();
    try t.expectEqualStrings("a b/c", s.slice());

    try s.bin2hex();
    try t.expectEqualStrings("6120622f63", s.slice());
    try s.hex2bin();
    try t.expectEqualStrings("a b/c", s.slice());
}

test "multibyte methods measure code points" {
    var s = try String.from(t.allocator, "Grüße");
    defer s.deinit();

    try t.expectEqual(@as(usize, 5), s.mb_strlen());
    try t.expectEqual(@as(usize, 7), s.len());
    try t.expect(s.mb_check_encoding());
    try t.expectEqual(@as(?usize, 4), s.mb_strrpos("e"));

    try s.mb_strtoupper();
    try t.expectEqualStrings("GRÜSSE", s.slice()); // ß became SS, so it grew
    try t.expectEqual(@as(usize, 6), s.mb_strlen());

    try s.mb_strtolower();
    try t.expectEqualStrings("grüsse", s.slice());

    s.mb_substr_len(1, 3);
    try t.expectEqualStrings("rüs", s.slice());

    try s.mb_strrev();
    try t.expectEqualStrings("sür", s.slice());
}

test "digests answer by value and never touch the string" {
    var s = try String.from(t.allocator, "hello");
    defer s.deinit();

    try t.expectEqualStrings("5d41402abc4b2a76b9719d911017c592", &s.md5());
    try t.expectEqualStrings("aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d", &s.sha1());
    try t.expectEqual(@as(u32, 907060870), s.crc32());
    try t.expectEqualStrings("H400", &s.soundex());
    try t.expectEqualStrings("hello", s.slice());
}

test "metaphone replaces the word with its key" {
    var s = try String.from(t.allocator, "Thompson");
    defer s.deinit();
    try s.metaphone(0);
    try t.expectEqualStrings("0MPSN", s.slice());
}

// ── collections ─────────────────────────────────────────────────────────────

test "explode gives views, and only the array is freed" {
    var s = try String.from(t.allocator, "/usr/local/bin");
    defer s.deinit();

    const parts = try s.explode("/");
    defer s.allocator.free(parts);

    try t.expectEqual(@as(usize, 4), parts.len);
    try t.expectEqualStrings("", parts[0]);
    try t.expectEqualStrings("usr", parts[1]);
    try t.expectEqualStrings("bin", parts[3]);
    try t.expectEqual(s.bytes.ptr + 1, parts[1].ptr);
}

test "implode is the way back" {
    var s = try String.from(t.allocator, "a-b-c");
    defer s.deinit();

    const parts = try s.explode("-");
    defer s.allocator.free(parts);

    var joined = try String.implode(t.allocator, " + ", parts);
    defer joined.deinit();
    try t.expectEqualStrings("a + b + c", joined.slice());
}

test "str_split and mb_str_split" {
    var s = try String.from(t.allocator, "Grüße");
    defer s.deinit();

    const bytes_in_threes = try s.str_split(3);
    defer s.allocator.free(bytes_in_threes);
    try t.expectEqual(@as(usize, 3), bytes_in_threes.len);

    const chars = try s.mb_str_split(1);
    defer s.allocator.free(chars);
    try t.expectEqual(@as(usize, 5), chars.len);
    try t.expectEqualStrings("ü", chars[2]);
}

test "constructors: fromFmt, fromSprintf, fromRepeat, number_format" {
    var a = try String.fromFmt(t.allocator, "{s}:{d}", .{ "host", 8080 });
    defer a.deinit();
    try t.expectEqualStrings("host:8080", a.slice());

    var b = try String.fromSprintf(t.allocator, "%s is %05.1f%%", .{ "load", 7.28 });
    defer b.deinit();
    try t.expectEqualStrings("load is 007.3%", b.slice());

    var c = try String.fromRepeat(t.allocator, "ab", 3);
    defer c.deinit();
    try t.expectEqualStrings("ababab", c.slice());

    var d = try String.number_format(t.allocator, 1234567.891, 2, ".", ",");
    defer d.deinit();
    try t.expectEqualStrings("1,234,567.89", d.slice());
}

test "a String built in a loop, which is what this type is for" {
    var out = String.init(t.allocator);
    defer out.deinit();

    const rows = [_][]const u8{ "  alpha ", "BETA", " Gamma  " };
    for (rows, 0..) |row, i| {
        if (i != 0) try out.append(", ");

        var cell = try String.from(t.allocator, row);
        defer cell.deinit();
        cell.trim(common.TRIM_DEFAULT);
        cell.strtolower();
        cell.ucfirst();

        try out.append(cell);
    }

    try t.expectEqualStrings("Alpha, Beta, Gamma", out.slice());
}
