//! A runnable tour of the library — every example in the README comes from
//! here, so nothing in the README can drift from what the code does.
//!
//!     zig build example
//!
//! Everything runs under a leak-checking allocator, so the tour also proves
//! that each snippet frees what it owns.

const std = @import("std");
const hkm_string = @import("hkm_string");
const String = hkm_string.String;

var out_buf: [1 << 16]u8 = undefined;
var out: std.Io.Writer = undefined;

fn p(comptime fmt: []const u8, args: anytype) void {
    out.print(fmt ++ "\n", args) catch unreachable;
}

fn section(comptime title: []const u8) void {
    out.print("\n── {s} ──\n", .{title}) catch unreachable;
}

pub fn main() !void {
    var dbg: std.heap.DebugAllocator(.{ .safety = true }) = .init;
    defer if (dbg.deinit() == .leak) @panic("a tour example leaked");
    const a = dbg.allocator();

    out = .fixed(&out_buf);

    try caseAndTrim(a);
    try searching(a);
    try substrings(a);
    try splitJoin(a);
    try replacing(a);
    try formatting(a);
    try wrapping(a);
    try escaping(a);
    try encoding(a);
    try digests(a);
    try comparing(a);
    try unicode(a);
    try classes(a);
    try theType(a);
    try buildingUp(a);
    try interop(a);
    try recipes(a);

    // One write at the end, so the tour reads as one page.
    std.debug.print("{s}", .{out.buffered()});
}

// ── case and trim ───────────────────────────────────────────────────────────

fn caseAndTrim(a: std.mem.Allocator) !void {
    section("case and trim");

    const upper = try hkm_string.strtoupper(a, "hello world");
    defer a.free(upper);
    p("strtoupper          {s}", .{upper});

    const first = try hkm_string.ucfirst(a, "hello world");
    defer a.free(first);
    p("ucfirst             {s}", .{first});

    const words = try hkm_string.ucwords(a, "hELLO wORLD", hkm_string.UCWORDS_DELIMITERS);
    defer a.free(words);
    p("ucwords             {s}   (the rest is left alone, as PHP leaves it)", .{words});

    // trim returns a VIEW: no allocator, nothing to free, cannot fail.
    p("trim                '{s}'", .{hkm_string.trim("  \t padded \n ", hkm_string.TRIM_DEFAULT)});
    p("rtrim               '{s}'", .{hkm_string.rtrim("file.txt...", ".")});
    p("ltrim with a range  '{s}'", .{hkm_string.ltrim("0042abc", "0..9")});
}

// ── searching ───────────────────────────────────────────────────────────────

fn searching(a: std.mem.Allocator) !void {
    _ = a;
    section("searching");

    const hay = "needle in a haystack";

    // ?usize: null is "not found", and cannot be confused with a hit at 0.
    p("strpos              {?d}", .{hkm_string.strpos(hay, "in")});
    p("strpos (missing)    {?d}", .{hkm_string.strpos(hay, "cat")});
    p("strpos at 0         {?d}   (PHP's `false` bug cannot happen here)", .{hkm_string.strpos(hay, "needle")});
    p("stripos             {?d}", .{hkm_string.stripos(hay, "HAYSTACK")});
    p("strrpos             {?d}", .{hkm_string.strrpos("a/b/c/d", "/")});

    // These answer with a view of the subject.
    p("strstr              {?s}", .{hkm_string.strstr("user@example.com", "@")});
    p("strstr_before       {?s}", .{hkm_string.strstr_before("user@example.com", "@")});
    p("strrchr             {?s}", .{hkm_string.strrchr("/usr/local/bin", '/')});
    p("strpbrk             {?s}", .{hkm_string.strpbrk("This is a Simple text", "mi")});

    p("str_contains        {}", .{hkm_string.str_contains(hay, "hay")});
    p("str_starts_with     {}", .{hkm_string.str_starts_with(hay, "needle")});
    p("str_ends_with       {}", .{hkm_string.str_ends_with(hay, "stack")});
    p("substr_count        {d}   (non-overlapping, so 'aaa'/'aa' is 1)", .{try hkm_string.substr_count("aaa", "aa")});
    p("strspn              {d}   (leading bytes that are all digits)", .{hkm_string.strspn("42 is the answer", "0123456789")});
    p("strcspn             {d}   (leading bytes before any of ' .')", .{hkm_string.strcspn("42 is the answer", " .")});

    var tok = hkm_string.Tokenizer.init("a/b;;c");
    p("strtok              {?s} {?s} {?s} {?s}", .{
        tok.strtok("/;"), tok.strtok("/;"), tok.strtok("/;"), tok.strtok("/;"),
    });
}

