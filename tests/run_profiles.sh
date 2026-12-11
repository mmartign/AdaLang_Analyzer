#!/bin/sh
set -eu

#  The two profiles of checks, --profile=bug-risk and --profile=style, and
#  the scopes that report findings only on what changed since a git
#  revision or only in sources of a recent edition (--changed-since,
#  --scope, --style-scope; docs/src/configuration.md, "Profiles" and
#  "Reporting on what changed").
#
#  The scopes are tested in a git repository made here. Its first commit
#  on main holds legacy.adb and kept.adb, each with a finding of the
#  bug-risk profile (Self_Assignment, line 3) and one of the style
#  profile (Redundant_Boolean_Comparison, line 4). The branch feature
#  leaves main there, and main goes on with a commit that changes
#  kept.adb. On feature, the work tree adds two lines with the same two
#  findings to legacy.adb (lines 7 and 8) and a file git does not track,
#  added.adb, of Ada 2012 by its pragma, with the two findings at lines 4
#  and 5. Measured from where feature left main, the changes are lines 7
#  to 10 of legacy.adb and all of added.adb; kept.adb did not change,
#  although it differs from the kept.adb of main.

analyzer=${ANALYZER:-./bin/adalang_analyzer}
case "$analyzer" in
   /*) ;;
   *) analyzer=$(cd "$(dirname "$analyzer")" && pwd)/$(basename "$analyzer") ;;
esac
work=$(mktemp -d "${TMPDIR:-/tmp}/adalang-profiles.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
repo=$work/repo
out=$work/out
mkdir "$repo" "$out"

#  The findings of a JSON report: file, line and check, one a line.
findings() {
   sed -n 's/.*"ruleId": "\([^"]*\)".*"file": "\([^"]*\)", "line": \([0-9]*\),.*/\2 \3 \1/p' \
      "$1"
}

#  The profile of each finding of a JSON report, one a line.
profiles() {
   sed -n 's/.*"ruleId": .*"profile": "\([^"]*\)".*/\1/p' "$1"
}

#  Runs the analyzer in the repository with the rest of the arguments on
#  its three sources, writing $out/$1.json and $out/$1.log; the exit
#  status is written to $out/$1.status.
analyze() {
   name=$1
   shift
   status=0
   (cd "$repo" && "$analyzer" --format=json --output="$out/$name.json" \
      "$@" legacy.adb kept.adb added.adb) >"$out/$name.log" 2>&1 \
      || status=$?
   echo "$status" >"$out/$name.status"
   if [ ! -s "$out/$name.json" ]; then
      echo "$name: no report" >&2
      cat "$out/$name.log" >&2
      exit 1
   fi
}

expect_findings() {
   if [ "$(findings "$out/$1.json")" != "$2" ]; then
      echo "$1: unexpected findings" >&2
      findings "$out/$1.json" >&2
      cat "$out/$1.log" >&2
      exit 1
   fi
}

expect_report() {
   if ! grep -F -- "$2" "$out/$1.json" >/dev/null; then
      echo "$1: expected in the report: $2" >&2
      cat "$out/$1.json" >&2
      exit 1
   fi
}

expect_log() {
   if ! grep -F -- "$2" "$out/$1.log" >/dev/null; then
      echo "$1: expected in the log: $2" >&2
      cat "$out/$1.log" >&2
      exit 1
   fi
}

git_() {
   git -C "$repo" -c user.name=AdaLang -c user.email=adalang@example.invalid \
      -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@" >/dev/null
}

#  A source named $1 (Legacy, Kept, ...) with the two findings.
source_text() {
   cat <<EOF
procedure $1 (Flag : Boolean; X : in out Integer) is
begin
   X := X;
   if Flag = True then
      X := 1;
   end if;
end $1;
EOF
}

git_ init -q
git_ checkout -q -b main
source_text Legacy >"$repo/legacy.adb"
source_text Kept >"$repo/kept.adb"
git_ add legacy.adb kept.adb
git_ commit -q -m base
base=$(git -C "$repo" rev-parse HEAD)
git_ branch feature
printf '%s\n' '--  Changed on main after feature left it.' >>"$repo/kept.adb"
git_ commit -q -a -m 'main goes on'
git_ checkout -q feature
cat >"$repo/legacy.adb" <<'EOF'
procedure Legacy (Flag : Boolean; X : in out Integer) is
begin
   X := X;
   if Flag = True then
      X := 1;
   end if;
   X := X;
   if Flag = True then
      X := 2;
   end if;
end Legacy;
EOF
{
   echo 'pragma Ada_2012;'
   source_text Added
} >"$repo/added.adb"

#  --- Profiles ---------------------------------------------------------

