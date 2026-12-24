#!/bin/sh
# Checks that the numbers the README advertises — in its badges and in its
# status line — still match the repository. They are written by hand, and a
# hand-written number goes stale; this is what stops it.
#
#     sh tools/check-readme.sh
#
# Run from anywhere. Exits non-zero on the first mismatch, naming both the
# claim and the real value. CI runs it on every push.
set -eu

cd "$(dirname "$0")/.."

status=0

claim() {
    # claim <what> <README says> <repository says>
    if [ "$2" = "$3" ]; then
        printf '  ok     %-26s %s\n' "$1" "$3"
    else
        printf '  WRONG  %-26s README says "%s", repository says "%s"\n' "$1" "$2" "$3"
        status=1
    fi
}

digits() {
    # "1,601" -> "1601", so a claim written for humans compares as a number
    printf '%s' "$1" | tr -d ','
}

echo "README claims vs. the repository:"

# The parity badge, both halves, and the status line -------------------------
cases=$(grep -c . test/golden.txt)
claim "parity badge (passing)" \
      "$(sed -n 's|.*PHP%20parity-\([0-9]*\)%2F[0-9]*-.*|\1|p' README.md)" "$cases"
claim "parity badge (total)" \
      "$(sed -n 's|.*PHP%20parity-[0-9]*%2F\([0-9]*\)-.*|\1|p' README.md)" "$cases"
claim "recorded answers" \
      "$(sed -n 's/^\*\*\([0-9]*\) answers recorded from a real PHP\*\*.*/\1/p' README.md)" "$cases"

# The Zig badge against the manifest ----------------------------------------
claim "zig badge" \
      "$(sed -n 's|.*img.shields.io/badge/zig-\([0-9.]*\)-.*|\1|p' README.md)" \
      "$(sed -n 's/.*minimum_zig_version = "\([^"]*\)".*/\1/p' build.zig.zon)"

# The dependencies badge against the manifest -------------------------------
if grep -q '\.dependencies = \.{}' build.zig.zon; then deps=0; else deps="some"; fi
claim "dependencies badge" \
      "$(sed -n 's|.*img.shields.io/badge/dependencies-\([0-9]*\)-.*|\1|p' README.md)" "$deps"

# The function count on the flat zig_string.* surface ----------------------
# Every `pub const x = module.y;` line, less the ones whose target is a type,
# a constant or a namespace rather than a function.
exports=$(grep -cE '^pub const [a-zA-Z_0-9]+ = [a-z_0-9]+\.[a-zA-Z_0-9]+;' src/root.zig)
nonfns=$(grep -cE '^pub const (PadType|STR_PAD_LEFT|STR_PAD_RIGHT|STR_PAD_BOTH|Quotes|ENT_COMPAT|ENT_QUOTES|ENT_NOQUOTES|CaseMode|MB_CASE_UPPER|MB_CASE_LOWER|MB_CASE_TITLE|TRIM_DEFAULT|UCWORDS_DELIMITERS|CharSet|Tokenizer|CsvRow|Word|Arg|inplace) = ' src/root.zig)
claim "functions" \
      "$(sed -n 's/^\*\*\([0-9]*\) functions\*\*.*/\1/p' README.md | head -1)" \
      "$((exports - nonfns))"

# The String method count ---------------------------------------------------
claim "String methods" \
      "$(sed -n 's/.*\*\*\([0-9]*\) methods\*\* on.*/\1/p' README.md | head -1)" \
      "$(( $(grep -c '^pub fn ' src/String.zig) + $(grep -c '^pub const [a-z_]* = ' src/String.zig) ))"

# The unit-test count the README and CONTRIBUTING.md advertise --------------
# `zig build test` reports named blocks plus the anonymous one in root.zig.
tests=$(( $(cat src/*.zig | grep -c '^test "') + $(cat src/*.zig | grep -c '^test {') ))
claim "unit tests" \
      "$(sed -n 's/.*\*\*\([0-9]*\) unit tests\*\*.*/\1/p' README.md | head -1)" "$tests"
claim "CONTRIBUTING.md: unit tests" \
      "$(grep -oE '[0-9]+ unit tests' CONTRIBUTING.md | head -1 | cut -d' ' -f1)" "$tests"

# The generated data, quoted in the README and in CONTRIBUTING.md -----------
entities=$(grep -cE '^[[:space:]]*\.\{' src/entities.zig)
upper=$(sed -n '/^pub const to_upper/,/^pub const to_lower/p' src/casemap.zig | grep -cE '^[[:space:]]*\.\{')
lower=$(sed -n '/^pub const to_lower/,$p' src/casemap.zig | grep -cE '^[[:space:]]*\.\{')
# CHANGELOG.md is deliberately NOT checked: a released entry is a historical
# record of what shipped, and must not be rewritten when the code moves on.
for doc in README.md CONTRIBUTING.md; do
    claim "$doc: HTML entities" \
          "$(digits "$(grep -oE '[0-9,]+ HTML 4\.01' "$doc" | head -1 | cut -d' ' -f1)")" "$entities"
    claim "$doc: upper mappings" \
          "$(digits "$(grep -oE '[0-9,]+ upper-case and' "$doc" | head -1 | cut -d' ' -f1)")" "$upper"
    claim "$doc: lower mappings" \
          "$(digits "$(grep -oE '[0-9,]+ lower-case' "$doc" | head -1 | cut -d' ' -f1)")" "$lower"
done

echo
if [ "$status" -eq 0 ]; then
    echo "Every number the docs advertise matches the repository."
else
    echo "Update the docs (or the code) so they agree."
fi
exit "$status"
