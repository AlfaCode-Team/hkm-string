//! zig-string — PHP's string library, in Zig.
//!
//! ```zig
//! const zig_string = @import("zig_string");
//!
//! const upper = try zig_string.strtoupper(allocator, "hello");  // "HELLO"
//! defer allocator.free(upper);
//!
//! if (zig_string.strpos("needle in a haystack", "in")) |at| { … } // 7, or null
//! const name = zig_string.trim(raw, zig_string.TRIM_DEFAULT);       // a view, no free
//! ```
//!
//! Every function is named after the PHP function it implements and behaves the
//! way PHP 8.6 behaves, verified against it rather than against the manual —
//! `metaphone("Thompson")` is `"0MPSN"`, `similar_text("Hello","World")` is 1,
//! `number_format(2.5, 0)` is `"3"`, `sprintf("%e", 1234.5678)` is
//! `"1.234568e+3"`. Where PHP's behaviour is surprising, the surprise is kept
//! and the reason is in the doc comment.
//!
//! # The five conventions
//!
//! **1. The allocator comes first, and only when it must.** A function that
//! genuinely produces new bytes takes an `Allocator` as its first argument and
//! the caller owns the result. A function whose answer is a piece of its input
//! — `substr`, `trim`, `strstr`, `explode`'s pieces — returns a VIEW, takes no
//! allocator and cannot fail. PHP has no choice but to copy; Zig does.
//!
//! **2. There is no `false`.** PHP returns `false` for "not found", which is
//! why `strpos($h, $n) == 0` is the most-repeated bug in the language. Here a
//! position is `?usize` and a substring is `?[]const u8`: the "not found" value
//! is `null` and cannot be confused with a hit at offset 0.
//!
//! **3. Comparisons return `std.math.Order`.** `strcmp` and friends give
//! `.lt`/`.eq`/`.gt`, not a signed int to get the sense of wrong.
//!
//! **4. PHP's optional arguments become name suffixes.** Zig has no default
//! arguments and no overloading, so the plainly-named function takes PHP's
//! REQUIRED arguments and the extras are spelled out:
//!
//! | Suffix | Adds | Example |
//! |---|---|---|
//! | `_at` | PHP's `$offset` (and `$length`) | `strpos_at`, `strspn_at` |
//! | `_len` | PHP's `$length` | `substr_len`, `substr_compare_len` |
//! | `_counted` | PHP's by-reference `&$count` | `str_replace_counted` |
//! | `_many` | PHP's array form of `$search`/`$replace` | `str_replace_many` |
//! | `_pairs` | PHP's array form of `strtr` | `strtr_pairs` |
//! | `_before` | `$before_needle: true` | `strstr_before` |
//! | `_raw` | `$binary: true` | `md5_raw`, `sha1_raw` |
//! | `_allowed` | PHP's `$allowed_tags` | `strip_tags_allowed` |
//! | `_limit` | PHP's `$limit` | `explode_limit` |
//! | `_loose` | PHP's NON-strict default | `base64_decode_loose` |
//!
//! **5. PHP's constants are enums.** `STR_PAD_LEFT`, `ENT_QUOTES` and
//! `MB_CASE_TITLE` exist under those names but are enum values, so passing the
//! wrong one is a compile error rather than a silent mode switch.
//!
//! # Errors in place of warnings
//!
//! Where PHP 8 throws a `ValueError`, this returns an error:
//! `error.EmptySeparator` from `explode`, `error.OffsetOutOfRange` from
//! `strpos_at`, `error.EmptyNeedle` from `substr_count`,
//! `error.NotAlphanumeric` from `str_increment`. Where PHP raises a warning and
//! returns `false`, this returns an error too — `hex2bin` gives
//! `error.OddLength` rather than a value nobody checked.
//!
//! # What is NOT here
//!
//! Named so you do not go looking:
//!
//!   * **Locale.** `setlocale`, `localeconv`, `nl_langinfo`, `strcoll`,
//!     `money_format`. A process-wide locale is not something a library should
//!     reach for, and PHP 8.2 removed the locale dependency from its own case
//!     functions.
//!   * **Encoding conversion.** `mb_convert_encoding`, `mb_detect_encoding`,
//!     `iconv`. Everything here is UTF-8 in and UTF-8 out; transcoding belongs
//!     in a library that owns it.
//!   * **File-reading digests.** `md5_file`, `sha1_file` — this library does no
//!     I/O. Hash the bytes you read.
//!   * **`crypt`, `password_*`.** Use `std.crypto`.
//!   * **`printf`/`print`/`echo`.** `fprintf` takes the writer you name; a
//!     library that writes to stdout on its own cannot be tested.
//!   * **`sscanf`, `parse_str`.** Parsing into variables and arrays is a
//!     different shape of problem in a typed language.
//!   * **`mb_strwidth`, `ENT_HTML5`.** Both need Unicode tables this does not
//!     ship; `htmlentities` covers HTML 4.01's 253 named references.
//!
//! The Unicode case map (`casemap.zig`) and HTML entity table (`entities.zig`)
//! are GENERATED from a live PHP by `tools/gen-case.php` and
//! `tools/gen-entities.php`. Data comes from the authority; logic is written by
//! hand and tested against it.

