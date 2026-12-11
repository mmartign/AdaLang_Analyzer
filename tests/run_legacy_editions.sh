#!/bin/sh
set -eu

#  Sources of the editions of Ada before Ada 2022 (docs/src/configuration.md,
#  "Editions of Ada"): the Ada 83 forms that Ada 95 made obsolescent
#  (Obsolescent_Feature), the identifiers that later editions made reserved
#  words (Reserved_Word_Identifier), the checks that know the Ada 83 names
#  and forms of what they look for, and the advice that is given only to
#  sources of an edition that can follow it, with the edition read from
#  --ada-version, from the switches of a GPR project and from the
#  configuration pragma of a source.

analyzer=${ANALYZER:-./bin/adalang_analyzer}
work=$(mktemp -d "${TMPDIR:-/tmp}/adalang-editions.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM

#  The findings of a JSON report: file, line, column and check, one a line.
findings() {
   sed -n 's/.*"ruleId": "\([^"]*\)".*"file": "\([^"]*\)", "line": \([0-9]*\), "column": \([0-9]*\).*/\2 \3 \4 \1/p' \
      "$1"
}

#  The number of findings of check $2 in the JSON report $1.
count() {
   findings "$1" | awk -v rule="$2" '$4 == rule {n++} END {print n + 0}'
}

#  Runs the analyzer with checks $2 and the rest of the arguments, writing
#  $work/$1.json and $work/$1.log; the exit status does not matter.
analyze() {
   name=$1
   checks=$2
   shift 2
   "$analyzer" -checks="-*,$checks" --format=json \
      --output="$work/$name.json" "$@" >"$work/$name.log" 2>&1 || true
   if [ ! -s "$work/$name.json" ]; then
      echo "$name: no report" >&2
      cat "$work/$name.log" >&2
      exit 1
   fi
}

expect_count() {
   actual=$(count "$work/$1.json" "$2")
   if [ "$actual" -ne "$3" ]; then
      echo "$1: $actual $2 findings, expected $3" >&2
      findings "$work/$1.json" >&2
      cat "$work/$1.log" >&2
      exit 1
   fi
}

expect_findings() {
   if [ "$(findings "$work/$1.json")" != "$2" ]; then
      echo "$1: unexpected findings" >&2
      findings "$work/$1.json" >&2
      cat "$work/$1.log" >&2
      exit 1
   fi
}

expect_report() {
   if ! grep -F -- "$2" "$work/$1.json" >/dev/null; then
      echo "$1: expected in the report: $2" >&2
      cat "$work/$1.json" >&2
      exit 1
   fi
}

legacy='Obsolescent_Feature,Reserved_Word_Identifier,Lowercase_Keyword,No_Compiler_Extensions'

#  The Ada 83 forms of RM Annex J in a source of the default edition: twelve
#  Obsolescent_Feature findings, one a form.
analyze obsolescent "$legacy" tests/obsolescent_feature_findings.adb
expect_count obsolescent Obsolescent_Feature 12
expect_count obsolescent Lowercase_Keyword 0

#  The same forms in a source with pragma Ada_83: none; pragma Shared,
#  which Ada 83 defines, is not a compiler extension there, and pragma
#  Ada_83, GNAT's own (GNAT's No_Implementation_Pragmas rejects it too), is
#  the one No_Compiler_Extensions finding; Protected and Interface,
#  identifiers there, are Reserved_Word_Identifier findings and not
#  Lowercase_Keyword findings.
analyze ada83 "$legacy" tests/obsolescent_feature_clean.adb
expect_count ada83 Obsolescent_Feature 0
expect_count ada83 No_Compiler_Extensions 1
expect_report ada83 'implementation-defined pragma ada_83 used'
expect_count ada83 Lowercase_Keyword 0
expect_count ada83 Reserved_Word_Identifier 4
expect_report ada83 '"edition": "83", "origin": "pragma"'

#  The eleven identifiers that are reserved words since Ada 95, 2005, 2012
#  or 2022, declared and used: 22 findings; pragma Interface is not one.
analyze reserved "$legacy" tests/reserved_word_identifier_findings.adb
expect_count reserved Reserved_Word_Identifier 22
expect_count reserved Obsolescent_Feature 1
expect_count reserved Lowercase_Keyword 0
for word in 'Abstract is a reserved word since Ada 95' \
            'Interface is a reserved word since Ada 2005' \
            'Some is a reserved word since Ada 2012' \
            'Parallel is a reserved word since Ada 2022'
do
   expect_report reserved "identifier $word"
done

#  The same words as reserved words, in a specification and a body of
#  Ada 2022: no Reserved_Word_Identifier finding, and the reserved words
#  written in capitals are still Lowercase_Keyword findings.
analyze modern "$legacy" tests/reserved_word_identifier_clean.ads \
   tests/reserved_word_identifier_clean.adb
expect_count modern Reserved_Word_Identifier 0
expect_count modern Lowercase_Keyword 5

#  Pragmas the language defines whose names have several words: no
#  No_Compiler_Extensions finding. The pragma that names the edition is
#  GNAT's, not the language's: one.
analyze pragmas No_Compiler_Extensions tests/precision_language_pragmas_clean.ads
expect_count pragmas No_Compiler_Extensions 0
analyze edition_pragma No_Compiler_Extensions tests/language_versions/pinned.adb
expect_count edition_pragma No_Compiler_Extensions 1
expect_report edition_pragma 'implementation-defined pragma ada_2012 used'

#  Pragmas of each edition, under each of the five editions: a pragma a
#  later edition defines is implementation-defined (Volatile in Ada 83;
#  Assert and Unsuppress before Ada 2005; Independent before Ada 2012;
#  Conflict_Check_Policy before Ada 2022), and Suppress with On is
#  obsolescent only from Ada 2005, Ada 95 defining it; from Ada 2012
#  Volatile, Independent and Inline are too, for their aspects (RM J.15).
for case in '83 5 0' '95 4 0' '2005 2 1' '2012 1 4' '2022 0 4'; do
   set -- $case
   analyze "pragmas$1" No_Compiler_Extensions,Obsolescent_Feature \
      --ada-version="$1" tests/edition_pragmas.adb
   expect_count "pragmas$1" No_Compiler_Extensions "$2"
   expect_count "pragmas$1" Obsolescent_Feature "$3"
done
expect_report pragmas95 \
   'implementation-defined pragma assert used (a pragma of the language since Ada 2005; the source is of Ada 95)'
expect_report pragmas2005 \
   'pragma Suppress for one entity (On =>), obsolescent since Ada 2005 (RM J.10)'

#  RM J.13 and J.14 (obsolescent since Ada 2005) and J.15 (since Ada 2012,
#  J.15.14 and J.15.15 since Ada 2022), under each of the five editions.
for case in '83 0' '95 0' '2005 4' '2012 8' '2022 9'; do
   set -- $case
   analyze "annexj$1" Obsolescent_Feature --ada-version="$1" \
      tests/obsolescent_feature_editions.ads
   expect_count "annexj$1" Obsolescent_Feature "$2"
done
for text in \
   'restriction No_Unchecked_Conversion, obsolescent since Ada 2005; use No_Dependence => Ada.Unchecked_Conversion (RM J.13)' \
   'Ada.Characters.Handling.To_String, obsolescent since Ada 2005; use Ada.Characters.Conversions.To_String (RM J.14)' \
   'pragma Pack, obsolescent since Ada 2012; use the Pack aspect (RM J.15.3)' \
   'pragma Elaborate_Body, obsolescent since Ada 2022; use the Elaborate_Body aspect (RM J.15.14)'
do
   expect_report annexj2022 "$text"
done

#  RM J.3 (digits constraint of a floating point subtype), J.4 ('Constrained
#  of a subtype) and J.9 ('Storage_Size of a task subtype, read and
#  specified), obsolescent since Ada 95, and J.11 ('Class of an untagged
#  incomplete type), since Ada 2005, under each of the five editions.
for case in '83 0' '95 4' '2005 5' '2012 5' '2022 5'; do
   set -- $case
   analyze "attributes$1" Obsolescent_Feature --ada-version="$1" \
      tests/obsolescent_feature_attributes.adb
   expect_count "attributes$1" Obsolescent_Feature "$2"
done
expect_report attributes95 \
   'Storage_Size clause of the task type Worker, obsolescent since Ada 95; use pragma Storage_Size (RM J.9)'
expect_report attributes2012 \
   'Storage_Size clause of the task type Worker, obsolescent since Ada 95; use the Storage_Size aspect (RM J.9)'
for text in \
   'digits constraint of a floating point subtype, obsolescent since Ada 95; declare a new floating point type (RM J.3)' \
   "Keys.Key'Constrained of a subtype, obsolescent since Ada 95; only an object's Constrained is not (RM J.4)" \
   "Worker'Storage_Size of a task subtype, obsolescent since Ada 95; use the attribute of a task object (RM J.9)" \
   "Node'Class of an incomplete type that is not tagged, obsolescent since Ada 2005; declare it 'type Node is tagged;' (RM J.11)"
do
   expect_report attributes2022 "$text"
done

#  'Class of an untagged incomplete type where its full view is not seen:
#  before the completion in the same specification, in the private part
#  whose type the body completes, and in the body before the completion;
#  not after it, nor in a unit that sees the full view.
analyze incomplete Obsolescent_Feature tests/legacy_incomplete/shapes.ads \
   tests/legacy_incomplete/clients.ads tests/legacy_incomplete/hidden.ads \
   tests/legacy_incomplete/hidden.adb
expect_findings incomplete 'tests/legacy_incomplete/shapes.ads 5 33 Obsolescent_Feature
tests/legacy_incomplete/hidden.ads 7 30 Obsolescent_Feature
tests/legacy_incomplete/hidden.adb 4 29 Obsolescent_Feature'

#  pragma Interface in a source of Ada 95, which removed it: obsolescent and
#  implementation-defined there (RM J.12 is of Ada 2005), with the edition
#  pragma; 'Class of an untagged incomplete type is Ada 95 itself.
analyze interface95 Obsolescent_Feature,No_Compiler_Extensions \
   tests/obsolescent_feature_ada95_interface.ads
expect_count interface95 Obsolescent_Feature 1
expect_count interface95 No_Compiler_Extensions 2
expect_report interface95 'Ada 83 pragma Interface, which Ada 95 removed; use pragma Import'
expect_report interface95 \
   'implementation-defined pragma interface used (Ada 95 removed it; Ada 2005 took it back, RM J.12)'

#  Unchecked_Deallocation, Unchecked_Conversion and "for X use at A" by
#  their Ada 83 names and forms are the constructs the checks look for.
analyze names 'No_Unchecked_Deallocation,No_Unchecked_Conversion,Use_After_Free,Constant_Overlay,Not_Imported_Overlay' \
   tests/legacy_ada83_names_findings.adb
for rule in No_Unchecked_Deallocation No_Unchecked_Conversion \
            Use_After_Free Constant_Overlay Not_Imported_Overlay
do
   expect_count names "$rule" 1
done

#  The loop of a task that runs as long as the partition does is not an
#  Infinite_Loop finding, a loop with no way out nested in it is.
analyze task_clean Infinite_Loop tests/infinite_loop_task_clean.adb
expect_count task_clean Infinite_Loop 0
analyze task_finding Infinite_Loop tests/infinite_loop_task_finding.adb
expect_findings task_finding \
   'tests/infinite_loop_task_finding.adb 11 10 Infinite_Loop'

#  Advice that needs a later edition is given to sources of that edition,
#  here the edition of --ada-version.
gated='Use_Membership,Membership_For_Validity,Missing_Overriding_Indicator,Use_For_Of_Loop'
source=tests/edition_gated_suggestions.adb
f_range="$source 36 7 Use_Membership"
f_valid="$source 39 7 Membership_For_Validity"
f_over="$source 10 7 Missing_Overriding_Indicator"
f_for_of="$source 30 4 Use_For_Of_Loop"
f_or="$source 33 7 Use_Membership"
nl='
'
for version in 83 95 2005 2012 2022; do
   analyze "v$version" "$gated" --ada-version="$version" "$source"
   expect_report "v$version" "\"default\": \"$version\", \"origin\": \"option\""
done
expect_findings v83 "$f_range"
expect_findings v95 "$f_range$nl$f_valid"
expect_findings v2005 "$f_over$nl$f_range$nl$f_valid"
expect_findings v2012 "$f_over$nl$f_for_of$nl$f_or$nl$f_range$nl$f_valid"
expect_findings v2022 "$(findings "$work/v2012.json")"

#  Without --ada-version a source is of Ada 2022.
analyze default "$gated" "$source"
expect_findings default "$(findings "$work/v2012.json")"
expect_report default '"default": "2022", "origin": "default"'

#  Editions spelled with the year in full, in two digits and with "Ada".
for version in 1983 ada83 Ada_83; do
   analyze "spelling_$version" "$gated" --ada-version "$version" "$source"
   expect_findings "spelling_$version" "$f_range"
done
analyze spelling_05 "$gated" --ada-version=05 "$source"
expect_findings spelling_05 "$(findings "$work/v2005.json")"

#  An edition that does not exist is an error.
if "$analyzer" -checks="$gated" --ada-version=2009 "$source" \
     >"$work/bad.log" 2>&1
then
   echo "--ada-version=2009 was accepted" >&2
   exit 1
fi
if ! grep -F 'ada-version' "$work/bad.log" >/dev/null; then
   echo "--ada-version=2009: no message naming the option" >&2
   cat "$work/bad.log" >&2
   exit 1
fi

#  A GPR project compiles its sources as Ada 95 and modern.adb as Ada 2012;
#  pinned.adb says it is of Ada 2012 with pragma Ada_2012. The "or" form
#  of Use_Membership is reported in the two sources of Ada 2012 only, and
#  --ada-version does not change the editions the project gives.
editions=tests/language_versions
for option in '' --ada-version=83; do
   analyze "gpr$option" Use_Membership $option -P "$editions/editions.gpr"
   expect_findings "gpr$option" "$editions/modern.adb 6 7 Use_Membership
$editions/pinned.adb 7 7 Use_Membership"
   expect_report "gpr$option" \
      "\"file\": \"$editions/plain.adb\", \"edition\": \"95\", \"origin\": \"project\""
   expect_report "gpr$option" \
      "\"file\": \"$editions/modern.adb\", \"edition\": \"2012\", \"origin\": \"project\""
   expect_report "gpr$option" \
      "\"file\": \"$editions/pinned.adb\", \"edition\": \"2012\", \"origin\": \"pragma\""
done

echo "legacy editions: all cases verified"
