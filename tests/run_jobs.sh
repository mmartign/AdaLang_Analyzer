#!/bin/sh
set -eu

#  --jobs=N analyzes the sources in N worker processes, and reports them as
#  one process does: the same text (with -v, every finding, verbose line and
#  proof obligation in the same order), the same JSON and SARIF, the same
#  lines on standard error, and the same exit status. The sources give
#  findings of the line checks and of the tree checks, proof obligations of
#  generic units with instances (the instance passes run after the
#  sources), a source that does not parse, and one that is not there.

analyzer_rel=${ANALYZER:-./bin/adalang_analyzer}
analyzer=$(cd "$(dirname "$analyzer_rel")" && pwd)/$(basename "$analyzer_rel")
work=$(mktemp -d "${TMPDIR:-/tmp}/adalang-jobs.XXXXXX")
#  As the analyzer names it to its workers (pgrep finds them by it).
work=$(cd "$work" && pwd -P)
trap 'rm -rf "$work"' EXIT HUP INT TERM

sources='tests/invalid_syntax.adb tests/bug_findings.adb
tests/new_checks_findings.adb tests/do178c_findings.adb
tests/precision_trailing_whitespace_finding.adb
tests/verification_generic_instances.ads tests/verification_generic_instances.adb
tests/verification_generic_inner.ads tests/verification_generic_inner.adb
tests/verification_generic_lanes.ads tests/verification_generic_lanes.adb
tests/verification_generic_lanes-wide.ads tests/verification_generic_lanes-wide.adb
tests/verification_array_records.ads tests/verification_array_records.adb
tests/no_such_source.adb'
source_count=$(echo $sources | wc -w | tr -d ' ')

#  Every check but the compiler's, which only runs with GNAT on the path.
checks=$("$analyzer" -list-checks 2>/dev/null \
   | sed -n 's/^  \([A-Z][A-Za-z0-9_]*\) \[.*/\1/p' \
   | grep -v '^Compiler_' | paste -sd, -)

fail() {
   echo "$1" >&2
   exit 1
}

#  One run with one process and one with three, on the same arguments.
compare() {
   name=$1
   shift
   status_1=0
   "$analyzer" "$@" $sources >"$work/$name.1.out" 2>"$work/$name.1.err" \
      || status_1=$?
   status_3=0
   "$analyzer" --jobs=3 "$@" $sources >"$work/$name.3.out" \
      2>"$work/$name.3.err" || status_3=$?
   for stream in out err; do
      if ! cmp -s "$work/$name.1.$stream" "$work/$name.3.$stream"; then
         diff "$work/$name.1.$stream" "$work/$name.3.$stream" | head -20 >&2
         fail "--jobs=3 changed the standard $stream of: $*"
      fi
   done
   [ "$status_1" = "$status_3" ] \
      || fail "--jobs=3 changed the exit status ($status_1, $status_3) of: $*"
   [ -s "$work/$name.1.out" ] || fail "no report from: $*"
}

compare text --verify -v -checks="$checks"
compare json --verify --format=json -checks="$checks"
compare sarif --verify --format=sarif
compare plain -v

#  A baseline written by one process holds for three: the findings it
#  names are matched in the same order.
"$analyzer" -checks="$checks" --write-baseline="$work/baseline.json" \
   $sources >/dev/null 2>&1 || true
[ -s "$work/baseline.json" ] || fail "no baseline written"
compare baseline -checks="$checks" --baseline="$work/baseline.json"
grep -q '^Violations    : 0$' "$work/baseline.1.out" \
   || fail "the baseline did not match the findings it was written from"

#  A worker started by hand on a directory that lists the sources takes
#  each of them, writes a record of each, and reports nothing itself.
mkdir "$work/run"
for source in $sources; do
   echo "$source"
done >"$work/run/files.txt"
"$analyzer" --jobs-worker="$work/run" --verify -checks="$checks" $sources \
   >"$work/worker.out" 2>&1 || fail "the worker failed"
[ ! -s "$work/worker.out" ] || fail "the worker reported: $(head -3 "$work/worker.out")"
records=$(ls "$work/run" | grep -c '^record-[0-9]*$' || true)
[ "$records" = "$source_count" ] \
   || fail "the worker wrote $records records for $source_count sources"
claims=$(ls "$work/run" | grep -c '^claim-[0-9]*$' || true)
[ "$claims" = "$source_count" ] \
   || fail "the worker took $claims sources of $source_count"

#  A second worker on the same directory finds every source taken.
mkdir "$work/run2"
cp "$work/run/files.txt" "$work/run2/files.txt"
for index in $(seq 1 "$source_count"); do
   : >"$work/run2/claim-$index"
done
"$analyzer" --jobs-worker="$work/run2" --verify $sources \
   >"$work/worker2.out" 2>&1 || fail "the second worker failed"
[ "$(ls "$work/run2" | grep -c '^record-' || true)" = 0 ] \
   || fail "a worker analyzed a source another had taken"

#  A worker that finds other sources than the run listed analyzes none.
mkdir "$work/other"
echo tests/bug_findings.adb >"$work/other/files.txt"
if "$analyzer" --jobs-worker="$work/other" $sources >/dev/null 2>&1; then
   fail "a worker with other sources succeeded"