// ── substrings ──────────────────────────────────────────────────────────────

fn substrings(a: std.mem.Allocator) !void {
    section("substrings");

    // Views again — a substring of bytes you already hold needs no allocation.
    p("substr              '{s}'", .{hkm_string.substr("abcdef", 2)});
    p("substr negative     '{s}'   (counts from the end)", .{hkm_string.substr("abcdef", -2)});
    p("substr_len          '{s}'", .{hkm_string.substr_len("abcdef", 1, 3)});
    p("substr_len neg len  '{s}'   (stop 1 from the end)", .{hkm_string.substr_len("abcdef", 1, -1)});
    p("substr clamps       '{s}'   (out of range clamps, as PHP's does)", .{hkm_string.substr("abc", -99)});

    const spliced = try hkm_string.substr_replace(a, "2026-01-15", "12", 5, 2);
    defer a.free(spliced);
    p("substr_replace      {s}", .{spliced});

    const chunks = try hkm_string.str_split(a, "abcdefgh", 3);
    defer a.free(chunks); // only the array: the chunks are views
    p("str_split           {s} {s} {s}", .{ chunks[0], chunks[1], chunks[2] });
}

// ── splitting and joining ───────────────────────────────────────────────────

fn splitJoin(a: std.mem.Allocator) !void {
    section("splitting and joining");

    const parts = try hkm_string.explode(a, "/", "/usr/local/bin");
    defer a.free(parts); // the pieces are views into the subject
    p("explode             {d} pieces, first is empty: {}", .{ parts.len, parts[0].len == 0 });

    const limited = try hkm_string.explode_limit(a, ",", "a,b,c,d", 2);
    defer a.free(limited);
    p("explode_limit 2     '{s}' + '{s}'   (the rest stays whole)", .{ limited[0], limited[1] });

    const dropped = try hkm_string.explode_limit(a, ",", "a,b,c,d", -1);
    defer a.free(dropped);
    p("explode_limit -1    {d} pieces   (a negative limit drops from the end)", .{dropped.len});

    const joined = try hkm_string.implode(a, " > ", parts[1..]);
    defer a.free(joined);
    p("implode             {s}", .{joined});

    const row = try hkm_string.str_getcsv(a, "a,\"b,c\",\"say \"\"hi\"\"\"", ',', '"', null);
    defer row.deinit(a); // each field IS allocated here: unescaping rewrites bytes
    p("str_getcsv          [{s}] [{s}] [{s}]", .{ row.fields[0], row.fields[1], row.fields[2] });
}

// ── replacing ───────────────────────────────────────────────────────────────

fn replacing(a: std.mem.Allocator) !void {
    section("replacing");

    const once = try hkm_string.str_replace(a, "World", "Zig", "Hello World");
    defer a.free(once);
    p("str_replace         {s}", .{once});

    var count: usize = 0;
    const counted = try hkm_string.str_replace_counted(a, "a", "x", "banana", &count);
    defer a.free(counted);
    p("str_replace_counted {s} ({d} replaced)", .{ counted, count });

    const many = try hkm_string.str_replace_many(
        a,
        &.{ "{name}", "{day}" },
        &.{ "Ada", "Tuesday" },
        "Hi {name}, see you {day}.",
    );
    defer a.free(many);
    p("str_replace_many    {s}", .{many});

    const folded = try hkm_string.str_ireplace(a, "WORLD", "Zig", "Hello world");
    defer a.free(folded);
    p("str_ireplace        {s}   (matches any case, replaces verbatim)", .{folded});

    const mapped = try hkm_string.strtr(a, "hello", "el", "ip");
    defer a.free(mapped);
    p("strtr               {s}   (byte for byte)", .{mapped});

    // The longest key wins, and replaced text is never rescanned — so this
    // cannot loop on itself the way chained str_replace calls can.
    const paired = try hkm_string.strtr_pairs(a, "hi all", &.{
        .{ "hi", "hello" },
        .{ "hi all", "good day" },
    });
    defer a.free(paired);
    p("strtr_pairs         {s}   (longest key wins)", .{paired});

    const rot = try hkm_string.str_rot13(a, "Hello");
    defer a.free(rot);
    p("str_rot13           {s}   (its own inverse)", .{rot});

    const next = try hkm_string.str_increment(a, "Az");
    defer a.free(next);
    const carried = try hkm_string.str_increment(a, "zz");
    defer a.free(carried);
    p("str_increment       Az -> {s}, zz -> {s}", .{ next, carried });
}

