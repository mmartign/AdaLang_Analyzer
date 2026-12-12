#!/bin/sh
set -eu

#  The checks that read a source one line at a time (Long_Line,
#  Trailing_Whitespace, Malformed_Requirement_Trace,
#  Suppression_Without_Rationale) report with the text of the line, as the
#  checks of the tree do: the excerpt under "source:", a fingerprint of the
#  line, and a comment "adalang-analyzer: ignore <check>" on the line that
#  suppresses the finding. They read the line again while their scan had
#  the file open, and GNAT does not open a file twice: each of their
#  findings had no excerpt, the fingerprint of an empty line, and no way to
#  be suppressed.

analyzer_rel=${ANALYZER:-./bin/adalang_analyzer}
analyzer=$(cd "$(dirname "$analyzer_rel")" && pwd)/$(basename "$analyzer_rel")
work=$(mktemp -d "${TMPDIR:-/tmp}/adalang-line-source.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM

fail() {
   echo "$1" >&2
   exit 1
}

#  Written here: an editor trims the trailing blanks of a fixture.
long=$(printf '%0130d' 0)
rationale='-- rationale: kept for the test'
{
   printf 'procedure Line_Source is\n'
   printf '   A : Integer := 0;   \n'
   printf '   B : Integer := 1;  \n'
   printf '   C : Integer := 2;  --  adalang-analyzer: ignore Trailing_Whitespace %s  \n' "$rationale"
   printf '   D : constant String := "%s";\n' "$long"
   printf '   E : constant String := "%s";  --  adalang-analyzer: ignore Long_Line %s\n' "$long" "$rationale"
   printf 'begin\n'
   printf '   null;\n'
   printf 'end Line_Source;\n'
} >"$work/line_source.adb"

checks=Trailing_Whitespace,Long_Line
(cd "$work" && "$analyzer" --no-config -checks=$checks line_source.adb) \
   >"$work/text.out" 2>&1 || true
(cd "$work" && "$analyzer" --no-config -checks=$checks --format=json \
   line_source.adb) >"$work/json.out" 2>&1 || true

#  Lines 2, 3 and 5 are reported, each with its excerpt.
for line in 2 3 5; do
   grep -q "line_source.adb:$line:" "$work/text.out" \
      || fail "the finding of line $line was not reported"
done
grep -qF '   A : Integer := 0;' "$work/text.out" \
   || fail "a Trailing_Whitespace finding has no excerpt"
grep -qF "   D : constant String := \"$long\";" "$work/text.out" \
   || fail "a Long_Line finding has no excerpt"

#  The comments on lines 4 and 6 suppress their findings.
for line in 4 6; do
   if grep -q "line_source.adb:$line:" "$work/text.out"; then
      fail "the comment on line $line did not suppress its finding"
   fi
done

#  Lines 2 and 3 have the same check and message, but not the same text:
#  three findings, three fingerprints.
findings=$(grep -c '"ruleId"' "$work/json.out" || true)
fingerprints=$(grep -o '"fingerprint": "[0-9a-f]*"' "$work/json.out" \
   | sort -u | wc -l | tr -d ' ')
[ "$findings" = 3 ] || fail "expected 3 findings in JSON, found $findings"
[ "$fingerprints" = 3 ] \
   || fail "expected 3 fingerprints in JSON, found $fingerprints"

echo "line check source tests passed"
