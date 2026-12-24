<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <img src="assets/logo.svg" alt="hkm-string" width="320">
  </picture>
</p>

# hkm-string — PHP's string library, in Zig

**Every string function PHP has, named the way PHP names it, behaving the way
PHP 8.6.1 actually behaves** — plus an owning `String` type so you can stop
writing `defer allocator.free(…)` after every line.

[![CI](https://github.com/AlfaCode-Team/hkm-string/actions/workflows/ci.yml/badge.svg)](https://github.com/AlfaCode-Team/hkm-string/actions/workflows/ci.yml)
[![Zig 0.17.1](https://img.shields.io/badge/zig-0.17.1-F7A41D?logo=zig&logoColor=white)](https://ziglang.org/download/)
[![PHP parity 248/248](https://img.shields.io/badge/PHP%20parity-248%2F248-777BB4?logo=php&logoColor=white)](test/golden.txt)
[![dependencies 0](https://img.shields.io/badge/dependencies-0-success)](build.zig.zon)
[![Licence MIT](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

```zig
const hkm_string = @import("hkm_string");

// Free functions: PHP's names, Zig's memory rules.
const shout = try hkm_string.strtoupper(allocator, "hello");   // "HELLO"
defer allocator.free(shout);

const name = hkm_string.trim(raw, hkm_string.TRIM_DEFAULT);      // a view — nothing to free
if (hkm_string.strpos("needle in a haystack", "in")) |at| { … }  // 7, or null

// Or the type, when you are building something up.
var s = try hkm_string.String.from(allocator, "  the QUICK brown fox  ");
defer s.deinit();                 // one defer covers everything below
s.trim(hkm_string.TRIM_DEFAULT);  // no allocation, cannot fail
s.strtolower();                   // no allocation, cannot fail
s.ucwords(hkm_string.UCWORDS_DELIMITERS);
try s.str_replace("Fox", "Zig");
std.debug.print("{f}\n", .{s});     // The Quick Brown Zig
```

**141 functions** · **182 methods** on `String` · **122 unit tests** ·
**248 answers recorded from a real PHP** · ~87,000 differential float cases ·
builds for Linux, macOS, Windows and WASI

---

## Contents

- [Why this exists](#why-this-exists)
- [Install](#install)
- [Two surfaces, one vocabulary](#two-surfaces-one-vocabulary)
- [Cookbook](#cookbook) — [case & trim](#case-and-trim) · [searching](#searching) · [substrings](#substrings) · [splitting & joining](#splitting-and-joining) · [replacing](#replacing) · [formatting](#formatting) · [wrapping & counting](#wrapping-and-counting) · [HTML & escaping](#html-and-escaping) · [encodings](#encodings) · [digests](#digests) · [comparing & matching](#comparing-and-matching) · [Unicode](#unicode) · [character classes](#character-classes)
- [The `String` type](#the-string-type)
- [Recipes](#recipes) — [slug](#a-url-slug) · [table](#an-aligned-table) · [CSV](#reading-a-csv-line) · [template](#a-tiny-template) · [word frequency](#word-frequency) · [fuzzy match](#a-fuzzy-name-match) · [safe HTML](#safe-html-output)
- [The five conventions](#the-five-conventions)
- [Behaviours worth knowing](#behaviours-worth-knowing)
- [How it is held to PHP](#how-it-is-held-to-php)
- [Known gaps](#known-gaps)
- [Function index](#function-index)
- [Layout and commands](#layout-and-commands)
- [Contributing](#contributing)
- [Licence](#licence)

---

## Why this exists

Three reasons, in the order they matter.

**1. The names are the documentation.** If you have written PHP, you already
know this library: `str_pad`, `ucwords`, `number_format`, `htmlspecialchars`,
`strnatcmp`. There is nothing to learn and no new vocabulary to argue about.

**2. The behaviour is PHP's, not the manual's, and it is pinned to a version.**
Those are different things. PHP's manual says `trim` strips `" \n\r\t\v\x00"`;
on **8.6** it also strips the form feed, which php-src's own comment has said
for years, and on **8.4** it does not. A parity suite found that, and it is why
every claim here names 8.6.1 rather than "PHP". Same story for `strspn`, which
does *not* accept `'0..9'` ranges even though `trim` and `ucwords` do.

**3. Zig can do better than PHP in the places PHP had no choice.** PHP must copy
a string to return part of one; Zig can return a view. PHP returns `false` for
"not found", which is why `strpos($h, $n) == 0` is the most-repeated bug in the
language; Zig has `?usize`. PHP returns a signed int from `strcmp`; Zig has
`std.math.Order`. None of that changes a single result — it changes what you can
get wrong.

---

## Install

```sh
zig fetch --save git+https://github.com/AlfaCode-Team/hkm-string#v0.1.0
```

Pin the tag, as above, and your build is reproducible. Drop the `#v0.1.0` to
track `main` instead, which is where unreleased work lands.

```zig
// build.zig
const dep = b.dependency("hkm_string", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("hkm_string", dep.module("hkm_string"));
```

Or, for a checkout sitting beside yours, with no package manager involved:

```zig
const hkm_string = b.createModule(.{
    .root_source_file = b.path("../hkm-string/src/root.zig"),
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("hkm_string", hkm_string);
```

**One name throughout** — the repository, the package, the module and the
installed library all say `hkm-string` (`hkm_string` where an identifier cannot
take a hyphen):

```zig
const hkm_string = @import("hkm_string");
hkm_string.strtoupper(a, "hello");
hkm_string.String.from(a, "x");
```

Bind it to whatever you like, though — `dep.module("hkm_string")` is the
module, and the name on your side of `const … =` is yours. The examples below
spell it out in full so there is no doubt where a function comes from.

Builds for x86-64 and aarch64 Linux (gnu and musl), Windows, macOS and
wasm32-wasi; all four optimize modes are tested.

---

## Two surfaces, one vocabulary

The same functions are reachable two ways, and you can mix them freely in one
file.

| | **Free functions** | **`String` methods** |
|---|---|---|
| Call | `hkm_string.strtoupper(a, s)` | `s.strtoupper()` |
| Memory | you pass an allocator, you free the result | the String owns its bytes |
| Views | `trim`, `substr`, `strstr` return views — no allocator, cannot fail | the same work happens **in place** — no allocation, cannot fail |
| Best for | one-off work on bytes you already have | anything you build up, pass around or change |

Going between them is free: `s.slice()` hands any free function the bytes, and
`String.adopt(a, bytes)` wraps anything that already returns owned bytes.

```zig
// A free function's result, adopted by the type — no copy.
var s = String.adopt(a, try hkm_string.strtoupper(a, "shout"));
defer s.deinit();

// The type's bytes, borrowed by a free function — no copy either.
const inner = hkm_string.trim(s.slice(), hkm_string.TRIM_DEFAULT);
```

---

## Cookbook

Every snippet below is lifted from [`examples/tour.zig`](examples/tour.zig), and
every output is what that program actually prints. Run it yourself:

```sh
zig build example
```

### case and trim

```zig
try hkm_string.strtoupper(a, "hello world")  // HELLO WORLD
try hkm_string.ucfirst(a, "hello world")     // Hello world
try hkm_string.ucwords(a, "hELLO wORLD", hkm_string.UCWORDS_DELIMITERS)
                                                      // HELLO WORLD  ← see below

hkm_string.trim("  \t padded \n ", hkm_string.TRIM_DEFAULT)  // padded     (a view)
hkm_string.rtrim("file.txt...", ".")                         // file.txt   (a view)
hkm_string.ltrim("0042abc", "0..9")                          // abc        (a `..` range)
```

`ucwords` upper-cases the byte after each separator and **leaves the rest
alone** — PHP does not lower-case the remainder, so `hELLO` becomes `HELLO`, not
`Hello`. Lower-case first if that is what you meant.

`trim`, `ltrim` and `rtrim` return a **view** of the subject: no allocator, no
`defer`, and they cannot fail. The character list understands PHP's `a..z` range
syntax here — but not in `strspn`, which skips `php_charmask` entirely.

### searching

```zig
const hay = "needle in a haystack";

hkm_string.strpos(hay, "in")         // 7
hkm_string.strpos(hay, "cat")        // null       ← not `false`
hkm_string.strpos(hay, "needle")     // 0          ← and 0 is unambiguous
hkm_string.stripos(hay, "HAYSTACK")  // 12
hkm_string.strrpos("a/b/c/d", "/")   // 5

hkm_string.strstr("user@example.com", "@")         // @example.com
hkm_string.strstr_before("user@example.com", "@")  // user
hkm_string.strrchr("/usr/local/bin", '/')          // /bin
hkm_string.strpbrk("This is a Simple text", "mi")  // is is a Simple text

hkm_string.str_contains(hay, "hay")                  // true
hkm_string.str_starts_with(hay, "needle")            // true
hkm_string.str_ends_with(hay, "stack")               // true
try hkm_string.substr_count("aaa", "aa")             // 1          ← non-overlapping
hkm_string.strspn("42 is the answer", "0123456789")  // 2
hkm_string.strcspn("42 is the answer", " .")         // 2
```

**This is the headline difference from PHP.** A position is `?usize`, so "not
found" is `null` and a hit at offset 0 is `0`. The single most common PHP string
bug — `if (strpos($h, $n))` silently failing on a match at the start — cannot be
written here.

`strstr`, `strstr_before`, `strrchr` and `strpbrk` return **views** of the
haystack. `strrchr` takes a `u8`, not a string whose first byte PHP quietly uses.

Tokenising, without PHP's hidden global cursor:

```zig
var tok = hkm_string.Tokenizer.init("a/b;;c");
tok.strtok("/;")  // a
tok.strtok("/;")  // b
tok.strtok("/;")  // c     ← runs of delimiters collapse
tok.strtok("/;")  // null
```

### substrings

```zig
hkm_string.substr("abcdef", 2)          // cdef    (a view)
hkm_string.substr("abcdef", -2)         // ef      (counts from the end)
hkm_string.substr_len("abcdef", 1, 3)   // bcd
hkm_string.substr_len("abcdef", 1, -1)  // bcde    (stop 1 from the end)
hkm_string.substr("abc", -99)           // abc     (out of range CLAMPS)

try hkm_string.substr_replace(a, "2026-01-15", "12", 5, 2)  // 2026-12-15
try hkm_string.str_split(a, "abcdefgh", 3)                  // abc def gh
```

`substr` clamps where `strpos_at` raises `error.OffsetOutOfRange` — PHP is
inconsistent about this and so, faithfully, is this. The rule for each lives
once in [`src/common.zig`](src/common.zig) rather than being re-derived per
function.

`str_split` allocates **only the outer array**; the chunks are views:

```zig
const chunks = try hkm_string.str_split(a, "abcdefgh", 3);
defer a.free(chunks);   // that is all — do not free the chunks
```

### splitting and joining

```zig
const parts = try hkm_string.explode(a, "/", "/usr/local/bin");
defer a.free(parts);                          // 4 pieces; the first is empty
try hkm_string.implode(a, " > ", parts[1..])  // usr > local > bin

try hkm_string.explode_limit(a, ",", "a,b,c,d", 2)   // "a", "b,c,d"   ← the rest stays whole
try hkm_string.explode_limit(a, ",", "a,b,c,d", -1)  // 3 pieces       ← drops from the end
```

Two PHP behaviours that surprise people and are kept exactly:
`explode(',', '')` gives **one empty piece**, not none; `str_split('')` gives
**none** (changed in PHP 8.2).

CSV, including the doubled-quote escape:

```zig
const row = try hkm_string.str_getcsv(a, "a,\"b,c\",\"say \"\"hi\"\"\"", ',', '"', null);
defer row.deinit(a);
// row.fields → [ a ] [ b,c ] [ say "hi" ]
```

Pass `escape = null` for RFC 4180 behaviour, which is where PHP 8.4 landed.
`str_getcsv` is the one splitter whose fields are each allocated, because
unescaping rewrites bytes — `CsvRow.deinit` frees the lot.

### replacing

```zig
try hkm_string.str_replace(a, "World", "Zig", "Hello World")   // Hello Zig

var count: usize = 0;
try hkm_string.str_replace_counted(a, "a", "x", "banana", &count)  // bxnxnx, count = 3

try hkm_string.str_replace_many(
    a,
    &.{ "{name}", "{day}" },
    &.{ "Ada", "Tuesday" },
    "Hi {name}, see you {day}.",
)                                      // Hi Ada, see you Tuesday.

try hkm_string.str_ireplace(a, "WORLD", "Zig", "Hello world")  // Hello Zig
try hkm_string.strtr(a, "hello", "el", "ip")                   // hippo
try hkm_string.str_rot13(a, "Hello")                           // Uryyb  (its own inverse)
try hkm_string.str_increment(a, "Az")                          // Ba
try hkm_string.str_increment(a, "zz")                          // aaa    (it widens)
```

`strtr_pairs` is the one to reach for when replacements must not cascade — the
**longest key wins** and replaced text is never rescanned:

```zig
try hkm_string.strtr_pairs(a, "hi all", &.{
    .{ "hi", "hello" },
    .{ "hi all", "good day" },
})                                     // good day   ← not "hello all"
```

A chain of `str_replace` calls can feed its own output back into a later pass.
`strtr_pairs` cannot. That is the whole reason it exists.

### formatting

PHP's `sprintf` is not C's, and the differences are the reason this is 800 lines
rather than a call to `std.fmt`:

```zig
try hkm_string.sprintf(a, "%s scored %d%%", .{ "Ada", 97 })
                                    // Ada scored 97%
try hkm_string.sprintf(a, "[%5d][%-5d][%05d][%+d]", .{ 42, 42, 42, 42 })
                                    // [   42][42   ][00042][+42]
try hkm_string.sprintf(a, "[%'x10s][%'*10.3f]", .{ "right", 3.14159 })
                                    // [xxxxxright][*****3.142]   ← custom pad char
try hkm_string.sprintf(a, "%2$s, %1$s! %1$s again.", .{ "world", "Hello" })
                                    // Hello, world! world again. ← positional
try hkm_string.sprintf(a, "%b %o %x %X", .{ 255, 255, 255, 255 })
                                    // 11111111 377 ff FF
try hkm_string.sprintf(a, "%f | %.2f | %e | %g", .{ 1.5, 1234.5678, 1234.5678, 0.00001234 })
                                    // 1.500000 | 1234.57 | 1.234568e+3 | 1.234e-5
```

Note `%e` gives `1.234568e+3` — no zero-padded exponent, unlike C. And `%05s`
zero-pads a *string*, which C never does.

**Floats are converted from the bits, not through `std.fmt`.** PHP converts the
exact binary value and breaks an exact tie to the **even** digit:

```zig
try hkm_string.sprintf(a, "%.2f %.2f %.0f %.0f", .{ 1.125, 2.375, 2.5, 3.5 })
                                    // 1.12 2.38 2 4
try hkm_string.sprintf(a, "%f", .{1e25})
                                    // 10000000000000000905969664.000000
```

That second one is PHP's exact expansion of the double, not the shortest value
that round-trips. Both took replacing the formatter; see
[How it is held to PHP](#how-it-is-held-to-php).

Money:

```zig
try hkm_string.number_format(a, 1234567.891, 2, ".", ",")  // 1,234,567.89
try hkm_string.number_format(a, 1234567.891, 2, ",", " ")  // 1 234 567,89
try hkm_string.number_format(a, 1.125, 2, ".", "")         // 1.13
```

That last line is **not** a contradiction of `%.2f` giving `1.12` above. PHP
rounds half-to-even in `sprintf` and half-away-from-zero in `number_format`.
Both answers are PHP's, and both are pinned by the parity suite so neither can
drift into the other.

When the argument list is built at runtime, use `vsprintf`:

```zig
const args = [_]hkm_string.Arg{ .{ .str = "runtime" }, .{ .int = 7 } };
try hkm_string.vsprintf(a, "%s list of %d", &args)          // runtime list of 7
```

`fprintf` writes to a writer you name. There is deliberately no `printf`: a
library that writes to stdout by itself is a library you cannot test.

### wrapping and counting

```zig
try hkm_string.wordwrap(a, "The quick brown fox jumped over the lazy dog", 15, "\n", true)
// The quick brown
// fox jumped over
// the lazy dog

try hkm_string.nl2br(a, "one\ntwo", false)              // one<br>\ntwo   ← the newline is KEPT
try hkm_string.chunk_split(a, "abcdefgh", 3, "-")       // abc-def-gh-    ← including the last
hkm_string.str_word_count("Hello wonderful world", "")  // 3
```

`str_word_count_positions` gives each word with its byte offset:

```zig
const found = try hkm_string.str_word_count_positions(a, "Hello big world", "");
defer a.free(found);
// 0: Hello   6: big   10: world
```

Frequency tables, without allocating:

```zig
const freq = hkm_string.count_chars("hello");  // [256]usize by value
freq['l']                                      // 2
try hkm_string.count_chars_used(a, "hello")    // ehlo  ← distinct bytes, ascending
```

### HTML and escaping

```zig
try hkm_string.htmlspecialchars(a, "<b>5 > 3 & \"ok\"</b>", hkm_string.ENT_QUOTES)
// &lt;b&gt;5 &gt; 3 &amp; &quot;ok&quot;&lt;/b&gt;

try hkm_string.htmlentities(a, "Grüße & co", hkm_string.ENT_QUOTES)
// Gr&uuml;&szlig;e &amp; co

try hkm_string.html_entity_decode(a, "caf&eacute; &amp; &#x1F600;", hkm_string.ENT_QUOTES)
// café & 😀                       ← named, decimal and hex references

try hkm_string.strip_tags(a, "<p>Hello <b>there</b></p>")                 // Hello there
try hkm_string.strip_tags_allowed(a, "<p>Hello <b>there</b></p>", "<b>")  // Hello <b>there</b>

try hkm_string.addslashes(a, "O'Reilly said \"hi\"")  // O\'Reilly said \"hi\"
try hkm_string.quotemeta(a, "1+1=2?")                 // 1\+1=2\?
```

Invalid UTF-8 becomes U+FFFD, which is PHP 8.1's default (`ENT_SUBSTITUTE`)
rather than its old empty-string answer.

> ⚠️ **`strip_tags` is not a sanitiser.** PHP's own manual says so, and this is a
> transcription of `php_strip_tags_ex` — all five parser states, the nested-`<`
> depth counter, the `<?xml` and `<!DOCTYPE` exceptions. It removes exactly what
> PHP removes and misses exactly what PHP misses. For untrusted HTML, **escape
> it** with `htmlspecialchars`, or use a real parser.

### encodings

```zig
try hkm_string.bin2hex(a, "Zig")                     // 5a6967
try hkm_string.hex2bin(a, "5a6967")                  // Zig      (error.OddLength / error.NotHex)
try hkm_string.base64_encode(a, "Hello, World")      // SGVsbG8sIFdvcmxk
try hkm_string.base64_decode(a, "SGVsbG8sIFdvcmxk")  // Hello, World   ← strict

try hkm_string.urlencode(a, "a b&c=d")     // a+b%26c%3Dd    ← a space is '+'
try hkm_string.rawurlencode(a, "a b&c=d")  // a%20b%26c%3Dd  ← use this in a path

try hkm_string.quoted_printable_encode(a, "Grüße")  // Gr=C3=BC=C3=9Fe
try hkm_string.convert_uuencode(a, "Zig")           // #6FEG
```

`base64_decode` is **strict**: a byte outside the alphabet is
`error.InvalidBase64`. `base64_decode_loose` is PHP's non-strict default, which
skips stray bytes instead.

### digests

```zig
try hkm_string.md5(a, "hello")   // 5d41402abc4b2a76b9719d911017c592
try hkm_string.sha1(a, "hello")  // aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d
hkm_string.crc32("hello")        // 907060870
```

> ⚠️ These are here for **cache keys, ETags and legacy columns**. MD5 and SHA-1
> are broken for anything adversarial and CRC-32 was never a hash. For
> passwords, signatures, or deduplicating anything an attacker can choose, reach
> past this library into `std.crypto`.

### comparing and matching

Comparisons answer with `std.math.Order`, so the sense cannot be read backwards:

```zig
hkm_string.strcmp("apple", "banana")     // .lt
hkm_string.strcasecmp("HELLO", "hello")  // .eq
hkm_string.strnatcmp("img12", "img2")    // .gt   ← natural order: 12 after 2
hkm_string.strcmp("img12", "img2")       // .lt   ← byte order: '1' before '2'
```

Natural sort, in full:

```zig
var files = [_][]const u8{ "img12.png", "img10.png", "img2.png", "img1.png" };
std.mem.sort([]const u8, &files, {}, struct {
    fn lessThan(_: void, x: []const u8, y: []const u8) bool {
        return hkm_string.strnatcmp(x, y) == .lt;
    }
}.lessThan);
// img1.png img2.png img10.png img12.png
```

Fuzzy matching:

```zig
try hkm_string.levenshtein(a, "kitten", "sitting")  // 3
hkm_string.similar_text("World", "Word")            // 4

var percent: f64 = 0;
hkm_string.similar_text_percent("Hello", "World", &percent);  // 1 char, 20.0%

hkm_string.soundex("Robert")                // R163
hkm_string.soundex("Rupert")                // R163   ← they sound alike
try hkm_string.metaphone(a, "Thompson", 0)  // 0MPSN  ← 'TH' is '0'
```

`similar_text` is a greedy heuristic, not a distance, and it is **not
symmetric**. It is here because PHP's answer is the answer people compare
against — `similar_text('Hello', 'World')` is 1, which surprises everyone who
expected 2.

### Unicode

Everything is UTF-8 in and UTF-8 out. Offsets are in **code points**, as PHP's
are — not grapheme clusters.

```zig
"Grüße".len                    // 7 bytes
hkm_string.mb_strlen("Grüße")  // 5 characters

hkm_string.mb_substr_len("Grüße", 1, 3)  // rüß    ← characters, not bytes
hkm_string.mb_strpos("Grüße", "ß")       // 3
hkm_string.mb_check_encoding("a\xFFb")   // false

try hkm_string.mb_strtoupper(a, "Grüße")                                 // GRÜSSE ← ß becomes SS, so it GROWS
try hkm_string.mb_convert_case(a, "él niño", .title)                     // Él Niño
try hkm_string.mb_str_split(a, "Grüße", 1)                               // 5 pieces; [2] is "ü"
try hkm_string.mb_strrev(a, "Grüße")                                     // eßürG  ← strrev would break it
try hkm_string.mb_str_pad(a, "Grüße", 8, ".", hkm_string.STR_PAD_RIGHT)  // Grüße...
```

That last one matters for anything in columns: `str_pad` counts bytes and would
add only one dot, leaving the column a byte short. `mb_str_pad` counts
characters.

Undecodable bytes are read as U+FFFD by PHP's **maximal-subpart** rule rather
than rejected, so none of these can fail on malformed input. The rule is exact:
`"\xC3"` is one U+FFFD consuming one byte, `"\xFF\xFE"` is **two**.

### character classes

```zig
hkm_string.ctype_digit("0123")     // true
hkm_string.ctype_digit("-1")       // false   ← not "is a number"
hkm_string.ctype_alpha("abcDEF")   // true
hkm_string.ctype_alnum("abc 123")  // false   ← the space fails it
hkm_string.ctype_xdigit("1A2b")    // true
hkm_string.ctype_digit("")         // false   ← the EMPTY string is false for every one
```

That last line is PHP 8's behaviour and the opposite of the vacuous-truth answer
most people expect. All eleven `ctype_*` functions agree on it.

---

## The `String` type

`[]const u8` is a *borrowed view*. It says nothing about who allocated the bytes
or who frees them, which is why every function above takes an allocator and
every caller needs a `defer`. That is the right trade for pure functions. It is
the wrong trade for a value you build up, hand around and change.

```zig
const String = hkm_string.String;

var s = try String.from(a, "  the QUICK brown fox  ");
defer s.deinit();              // ONE defer, for everything below

s.trim(hkm_string.TRIM_DEFAULT);  // in place, infallible
s.strtolower();                   // in place, infallible
s.ucwords(hkm_string.UCWORDS_DELIMITERS);
try s.str_replace("Fox", "Zig");
try s.append("!");             // The Quick Brown Zig!
```

It is a real struct type — 40 bytes, three fields — so it goes anywhere a type
goes: struct fields, function signatures, `std.ArrayList(String)`, map keys,
`comptime T: type`.

### Four rules

**1. A method PHP returns a *string* from changes the String in place.**
`s.strtoupper()` upper-cases `s`; it does not hand back a new one. `clone()`
first if you want to keep the original. This is the rule that lets a pipeline
read top to bottom with no temporaries.

**2. A method PHP returns a *number, boolean, position or order* from returns
it** and leaves the string alone:

```zig
s.strlen()             // 20
s.strpos("Brown")      // 10
s.str_contains("Zig")  // true
s.strcmp(other)        // .lt
s.md5()                // [32]u8 BY VALUE — no allocation, nothing overwritten
s.crc32()              // u32
```

The digests are in this group deliberately: a String that has silently become
its own hash is almost never what anyone wanted.

**3. A failing method changes nothing.** Every allocating method builds the new
bytes *before* releasing the old, so an error leaves the String exactly as it
was. There is no half-transformed state to recover from:

```zig
var hex = try String.from(a, "abc");
hex.hex2bin() catch {};  // error.OddLength
hex.slice()              // still "abc"
```

This is tested with a failing allocator, not asserted.

**4. Anything string-shaped is an argument.** Byte arguments are `anytype` run
through `bytesOf`, so a literal, a `[]const u8`, a `[]u8` and another `String`
are interchangeable:

```zig
var needle = try String.from(a, "Brown");
const as_slice: []const u8 = "Brown";

s.strpos("Brown")   // 10
s.strpos(as_slice)  // 10
s.strpos(needle)    // 10
```

Anything that is not bytes is a compile error naming the type you passed.

### What costs nothing

Owning the buffer is not just ergonomics. These do their work **in the buffer
the String already has** — no allocation, no error to handle:

`trim` · `ltrim` · `rtrim` · `substr` · `substr_len` · `strtolower` ·
`strtoupper` · `ucfirst` · `lcfirst` · `ucwords` · `strrev` · `str_rot13` ·
`str_shuffle` · `truncate` · `clear` · `remove` · `keep` · `mb_substr`

The free functions cannot do that — they have no buffer to write into, so they
must allocate.

### Building one up

```zig
var report = String.init(a);       // allocates nothing yet
defer report.deinit();

for (rows) |row| {
    var label = try String.from(a, row.name);
    defer label.deinit();
    label.ucfirst();
    try label.str_pad(10, ".", hkm_string.STR_PAD_RIGHT);

    try report.append(label);
    try report.appendSprintf("%8.2f\n", .{row.amount});   // PHP's grammar
}
try report.appendFmt("{s: <10}{d: >8.2}\n", .{ "TOTAL", total });  // Zig's grammar
```

```
Coffee....    4.50
Beans.....   12.25
Mug.......    9.00
TOTAL        25.75
```

Both format languages are available: `appendSprintf`/`fromSprintf` take PHP's
grammar checked at runtime, `appendFmt`/`fromFmt` take Zig's checked at compile
time.

Buffer operations PHP has no name for:

```zig
var edit = try String.from(a, "abcdefgh");
try edit.insert(2, "--");           // ab--cdefgh
edit.remove(0, 1);                  // b--cdefgh
try edit.replaceRange(0, 3, "XY");  // XYcdefgh
edit.truncate(6);                   // XYcdef

edit.clear();                      // empty, but the allocation is KEPT
```

`clear` is the loop-friendly reset: clear, build, use, repeat, with one
allocation for the whole loop.

### Constructors

| | |
|---|---|
| `String.init(a)` | empty; **allocates nothing** |
| `String.initCapacity(a, n)` | empty with room reserved |
| `String.from(a, value)` | a copy of any string-shaped value |
| `String.adopt(a, owned)` | **takes over** an existing allocation, no copy |
| `String.fromCStr(a, ptr)` | a copy of a NUL-terminated C string |
| `String.fromFmt(a, fmt, args)` | built with Zig's format language |
| `String.fromSprintf(a, fmt, args)` | built with PHP's `sprintf` grammar |
| `String.fromRepeat(a, value, n)` | `str_repeat` as a constructor |
| `String.implode(a, sep, pieces)` | `implode` as a constructor |
| `String.number_format(a, …)` | `number_format` as a constructor |

### Getting bytes back out

| | |
|---|---|
| `slice()` | borrows; free nothing; **valid until the next mutation** |
| `sliceMut()` | the same, writable |
| `toOwnedSlice()` | hands the allocation over and empties the String |
| `toOwnedSliceSentinel()` | the same, NUL-terminated |
| `cStr()` | a `[:0]const u8` view; ownership **stays** with the String |
| `clone()` / `cloneIn(a)` | an independent copy, same or different allocator |

```zig
var path = try String.from(a, "/etc/hosts");
defer path.deinit();
const z = try path.cStr();     // "/etc/hosts", NUL at [10], len still 10

var handover = try String.from(a, "handed over");
const owned = try handover.toOwnedSlice();   // the String is now 0 bytes
defer a.free(owned);
```

> **Views borrow, and borrowing ends at the next mutation.** `slice()` and the
> view-returning methods (`strstr`, `strpbrk`, `explode`, `str_split`) point
> into the String's own memory. Any mutating method may reallocate. Treat a view
> as valid until the next mutating call — the same rule as `ArrayList.items`.

### As a key, and in containers

```zig
var seen: std.HashMapUnmanaged(String, u32, String.MapContext, 80) = .empty;
try seen.put(a, key, 3);
seen.get(lookup)     // 3 — matched by bytes, not by identity

std.mem.sort(String, &names, {}, struct {
    fn lessThan(_: void, x: String, y: String) bool {
        return x.strnatcmp(y) == .lt;
    }
}.lessThan);
// file1 file2 file10
```

`format` makes `{f}` print it: `std.debug.print("{f}", .{s})`.

---

## Recipes

Whole tasks, not single calls. All of these run in
[`examples/tour.zig`](examples/tour.zig).

### A URL slug

```zig
var slug = try String.from(a, "  Héllo, World! Zig & PHP (2026)  ");
defer slug.deinit();

slug.trim(hkm_string.TRIM_DEFAULT);
try slug.mb_strtolower();                       // Unicode-aware: É → é
try slug.str_replace_many(
    &.{ "é", "è", "ü", "ß", " & " },
    &.{ "e", "e", "u", "ss", " and " },
);

var clean = String.init(a);
defer clean.deinit();
for (slug.slice()) |b| {
    if (std.ascii.isAlphanumeric(b)) try clean.appendByte(b) else try clean.appendByte('-');
}
while (clean.str_contains("--")) try clean.str_replace("--", "-");
clean.trim("-");
// hello-world-zig-and-php-2026
```

### An aligned table

```zig
var name = try String.from(a, row.name);
try name.mb_str_pad(16, " ", hkm_string.STR_PAD_RIGHT);   // CHARACTERS, so ü lines up

var money = try String.number_format(a, amount, 2, ".", ",");
try money.str_pad(9, " ", hkm_string.STR_PAD_LEFT);

try table.appendSprintf("%-6s", .{row.sku});
try table.append(name);
try table.appendSprintf("%4d x ", .{row.qty});
try table.append(money);
```

```
A-1   Espresso beans     3 x     37.50
B-22  Grüße mug         12 x    108.00
C-333 Filter papers    250 x     20.00
                            165.50
```

### Reading a CSV line

```zig
const line = "7,\"Beans, dark roast\",12.50,\"says \"\"strong\"\"\"";
const row = try hkm_string.str_getcsv(a, line, ',', '"', null);
defer row.deinit(a);
// 7
// Beans, dark roast
// 12.50
// says "strong"
```

### A tiny template

```zig
var page = try String.from(a, "Hi {{name}}, you have {{count}} new {{thing}}.");
defer page.deinit();

try page.strtr_pairs(&.{
    .{ "{{name}}", "Ada" },
    .{ "{{count}}", "1,203" },
    .{ "{{thing}}", "messages" },
});
// Hi Ada, you have 1,203 new messages.
```

One pass, no rescanning — so a value containing `{{name}}` cannot be expanded
again.

### Word frequency

```zig
const words = try hkm_string.str_word_count_words(a, text, "");
defer a.free(words);        // views; free the array only

var counts: std.StringHashMapUnmanaged(usize) = .empty;
for (words) |w| {
    const gop = try counts.getOrPut(a, w);
    gop.value_ptr.* = if (gop.found_existing) gop.value_ptr.* + 1 else 1;
}
// 11 total, 8 distinct — "the" 3, "fox" 2
```

### A fuzzy name match

```zig
var best_distance: usize = std.math.maxInt(usize);
for (names) |name| {
    const d = try hkm_string.levenshtein(a, "Jonathon Smyth", name);
    if (d < best_distance) { best_distance = d; best = name; }
}
// Jonathan Smith (distance 2)

hkm_string.soundex("Smyth")  // S530
hkm_string.soundex("Smith")  // S530   — equal, so they sound alike
```

Use `levenshtein` for typos and `soundex`/`metaphone` for things that sound
alike. They answer different questions.

### Safe HTML output

```zig
var safe = try String.from(a, "<script>alert('xss')</script> & \"quotes\"");
defer safe.deinit();
try safe.htmlspecialchars(hkm_string.ENT_QUOTES);
// &lt;script&gt;alert(&#039;xss&#039;)&lt;/script&gt; &amp; &quot;quotes&quot;
```

Escape on output. Do not filter on input, and do not reach for `strip_tags`.

---

## The five conventions

**1. The allocator comes first, and only when it must.** A function that
genuinely produces new bytes takes an `Allocator` first and the caller owns the
result. A function whose answer is a piece of its input returns a **view**,
takes no allocator and cannot fail.

**2. There is no `false`.** A position is `?usize`, a substring is
`?[]const u8`. "Not found" is `null` and cannot be confused with a hit at 0.

**3. Comparisons return `std.math.Order`** — `.lt`/`.eq`/`.gt`, not a signed int
to get the sense of wrong.

**4. PHP's optional arguments become name suffixes.** Zig has no default
arguments and no overloading, so the plainly-named function takes PHP's
*required* arguments and the extras are spelled out:

| Suffix | Adds | Example |
|---|---|---|
| `_at` | PHP's `$offset` (and `$length`) | `strpos_at`, `strspn_at` |
| `_len` | PHP's `$length` | `substr_len`, `substr_compare_len` |
| `_counted` | PHP's by-reference `&$count` | `str_replace_counted` |
| `_many` | the array form of `$search`/`$replace` | `str_replace_many` |
| `_pairs` | the array form of `strtr` | `strtr_pairs` |
| `_before` | `$before_needle: true` | `strstr_before` |
| `_raw` | `$binary: true` | `md5_raw`, `sha1_raw` |
| `_allowed` | PHP's `$allowed_tags` | `strip_tags_allowed` |
| `_limit` | PHP's `$limit` | `explode_limit` |
| `_loose` | PHP's NON-strict default | `base64_decode_loose` |

**5. PHP's constants are enums.** `STR_PAD_LEFT`, `ENT_QUOTES` and
`MB_CASE_TITLE` exist under those names but are enum values, so passing the
wrong one is a compile error rather than a silent mode switch.

### Errors in place of warnings

Where PHP 8 throws a `ValueError`, this returns an error:
`error.EmptySeparator` from `explode`, `error.OffsetOutOfRange` from
`strpos_at`, `error.EmptyNeedle` from `substr_count`, `error.NotAlphanumeric`
from `str_increment`. Where PHP raises a warning and returns `false`, this
returns an error too — `hex2bin` gives `error.OddLength` rather than a value
nobody checked.

---

## Behaviours worth knowing

Each of these is PHP's real answer, recorded from PHP 8.6.1:

```php
sprintf('%e', 1234.5678)        // '1.234568e+3'  — C gives e+03
sprintf('%05s', 'ab')           // '000ab'        — C never zero-pads a string
sprintf('%08.3f', -1.5)         // '-001.500'     — zeros go AFTER the sign
sprintf('%b', -1)               // 64 ones        — two's complement, not '-1'
sprintf('%.2f', 1.125)          // '1.12'         — the tie goes to the EVEN digit
sprintf('%f', 1e25)             // '…905969664.000000' — the exact binary value
sprintf('%.2f', -0.0)           // '0.00'         — but '%.0f' of -0.4 is '-0'
sprintf('%010.2f', INF)         // 'INF'          — non-finite ignores padding
number_format(2.5, 0)           // '3'            — half UP, not half-even
number_format(1.125, 2)         // '1.13'         — so it DISAGREES with %.2f
number_format(-0.004, 2)        // '0.00'         — the minus sign is dropped
substr_count('aaa', 'aa')       // 1              — non-overlapping
explode(',', '')                // ['']           — one empty piece, not none
str_split('')                   // []             — none (changed in PHP 8.2)
strrpos('abcabc', 'bc', -1)     // 4              — see the note on strrpos_at
similar_text('Hello', 'World')  // 1              — a greedy heuristic, asymmetric
metaphone('Thompson')           // '0MPSN'        — TH is '0'
htmlspecialchars("a\xFFb")      // "a\u{FFFD}b"   — ENT_SUBSTITUTE since 8.1
ucwords('hELLO wORLD')          // 'HELLO WORLD'  — does not lowercase the rest
strspn('42 is', '0..9 ')        // 0              — NO range syntax here
trim("\x0Cabc")                 // 'abc'          — form feed: stripped on 8.6, NOT on 8.4
```

`strspn` is a place **PHP's manual is wrong** and the code is right. `trim`'s
form feed is something subtler — a behaviour PHP *changed* — and the recorded
answers are what caught it. See
[How it is held to PHP](#how-it-is-held-to-php).

---

## How it is held to PHP

Not by reading the manual. PHP 8.6.1 and a php-src checkout were both on hand,
and three things keep the library honest:

**1. 248 recorded answers.** `tools/gen-golden.php` runs a real PHP and writes
`test/golden.txt` as `label<TAB>hex` — hex, so NULs, invalid UTF-8 and trailing
whitespace survive. `test/parity.zig` recomputes all 248 and compares. It fails
if **either side** has a label the other lacks, so a case cannot be quietly
dropped from one end.

**2. The hard algorithms are ports, not reconstructions.** `strnatcmp`'s
negative-offset clause, `php_strip_tags_ex`'s nested-`<` depth counter,
`metaphone`'s state machine, `similar_text`'s `count > 1` guard,
`php_wordwrap`'s break/space/depth quirks, `str_increment`'s narrowing rule —
all read from `ext/standard/*.c` and transcribed, including the parts that look
wrong.

**3. The data is generated, not typed.** 1,601 upper-case and 1,508 lower-case
Unicode mappings (`src/casemap.zig`) and 253 HTML 4.01 entities
(`src/entities.zig`) come out of PHP itself via `tools/gen-case.php` and
`tools/gen-entities.php`. That is how `ß` → `SS` is right.

### What that caught

Four real bugs, none of which a type-checker or a careful read would have found:

- **`trim`'s default set was missing the form feed.** The manual omits it,
  php-src's own comment includes it, and PHP 8.6 strips it — though **8.4 does
  not**, so this is a behaviour that changed under the manual rather than a
  manual that was simply wrong. The library follows 8.6.1, its stated target.
- **`strspn`/`strcspn` do not accept `..` ranges** — they skip `php_charmask`,
  so `strspn('42 is', '0..9 ')` is 0, not 3. `trim`, `ucwords`, `addcslashes`
  and `str_word_count` *do* accept them.
- **`sprintf('%f')` rounded exact ties the wrong way.** PHP breaks a tie to the
  even digit; the first implementation rounded away from zero, because that is
  what Zig's formatter does. `%.2f` of 1.125 was a cent out.
- **`sprintf('%d', NaN)` was undefined behaviour** — `@intFromFloat(nan)` panics
  in a safe build. PHP prints `0`.

Fixing the third meant replacing the float formatter with an exact one that
works from the bits: every finite double *is* an integer times a power of two, so
`m · 2^e · 10^p` is evaluated as a rational, divided once, and the single
rounding decision is made on the remainder. That also closed the old `%f`
above-2^53 gap for free, and turned up three more bugs — `INF`/`NaN` spelling,
the no-padding rule for non-finite values, and `-0.0` keeping a sign PHP drops.

The float work was verified by **differential testing**, not inspection: 1,848
hand-picked format/value pairs plus ~85,000 randomly generated ones across two
seeds, every one compared against a running PHP. Current score: **3 differences,
all in `%s`**, documented below.

---

## Known gaps

Two, stated plainly.

**1. `%s` and `%g` can drop a trailing zero PHP keeps.** `zend_dtoa` returns the
shortest digit string that reads back as the double, capped at the precision,
and strips only zeros it did not have to produce; this rounds to the full
precision and then strips. The two differ for a value needing exactly one digit
more than the precision, with a tie at that digit:

```php
sprintf('%s', 149862529598405.0)   // PHP: 1.4986252959840E+14
                                   // here: 1.498625295984E+14
```

**3 of 40,000 random doubles** hit it. `%f` and `%e` are unaffected. Closing it
means reimplementing dtoa's digit generator.

**2. `strip_tags` is not a sanitiser** — see the warning in
[HTML and escaping](#html-and-escaping).

### Deliberately absent

Named so you do not go looking:

- **Locale.** `setlocale`, `localeconv`, `strcoll`, `money_format`. A
  process-wide locale is not something a library should reach for, and PHP 8.2
  removed the locale dependency from its own case functions.
- **Encoding conversion.** `mb_convert_encoding`, `mb_detect_encoding`,
  `iconv`. Everything here is UTF-8 in and UTF-8 out.
- **File-reading digests.** `md5_file`, `sha1_file` — this library does no I/O.
- **`crypt`, `password_*`.** Use `std.crypto`.
- **`printf`/`print`/`echo`.** `fprintf` takes the writer you name.
- **`sscanf`, `parse_str`.** A different shape of problem in a typed language.
- **`mb_strwidth`, `ENT_HTML5`.** Both need Unicode tables this does not ship.

---

## Function index

| Group | Functions |
|---|---|
| **Type** | `String` — owning and growable, with 182 methods |
| **Case** | `strtolower` `strtoupper` `ucfirst` `lcfirst` `ucwords` + `inplace.*` |
| **Trim** | `trim` `ltrim` `rtrim` `chop` |
| **Search** | `strpos` `stripos` `strrpos` `strripos` (+`_at`) `strstr` `stristr` (+`_before`) `strchr` `strrchr` `strpbrk` `strspn` `strcspn` (+`_at`) `substr_count` (+`_at`) `str_contains` `str_starts_with` `str_ends_with` `Tokenizer` (`strtok`) |
| **Substring** | `substr` `substr_len` `substr_replace` `substr_compare` (+`_len`) `str_split` |
| **Building** | `str_pad` `str_repeat` `strrev` `str_shuffle` |
| **Split / join** | `explode` (+`_limit`) `implode` `join` `str_getcsv` |
| **Replace** | `str_replace` `str_ireplace` (+`_counted`, `_many`, `_many_counted`) `strtr` `strtr_pairs` `str_rot13` `str_increment` `str_decrement` |
| **Wrapping** | `wordwrap` `nl2br` `chunk_split` `str_word_count` (+`_words`, `_positions`) `count_chars` (+`_used`, `_unused`) |
| **Compare** | `strcmp` `strncmp` `strcasecmp` `strncasecmp` `strnatcmp` `strnatcasecmp` `levenshtein` (+`_cost`) `similar_text` (+`_percent`) `soundex` `metaphone` |
| **Numbers** | `number_format` |
| **Escaping** | `addslashes` `stripslashes` `addcslashes` `stripcslashes` `quotemeta` |
| **HTML** | `htmlspecialchars` (+`_decode`) `htmlentities` `html_entity_decode` `strip_tags` (+`_allowed`) |
| **Encodings** | `bin2hex` `hex2bin` `base64_encode` `base64_decode` (+`_loose`) `urlencode` `urldecode` `rawurlencode` `rawurldecode` `quoted_printable_encode` `quoted_printable_decode` `convert_uuencode` `convert_uudecode` |
| **Digests** | `md5` `sha1` (+`_raw`) `crc32` |
| **Formatting** | `sprintf` `vsprintf` `fprintf` |
| **Multibyte** | `mb_strlen` `mb_substr` (+`_len`) `mb_strpos` `mb_stripos` `mb_strrpos` `mb_strripos` `mb_substr_count` `mb_str_split` `mb_strtolower` `mb_strtoupper` `mb_convert_case` `mb_str_pad` `mb_check_encoding` `mb_strrev` |
| **Classes** | `ctype_alnum` `ctype_alpha` `ctype_cntrl` `ctype_digit` `ctype_graph` `ctype_lower` `ctype_print` `ctype_punct` `ctype_space` `ctype_upper` `ctype_xdigit` |

---

## Layout and commands

```
src/root.zig        the flat hkm_string.* surface — start here
src/String.zig      the owning String type
src/common.zig      PHP's constants, and the offset arithmetic everything defers to
src/utf8.zig        UTF-8 decoding with PHP's maximal-subpart error recovery
src/{case,trim,search,substr,pad,explode,replace,wrap,compare,number,
     escape,encode,hash,sprintf,mb,ctype}.zig
src/{entities,casemap}.zig   GENERATED from PHP — do not edit
examples/tour.zig   every example in this README, runnable
test/parity.zig     the harness
test/golden.txt     248 answers recorded from PHP 8.6.1
tools/gen-*.php     the generators
tools/check-readme.sh  holds this README's numbers to the code
assets/logo.svg     the lockup (and logo-dark.svg for a dark background)
assets/mark.svg     the iguana alone, transparent
assets/favicon.svg  the head on a plate, for a tab or an avatar
```

### The mark

An iguana, because Zig's unofficial mascot is one — drawn from scratch as flat
paths in two colours, Zig's amber and PHP's blue-violet, with no gradients and
nothing traced. It ships in three forms:

| | |
|---|---|
| <img src="assets/logo.svg" alt="the hkm-string lockup" width="240"> | **`assets/logo.svg`** — the lockup. `logo-dark.svg` is its twin for a dark background; the wordmark is drawn as strokes, not set in a font, so it renders identically everywhere. |
| <img src="assets/mark.svg" alt="the hkm-string iguana" width="72"> | **`assets/mark.svg`** — the iguana alone, on a transparent background, for anywhere the wordmark would be redundant. |
| <img src="assets/favicon.svg" alt="the hkm-string favicon" width="48"> | **`assets/favicon.svg`** — the head on a plate. A tab, a bookmark bar and an avatar all crop to a square, and the whole animal goes to mush at 16 px; the eye and the crest are what survive. Same paths as the mark, scaled and clipped, so the two cannot drift apart. |

```html
<link rel="icon" href="assets/favicon.svg" type="image/svg+xml">
```

```
CONTRIBUTING.md     how to add a function, and the one rule that decides everything
SECURITY.md         what counts as a vulnerability here, and what does not
CODE_OF_CONDUCT.md  Contributor Covenant 2.1
CHANGELOG.md        Keep a Changelog
THIRD-PARTY.md      every function ported from php-src, with its source file
.github/            CI, issue forms, the pull-request checklist
```

```sh
zig build test                     # 122 unit tests + the 248 parity cases
zig build example                  # the runnable tour
zig build check -Dtarget=…         # compile for a target without running it
zig build                          # install libhkmstring.a for non-Zig callers
sh tools/check-readme.sh           # every number above is checked against the code
```

Regenerating the data (needs a local **PHP 8.6.x** — the version the
answers are recorded on; an older PHP will produce a different `golden.txt`):

```sh
php tools/gen-golden.php   > test/golden.txt
php tools/gen-case.php     | zig fmt --stdin > src/casemap.zig
php tools/gen-entities.php | zig fmt --stdin > src/entities.zig
```

A diff in `test/golden.txt` after regenerating is a real behaviour change in
PHP, and worth reading rather than committing.

---

## Contributing

Issues and pull requests are welcome — **differences from PHP most of all**.
That is the one bug class this library cannot tolerate, and an issue that shows
PHP's answer beside this library's is immediately actionable. There is an issue
form for exactly that.

Read [`CONTRIBUTING.md`](CONTRIBUTING.md) first. It is short, and it opens with
the rule that decides almost every question here:

> **PHP's behaviour is the specification, including the parts that look
> wrong.** A pull request that "fixes" `similar_text('Hello', 'World') == 1`
> breaks the library. If PHP's answer is unhelpful for your case, the right
> move is a new, differently named function beside the faithful one — never a
> change to the faithful one.

The short version of the workflow:

```sh
zig fmt --check src/ test/ examples/ build.zig
zig build test            # the unit tests AND the 248 recorded PHP answers
zig build example         # every README example, under a leak-checking allocator
```

Behaviour changes need a case in `tools/gen-golden.php` **and** a matching
label in `test/parity.zig`, with `test/golden.txt` regenerated against a real
PHP. CI runs all of the above, plus every optimize mode, a six-target
cross-compile matrix, and a job that regenerates `golden.txt` on a fresh PHP
and fails if it has drifted.

- **Security:** [`SECURITY.md`](SECURITY.md) — report privately, and note what
  is deliberately **not** a vulnerability (`strip_tags` is not a sanitiser;
  `md5`/`sha1`/`crc32` are not security primitives; matching a PHP bug is not a
  bug).
- **Conduct:** [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) — Contributor
  Covenant 2.1.
- **History:** [`CHANGELOG.md`](CHANGELOG.md).

---

## Licence

MIT — see [`LICENSE`](LICENSE). The logo in [`assets/`](assets) is original
work and is covered by the same licence. The iguana is a nod to Zig's
unofficial mascot and the palette is Zig's amber beside PHP's blue-violet, but
every path was drawn for this project: nothing is traced from, or derived from,
anyone else's artwork.

Several functions are **ports of php-src C code**, not independent
implementations. [`THIRD-PARTY.md`](THIRD-PARTY.md) names every ported function
with its source file and carries the BSD-3-Clause notice, Martin Pool's
zlib-style terms for `strnatcmp`, and the `Text::Metaphone` derivation. If you
need a clean-room library, this is not it — and that is the honest answer.