// ── formatting ──────────────────────────────────────────────────────────────

fn formatting(a: std.mem.Allocator) !void {
    section("formatting");

    const basic = try hkm_string.sprintf(a, "%s scored %d%%", .{ "Ada", 97 });
    defer a.free(basic);
    p("sprintf             {s}", .{basic});

    const widths = try hkm_string.sprintf(a, "[%5d][%-5d][%05d][%+d]", .{ 42, 42, 42, 42 });
    defer a.free(widths);
    p("widths and flags    {s}", .{widths});

    const padded = try hkm_string.sprintf(a, "[%'x10s][%'*10.3f]", .{ "right", 3.14159 });
    defer a.free(padded);
    p("custom pad char     {s}", .{padded});

    const positional = try hkm_string.sprintf(a, "%2$s, %1$s! %1$s again.", .{ "world", "Hello" });
    defer a.free(positional);
    p("positional args     {s}", .{positional});

    const radix = try hkm_string.sprintf(a, "%b %o %x %X", .{ 255, 255, 255, 255 });
    defer a.free(radix);
    p("radix               {s}", .{radix});

    const floats = try hkm_string.sprintf(a, "%f | %.2f | %e | %g", .{ 1.5, 1234.5678, 1234.5678, 0.00001234 });
    defer a.free(floats);
    p("floats              {s}", .{floats});

    // PHP converts the EXACT binary value and breaks a tie to the EVEN digit.
    const ties = try hkm_string.sprintf(a, "%.2f %.2f %.0f %.0f", .{ 1.125, 2.375, 2.5, 3.5 });
    defer a.free(ties);
    p("exact ties          {s}   (to even — PHP's rule, not Zig's)", .{ties});

    const exact = try hkm_string.sprintf(a, "%f", .{1e25});
    defer a.free(exact);
    p("exact above 2^53    {s}", .{exact});

    const money = try hkm_string.number_format(a, 1234567.891, 2, ".", ",");
    defer a.free(money);
    const euro = try hkm_string.number_format(a, 1234567.891, 2, ",", " ");
    defer a.free(euro);
    p("number_format       {s}  /  {s}", .{ money, euro });

    // And number_format rounds the OTHER way — half away from zero. Both are PHP.
    const nf_tie = try hkm_string.number_format(a, 1.125, 2, ".", "");
    defer a.free(nf_tie);
    p("number_format tie   {s}    (half away from zero, unlike %.2f above)", .{nf_tie});

    // vsprintf takes the argument list at runtime.
    const args = [_]hkm_string.Arg{ .{ .str = "runtime" }, .{ .int = 7 } };
    const v = try hkm_string.vsprintf(a, "%s list of %d", &args);
    defer a.free(v);
    p("vsprintf            {s}", .{v});
}

// ── wrapping and counting ───────────────────────────────────────────────────

