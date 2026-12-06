#!/bin/sh
set -eu

#  Sources of Rational Apex views (docs/src/configuration.md, "Rational Apex
#  and ApexAda sources"), named with --apex-view and --apex-import, or
#  analyzed through GPR projects that give the Apex file names.
#  tests/apex_views holds two subsystems with one working view each:
#  app.ss/main.wrk imports util.ss/main.wrk, whose units are named
#  unit.1.ada (specification) and unit.2.ada (body), with a child unit
#  (counters.limits.1.ada) and a subunit (counters.reset.2.ada). The app
#  view has a unit in a subdirectory (tools/trace.2.ada), and a .Rational
#  directory, where Apex keeps what it compiles, with a file that is not
#  to be read (.Rational/stale.2.ada, a long line). The GPR projects in
#  tests/apex_views/projects stand for the views: one project a view, a
#  "with" for each view it imports, and the Apex naming scheme shared from
#  apex_naming.gpr.

analyzer=${ANALYZER:-./bin/adalang_analyzer}
views=tests/apex_views
projects=$views/projects
work=$(mktemp -d "${TMPDIR:-/tmp}/adalang-apex.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM

#  Known_Range_Check_Failure finds the assignment in main.2.ada only when
#  the range of Counters.Counter (counters.1.ada) and the value of
#  Counters.Limits.Top (counters.limits.1.ada) resolve. Long_Line finds a
#  line of counters.1.ada: when it is analyzed, and not when it is only
#  looked up.
checks='Known_Range_Check_Failure,Long_Line'
in_app="$views/app.ss/main.wrk/main.2.ada 9 13 Known_Range_Check_Failure"
in_util="$views/util.ss/main.wrk/counters.1.ada 6 121 Long_Line"

#  The findings of a JSON report: file, line, column and check, one a line.
findings() {
   sed -n 's/.*"ruleId": "\([^"]*\)".*"file": "\([^"]*\)", "line": \([0-9]*\), "column": \([0-9]*\).*/\2 \3 \4 \1/p' \
      "$1"
}

#  Runs the analyzer on the rest of the arguments, which must find
#  violations, writing $work/$1.json and $work/$1.log.
analyze() {
   name=$1
   shift
   if "$analyzer" -v -checks="$checks" --format=json \
        --output="$work/$name.json" "$@" >"$work/$name.log" 2>&1
   then
      echo "$name: expected violations" >&2
      cat "$work/$name.log" >&2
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

expect_log() {
   if ! grep -F "$2" "$work/$1.log" >/dev/null; then
      echo "$1: expected in the log: $2" >&2
      cat "$work/$1.log" >&2
      exit 1
   fi
}

#  The sources of the views outside .Rational, which a shell lists.
sources=$(find "$views" -name '*.ada' -not -path '*/.*' | LC_ALL=C sort)

#  The application view: its two sources are analyzed, the four of the
#  view it imports resolve the names it uses and are not analyzed.
analyze view --apex-view="$views/app.ss/main.wrk" \
   --apex-import="$views/util.ss/main.wrk"
expect_log view 'Apex view tests/apex_views/app.ss/main.wrk: 2 sources'
expect_log view 'Apex import tests/apex_views/util.ss/main.wrk: 4 sources'
expect_log view 'Unit lookup covers 6 sources, 2 of them analyzed'
expect_findings view "$in_app"

#  The imported view on its own, named in two arguments: all four of its
#  sources are found under their Apex names, the child unit and the
#  subunit too, and analyzed.
analyze view_util --apex-view "$views/util.ss/main.wrk/"
expect_log view_util 'Unit lookup covers 4 sources, 4 of them analyzed'
expect_findings view_util "$in_util"

#  The same through GPR projects.
analyze app -P "$projects/app.gpr"
expect_log app 'Unit lookup covers 6 sources, 2 of them analyzed'
expect_findings app "$in_app"

analyze util -P "$projects/util.gpr"
expect_log util 'Unit lookup covers 4 sources, 4 of them analyzed'
expect_findings util "$in_util"

#  Without a project: the sources named on the command line are analyzed
#  and resolve one another whatever their names.
analyze files $sources
expect_log files 'Unit lookup covers 6 sources, 6 of them analyzed'
expect_findings files "$in_app
$in_util"

#  A subsystem, or a directory that is not there, is not a view: the error
#  names the views of the subsystem.
expect_error() {
   name=$1
   message=$2
   shift 2
   if "$analyzer" -checks="$checks" "$@" >"$work/$name.log" 2>&1; then
      echo "$name: expected an error" >&2
      cat "$work/$name.log" >&2
      exit 1
   fi
   expect_log "$name" "$message"
}
expect_error subsystem \
   'tests/apex_views/util.ss is an Apex subsystem; name one of its views (main.wrk)' \
   --apex-view=tests/apex_views/util.ss
expect_error missing \
   'Apex view not found: tests/apex_views/app.ss/old.wrk is not a directory' \
   --apex-import=tests/apex_views/app.ss/old.wrk "$views/app.ss/main.wrk/main.2.ada"

#  The compiler checks compile a project with gprbuild, which finds the
#  sources by the project's naming scheme. The sources of views, or named
#  on the command line, are compiled by gcc, which is told the file of
#  each unit: it would look for counters.ads.
compiler='-checks=-*,Compiler_Warning'
spare='main.2.ada:6:4: warning: variable "Spare" is never read and never assigned (-gnatwu) [Compiler_Warning]'
compile() {
   name=$1
   shift
   "$analyzer" "$compiler" -rule-param=Compiler_Warning.options=u "$@" \
      >"$work/$name.log" 2>&1 || true
}
expect_compiled() {
   expect_log "$1" "$spare"
   if grep -F 'could not compile' "$work/$1.log" >/dev/null; then
      echo "$1: the sources did not compile cleanly" >&2
      cat "$work/$1.log" >&2
      exit 1
   fi
}
compile compiler -P "$projects/app.gpr"
if grep -F 'the compiler checks need' "$work/compiler.log" >/dev/null; then
   echo "Apex view compiler checks skipped: no GNAT compiler found"
else
   expect_compiled compiler
   compile compiler_views --apex-view="$views/app.ss/main.wrk" \
      --apex-import="$views/util.ss/main.wrk"
   expect_compiled compiler_views
   compile compiler_files $sources
   expect_compiled compiler_files
fi

echo "Apex view tests passed"
