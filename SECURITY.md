# Security policy

## Supported versions

| Version | Supported |
|---|---|
| 0.1.x | ✅ the current line |
| < 0.1 | ❌ |

While the library is pre-1.0, fixes land on the latest minor release only. Once
1.0 ships, this table will name a supported window.

## Reporting a vulnerability

**Please do not open a public issue for a vulnerability.**

Use GitHub's private vulnerability reporting — the **Report a vulnerability**
button on the repository's *Security* tab. It opens a private thread with the
maintainers and needs no email address.

If you cannot use that, email <shamavurasheed@gmail.com> with
`hkm-string security` in the subject line, and say in the first line that it is
a vulnerability report so it is not read as an ordinary bug.

What helps:

- the input that triggers it, as bytes (hex is ideal — it survives copy/paste);
- which function, and which version or commit;
- what you observed: a panic, an out-of-bounds read, a leak, a hang, wrong
  output on untrusted input;
- the target and optimize mode (`Debug` and `ReleaseSafe` catch things
  `ReleaseFast` turns into silent corruption).

You can expect an acknowledgement within **7 days** and an assessment within
**30**. If a fix is warranted, we will agree a disclosure date with you and
credit you in the release notes unless you would rather we did not.

## What counts as a vulnerability here

This is a string library: it does no I/O, opens no sockets, spawns no
processes, and reads no environment. The realistic attack surface is **memory
safety and resource use when parsing attacker-controlled bytes**. In scope:

- a panic, out-of-bounds read or write, or use-after-free reachable from any
  public function with any input, in `Debug` or `ReleaseSafe`;
- an allocation whose size is not bounded by the input — a small input that
  makes the library ask for a huge buffer;
- quadratic or worse time on an input an attacker chooses, where the function
  is documented as linear;
- a leak on an error path (every allocating function must leave nothing behind
  when it fails);
- wrong output from an escaping function — `htmlspecialchars`, `addslashes`,
  `addcslashes`, `quotemeta`, `rawurlencode` — that under-escapes a byte PHP
  escapes.

Reports of invalid UTF-8 producing U+FFFD, or of a function returning an
error, are **not** vulnerabilities: both are the documented behaviour.

## Not vulnerabilities — by design

These are stated plainly in the README and are not going to change, because
changing them would break the one guarantee the library makes:

**`strip_tags` is not a sanitiser.** It is a transcription of PHP's
`php_strip_tags_ex`, and it removes exactly what PHP removes and misses exactly
what PHP misses. PHP's own manual says the same. Payloads that survive it are
*expected* to survive it; please do not report them. For untrusted HTML,
escape with `htmlspecialchars` or use a real parser.

**`md5`, `sha1` and `crc32` are not security primitives.** They are here for
cache keys, ETags and legacy columns. MD5 and SHA-1 are broken for anything
adversarial and CRC-32 was never a hash. "MD5 is collidable" is true and known;
for passwords, signatures or deduplicating anything an attacker can choose, use
`std.crypto`.

**Matching a PHP bug is not a bug.** Where PHP's behaviour is itself
surprising, this library reproduces it on purpose and pins it with a recorded
test case. If PHP's behaviour has a security consequence in *your* use of it,
the fix belongs in your call site — or in a new, differently named function.
See [CONTRIBUTING.md](CONTRIBUTING.md).

**Unsafe builds.** `ReleaseFast` and `ReleaseSmall` remove Zig's safety
checks, by your choice and not the library's. A report that only reproduces
there is a report about missing bounds checks in your build mode; it is still
worth sending, but say which mode it needs.

## Hardening notes for users

- Prefer `ReleaseSafe` for anything parsing untrusted input. The library is
  tested in all four modes; safety checks cost little here and turn a potential
  corruption into a clean panic.
- Bound the input before you call. Several functions legitimately grow their
  output — `str_repeat`, `chunk_split`, `htmlentities`, `convert_uuencode`,
  `quoted_printable_encode` — so an unbounded input means an unbounded
  allocation. The library propagates `error.OutOfMemory`; it cannot decide for
  you how big is too big.
- Escape on output, never filter on input.
- If you use `String`, remember that views (`slice()`, `strstr`, `explode`)
  borrow the String's own memory and are valid only until the next mutation —
  the same rule as `ArrayList.items`. A use-after-free there is in the calling
  code, not the library, and `ReleaseSafe` will not catch it.