fn wrapping(a: std.mem.Allocator) !void {
    section("wrapping and counting");

    const wrapped = try hkm_string.wordwrap(a, "The quick brown fox jumped over the lazy dog", 15, "\n", true);
    defer a.free(wrapped);
    var lines = std.mem.splitScalar(u8, wrapped, '\n');
    p("wordwrap            {s}", .{lines.next().?});
    while (lines.next()) |line| p("                    {s}", .{line});

    const brs = try hkm_string.nl2br(a, "one\ntwo", false);
    defer a.free(brs);
    const shown = try hkm_string.str_replace(a, "\n", "\\n", brs); // show the break, do not obey it
    defer a.free(shown);
    p("nl2br               {s}   (the newline is KEPT, the tag goes before it)", .{shown});

    const split = try hkm_string.chunk_split(a, "abcdefgh", 3, "-");
    defer a.free(split);
    p("chunk_split         {s}", .{split});

    p("str_word_count      {d}", .{hkm_string.str_word_count("Hello wonderful world", "")});

    const found = try hkm_string.str_word_count_positions(a, "Hello big world", "");
    defer a.free(found);
    p("…_positions         ", .{});
    for (found) |w| p("                    {d}: {s}", .{ w.offset, w.word });

    const freq = hkm_string.count_chars("hello");
    p("count_chars         l appears {d} times, z {d}", .{ freq['l'], freq['z'] });

    const used = try hkm_string.count_chars_used(a, "hello");
    defer a.free(used);
    p("count_chars_used    {s}", .{used});
}

// ── escaping and markup ─────────────────────────────────────────────────────

fn escaping(a: std.mem.Allocator) !void {
    section("escaping and markup");

    const esc = try hkm_string.htmlspecialchars(a, "<b>5 > 3 & \"ok\"</b>", hkm_string.ENT_QUOTES);
    defer a.free(esc);
    p("htmlspecialchars    {s}", .{esc});

    const back = try hkm_string.htmlspecialchars_decode(a, esc, hkm_string.ENT_QUOTES);
    defer a.free(back);
    p("…_decode            {s}", .{back});

    const ents = try hkm_string.htmlentities(a, "Grüße & co", hkm_string.ENT_QUOTES);
    defer a.free(ents);
    p("htmlentities        {s}", .{ents});

    const decoded = try hkm_string.html_entity_decode(a, "caf&eacute; &amp; &#x1F600;", hkm_string.ENT_QUOTES);
    defer a.free(decoded);
    p("html_entity_decode  {s}", .{decoded});

    // Not a sanitiser — PHP's manual says so, and this is a faithful port.
    const stripped = try hkm_string.strip_tags(a, "<p>Hello <b>there</b></p>");
    defer a.free(stripped);
    p("strip_tags          {s}", .{stripped});

    const kept = try hkm_string.strip_tags_allowed(a, "<p>Hello <b>there</b></p>", "<b>");
    defer a.free(kept);
    p("strip_tags_allowed  {s}", .{kept});

    const slashed = try hkm_string.addslashes(a, "O'Reilly said \"hi\"");
    defer a.free(slashed);
    p("addslashes          {s}", .{slashed});

    const meta = try hkm_string.quotemeta(a, "1+1=2?");
    defer a.free(meta);
    p("quotemeta           {s}", .{meta});
}

// ── encodings ───────────────────────────────────────────────────────────────

fn encoding(a: std.mem.Allocator) !void {
    section("encodings");

    const hex = try hkm_string.bin2hex(a, "Zig");
    defer a.free(hex);
    const unhex = try hkm_string.hex2bin(a, hex);
    defer a.free(unhex);
    p("bin2hex / hex2bin   {s} -> {s}", .{ hex, unhex });

    const b64 = try hkm_string.base64_encode(a, "Hello, World");
    defer a.free(b64);
    const unb64 = try hkm_string.base64_decode(a, b64);
    defer a.free(unb64);
    p("base64              {s} -> {s}", .{ b64, unb64 });

    const url = try hkm_string.urlencode(a, "a b&c=d");
    defer a.free(url);
    const raw = try hkm_string.rawurlencode(a, "a b&c=d");
    defer a.free(raw);
    p("urlencode           {s}   (a space is '+')", .{url});
    p("rawurlencode        {s}   (a space is '%20' — use this in a path)", .{raw});

    const qp = try hkm_string.quoted_printable_encode(a, "Grüße");
    defer a.free(qp);
    p("quoted_printable    {s}", .{qp});

    const uu = try hkm_string.convert_uuencode(a, "Zig");
    defer a.free(uu);
    p("convert_uuencode    {s}", .{std.mem.trimEnd(u8, uu, "\n`")});
}

