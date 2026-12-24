# Contributing

Thanks for looking. **zig-string** has one job — **give the same answer PHP
gives** — and that single rule decides almost every question a contributor
has. Read the next section before anything else; it is the one that catches
people out.

- [The rule that decides everything](#the-rule-that-decides-everything)
- [Getting set up](#getting-set-up)
- [The commands](#the-commands)
- [Adding or changing a function](#adding-or-changing-a-function)
- [Reporting a difference from PHP](#reporting-a-difference-from-php)
- [The generated files](#the-generated-files)
- [Code style](#code-style)
- [Commits and pull requests](#commits-and-pull-requests)
- [Licensing and provenance](#licensing-and-provenance)

---

## The rule that decides everything

**PHP's behaviour is the specification, including the parts that look wrong.**

If `similar_text('Hello', 'World')` returns 1 and you are sure it should be 2,
the library returns 1. If `ctype_digit('')` is `false` where vacuous truth says
it should be `true`, the library returns `false`. If `ucwords('hELLO')` gives
`HELLO` rather than `Hello`, so does this.

A pull request that "fixes" one of these is a pull request that breaks the
library, and the parity suite will say so. If PHP's answer is genuinely
unhelpful for your use case, the right move is a **new, differently named
function** alongside the faithful one — never a change to the faithful one.

Three things follow from the rule:

1. **PHP's source is the reference, not PHP's manual — and a *version* of it.**
   The manual is wrong about `strspn`, which is documented as if it took `a..z`
   ranges and does not. It is out of date about `trim`'s default character set,
   which gained the form feed in **8.6** and does not have it in **8.4**. Where
   they disagree a running PHP wins, `ext/standard/*.c` explains why, and the
   version matters: `test/golden.txt` is recorded on **8.6.1**, and CI holds it
   to that same version.
2. **A behaviour claim needs a recorded answer, not an argument.** "PHP does X"
   is settled by adding a case to `test/golden.txt` and watching it pass or
   fail — see [below](#adding-or-changing-a-function).
3. **Deliberate differences are documented, not silent.** The README has a
   *Known gaps* section and a *Deliberately absent* list. If you introduce a
   difference on purpose, it belongs in one of them, in the same breath as the
   code.

---

## Getting set up

| | |
|---|---|
| **Zig 0.17.1** | required — the build pins `minimum_zig_version` |
| **PHP 8.6.x** | only to *regenerate* the test data; the test suite itself needs no PHP |
| | it must be 8.6: PHP's string behaviour moves between releases, and `test/golden.txt` is recorded on **8.6.1** |
| | the PHP needs `mbstring` and `ctype` (both are in a default build) |

```sh
git clone https://github.com/AlfaCode-Team/zig-string
cd zig-string
zig build test
```

There are **no dependencies** — not in `build.zig.zon`, not vendored, none. If
a change adds one, say why in the pull request; the bar is deliberately high.

---

## The commands

```sh
zig build test                        # 122 unit tests + the 248 PHP parity cases
zig build example                     # run examples/tour.zig — every README example
zig build check -Dtarget=<triple>     # compile for a target without running it
zig build -Doptimize=ReleaseSafe      # install zig-out/lib/libzigstring.a
zig fmt src/ test/ examples/ build.zig
zig fmt --check src/ test/ examples/ build.zig
sh tools/check-readme.sh                 # the docs' numbers still match the code
```

Before you open a pull request, these four must pass:

```sh
zig fmt --check src/ test/ examples/ build.zig
zig build test
zig build example
sh tools/check-readme.sh
```

That last one is why the README's badges can be trusted: every count it
advertises — functions, methods, unit tests, recorded answers, Unicode
mappings, entities, the Zig version, the dependency count — is compared against
the code, and CI fails if any of them has drifted. If you add a function, the
number in the README is part of the change.

CI runs all four, plus every optimize mode, a six-target cross-compile matrix,
and a job that regenerates `test/golden.txt` against a real PHP and fails if it
has drifted.

---

## Adding or changing a function

The library's surface mirrors PHP's, so most work follows the same six steps.

**1. Read PHP's implementation first.** Find the function in
`ext/standard/`, `ext/mbstring/` or `ext/ctype/` and read it. Not the manual —
the C. The hard functions here (`strnatcmp`, `strip_tags`, `metaphone`,
`wordwrap`, `number_format`, `similar_text`, `sprintf`) are line-by-line
transcriptions, and the next one should be too.

**2. Put it in the right module.** `src/` is split by subject —
`case` `trim` `search` `substr` `pad` `explode` `replace` `wrap` `compare`
`number` `escape` `encode` `hash` `sprintf` `mb` `ctype`. Offset arithmetic
(PHP's negative offsets, its clamping, and the places it raises instead) lives
once in `src/common.zig`; call it rather than re-deriving it.

**3. Follow the five conventions.** They are in the README under *The five
conventions* and they are not negotiable, because they are what makes the
surface predictable:

- the allocator comes first, and **only when the function must allocate** — if
  the answer is a piece of the input, return a view, take no allocator, and do
  not return an error union;
- no `false` — a position is `?usize`, a substring is `?[]const u8`;
- comparisons return `std.math.Order`;
- PHP's optional arguments become name suffixes (`_at`, `_len`, `_many`,
  `_counted`, `_pairs`, `_before`, `_raw`, `_allowed`, `_limit`, `_loose`);
- PHP's constants are enums, not ints.

**4. Export it.** Add the re-export to `src/root.zig` so it is reachable as
`zig_string.your_function`, and add the method to `src/String.zig` if the function
makes sense on an owned string. The method follows the four `String` rules in
the README — in particular, **a failing method must leave the String exactly as
it was**, which means building the new bytes before freeing the old.

**5. Record PHP's answer.** Add the case to `tools/gen-golden.php` *and* the
matching case to `test/parity.zig`, then regenerate:

```sh
php tools/gen-golden.php > test/golden.txt
```

The labels on the two sides must match exactly. The suite fails if **either**
side has a label the other lacks, so a case cannot be quietly dropped from one
end. Use `@sprintf(…)` in the generator for a case that deliberately triggers a
PHP notice — PHP's CLI writes those to stdout and they corrupt the file.

**6. Write the unit tests too.** The parity suite proves the answer matches PHP
for the recorded inputs; unit tests cover the edges you reasoned about —
empty input, a lone multi-byte character, a needle longer than the haystack, an
offset past the end, and (for anything that allocates) the failure path with
`std.testing.FailingAllocator`.

If the change touches float formatting, say how you verified it. The current
implementation was settled by differential testing against a running PHP over
tens of thousands of generated cases, not by inspection, because two earlier
"obviously correct" fixes each cost 849 regressions.

---

## Reporting a difference from PHP

This is the most valuable kind of issue, and it has its own template. What
makes it actionable:

```php
php -r 'var_dump(sprintf("%.2f", 1.125));'   // the exact PHP, and its output
php -v                                        # the PHP version
```

```zig
// the equivalent call, and what this library returned
```

Please include the PHP version — PHP's own behaviour changes between releases
(`str_split('')` and `str_getcsv`'s `$escape` both changed recently), and
`test/golden.txt` was recorded on **PHP 8.6.1**.

---

## The generated files

Three files are generated **from PHP itself** and must never be hand-edited:

| File | Generator | Holds |
|---|---|---|
| `src/casemap.zig` | `tools/gen-case.php` | 1,601 upper-case and 1,508 lower-case Unicode mappings |
| `src/entities.zig` | `tools/gen-entities.php` | the 253 HTML 4.01 named entities |
| `test/golden.txt` | `tools/gen-golden.php` | 248 recorded answers, as `label<TAB>hex` |

```sh
php tools/gen-case.php     | zig fmt --stdin > src/casemap.zig
php tools/gen-entities.php | zig fmt --stdin > src/entities.zig
php tools/gen-golden.php   > test/golden.txt
```

A diff in `test/golden.txt` after regenerating is **a real change in PHP's
behaviour**. Read it before committing it, and say what changed in the pull
request — that diff is the most interesting thing in the repository.

---

## Code style

`zig fmt` decides formatting; CI checks it. Beyond that:

- **Comments say why, and cite.** A transcription of C should name the php-src
  function it came from. A branch that looks wrong should say which PHP
  behaviour makes it right. `// handle the edge case` tells a reader nothing;
  `// PHP counts from the end here but clamps at 0 — php_substr does not raise`
  tells them everything.
- **No hidden allocation.** If it allocates, it takes an allocator.
- **No globals, no hidden state.** PHP's `strtok` keeps a process-wide cursor;
  this library's `Tokenizer` is a value you hold. Any future function with
  state gets the same treatment.
- **Errors, not warnings.** Where PHP 8 throws a `ValueError`, return an error
  with a name that says what happened (`error.EmptySeparator`,
  `error.OffsetOutOfRange`, `error.NotAlphanumeric`). Where PHP raises a warning
  and returns `false`, still return an error — a value nobody checked is worse
  than a compile-time nudge.
- **Public declarations get a doc comment** with PHP's signature and at least
  one example, including the surprising case if there is one.

---

## Commits and pull requests

- One logical change per pull request. A parity fix and a new function are two
  pull requests.
- Write the commit message so someone reading `git log` in a year understands
  the change without opening the diff: what changed, and **why PHP behaves that
  way**.
- Reference the issue, and name any `test/golden.txt` case you added as the
  guard for the behaviour.
- Breaking changes to the public surface need a note in `CHANGELOG.md` under
  *Unreleased*.
- Pull requests are squash-merged, so the PR title becomes the commit subject.

Something to know before you start something large: **please open an issue
first** for a new module, a dependency, or anything that changes a convention.
Faithfulness to PHP constrains the design in ways that are not obvious from
the outside, and it is better to find that out in a thread than in a review.

---

## Licensing and provenance

By contributing you agree that your contribution is licensed under the
[MIT License](LICENSE), the same as the rest of the project. There is no CLA.

**If your contribution is a transcription of php-src C code, say so**, and add
the function to the table in [`THIRD-PARTY.md`](THIRD-PARTY.md) with its source
file. php-src is BSD-3-Clause, `strnatcmp` carries Martin Pool's zlib-style
terms, and `metaphone` derives from `Text::Metaphone` — those notices travel
with the code, and the table is how they keep travelling. If you wrote it
independently, say that too; both are welcome, and the distinction matters to
anyone downstream who needs to know what they are shipping.