#  Each check of the two profiles says so in the list of checks: 67 checks
#  of defects, risks and portability, and 46 of style and modernization.
"$analyzer" -list-checks >"$out/list.log" 2>&1
for pair in bug-risk:67 style:46; do
   profile=${pair%%:*}
   expected=${pair#*:}
   actual=$(grep -c "^    Profile: $profile\$" "$out/list.log" || true)
   if [ "$actual" -ne "$expected" ]; then
      echo "-list-checks: $actual checks of profile $profile, expected $expected" >&2
      exit 1
   fi
done

#  --profile=bug-risk enables the checks of that profile and only them:
#  the Self_Assignment findings, not the Redundant_Boolean_Comparison ones.
analyze bug_risk --profile=bug-risk
expect_report bug_risk '"selectedPreset": "bug-risk"'
if [ "$(profiles "$out/bug_risk.json" | sort -u)" != bug-risk ]; then
   echo "--profile=bug-risk: a finding of another profile" >&2
   cat "$out/bug_risk.json" >&2
   exit 1
fi
for line in 'legacy.adb 3' 'legacy.adb 7' 'kept.adb 3' 'added.adb 4'; do
   if ! findings "$out/bug_risk.json" \
        | grep -Fx "$line Self_Assignment" >/dev/null
   then
      echo "--profile=bug-risk: no Self_Assignment at $line" >&2
      cat "$out/bug_risk.json" >&2
      exit 1
   fi
done

#  --profile=style the other way round.
analyze style --profile=style
expect_report style '"selectedPreset": "style"'
if [ "$(profiles "$out/style.json" | sort -u)" != style ]; then
   echo "--profile=style: a finding of another profile" >&2
   cat "$out/style.json" >&2
   exit 1
fi
if [ "$(findings "$out/style.json" | grep Redundant_Boolean_Comparison)" != \
     'legacy.adb 4 Redundant_Boolean_Comparison
legacy.adb 8 Redundant_Boolean_Comparison
kept.adb 4 Redundant_Boolean_Comparison
added.adb 5 Redundant_Boolean_Comparison' ]
then
   echo "--profile=style: not the Redundant_Boolean_Comparison findings" >&2
   cat "$out/style.json" >&2
   exit 1
fi

#  Both profiles together; -checks= after a profile refines it.
analyze both --profile=bug-risk,style
expect_report both '"selectedPreset": "bug-risk,style"'
if [ "$(profiles "$out/both.json" | sort -u | tr '\n' ' ')" != 'bug-risk style ' ]
then
   echo "--profile=bug-risk,style: not the findings of both profiles" >&2
   cat "$out/both.json" >&2
   exit 1
fi
analyze refined --profile=style -checks=-Redundant_Boolean_Comparison
if findings "$out/refined.json" | grep Redundant_Boolean_Comparison >/dev/null
then
   echo "--profile=style -checks=-Redundant_Boolean_Comparison: a finding of it" >&2
   cat "$out/refined.json" >&2
   exit 1
fi

#  A profile that does not exist is an error.
if (cd "$repo" && "$analyzer" --profile=pedantic legacy.adb) \
     >"$out/bad_profile.log" 2>&1
then
   echo "--profile=pedantic was accepted" >&2
   exit 1
fi
expect_log bad_profile 'pedantic'

#  The SARIF report gives the profile of a finding too.
(cd "$repo" && "$analyzer" --format=sarif --output="$out/both.sarif" \
   --profile=bug-risk,style legacy.adb) >/dev/null 2>&1 || true
for profile in bug-risk style; do
   if ! grep -F "\"profile\": \"$profile\"" "$out/both.sarif" >/dev/null; then
      echo "SARIF report: no finding of profile $profile" >&2
      cat "$out/both.sarif" >&2
      exit 1
   fi
done

#  --- Scopes -----------------------------------------------------------

checks='-checks=-*,Self_Assignment,Redundant_Boolean_Comparison'
all='legacy.adb 3 Self_Assignment
legacy.adb 4 Redundant_Boolean_Comparison
legacy.adb 7 Self_Assignment
legacy.adb 8 Redundant_Boolean_Comparison
kept.adb 3 Self_Assignment
kept.adb 4 Redundant_Boolean_Comparison
added.adb 4 Self_Assignment
added.adb 5 Redundant_Boolean_Comparison'

analyze all "$checks"
expect_findings all "$all"
expect_report all '"scope": "all", "styleScope": "all", "outOfScopeFindings": 0'

#  Style findings only on the lines changed since feature left main; the
#  findings of the bug-risk profile everywhere.
analyze style_lines "$checks" --changed-since=main --style-scope=changed-lines
expect_findings style_lines 'legacy.adb 3 Self_Assignment
legacy.adb 7 Self_Assignment
legacy.adb 8 Redundant_Boolean_Comparison
kept.adb 3 Self_Assignment
added.adb 4 Self_Assignment
added.adb 5 Redundant_Boolean_Comparison'
expect_report style_lines "\"changedSince\": \"main\", \"changedBase\": \"$base\""
expect_report style_lines \
   '"scope": "all", "styleScope": "changed-lines", "outOfScopeFindings": 2'

#  Every finding only on the changed lines.
analyze lines "$checks" --changed-since=main --scope=changed-lines
expect_findings lines 'legacy.adb 7 Self_Assignment
legacy.adb 8 Redundant_Boolean_Comparison
added.adb 4 Self_Assignment
added.adb 5 Redundant_Boolean_Comparison'
expect_report lines '"outOfScopeFindings": 4'

#  Every finding only in the changed files.
analyze files "$checks" --changed-since=main --scope=changed-files
expect_findings files 'legacy.adb 3 Self_Assignment
legacy.adb 4 Redundant_Boolean_Comparison
legacy.adb 7 Self_Assignment
legacy.adb 8 Redundant_Boolean_Comparison
added.adb 4 Self_Assignment
added.adb 5 Redundant_Boolean_Comparison'
expect_report files '"outOfScopeFindings": 2'

#  Measured from the base commit, or from feature, which is HEAD, the
#  changes are the same. (Measured from the commit of main, the last line
#  of kept.adb would be a change, and kept.adb a changed file.)
analyze from_base "$checks" --changed-since="$base" --scope=changed-lines
expect_findings from_base "$(findings "$out/lines.json")"
analyze same_rev "$checks" --changed-since=feature --scope=changed-files
expect_findings same_rev "$(findings "$out/files.json")"

#  Style findings only in sources of Ada 2012 and later, with the other
#  sources of Ada 95: no git needed.
analyze recent "$checks" --ada-version=95 --style-scope=ada2012
expect_findings recent 'legacy.adb 3 Self_Assignment
legacy.adb 7 Self_Assignment
kept.adb 3 Self_Assignment
added.adb 4 Self_Assignment
added.adb 5 Redundant_Boolean_Comparison'
expect_report recent '"outOfScopeFindings": 3'

#  The style findings of Ada 2012 sources, and those on the changed lines of
#  the older ones.
analyze recent_or_changed "$checks" --ada-version=95 --changed-since=main \
   --style-scope=ada2012,changed-lines
expect_findings recent_or_changed 'legacy.adb 3 Self_Assignment
legacy.adb 7 Self_Assignment
legacy.adb 8 Redundant_Boolean_Comparison
kept.adb 3 Self_Assignment
added.adb 4 Self_Assignment
added.adb 5 Redundant_Boolean_Comparison'
expect_report recent_or_changed '"outOfScopeFindings": 2'

#  With the default edition, Ada 2022, every source is recent enough.
analyze recent_default "$checks" --style-scope=ada2012
expect_findings recent_default "$all"

#  A later --style-scope replaces an earlier one.
analyze replaced "$checks" --changed-since=main --style-scope=changed-lines \
   --style-scope=all
expect_findings replaced "$all"

#  Findings out of scope do not make the run fail.
status=0
(cd "$repo" && "$analyzer" "$checks" --changed-since=main \
   --scope=changed-lines kept.adb) >"$out/quiet.log" 2>&1 || status=$?
if [ "$status" -ne 0 ]; then
   echo "findings out of scope made the run fail ($status)" >&2
   cat "$out/quiet.log" >&2
   exit 1
fi
expect_log quiet 'Out of scope  : 2 (--scope changed-lines, --style-scope all)'

#  A scope about changes needs --changed-since; the revision must exist;
#  an item must be one of those of the scope; --changed-since with no
#  scope about changes has no effect, and a warning says so.
for case in 'no_revision:--scope=changed-lines' \
            'bad_revision:--changed-since=no-such-revision --scope=changed-files' \
            'bad_item:--scope=changed-lines,branch' \
            'bad_style_item:--style-scope=ada2009'
do
   name=${case%%:*}
   options=${case#*:}
   # shellcheck disable=SC2086
   if (cd "$repo" && "$analyzer" "$checks" $options legacy.adb) \
        >"$out/$name.log" 2>&1
   then
      echo "$name: $options was accepted" >&2
      cat "$out/$name.log" >&2
      exit 1
   fi
done
expect_log no_revision 'changed-since'
expect_log bad_revision 'no-such-revision'
expect_log bad_item 'branch'
expect_log bad_style_item 'ada2009'
analyze unused "$checks" --changed-since=main
expect_findings unused "$all"
expect_log unused 'changed-since'

echo "profiles and scopes: all cases verified"