// ── digests ─────────────────────────────────────────────────────────────────

fn digests(a: std.mem.Allocator) !void {
    section("digests (checksums only — never passwords)");

    const m = try hkm_string.md5(a, "hello");
    defer a.free(m);
    p("md5                 {s}", .{m});

    const s1 = try hkm_string.sha1(a, "hello");
    defer a.free(s1);
    p("sha1                {s}", .{s1});

    p("crc32               {d}", .{hkm_string.crc32("hello")});
}

// ── comparing and matching ──────────────────────────────────────────────────

fn comparing(a: std.mem.Allocator) !void {
    section("comparing and matching");

    // Order, not a signed int, so the sense cannot be read backwards.
    p("strcmp              {s}", .{@tagName(hkm_string.strcmp("apple", "banana"))});
    p("strcasecmp          {s}", .{@tagName(hkm_string.strcasecmp("HELLO", "hello"))});
    p("strnatcmp           img12 vs img2 is {s}   (natural order)", .{@tagName(hkm_string.strnatcmp("img12", "img2"))});
    p("strcmp              img12 vs img2 is {s}   (byte order)", .{@tagName(hkm_string.strcmp("img12", "img2"))});

    // Sorting a real list naturally.
    var files = [_][]const u8{ "img12.png", "img10.png", "img2.png", "img1.png" };
    std.mem.sort([]const u8, &files, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return hkm_string.strnatcmp(x, y) == .lt;
        }
    }.lessThan);
    p("natural sort        {s} {s} {s} {s}", .{ files[0], files[1], files[2], files[3] });

    p("levenshtein         {d}", .{try hkm_string.levenshtein(a, "kitten", "sitting")});
    p("similar_text        {d}", .{hkm_string.similar_text("World", "Word")});

    var percent: f64 = 0;
    const common = hkm_string.similar_text_percent("Hello", "World", &percent);
    p("…_percent           {d} chars, {d:.1}%", .{ common, percent });

    const sx = hkm_string.soundex("Robert");
    const sx2 = hkm_string.soundex("Rupert");
    p("soundex             Robert={s} Rupert={s}   (same, so they sound alike)", .{ sx, sx2 });

    const mp = try hkm_string.metaphone(a, "Thompson", 0);
    defer a.free(mp);
    p("metaphone           {s}", .{mp});
}

// ── unicode ─────────────────────────────────────────────────────────────────

fn unicode(a: std.mem.Allocator) !void {
    section("unicode (mb_*)");

    const word = "Grüße";
    p("strlen vs mb_strlen {d} bytes, {d} characters", .{ word.len, hkm_string.mb_strlen(word) });
    p("mb_substr           '{s}'   (characters, not bytes)", .{hkm_string.mb_substr_len(word, 1, 3)});
    p("mb_strpos           {?d}", .{hkm_string.mb_strpos(word, "ß")});
    p("mb_check_encoding   {} / {}", .{ hkm_string.mb_check_encoding(word), hkm_string.mb_check_encoding("a\xFFb") });

    const up = try hkm_string.mb_strtoupper(a, word);
    defer a.free(up);
    p("mb_strtoupper       {s}   (ß becomes SS, so the length GROWS)", .{up});

    const title = try hkm_string.mb_convert_case(a, "él niño", .title);
    defer a.free(title);
    p("mb_convert_case     {s}", .{title});

    const chars = try hkm_string.mb_str_split(a, word, 1);
    defer a.free(chars);
    p("mb_str_split        {d} characters, the third is '{s}'", .{ chars.len, chars[2] });

    const rev = try hkm_string.mb_strrev(a, word);
    defer a.free(rev);
    const byte_rev = try hkm_string.strrev(a, word);
    defer a.free(byte_rev);
    p("mb_strrev           {s}   (strrev would give {d} broken bytes)", .{ rev, byte_rev.len });

    const col = try hkm_string.mb_str_pad(a, word, 8, ".", hkm_string.STR_PAD_RIGHT);
    defer a.free(col);
    p("mb_str_pad          [{s}]   (padded to 8 CHARACTERS, so columns line up)", .{col});
}