const std = @import("std");

// The implementation modules. Reach into these directly for anything the flat
// surface below does not re-export.
pub const case = @import("case.zig");
pub const casemap = @import("casemap.zig");
pub const common = @import("common.zig");
pub const compare_mod = @import("compare.zig");
pub const ctype_mod = @import("ctype.zig");
pub const encode = @import("encode.zig");
pub const entities = @import("entities.zig");
pub const escape = @import("escape.zig");
pub const explode_mod = @import("explode.zig");
pub const hash = @import("hash.zig");
pub const mb_mod = @import("mb.zig");
pub const number = @import("number.zig");
pub const pad = @import("pad.zig");
pub const replace = @import("replace.zig");
pub const search = @import("search.zig");
pub const sprintf_mod = @import("sprintf.zig");
pub const substr_mod = @import("substr.zig");
pub const trim_mod = @import("trim.zig");
pub const utf8 = @import("utf8.zig");
pub const wrap = @import("wrap.zig");

// ── constants and types ─────────────────────────────────────────────────────

pub const Order = std.math.Order;

pub const PadType = common.PadType;
pub const STR_PAD_LEFT = common.STR_PAD_LEFT;
pub const STR_PAD_RIGHT = common.STR_PAD_RIGHT;
pub const STR_PAD_BOTH = common.STR_PAD_BOTH;

pub const Quotes = common.Quotes;
pub const ENT_COMPAT = common.ENT_COMPAT;
pub const ENT_QUOTES = common.ENT_QUOTES;
pub const ENT_NOQUOTES = common.ENT_NOQUOTES;

pub const CaseMode = mb_mod.CaseMode;
pub const MB_CASE_UPPER = mb_mod.MB_CASE_UPPER;
pub const MB_CASE_LOWER = mb_mod.MB_CASE_LOWER;
pub const MB_CASE_TITLE = mb_mod.MB_CASE_TITLE;

/// The bytes `trim` strips by default: space, \t, \n, \r, NUL, \v.
pub const TRIM_DEFAULT = common.TRIM_DEFAULT;
/// `ucwords`' default separators.
pub const UCWORDS_DELIMITERS = case.UCWORDS_DELIMITERS;

/// An owning, growable string with the whole surface below as methods —
/// `var s = try zig_string.String.from(a, "x"); defer s.deinit();` and then
/// `s.strtoupper()`, `try s.str_replace("a", "b")`, `s.strpos("c")`. One
/// `defer` for a whole pipeline, and `trim`/`substr`/`strtoupper`/`strrev`
/// happen in the buffer it already owns rather than in a fresh allocation.
/// See `String.zig` for the four rules it follows.
pub const String = @import("String.zig");

pub const CharSet = common.CharSet;
pub const Tokenizer = search.Tokenizer;
pub const CsvRow = explode_mod.CsvRow;
pub const Word = wrap.Word;
pub const Arg = sprintf_mod.Arg;

/// The five case functions, rewriting a buffer you already own. Not a PHP
/// concept — see `case.zig`.
pub const inplace = case.inplace;

// ── case ────────────────────────────────────────────────────────────────────

