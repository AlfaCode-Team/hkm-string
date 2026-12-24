# Changelog

All notable changes to this project are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/).

Because the library's contract is "the same answer PHP gives", one entry type
matters more than the others: **a change in what a function returns is a
breaking change**, even when the new answer is closer to PHP — downstream code
may already depend on the old one. Those are called out explicitly.

## [Unreleased]

Nothing yet.

## [0.1.0] — unreleased

The first release of **hkm-string**. Everything below is new, so this entry describes the shape
of the library rather than listing each function.

### Added

- **141 functions** on a flat `hkm_string.*` surface, named as PHP names them, across
  case, trim, search, substring, padding, splitting, joining, replacing,
  wrapping, counting, comparing, number formatting, escaping, HTML,
  encodings, digests, `sprintf`, multibyte and character classes.
- **`hkm_string.String`** — an owning, growable string type with **182 methods**,
  meant to stand in for `[]const u8` wherever a value is built up rather than
  borrowed. Four rules govern it: a method PHP returns a string from mutates in
  place; a method PHP returns a number, boolean, position or order from returns
  it; a failing method changes nothing; and any string-shaped value is accepted
  as an argument.
- **Views instead of copies** wherever PHP's answer is a piece of its input —
  `trim`, `substr`, `strstr`, `strpbrk`, `explode`, `str_split` and the rest
  take no allocator and cannot fail.
- **`?usize` instead of `false`** for every position, and `std.math.Order` for
  every comparison.
- **`sprintf`, `vsprintf` and `fprintf`** implementing PHP's grammar, not C's:
  positional `%2$s`, the `%'x` custom pad character, zero-padded strings,
  unpadded exponents, and `%b` as two's complement.
- **Exact float formatting**, converted from the double's bits rather than
  through `std.fmt`, so that `%.2f` of `1.125` is `1.12` (PHP breaks an exact
  tie to the even digit) and `%f` of `1e25` is PHP's full
  `10000000000000000905969664.000000`.
- **UTF-8 handling with PHP's maximal-subpart error recovery**, so no multibyte
  function can fail on malformed input.
- **1,601 upper-case and 1,508 lower-case Unicode mappings**, and the
  **253 HTML 4.01 entities**, both generated from PHP itself.
- A **parity suite** of 248 answers recorded from PHP 8.6.1, which fails if
  either side has a case the other lacks, plus 122 unit tests.
- `examples/tour.zig`, runnable with `zig build example`, from which every
  example in the README is taken.

### Known gaps

- `%s` and `%g` can drop a trailing zero PHP keeps, for a value needing exactly
  one digit more than the precision with a tie at that digit — 3 of 40,000
  random doubles. `%f` and `%e` are unaffected.
- `strip_tags` is a faithful transcription of PHP's, which means it is **not a
  sanitiser**. See [SECURITY.md](SECURITY.md).

### Deliberately absent

Locale (`setlocale`, `strcoll`, `money_format`), encoding conversion
(`mb_convert_encoding`, `iconv`), file digests (`md5_file`), `crypt` and
`password_*`, `printf`/`echo`, `sscanf`/`parse_str`, `mb_strwidth` and
`ENT_HTML5`. The README says why for each.

[Unreleased]: https://github.com/AlfaCode-Team/hkm-string/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/AlfaCode-Team/hkm-string/releases/tag/v0.1.0