// ── character classes ───────────────────────────────────────────────────────

fn classes(a: std.mem.Allocator) !void {
    _ = a;
    section("character classes");

    p("ctype_digit         '0123' {} / '-1' {}   (not 'is a number')", .{ hkm_string.ctype_digit("0123"), hkm_string.ctype_digit("-1") });
    p("ctype_alpha         {}", .{hkm_string.ctype_alpha("abcDEF")});
    p("ctype_alnum         'abc 123' is {}   (the space fails it)", .{hkm_string.ctype_alnum("abc 123")});
    p("ctype_xdigit        {}", .{hkm_string.ctype_xdigit("1A2b")});
    p("the empty string    {}   (false for every ctype_*, as in PHP 8)", .{hkm_string.ctype_digit("")});
}

// ── the String type ─────────────────────────────────────────────────────────

fn theType(a: std.mem.Allocator) !void {
    section("the String type");

    // One defer covers every operation that follows it.
    var s = try String.from(a, "  the QUICK brown fox  ");
    defer s.deinit();

    s.trim(hkm_string.TRIM_DEFAULT); // no allocation, cannot fail
    s.strtolower(); // no allocation, cannot fail
    s.ucwords(hkm_string.UCWORDS_DELIMITERS); // no allocation, cannot fail
    try s.str_replace("Fox", "Zig");
    try s.append("!");
    p("a pipeline          {f}", .{s});

    // Questions answer without touching the subject.
    p("queries             len {d}, strpos {?d}, contains {}", .{
        s.len(), s.strpos("Brown"), s.str_contains("Zig"),
    });

    // Digests answer by VALUE: no allocation, nothing overwritten.
    p("digests by value    md5 {s}…  crc32 {d}", .{ s.md5()[0..8], s.crc32() });

    // Arguments are anything string-shaped: a literal, a slice, another String.
    var needle = try String.from(a, "Brown");
    defer needle.deinit();
    const as_slice: []const u8 = "Brown";
    p("any string shape    {?d} {?d} {?d}", .{ s.strpos("Brown"), s.strpos(as_slice), s.strpos(needle) });

    // clone first when you want to keep the original.
    var shouted = try s.clone();
    defer shouted.deinit();
    shouted.strtoupper();
    p("clone then mutate   {f}  /  {f}", .{ s, shouted });

    // A failing method changes nothing.
    var hex = try String.from(a, "abc");
    defer hex.deinit();
    hex.hex2bin() catch |err| p("a failure is safe   {s}, and the value is still '{f}'", .{ @errorName(err), hex });
}

fn buildingUp(a: std.mem.Allocator) !void {
    section("building a String up");

    var report = String.init(a); // allocates nothing yet
    defer report.deinit();

    const rows = [_]struct { name: []const u8, amount: f64 }{
        .{ .name = "coffee", .amount = 4.5 },
        .{ .name = "beans", .amount = 12.25 },
        .{ .name = "mug", .amount = 9.0 },
    };

    var total: f64 = 0;
    for (rows) |row| {
        var label = try String.from(a, row.name);
        defer label.deinit();
        label.ucfirst();
        try label.str_pad(10, ".", hkm_string.STR_PAD_RIGHT);

        try report.append(label);
        try report.appendSprintf("%8.2f\n", .{row.amount}); // PHP's grammar
        total += row.amount;
    }
    try report.appendFmt("{s: <10}{d: >8.2}\n", .{ "TOTAL", total }); // Zig's grammar

    var it = std.mem.splitScalar(u8, std.mem.trimEnd(u8, report.slice(), "\n"), '\n');
    p("built in a loop     {s}", .{it.next().?});
    while (it.next()) |line| p("                    {s}", .{line});

    // Buffer operations PHP has no name for.
    var edit = try String.from(a, "abcdefgh");
    defer edit.deinit();
    try edit.insert(2, "--");
    edit.remove(0, 1);
    try edit.replaceRange(0, 3, "XY");
    edit.truncate(6);
    p("insert/remove/…     {f}", .{edit});

    // clear keeps the allocation, for the next pass round a loop.
    const before = edit.capacity;
    edit.clear();
    p("clear               empty: {}, capacity kept: {}", .{ edit.isEmpty(), edit.capacity == before });
}

