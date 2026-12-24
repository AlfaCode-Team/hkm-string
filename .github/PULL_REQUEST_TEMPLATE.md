## What this changes

<!-- One or two sentences. If it fixes an issue, say "Fixes #123". -->

## Why PHP behaves this way

<!--
The library's contract is "the same answer PHP gives", so this is the part
reviewers read first. Name the php-src function if you read it
(ext/standard/string.c, formatted_print.c, …), or the recorded case that
proves the behaviour. If this is not a parity change, say "n/a".
-->

## Checks

- [ ] `zig fmt --check src/ test/ examples/ build.zig`
- [ ] `zig build test` — unit tests **and** the 248 recorded PHP answers
- [ ] `zig build example`
- [ ] New or changed behaviour has a case in `tools/gen-golden.php` **and** a
      matching label in `test/parity.zig`, and `test/golden.txt` was
      regenerated with a real PHP
- [ ] New public declarations have a doc comment with PHP's signature and an
      example
- [ ] Allocating code is tested on its failure path, and anything added to
      `String` leaves the String untouched when it fails

## If this changes what a function returns

<!--
Delete this section if it does not. Otherwise: a changed return value is a
breaking change even when the new answer is closer to PHP, because callers may
already depend on the old one. Add a CHANGELOG.md entry under Unreleased, and
say here what the old and new answers are.
-->

## If this is ported from php-src

<!--
Delete if not. Otherwise add the function to the table in THIRD-PARTY.md with
its source file — php-src is BSD-3-Clause and that table is how the notice
keeps travelling with the code.
-->