pub const strtolower = case.strtolower;
pub const strtoupper = case.strtoupper;
pub const ucfirst = case.ucfirst;
pub const lcfirst = case.lcfirst;
pub const ucwords = case.ucwords;

// ── trim ────────────────────────────────────────────────────────────────────

pub const trim = trim_mod.trim;
pub const ltrim = trim_mod.ltrim;
pub const rtrim = trim_mod.rtrim;
pub const chop = trim_mod.chop;

// ── search ──────────────────────────────────────────────────────────────────

pub const strpos = search.strpos;
pub const strpos_at = search.strpos_at;
pub const stripos = search.stripos;
pub const stripos_at = search.stripos_at;
pub const strrpos = search.strrpos;
pub const strrpos_at = search.strrpos_at;
pub const strripos = search.strripos;
pub const strripos_at = search.strripos_at;
pub const strstr = search.strstr;
pub const strstr_before = search.strstr_before;
pub const strchr = search.strchr;
pub const stristr = search.stristr;
pub const stristr_before = search.stristr_before;
pub const strrchr = search.strrchr;
pub const strpbrk = search.strpbrk;
pub const strspn = search.strspn;
pub const strspn_at = search.strspn_at;
pub const strcspn = search.strcspn;
pub const strcspn_at = search.strcspn_at;
pub const substr_count = search.substr_count;
pub const substr_count_at = search.substr_count_at;
pub const str_contains = search.str_contains;
pub const str_starts_with = search.str_starts_with;
pub const str_ends_with = search.str_ends_with;

// ── substring ───────────────────────────────────────────────────────────────

pub const substr = substr_mod.substr;
pub const substr_len = substr_mod.substr_len;
pub const substr_replace = substr_mod.substr_replace;
pub const substr_compare = substr_mod.substr_compare;
pub const substr_compare_len = substr_mod.substr_compare_len;
pub const str_split = substr_mod.str_split;

// ── building ────────────────────────────────────────────────────────────────

pub const str_pad = pad.str_pad;
pub const str_repeat = pad.str_repeat;
pub const strrev = pad.strrev;
pub const str_shuffle = pad.str_shuffle;

// ── splitting and joining ───────────────────────────────────────────────────

pub const explode = explode_mod.explode;
pub const explode_limit = explode_mod.explode_limit;
pub const implode = explode_mod.implode;
pub const join = explode_mod.join;
pub const str_getcsv = explode_mod.str_getcsv;

// ── replacement ─────────────────────────────────────────────────────────────

pub const str_replace = replace.str_replace;
pub const str_replace_counted = replace.str_replace_counted;
pub const str_replace_many = replace.str_replace_many;
pub const str_replace_many_counted = replace.str_replace_many_counted;
pub const str_ireplace = replace.str_ireplace;
pub const str_ireplace_counted = replace.str_ireplace_counted;
pub const str_ireplace_many = replace.str_ireplace_many;
pub const str_ireplace_many_counted = replace.str_ireplace_many_counted;
pub const strtr = replace.strtr;
pub const strtr_pairs = replace.strtr_pairs;
pub const str_rot13 = replace.str_rot13;
pub const str_increment = replace.str_increment;
pub const str_decrement = replace.str_decrement;

// ── wrapping and counting ───────────────────────────────────────────────────

pub const wordwrap = wrap.wordwrap;
pub const nl2br = wrap.nl2br;
pub const chunk_split = wrap.chunk_split;
pub const str_word_count = wrap.str_word_count;
pub const str_word_count_words = wrap.str_word_count_words;
pub const str_word_count_positions = wrap.str_word_count_positions;
pub const count_chars = wrap.count_chars;
pub const count_chars_used = wrap.count_chars_used;
pub const count_chars_unused = wrap.count_chars_unused;

// ── comparison ──────────────────────────────────────────────────────────────

pub const strcmp = compare_mod.strcmp;
pub const strncmp = compare_mod.strncmp;
pub const strcasecmp = compare_mod.strcasecmp;
pub const strncasecmp = compare_mod.strncasecmp;
pub const strnatcmp = compare_mod.strnatcmp;
pub const strnatcasecmp = compare_mod.strnatcasecmp;
pub const levenshtein = compare_mod.levenshtein;
pub const levenshtein_cost = compare_mod.levenshtein_cost;
pub const similar_text = compare_mod.similar_text;
pub const similar_text_percent = compare_mod.similar_text_percent;
pub const soundex = compare_mod.soundex;
pub const metaphone = compare_mod.metaphone;