// ── interop ─────────────────────────────────────────────────────────────────

fn interop(a: std.mem.Allocator) !void {
    section("getting bytes in and out");

    // adopt: wrap bytes you already own — including any free function's result.
    var adopted = String.adopt(a, try hkm_string.strtoupper(a, "shout"));
    defer adopted.deinit();
    p("adopt               {f}   (no copy: it takes the allocation over)", .{adopted});

    // slice: borrow, free nothing. This is what the free functions take.
    var s = try String.from(a, "  borrowed  ");
    defer s.deinit();
    p("slice               '{s}'", .{hkm_string.trim(s.slice(), hkm_string.TRIM_DEFAULT)});

    // cStr: a NUL past the end, ownership retained.
    var path = try String.from(a, "/etc/hosts");
    defer path.deinit();
    const z = try path.cStr();
    p("cStr                {s} (len still {d}, NUL at [{d}])", .{ z, path.len(), z.len });

    // toOwnedSlice: hand the allocation over and leave the String empty.
    var handover = try String.from(a, "handed over");
    defer handover.deinit();
    const owned = try handover.toOwnedSlice();
    defer a.free(owned);
    p("toOwnedSlice        '{s}' — the String is now {d} bytes", .{ owned, handover.len() });

    // A String is a hash-map key.
    var seen: std.HashMapUnmanaged(String, u32, String.MapContext, 80) = .empty;
    defer seen.deinit(a);
    var key = try String.from(a, "visits");
    defer key.deinit();
    try seen.put(a, key, 3);
    var lookup = try String.from(a, "visits");
    defer lookup.deinit();
    p("as a map key        {?d}   (looked up by a different String, equal bytes)", .{seen.get(lookup)});

    // Sorting Strings naturally.
    var names = [_]String{
        try String.from(a, "file10"),
        try String.from(a, "file2"),
        try String.from(a, "file1"),
    };
    defer for (&names) |*n| n.deinit();
    std.mem.sort(String, &names, {}, struct {
        fn lessThan(_: void, x: String, y: String) bool {
            return x.strnatcmp(y) == .lt;
        }
    }.lessThan);
    p("sorting Strings     {f} {f} {f}", .{ names[0], names[1], names[2] });
}

// ── recipes ─────────────────────────────────────────────────────────────────
//
// Whole tasks rather than single calls, because that is how the library is
// actually used.