fi
[ "$(ls "$work/other" | grep -c '^record-' || true)" = 0 ] \
   || fail "a worker with other sources analyzed them"

#  --jobs=0 is one process for each processor; a value that is not a
#  number is refused.
"$analyzer" --jobs=0 -checks="$checks" $sources >"$work/zero.out" 2>&1 || true
"$analyzer" -checks="$checks" $sources >"$work/one.out" 2>&1 || true
cmp -s "$work/zero.out" "$work/one.out" || fail "--jobs=0 changed the report"
if "$analyzer" --jobs=many tests/bug_findings.adb >"$work/bad.out" 2>&1; then
   fail "--jobs=many was accepted"
fi
grep -q "invalid number of jobs 'many'" "$work/bad.out" \
   || fail "--jobs=many was refused without saying why"

#  -j<n>, -j <n>, --jobs <n> and --jobs=auto are the same option.
for form in "-j2" "-j 2" "--jobs 2" "--jobs=auto" "-j auto"; do
   # shellcheck disable=SC2086
   "$analyzer" $form -checks="$checks" $sources >"$work/form.out" 2>&1 || true
   cmp -s "$work/form.out" "$work/one.out" \
      || fail "$form changed the report"
done
if "$analyzer" tests/bug_findings.adb -j >"$work/bad.out" 2>&1; then
   fail "-j without a number was accepted"
fi
grep -q "expected argument for -j" "$work/bad.out" \
   || fail "-j without a number was refused without saying why"

#  A run leaves nothing behind, in the current directory or in the
#  directory of temporary files, where its records go.
mkdir "$work/tmp" "$work/cwd"
absolute=""
for source in $sources; do
   absolute="$absolute $PWD/$source"
done
# shellcheck disable=SC2086
(cd "$work/cwd" && TMPDIR="$work/tmp" "$analyzer" --jobs=3 \
   -checks="$checks" $absolute >/dev/null 2>&1) || true
[ -z "$(ls -A "$work/cwd")" ] || fail "--jobs wrote to the current directory"
[ -z "$(ls -A "$work/tmp")" ] || fail "--jobs left its records behind"

#  A run deletes the directories that runs which ended left (interrupted
#  with their workers, or killed): that of a process that no longer runs
#  (no system gives 99999999 to a process), not that of one that runs (this
#  shell; on Windows its own id), nor what is not the directory of a run.
mkdir "$work/stale"
mkdir "$work/stale/adalang-jobs-99999999-1" "$work/stale/adalang-jobs-notes"
: >"$work/stale/adalang-jobs-99999999-1/record-1"
case $(uname -s) in
   MINGW* | MSYS* | CYGWIN*)
      live=$(cat "/proc/$$/winpid" 2>/dev/null || true) ;;
   *) live=$$ ;;
esac
[ -z "$live" ] || mkdir "$work/stale/adalang-jobs-$live-1"
# shellcheck disable=SC2086
TMPDIR="$work/stale" "$analyzer" --jobs=2 -checks="$checks" $sources \
   >/dev/null 2>&1 || true
[ ! -e "$work/stale/adalang-jobs-99999999-1" ] \
   || fail "--jobs left the directory of a run that ended"
[ -z "$live" ] || [ -d "$work/stale/adalang-jobs-$live-1" ] \
   || fail "--jobs deleted the directory of a process that runs"
[ -d "$work/stale/adalang-jobs-notes" ] \
   || fail "--jobs deleted a directory that is not a run's"

#  Workers whose run is killed end at the next source, delete the directory
#  of the run and leave nothing behind. The run is killed as soon as its
#  workers start, while they still build their summaries of the many
#  sources. (Not on Windows, where this shell cannot name the workers.)
case $(uname -s) in
   MINGW* | MSYS* | CYGWIN*) killed_test=no ;;
   *) killed_test=$(command -v pgrep >/dev/null 2>&1 && echo yes || echo no) ;;
esac
if [ "$killed_test" = yes ]; then
   mkdir "$work/killed"
   # shellcheck disable=SC2046
   TMPDIR="$work/killed" "$analyzer" --jobs=2 --verify -q \
      $(ls tests/verification_*.adb) >/dev/null 2>&1 &
   run=$!
   waited=0
   until pgrep -f "jobs-worker=$work/killed" >/dev/null 2>&1; do
      waited=$((waited + 1))
      if [ "$waited" -gt 600 ]; then
         kill -9 "$run" 2>/dev/null || true
         fail "--jobs=2 started no worker"
      fi
      sleep 0.1
   done
   kill -9 "$run"
   wait "$run" 2>/dev/null || true
   waited=0
   while pgrep -f "jobs-worker=$work/killed" >/dev/null 2>&1; do
      waited=$((waited + 1))
      if [ "$waited" -gt 60 ]; then
         pkill -9 -f "jobs-worker=$work/killed" || true
         fail "the workers of a killed run went on"
      fi
      sleep 1
   done
   [ -z "$(ls -A "$work/killed")" ] \
      || fail "the workers of a killed run left $(ls "$work/killed")"
fi

echo "jobs tests passed"