// ── numbers ─────────────────────────────────────────────────────────────────

pub const number_format = number.number_format;

// ── escaping and markup ─────────────────────────────────────────────────────

pub const addslashes = escape.addslashes;
pub const stripslashes = escape.stripslashes;
pub const addcslashes = escape.addcslashes;
pub const stripcslashes = escape.stripcslashes;
pub const quotemeta = escape.quotemeta;
pub const htmlspecialchars = escape.htmlspecialchars;
pub const htmlspecialchars_decode = escape.htmlspecialchars_decode;
pub const htmlentities = escape.htmlentities;
pub const html_entity_decode = escape.html_entity_decode;
pub const strip_tags = escape.strip_tags;
pub const strip_tags_allowed = escape.strip_tags_allowed;

// ── encodings ───────────────────────────────────────────────────────────────

pub const bin2hex = encode.bin2hex;
pub const hex2bin = encode.hex2bin;
pub const base64_encode = encode.base64_encode;
pub const base64_decode = encode.base64_decode;
pub const base64_decode_loose = encode.base64_decode_loose;
pub const urlencode = encode.urlencode;
pub const urldecode = encode.urldecode;
pub const rawurlencode = encode.rawurlencode;
pub const rawurldecode = encode.rawurldecode;
pub const quoted_printable_encode = encode.quoted_printable_encode;
pub const quoted_printable_decode = encode.quoted_printable_decode;
pub const convert_uuencode = encode.convert_uuencode;
pub const convert_uudecode = encode.convert_uudecode;

// ── digests ─────────────────────────────────────────────────────────────────

pub const md5 = hash.md5;
pub const md5_raw = hash.md5_raw;
pub const sha1 = hash.sha1;
pub const sha1_raw = hash.sha1_raw;
pub const crc32 = hash.crc32;

// ── formatting ──────────────────────────────────────────────────────────────

pub const sprintf = sprintf_mod.sprintf;
pub const vsprintf = sprintf_mod.vsprintf;
pub const fprintf = sprintf_mod.fprintf;

// ── multibyte ───────────────────────────────────────────────────────────────

pub const mb_strlen = mb_mod.mb_strlen;
pub const mb_check_encoding = mb_mod.mb_check_encoding;
pub const mb_substr = mb_mod.mb_substr;
pub const mb_substr_len = mb_mod.mb_substr_len;
pub const mb_strpos = mb_mod.mb_strpos;
pub const mb_stripos = mb_mod.mb_stripos;
pub const mb_strrpos = mb_mod.mb_strrpos;
pub const mb_strripos = mb_mod.mb_strripos;
pub const mb_substr_count = mb_mod.mb_substr_count;
pub const mb_str_split = mb_mod.mb_str_split;
pub const mb_strtolower = mb_mod.mb_strtolower;
pub const mb_strtoupper = mb_mod.mb_strtoupper;
pub const mb_convert_case = mb_mod.mb_convert_case;
pub const mb_str_pad = mb_mod.mb_str_pad;
pub const mb_strrev = mb_mod.mb_strrev;

// ── character classes ───────────────────────────────────────────────────────

pub const ctype_alnum = ctype_mod.ctype_alnum;
pub const ctype_alpha = ctype_mod.ctype_alpha;
pub const ctype_cntrl = ctype_mod.ctype_cntrl;
pub const ctype_digit = ctype_mod.ctype_digit;
pub const ctype_graph = ctype_mod.ctype_graph;
pub const ctype_lower = ctype_mod.ctype_lower;
pub const ctype_print = ctype_mod.ctype_print;
pub const ctype_punct = ctype_mod.ctype_punct;
pub const ctype_space = ctype_mod.ctype_space;
pub const ctype_upper = ctype_mod.ctype_upper;
pub const ctype_xdigit = ctype_mod.ctype_xdigit;

test {
    // Pull every file into the test binary, so a file nobody calls still has
    // its compile errors and its tests reported.
    std.testing.refAllDecls(@This());
}