fn recipes(a: std.mem.Allocator) !void {
    section("recipe: a URL slug");

    {
        var slug = try String.from(a, "  Héllo, World! Zig & PHP (2026)  ");
        defer slug.deinit();

        slug.trim(hkm_string.TRIM_DEFAULT);
        try slug.mb_strtolower(); // Unicode-aware, so É becomes é
        try slug.str_replace_many(
            &.{ "é", "è", "ü", "ß", " & " },
            &.{ "e", "e", "u", "ss", " and " },
        );
        // Drop everything that is not a word byte, then squeeze the gaps.
        var clean = String.init(a);
        defer clean.deinit();
        for (slug.slice()) |b| {
            if (std.ascii.isAlphanumeric(b)) try clean.appendByte(b) else try clean.appendByte('-');
        }
        while (clean.str_contains("--")) try clean.str_replace("--", "-");
        clean.trim("-");
        p("slug                {f}", .{clean});
    }

    section("recipe: an aligned table");

    {
        const Row = struct { sku: []const u8, name: []const u8, qty: u32, price: f64 };
        const rows = [_]Row{
            .{ .sku = "A-1", .name = "Espresso beans", .qty = 3, .price = 12.5 },
            .{ .sku = "B-22", .name = "Grüße mug", .qty = 12, .price = 9.0 },
            .{ .sku = "C-333", .name = "Filter papers", .qty = 250, .price = 0.08 },
        };

        var table = String.init(a);
        defer table.deinit();
        var total: f64 = 0;

        for (rows) |row| {
            // mb_str_pad counts CHARACTERS, so a column with 'ü' in it still
            // lines up; str_pad would be one byte out.
            var name = try String.from(a, row.name);
            defer name.deinit();
            try name.mb_str_pad(16, " ", hkm_string.STR_PAD_RIGHT);

            const amount = @as(f64, @floatFromInt(row.qty)) * row.price;
            total += amount;

            var money = try String.number_format(a, amount, 2, ".", ",");
            defer money.deinit();
            try money.str_pad(9, " ", hkm_string.STR_PAD_LEFT);

            try table.appendSprintf("%-6s", .{row.sku});
            try table.append(name);
            try table.appendSprintf("%4d x ", .{row.qty});
            try table.append(money);
            try table.appendByte('\n');
        }

        var grand = try String.number_format(a, total, 2, ".", ",");
        defer grand.deinit();
        try table.appendSprintf("%-22s%12s\n", .{ "", grand.slice() });

        var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, table.slice(), "\n"), '\n');
        p("table               {s}", .{lines.next().?});
        while (lines.next()) |line| p("                    {s}", .{line});
    }

    section("recipe: reading a CSV line");

    {
        const line = "7,\"Beans, dark roast\",12.50,\"says \"\"strong\"\"\"";
        const row = try hkm_string.str_getcsv(a, line, ',', '"', null);
        defer row.deinit(a);
        for (row.fields, 0..) |field, i| p("field {d}             {s}", .{ i, field });
    }

    section("recipe: a tiny template");

    {
        var page = try String.from(a, "Hi {{name}}, you have {{count}} new {{thing}}.");
        defer page.deinit();

        var count = try String.number_format(a, 1203, 0, ".", ",");
        defer count.deinit();

        // strtr_pairs applies every key in one pass and never rescans its own
        // output, so a value containing "{{name}}" cannot be re-expanded.
        try page.strtr_pairs(&.{
            .{ "{{name}}", "Ada" },
            .{ "{{count}}", count.slice() },
            .{ "{{thing}}", "messages" },
        });
        p("rendered            {f}", .{page});
    }

    section("recipe: word frequency");

    {
        const text = "the quick brown fox jumps over the lazy dog the fox";
        const words = try hkm_string.str_word_count_words(a, text, "");
        defer a.free(words);

        var counts: std.StringHashMapUnmanaged(usize) = .empty;
        defer counts.deinit(a);
        for (words) |w| {
            const gop = try counts.getOrPut(a, w);
            gop.value_ptr.* = if (gop.found_existing) gop.value_ptr.* + 1 else 1;
        }
        p("words               {d} total, {d} distinct", .{ words.len, counts.count() });
        p("the / fox           {?d} / {?d}", .{ counts.get("the"), counts.get("fox") });
    }

    section("recipe: a fuzzy name match");

    {
        const typed = "Jonathon Smyth";
        const names = [_][]const u8{ "Jonathan Smith", "Joan Smithers", "Jon Snow" };

        var best: []const u8 = "";
        var best_distance: usize = std.math.maxInt(usize);
        for (names) |name| {
            const d = try hkm_string.levenshtein(a, typed, name);
            if (d < best_distance) {
                best_distance = d;
                best = name;
            }
        }
        p("closest to '{s}'", .{typed});
        p("                    {s} (distance {d})", .{ best, best_distance });

        // soundex agrees for names that merely SOUND alike.
        p("soundex             Smyth={s} Smith={s}", .{ hkm_string.soundex("Smyth"), hkm_string.soundex("Smith") });
    }

    section("recipe: safe HTML output");

    {
        const untrusted = "<script>alert('xss')</script> & \"quotes\"";
        var safe = try String.from(a, untrusted);
        defer safe.deinit();
        try safe.htmlspecialchars(hkm_string.ENT_QUOTES);
        p("escaped             {f}", .{safe});
        p("note                strip_tags is NOT a sanitiser — escape, do not filter", .{});
    }
}
