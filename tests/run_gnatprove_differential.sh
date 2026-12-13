#!/bin/sh
set -eu

gnatprove=${GNATPROVE:-}
if [ -z "$gnatprove" ]; then
   gnatprove=$(command -v gnatprove || true)
fi
if [ -z "$gnatprove" ] && [ -x "${HOME}/.alire/bin/gnatprove" ]; then
   gnatprove="${HOME}/.alire/bin/gnatprove"
fi

if [ -z "$gnatprove" ]; then
   echo "GNATprove differential tests skipped (gnatprove not found)"
   exit 0
fi

analyzer=${ANALYZER:-./bin/adalang_analyzer}
results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff.XXXXXX")
gnatprove_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff.XXXXXX")
broken_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-broken.XXXXXX")
broken_gnatprove_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-broken.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$results" \
  tests/verification_clean.adb \
  tests/verification_loop_clean.adb \
  tests/verification_call_clean.adb \
  tests/verification_vc_clean.adb \
  tests/verification_vc_contracts.adb \
  tests/verification_symbolic_assignment.adb \
  tests/verification_symbolic_branch.adb \
  tests/verification_symbolic_prepost.adb \
  tests/verification_loop_vc_relational.adb \
  tests/verification_array_index_clean.adb \
  tests/verification_many_variables.adb \
  tests/verification_diff_arithmetic.adb \
  tests/verification_diff_conditional.adb \
  tests/verification_diff_modular_call.adb \
  tests/verification_diff_array.adb \
  tests/verification_diff_loop.adb \
  tests/verification_diff_runtime_relational.adb \
  tests/verification_loop_variant_increases.adb \
  tests/verification_loop_branch_clean.adb \
  tests/verification_loop_branch_elsif_clean.adb \
  tests/verification_loop_branch_case_clean.adb \
  tests/verification_loop_branch_ite_precision.adb \
  tests/verification_loop_array_write_clean.adb \
  tests/verification_output_initialization.adb \
  tests/verification_outside_objects.ads \
  tests/verification_outside_objects.adb \
  tests/verification_parts_kept.ads \
  tests/verification_parts_kept.adb \
  tests/verification_formal_contracts.ads \
  tests/verification_formal_contracts.adb \
  tests/verification_slice_bounds.adb \
  tests/verification_guarded_operand.adb \
  tests/verification_declared_constraint.adb \
  tests/verification_actual_range.adb \
  tests/verification_termination.adb \
  tests/verification_flow_contracts.adb \
  tests/verification_expression_functions.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer differential run failed with status $status" >&2
   exit "$status"
fi

grep -F '"status": "proved-safe"' "$results" >/dev/null
if grep -F '"status": "definite-error"' "$results" >/dev/null ||
  grep -F '"status": "unsupported"' "$results" >/dev/null; then
   echo "AdaLang contradicted the clean GNATprove corpus" >&2
   exit 1
fi

# --level=0 alone caps each VC at a 1-second wall-clock timeout, which slow
# CI runners (macOS in particular) can exceed on the 70-term overflow checks
# in verification_many_variables.adb. A step limit is machine-independent;
# the largest VC here needs under 3,000 cvc5 steps, so 100,000 is ample.
if ! "$gnatprove" -P tests/verification_differential.gpr \
  --mode=prove --level=0 --timeout=0 --steps=100000 \
  >"$gnatprove_log" 2>&1; then
   cat "$gnatprove_log"
   exit 1
fi
cat "$gnatprove_log"
grep -F 'Success: all checks proved' "$gnatprove_log" >/dev/null

summary=obj/verification_differential/gnatprove/gnatprove.out
grep -F 'Analyzed 34 units' "$summary" >/dev/null
if grep -F ' skipped;' "$summary" >/dev/null; then
   echo "GNATprove skipped part of the differential corpus" >&2
   exit 1
fi

# The corpus above only shows agreement when both tools see safe code. The
# opposite failure mode -- AdaLang claiming Proved_Safe on code GNATprove
# rejects -- is just as important, so a second corpus of deliberately broken
# fixtures checks that GNATprove also fails to prove each one, and that the
# internal test suite (run_verification.sh) never lets AdaLang mark the
# broken obligation itself Proved_Safe.
status=0
"$analyzer" --verify -q --format=json --output="$broken_results" \
  tests/verification_vc_error.adb \
  tests/verification_loop_vc_broken.adb \
  tests/verification_initialization_error.adb \
  tests/verification_symbolic_call.adb \
  tests/verification_symbolic_join.adb \
  tests/verification_mutation_contracts.adb \
  tests/verification_mutation_runtime.adb \
  tests/verification_mutation_loop_initialization.adb \
  tests/verification_loop_variant_wrong_direction.adb \
  tests/verification_loop_branch_vc_broken.adb \
  tests/verification_loop_branch_elsif_vc_broken.adb \
  tests/verification_loop_branch_case_vc_broken.adb \
  tests/verification_loop_branch_ite_unsafe.adb \
  tests/verification_mutation_output_initialization.adb \
  tests/verification_mutation_outside_objects.ads \
  tests/verification_mutation_outside_objects.adb \
  tests/verification_fp134_several_names.ads \
  tests/verification_fp134_several_names.adb \
  tests/verification_mutation_slice_bounds.adb \
  tests/verification_mutation_guarded_operand.adb \
  tests/verification_mutation_declared_constraint.adb \
  tests/verification_mutation_deferred_evaluation.adb \
  tests/verification_mutation_actual_range.adb \
  tests/verification_mutation_termination.adb \
  tests/verification_mutation_flow_contracts.adb \
  tests/verification_mutation_expression_functions.adb \
  tests/verification_fp116_declared_operator.ads \
  tests/verification_fp116_declared_operator.adb \
  tests/verification_length_check.adb \
  tests/verification_standing_values.ads \
  tests/verification_standing_values.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer broken-corpus run failed with status $status" >&2
   exit "$status"
fi

"$gnatprove" -P tests/verification_differential_broken.gpr \
  --mode=prove --level=0 >"$broken_gnatprove_log" 2>&1 || true
cat "$broken_gnatprove_log"
if grep -F 'Success: all checks proved' "$broken_gnatprove_log" >/dev/null; then
   echo "GNATprove unexpectedly proved the broken differential corpus;" \
     "a fixture no longer contains a genuine defect" >&2
   exit 1
fi

broken_summary=obj/verification_differential_broken/gnatprove/gnatprove.out
grep -F 'Analyzed 81 units' "$broken_summary" >/dev/null
for unit in verification_vc_error verification_loop_vc_broken \
  verification_initialization_error verification_symbolic_call \
  verification_symbolic_join verification_mutation_contracts \
  verification_mutation_runtime \
  verification_mutation_loop_initialization \
  verification_loop_variant_wrong_direction \
  verification_loop_branch_vc_broken \
  verification_loop_branch_elsif_vc_broken \
  verification_loop_branch_case_vc_broken \
  verification_loop_branch_ite_unsafe \
  verification_mutation_output_initialization \
  verification_mutation_outside_objects \
  verification_fp134_several_names \
  verification_fp135_sliding_formal \
  verification_fp137_post_old \
  verification_mutation_parts_kept \
  verification_mutation_formal_contracts \
  verification_mutation_slice_bounds \
  verification_mutation_guarded_operand \
  verification_mutation_declared_constraint \
  verification_mutation_deferred_evaluation \
  verification_mutation_actual_range \
  verification_mutation_termination \
  verification_mutation_flow_contracts \
  verification_mutation_expression_functions \
  verification_fp116_declared_operator \
  verification_length_check \
  verification_standing_values \
  verification_flow_dependencies \
  verification_predicate_checks \
  verification_old \
  verification_declared_bound_division \
  verification_loop_entry_widening \
  verification_subtype_clamp \
  verification_loop_standing_facts \
  verification_element_writes \
  verification_static_constants \
  verification_instance_passes \
  verification_dereferences \
  verification_translation_pieces \
  verification_contract_checks \
  verification_mutation_contract_checks \
  verification_loop_frame \
  verification_mutation_loop_frame \
  verification_contract_reach \
  verification_mutation_contract_reach \
  verification_parameter_aliasing \
  verification_mutation_parameter_aliasing \
  verification_loop_predicates \
  verification_mutation_loop_predicates \
  verification_composite_membership \
  verification_mutation_composite_membership \
  verification_join_predicates \
  verification_mutation_join_predicates \
  verification_guaranteed_operands \
  verification_mutation_guaranteed_operands \
  verification_literal_bounds \
  verification_mutation_literal_bounds \
  verification_loop_walk \
  verification_mutation_loop_walk \
  verification_case_choices \
  verification_mutation_case_choices \
  verification_result_contracts \
  verification_mutation_result_contracts \
  verification_deref_bounds \
  verification_mutation_deref_bounds \
  verification_declared_bounds \
  verification_mutation_declared_bounds \
  verification_result_bounds \
  verification_mutation_result_bounds \
  verification_kept_state \
  verification_mutation_kept_state; do
   if ! grep -F "in unit $unit," "$broken_summary" >/dev/null; then
      echo "GNATprove did not analyze $unit in the broken corpus" >&2
      exit 1
   fi
   if grep -F "$unit.adb" "$broken_summary" |
     grep -F ' skipped;' >/dev/null
   then
      echo "GNATprove skipped $unit in the broken corpus" >&2
      exit 1
   fi
done
if ! grep -F 'not proved' "$broken_summary" >/dev/null; then
   echo "GNATprove reported no failures in the broken differential corpus" >&2
   exit 1
fi

# Global and Depends aspects are checked by GNATprove's flow analysis, which
# --mode=prove does not run. The two flow-contract fixtures get a run of
# their own: the clean one must have every data and flow dependency proved
# and no check left, the broken one must fail where its comments say.
flow_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-flow.XXXXXX")
flow_broken_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-flow-broken.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log"' \
  EXIT HUP INT TERM

"$gnatprove" -P tests/verification_differential.gpr --mode=flow \
  --report=all --output=oneline -u verification_flow_contracts.adb \
  >"$flow_log" 2>&1 || true
if grep -E 'verification_flow_contracts\.adb:[0-9]+:[0-9]+: (error|high|medium|low):' \
  "$flow_log" >/dev/null
then
   cat "$flow_log"
   echo "GNATprove's flow analysis did not accept the clean flow-contract fixture" >&2
   exit 1
fi
if [ "$(grep -c 'info: data dependencies proved' "$flow_log")" -ne 7 ] ||
  [ "$(grep -c 'info: flow dependencies proved' "$flow_log")" -ne 1 ]
then
   cat "$flow_log"
   echo "GNATprove's flow analysis did not prove every aspect of the clean flow-contract fixture" >&2
   exit 1
fi

"$gnatprove" -P tests/verification_differential_broken.gpr --mode=flow \
  --report=all --output=oneline -u verification_mutation_flow_contracts.adb \
  >"$flow_broken_log" 2>&1 || true
for expected in \
  'must be listed in the Global aspect of "Unlisted_Read"' \
  'must be a global output of "Input_Written"' \
  'Proof_In global "Source" can only be used in assertions' \
  'must be listed in the Global aspect of "Unlisted_By_Call"' \
  '"Maybe" might not be initialized' \
  '"Both.Second" is not initialized' \
  'missing dependency "Value => Factor"'
do
   if ! grep -F "$expected" "$flow_broken_log" >/dev/null; then
      cat "$flow_broken_log"
      echo "GNATprove's flow analysis no longer rejects the broken flow-contract fixture: $expected" >&2
      exit 1
   fi
done

#  Three fixtures are compared check by check. On the one of FP-116 no
#  claim GNATprove fails to prove may be proved here, none it proves may be
#  a definite error, and the precondition of a declared operator is at the
#  operator for both. On the one of the length check GNATprove has its
#  checks at the places of AdaLang's obligations, line and column, and
#  proves what is proved here. On the one of the objects that always hold
#  a value, no check GNATprove fails to prove is proved here, nothing it
#  proves is a definite error, and GNATprove proves divisions and index
#  checks that are proved here.
pair_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-pair.XXXXXX")
pair_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-pair.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$pair_results" \
  tests/verification_fp116_declared_operator.ads \
  tests/verification_fp116_declared_operator.adb \
  tests/verification_length_check.adb \
  tests/verification_standing_values.ads \
  tests/verification_standing_values.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer check-by-check run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=1 --report=all --output=oneline \
  -u verification_fp116_declared_operator.adb >"$pair_log" 2>&1 || true
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=1 --report=all --output=oneline \
  -u verification_length_check.adb >>"$pair_log" 2>&1 || true
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=1 --report=all --output=oneline \
  -u verification_standing_values.adb >>"$pair_log" 2>&1 || true

python3 - "$pair_results" "$pair_log" <<'PYTHON'
import collections
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


#  (file, line, column, proved, text) of each check of GNATprove's.
checks = []
for line in log:
    found = re.match(
        r"(\S+\.ad[bs]):(\d+):(\d+): (info|low|medium|high): (.*)", line)
    if found:
        text = found.group(5)
        checks.append((found.group(1), int(found.group(2)),
                       int(found.group(3)),
                       found.group(4) == "info" and " proved" in text, text))


def mine(unit, kind):
    return [item for item in report["proofObligations"]
            if item["file"].endswith(unit) and item["kind"] == kind]


operators = "verification_fp116_declared_operator.adb"
asserted = [check for check in checks
            if check[0] == operators and check[4].startswith("assertion")]
if len(asserted) != 25:
    fail(f"FP-116: GNATprove reports {len(asserted)} assertions, not 25")
refused = 0
for _, line, _, proved, _ in asserted:
    here = [item for item in mine(operators, "assertion")
            if item["line"] == line]
    if len(here) != 1:
        fail(f"FP-116: {len(here)} assertion obligations at line {line}")
    if not proved:
        refused += 1
        if here[0]["status"] == "proved-safe":
            fail(f"FP-116: line {line} is proved, and GNATprove refuses it")
    elif here[0]["status"] == "definite-error":
        fail(f"FP-116: line {line} is an error, and GNATprove proves it")
if refused != 21:
    fail(f"FP-116: GNATprove refuses {refused} assertions, not 21")
theirs = sorted((check[1], check[2]) for check in checks
                if check[0] == operators
                and check[4].startswith("precondition"))
ours = sorted((item["line"], item["column"])
              for item in mine(operators, "precondition"))
if len(theirs) != 2 or theirs != ours:
    fail(f"FP-116: preconditions at {theirs} for GNATprove, {ours} here")

lengths = "verification_length_check.adb"
theirs = collections.Counter(
    (check[1], check[2]) for check in checks
    if check[0] == lengths and check[4].startswith("length check"))
ours = collections.Counter(
    (item["line"], item["column"]) for item in mine(lengths, "length-check"))
if not theirs or theirs != ours:
    fail("length check: GNATprove and AdaLang differ at "
         + str(sorted((theirs - ours) + (ours - theirs))))
proved_there = collections.Counter(
    (check[1], check[2]) for check in checks
    if check[0] == lengths and check[4].startswith("length check")
    and check[3])
proved_here = collections.Counter(
    (item["line"], item["column"]) for item in mine(lengths, "length-check")
    if item["status"] == "proved-safe")
if proved_here - proved_there:
    fail("length check: proved here and not by GNATprove at "
         + str(sorted(proved_here - proved_there)))
if not proved_here:
    fail("length check: nothing is proved")

#  The kind of AdaLang's obligation for each check of GNATprove's on the
#  fixture of the objects that always hold a value.
standing = "verification_standing_values.adb"
kinds = (("divide by zero", "division-by-zero"),
         ("division check", "division-by-zero"),
         ("array index check", "index-check"),
         ("index check", "index-check"),
         ("range check", "range-check"),
         ("overflow check", "integer-overflow"),
         ("assertion", "assertion"))


def kind_of(text):
    for prefix, kind in kinds:
        if text.startswith(prefix):
            return kind
    return None


refused_there = 0
agreed = collections.Counter()
for name, line, column, proved, text in checks:
    kind = kind_of(text)
    if name != standing or kind is None:
        continue
    #  The obligation at GNATprove's own column where there is one, and
    #  otherwise every one of the kind on the line: the two tools do not
    #  always report a check at the same token of an expression.
    here = [item for item in mine(standing, kind) if item["line"] == line]
    exact = [item for item in here if item["column"] == column]
    if exact:
        here = exact
    if not proved:
        refused_there += 1
        if not here:
            fail(f"standing values: no {kind} obligation at line {line}")
        for item in here:
            if item["status"] == "proved-safe":
                fail(f"standing values: {kind} at line {line} is proved, "
                     "and GNATprove refuses it")
    else:
        for item in here:
            if item["status"] == "definite-error":
                fail(f"standing values: {kind} at line {line} is an error, "
                     "and GNATprove proves it")
            if item["status"] == "proved-safe":
                agreed[kind] += 1
if refused_there != 8:
    fail(f"standing values: GNATprove refuses {refused_there} checks, not 8")
if agreed["division-by-zero"] < 4 or agreed["index-check"] < 2:
    fail("standing values: proved by both: " + str(dict(agreed)))
print(f"check by check: {len(asserted)} assertions of FP-116, "
      f"{sum(theirs.values())} length checks at the same places, "
      f"{sum(proved_here.values())} of them proved by both; "
      f"{refused_there} checks of the standing values refused by both, "
      f"{sum(agreed.values())} proved by both")
PYTHON

#  The flow-dependencies fixture, aspect by aspect: each Depends aspect of
#  its spec is proved here exactly when GNATprove's flow analysis proves it,
#  but for Bad_Formal, whose generic one instantiation gives a procedure
#  that writes a global: GNATprove reports the global missing from the
#  Global aspect and proves the Depends aspect in that instance; here the
#  effects of the formal are not known and neither aspect is proved.
deps_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-deps.XXXXXX")
deps_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-deps.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$deps_results" \
  tests/verification_flow_dependencies.ads \
  tests/verification_flow_dependencies.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer flow-dependencies run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=flow \
  --report=all --output=oneline -u verification_flow_dependencies.adb \
  >"$deps_log" 2>&1 || true

python3 - "$deps_results" "$deps_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
spec = "verification_flow_dependencies.ads"


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


#  The lines of the spec where GNATprove proves a Depends aspect, that of a
#  generic in its instance, and those where it reports a dependency it
#  finds wrong.
proved, refused = set(), set()
for line in log:
    found = re.match(
        r"(\S+\.ad[bs]):(\d+):\d+: (info|low|medium|high): (.*)", line)
    if not found or not found.group(1).endswith(spec):
        continue
    text, where = found.group(4), int(found.group(2))
    if text.startswith("flow dependencies proved"):
        proved.add(where)
    elif "dependency" in text:
        refused.add(where)

ours = {}
for item in report["proofObligations"]:
    if item["kind"] == "flow-dependencies" and item["file"].endswith(spec):
        ours[item["line"]] = (item["operation"],
                              item["status"] == "proved-safe")
if len(ours) != 44:
    fail(f"flow dependencies: {len(ours)} obligations in the spec, not 44")
agreed = 0
for line, (operation, here) in sorted(ours.items()):
    there = line in proved and line not in refused
    if operation == "Depends of Bad_Formal":
        if here:
            fail("flow dependencies: Bad_Formal is proved")
        continue
    if here != there:
        fail(f"flow dependencies: {operation} at line {line} is "
             f"{'proved' if here else 'not proved'} here, "
             f"{'proved' if there else 'not proved'} by GNATprove")
    agreed += 1
print(f"flow dependencies: {agreed} Depends aspects, the same verdict as "
      "GNATprove's flow analysis")
PYTHON

#  The predicate-check and 'Old fixtures, check by check: each predicate
#  check, postcondition and assertion proved here is proved by GNATprove at
#  the same line, where it reports no failure of the same kind. A level
#  above 0 proves the checks of the Ok_* subprograms there.
pairs_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-pairs.XXXXXX")
pairs_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-pairs.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log" "$pairs_results" "$pairs_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$pairs_results" \
  tests/verification_predicate_checks.ads \
  tests/verification_predicate_checks.adb \
  tests/verification_old.ads tests/verification_old.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer predicate and 'Old run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_predicate_checks.adb verification_old.adb \
  >"$pairs_log" 2>&1 || true

python3 - "$pairs_results" "$pairs_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"predicate-check": "predicate check",
         "postcondition": "postcondition",
         "assertion": "assertion"}
units = ("verification_predicate_checks.ad", "verification_old.ad")


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(
        r"(\S+\.ad[bs]):(\d+):\d+: (info|low|medium|high): (.*)", line)
    if not found or not found.group(1).startswith(units):
        continue
    place = (found.group(1), int(found.group(2)))
    for text in kinds.values():
        if found.group(4).startswith(text):
            if found.group(3) == "info":
                proved.add(place + (text,))
            else:
                refused.add(place + (text,))

agreed = 0
for item in report["proofObligations"]:
    name = item["file"].split("/")[-1]
    if item["kind"] not in kinds or not name.startswith(units):
        continue
    if item["status"] != "proved-safe":
        continue
    place = (name, item["line"], kinds[item["kind"]])
    if place not in proved or place in refused:
        fail(f"{item['kind']} {item['operation']!r} at {name}:"
             f"{item['line']} is proved here, not by GNATprove")
    agreed += 1
if agreed < 20:
    fail(f"predicate checks and 'Old: only {agreed} checks proved")
print(f"predicate checks and 'Old: {agreed} checks proved here, each "
      "proved by GNATprove")
PYTHON

#  The overflow checks of the declared-bound and loop-entry fixtures, by
#  line and expression: none proved here is one GNATprove finds might fail,
#  and it finds the three of the Bad_* subprograms might, which are not
#  proved here. Where the compiler sees an operation cannot overflow it
#  places no check, and GNATprove reports none.
bounds_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-bounds.XXXXXX")
bounds_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-bounds.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log" "$pairs_results" "$pairs_log" "$bounds_results" "$bounds_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$bounds_results" \
  tests/verification_declared_bound_division.ads \
  tests/verification_declared_bound_division.adb \
  tests/verification_loop_entry_widening.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer declared-bound run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_declared_bound_division.adb \
  verification_loop_entry_widening.adb >"$bounds_log" 2>&1 || true

python3 - "$bounds_results" "$bounds_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
units = ("verification_declared_bound_division.ad",
         "verification_loop_entry_widening.ad")


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


refused = set()
for line in log:
    found = re.match(
        r"(\S+\.ad[bs]):(\d+):\d+: (low|medium|high): overflow check "
        r"might fail, cannot prove (?:upper|lower) bound for (.*?) \[", line)
    if found and found.group(1).startswith(units):
        refused.add((found.group(1), int(found.group(2)), found.group(4)))

proved, unproved = set(), set()
for item in report["proofObligations"]:
    name = item["file"].split("/")[-1]
    if item["kind"] != "integer-overflow" or not name.startswith(units):
        continue
    place = (name, item["line"], " ".join(item["operation"].split()))
    (proved if item["status"] == "proved-safe" else unproved).add(place)

for place in sorted(proved & refused):
    fail(f"overflow check {place[2]!r} at {place[0]}:{place[1]} is proved "
         "here, GNATprove finds it might fail")
if len(refused) != 3 or not refused <= unproved:
    fail(f"declared bounds: GNATprove refuses {sorted(refused)}, not the "
         "three overflow checks of the Bad_* subprograms")
if len(proved) < 10:
    fail(f"declared bounds: only {len(proved)} overflow checks proved")
print(f"declared bounds: {len(proved)} overflow checks proved here, none "
      "refused by GNATprove, which refuses the 3 left unproved")
PYTHON

#  The checks of the subtype-clamp fixture, by line and kind: none proved
#  here in its SPARK subprograms is one GNATprove finds might fail, and it
#  finds the overflow of Bad_Top and the division and the overflow of
#  Bad_Renaming might, which are not proved here.
clamp_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-clamp.XXXXXX")
clamp_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-clamp.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log" "$pairs_results" "$pairs_log" "$bounds_results" "$bounds_log" "$clamp_results" "$clamp_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$clamp_results" \
  tests/verification_subtype_clamp.ads \
  tests/verification_subtype_clamp.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer subtype-clamp run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_subtype_clamp.adb >"$clamp_log" 2>&1 || true

python3 - "$clamp_results" "$clamp_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"overflow check": "integer-overflow",
         "divide by zero": "division-by-zero",
         "range check": "range-check"}
#  Bad_Moved_Bound, from this line on, is not SPARK.
last_spark_line = 57


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


refused = set()
for line in log:
    found = re.match(
        r"verification_subtype_clamp\.adb:(\d+):\d+: (?:low|medium|high): "
        r"(overflow check|divide by zero|range check) might fail", line)
    if found:
        refused.add((int(found.group(1)), kinds[found.group(2)]))

expected = {(45, "integer-overflow"), (55, "division-by-zero"),
            (55, "integer-overflow")}
if not expected <= refused:
    fail(f"subtype clamp: GNATprove refuses {sorted(refused)}, not "
         f"{sorted(expected)}")

proved = 0
for item in report["proofObligations"]:
    if not item["file"].endswith("verification_subtype_clamp.adb") or \
       item["line"] > last_spark_line or item["kind"] not in kinds.values():
        continue
    place = (item["line"], item["kind"])
    if item["status"] == "proved-safe":
        if place in refused:
            fail(f"{item['kind']} {item['operation']!r} at line "
                 f"{item['line']} is proved here, GNATprove finds it might "
                 "fail")
        proved += 1
    elif place in expected:
        expected.discard(place)
if expected:
    fail(f"subtype clamp: {sorted(expected)} not reported unproved here")
if proved < 12:
    fail(f"subtype clamp: only {proved} checks proved")
print(f"subtype clamp: {proved} checks proved here, none refused by "
      "GNATprove, which refuses the 3 of the Bad_* subprograms")
PYTHON

#  The checks of the standing-facts fixture, by line and kind: none proved
#  here is one GNATprove finds might fail, and it finds the divisions of the
#  Bad_* subprograms and the index check of Bad_One_Way might, which are
#  not proved here.
standing_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-standing.XXXXXX")
standing_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-standing.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log" "$pairs_results" "$pairs_log" "$bounds_results" "$bounds_log" "$clamp_results" "$clamp_log" "$standing_results" "$standing_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$standing_results" \
  tests/verification_loop_standing_facts.ads \
  tests/verification_loop_standing_facts.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer standing-facts run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_loop_standing_facts.adb >"$standing_log" 2>&1 || true

python3 - "$standing_results" "$standing_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"overflow check": "integer-overflow",
         "divide by zero": "division-by-zero",
         "array index check": "index-check",
         "range check": "range-check"}


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


refused = set()
for line in log:
    found = re.match(
        r"verification_loop_standing_facts\.adb:(\d+):\d+: "
        r"(?:low|medium|high): "
        r"(overflow check|divide by zero|array index check|range check) "
        r"might fail", line)
    if found:
        refused.add((int(found.group(1)), kinds[found.group(2)]))

expected = {(52, "division-by-zero"), (63, "division-by-zero"),
            (73, "division-by-zero"), (91, "index-check")}
if not expected <= refused:
    fail(f"standing facts: GNATprove refuses {sorted(refused)}, not "
         f"{sorted(expected)}")

proved = 0
for item in report["proofObligations"]:
    if not item["file"].endswith("verification_loop_standing_facts.adb") \
       or item["kind"] not in kinds.values():
        continue
    place = (item["line"], item["kind"])
    if item["status"] == "proved-safe":
        if place in refused:
            fail(f"{item['kind']} {item['operation']!r} at line "
                 f"{item['line']} is proved here, GNATprove finds it might "
                 "fail")
        proved += 1
    elif place in expected:
        expected.discard(place)
if expected:
    fail(f"standing facts: {sorted(expected)} not reported unproved here")
if proved < 15:
    fail(f"standing facts: only {proved} checks proved")
print(f"standing facts: {proved} checks proved here, none refused by "
      "GNATprove, which refuses the 4 of the Bad_* subprograms")
PYTHON

#  The element-writes fixture: none of its checks proved here is one
#  GNATprove finds might fail, and it finds the divisions of Bad_Same and
#  Bad_Renaming might, which are not proved here (Bad_Other_Name is not
#  SPARK).
elements_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-elements.XXXXXX")
elements_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-elements.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log" "$pairs_results" "$pairs_log" "$bounds_results" "$bounds_log" "$clamp_results" "$clamp_log" "$standing_results" "$standing_log" "$elements_results" "$elements_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$elements_results" \
  tests/verification_element_writes.ads \
  tests/verification_element_writes.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer element-writes run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_element_writes.adb >"$elements_log" 2>&1 || true

python3 - "$elements_results" "$elements_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"overflow check": "integer-overflow",
         "divide by zero": "division-by-zero",
         "range check": "range-check",
         "assertion": "assertion"}
#  Bad_Other_Name, from this line on, is not SPARK.
last_spark_line = 29


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


refused = set()
for line in log:
    found = re.match(
        r"verification_element_writes\.adb:(\d+):\d+: "
        r"(?:low|medium|high): "
        r"(overflow check|divide by zero|range check|assertion) "
        r"might fail", line)
    if found:
        refused.add((int(found.group(1)), kinds[found.group(2)]))

expected = {(20, "division-by-zero"), (27, "division-by-zero")}
if not expected <= refused:
    fail(f"element writes: GNATprove refuses {sorted(refused)}, not "
         f"{sorted(expected)}")

proved = 0
for item in report["proofObligations"]:
    if not item["file"].endswith("verification_element_writes.adb") \
       or item["line"] > last_spark_line \
       or item["kind"] not in kinds.values():
        continue
    place = (item["line"], item["kind"])
    if item["status"] == "proved-safe":
        if place in refused:
            fail(f"{item['kind']} {item['operation']!r} at line "
                 f"{item['line']} is proved here, GNATprove finds it might "
                 "fail")
        proved += 1
    elif place in expected:
        expected.discard(place)
if expected:
    fail(f"element writes: {sorted(expected)} not reported unproved here")
if proved < 12:
    fail(f"element writes: only {proved} checks proved")
print(f"element writes: {proved} checks proved here, none refused by "
      "GNATprove, which refuses the 2 divisions of the Bad_* subprograms")
PYTHON

#  The static-constants fixture: none of its checks proved here is one
#  GNATprove finds might fail, and it finds the checks of the Bad_*
#  subprograms might, which are not proved here.
constants_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-constants.XXXXXX")
constants_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-constants.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log" "$pairs_results" "$pairs_log" "$bounds_results" "$bounds_log" "$clamp_results" "$clamp_log" "$standing_results" "$standing_log" "$elements_results" "$elements_log" "$constants_results" "$constants_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$constants_results" \
  tests/verification_static_constants.ads \
  tests/verification_static_constants.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer static-constants run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_static_constants.adb >"$constants_log" 2>&1 || true

python3 - "$constants_results" "$constants_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"overflow check": "integer-overflow",
         "divide by zero": "division-by-zero",
         "range check": "range-check",
         "assertion": "assertion"}


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


refused = set()
for line in log:
    found = re.match(
        r"verification_static_constants\.adb:(\d+):\d+: "
        r"(?:low|medium|high): "
        r"(overflow check|divide by zero|range check|assertion) "
        r"might fail", line)
    if found:
        refused.add((int(found.group(1)), kinds[found.group(2)]))

expected = {(32, "division-by-zero"), (37, "division-by-zero"),
            (42, "division-by-zero"), (47, "assertion")}
if not expected <= refused:
    fail(f"static constants: GNATprove refuses {sorted(refused)}, not "
         f"{sorted(expected)}")

proved = 0
for item in report["proofObligations"]:
    if not item["file"].endswith("verification_static_constants.adb") \
       or item["kind"] not in kinds.values():
        continue
    place = (item["line"], item["kind"])
    if item["status"] == "proved-safe":
        if place in refused:
            fail(f"{item['kind']} {item['operation']!r} at line "
                 f"{item['line']} is proved here, GNATprove finds it might "
                 "fail")
        proved += 1
    elif place in expected:
        expected.discard(place)
if expected:
    fail(f"static constants: {sorted(expected)} not reported unproved here")
if proved < 18:
    fail(f"static constants: only {proved} checks proved")
print(f"static constants: {proved} checks proved here, none refused by "
      "GNATprove, which refuses the 4 of the Bad_* subprograms")
PYTHON

#  The instance-pass fixture: no check of a generic unit the instance
#  passes prove here is one GNATprove finds might fail in an instance (a
#  check of the same kind on the same line; of any kind, where the message
#  names no kind known here), and it finds the division and the range check
#  of Verification_Generic_Narrow might, which are not proved here. The
#  overflow check of C + 1 there is proved: GNATprove has none, the result
#  being within the base range of Tiny.
instances_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-instances.XXXXXX")
instances_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-instances.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log" "$pairs_results" "$pairs_log" "$bounds_results" "$bounds_log" "$clamp_results" "$clamp_log" "$standing_results" "$standing_log" "$elements_results" "$elements_log" "$constants_results" "$constants_log" "$instances_results" "$instances_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$instances_results" \
  tests/verification_instance_passes.ads \
  tests/verification_generic_lanes.ads tests/verification_generic_lanes.adb \
  tests/verification_generic_lanes-wide.ads \
  tests/verification_generic_lanes-wide.adb \
  tests/verification_generic_narrow.ads tests/verification_generic_narrow.adb \
  tests/verification_generic_user.ads tests/verification_generic_user.adb \
  tests/verification_generic_inner.ads tests/verification_generic_inner.adb \
  tests/verification_generic_outer.ads tests/verification_generic_outer.adb ||
  status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer instance-pass run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_instance_passes.ads >"$instances_log" 2>&1 || true

python3 - "$instances_results" "$instances_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = ("integer-overflow", "division-by-zero", "range-check", "index-check")


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


gnatprove_kinds = {"divide by zero": "division-by-zero",
                   "range check": "range-check",
                   "overflow check": "integer-overflow",
                   "index check": "index-check"}
refused = set()
for line in log:
    found = re.match(
        r"(verification_generic_\w+(?:-\w+)?\.adb):(\d+):\d+: "
        r"(?:low|medium|high): (.*?) might fail", line)
    if found:
        refused.add((found.group(1), int(found.group(2)),
                     gnatprove_kinds.get(found.group(3))))

expected = {("verification_generic_narrow.adb", 6, "division-by-zero"),
            ("verification_generic_narrow.adb", 11, "range-check")}
if not expected <= refused:
    fail(f"instance passes: GNATprove refuses {sorted(refused)}, not "
         f"{sorted(expected)}")

proved = 0
for item in report["proofObligations"]:
    name = item["file"].split("/")[-1]
    if not name.startswith("verification_generic_") \
       or not name.endswith(".adb") or item["kind"] not in kinds:
        continue
    if item["status"] == "proved-safe" \
       and item["abstractState"].startswith("instances of the generic unit"):
        if (name, item["line"], item["kind"]) in refused \
           or (name, item["line"], None) in refused:
            fail(f"{item['kind']} {item['operation']!r} at {name}:"
                 f"{item['line']} is proved here, GNATprove finds a check "
                 "there might fail")
        proved += 1
if proved < 6:
    fail(f"instance passes: only {proved} checks proved for every instance")
print(f"instance passes: {proved} checks proved for every instance, none on "
      "a line where GNATprove refuses one in an instance")
PYTHON

#  The dereference fixture, check by check: each dereference check proved
#  here is proved by GNATprove at the same line, and GNATprove finds a
#  check that might fail at each line where one of the Bad_* subprograms
#  dereferences. Neither has a check where the subtype excludes null.
derefs_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-derefs.XXXXXX")
derefs_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-derefs.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log" "$pairs_results" "$pairs_log" "$bounds_results" "$bounds_log" "$clamp_results" "$clamp_log" "$standing_results" "$standing_log" "$elements_results" "$elements_log" "$constants_results" "$constants_log" "$instances_results" "$instances_log" "$derefs_results" "$derefs_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$derefs_results" \
  tests/verification_dereferences.ads tests/verification_dereferences.adb ||
  status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer dereference run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_dereferences.adb >"$derefs_log" 2>&1 || true

python3 - "$derefs_results" "$derefs_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(
        r"(verification_dereferences\.ad[bs]):(\d+):\d+: "
        r"(info|low|medium|high): pointer dereference check", line)
    if found:
        place = (found.group(1), int(found.group(2)))
        (proved if found.group(3) == "info" else refused).add(place)

agreed, bad = 0, set()
for item in report["proofObligations"]:
    name = item["file"].split("/")[-1]
    if item["kind"] != "pointer-dereference" \
       or not name.startswith("verification_dereferences."):
        continue
    place = (name, item["line"])
    if item["status"] == "proved-safe":
        if place not in proved or place in refused:
            fail(f"dereference {item['operation']!r} at {name}:"
                 f"{item['line']} is proved here, not by GNATprove")
        agreed += 1
    elif item["operation"].startswith("Bad_"):
        bad.add(place)
    if item["operation"].startswith("Sure_"):
        fail(f"a dereference check at {name}:{item['line']} of a subtype "
             "that excludes null")
if agreed < 14:
    fail(f"dereferences: only {agreed} checks proved")
if not bad or not bad <= refused:
    fail(f"dereferences: GNATprove refuses {sorted(refused)}, not every "
         f"place of {sorted(bad)}")
sure = [number for number, text in enumerate(
    open("tests/verification_dereferences.ads"), start=1) if "Sure_B'" in text]
if not sure or ("verification_dereferences.ads", sure[0]) in proved | refused:
    fail("GNATprove has a dereference check where the subtype excludes null")
print(f"dereferences: {agreed} checks proved here, each proved by GNATprove; "
      f"GNATprove refuses the {len(bad)} the Bad_* subprograms make")
PYTHON

#  The fixture of the pieces of the scalar VC language, claim by claim:
#  each assertion, precondition, postcondition and range check proved here
#  is proved by GNATprove where it has a check of the kind at the line, and
#  GNATprove finds a check that might fail at each line where a claim of a
#  Bad_* subprogram is made, but the aliased component (Bad_Aliased), whose
#  precondition it proves and --verify leaves unproved.
pieces_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-pieces.XXXXXX")
pieces_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-pieces.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$deps_results" "$deps_log" "$pairs_results" "$pairs_log" "$bounds_results" "$bounds_log" "$clamp_results" "$clamp_log" "$standing_results" "$standing_log" "$elements_results" "$elements_log" "$constants_results" "$constants_log" "$instances_results" "$instances_log" "$derefs_results" "$derefs_log" "$pieces_results" "$pieces_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$pieces_results" \
  tests/verification_translation_pieces.ads \
  tests/verification_translation_pieces.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer translation pieces run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_translation_pieces.adb >"$pieces_log" 2>&1 || true

python3 - "$pieces_results" "$pieces_log" <<'PYTHON'
import json
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"assertion": "assertion", "precondition": "precondition",
         "postcondition": "postcondition", "range-check": "range check"}


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(
        r"(verification_translation_pieces\.ad[bs]):(\d+):\d+: "
        r"(info|low|medium|high): (assertion|precondition|postcondition|"
        r"range check)", line)
    if found:
        place = (found.group(1), int(found.group(2)), found.group(4))
        (proved if found.group(3) == "info" else refused).add(place)

agreed = 0
for item in report["proofObligations"]:
    name = item["file"].split("/")[-1]
    if item["kind"] not in kinds or item["status"] != "proved-safe" \
       or not name.startswith("verification_translation_pieces."):
        continue
    place = (name, item["line"], kinds[item["kind"]])
    if place in refused:
        fail(f"{item['kind']} {item['operation']!r} at {name}:"
             f"{item['line']} is proved here and refused by GNATprove")
    if place in proved:
        agreed += 1
if agreed < 19:
    fail(f"translation pieces: only {agreed} checks proved by both")

lines = open("tests/verification_translation_pieces.adb").read().split("\n")
spec = open("tests/verification_translation_pieces.ads").read().split("\n")
bad = []
for claim, source, kind in [
        ("Len (B) + 1", lines, "assertion"),
        ("Reset (H.Fixed)", lines, "precondition"),
        ("Reset (H.Named)", lines, "precondition"),
        ("Y and 16#1F0#", lines, "range check"),
        ("Shift_Right (Y, 16)", lines, "range check"),
        ("with Post => P <= 1", spec, "postcondition"),
        ("Bad_Next'Result = X", spec, "postcondition"),
        ("Bad_Split'Result = 1", spec, "postcondition"),
        ("with Post => R <= 100", spec, "postcondition"),
        ("with Post => R < 128", spec, "postcondition")]:
    number = next((n for n, text in enumerate(source, start=1)
                   if claim in text), None)
    name = ("verification_translation_pieces.adb" if source is lines
            else "verification_translation_pieces.ads")
    if number is None or (name, number, kind) not in refused:
        fail(f"translation pieces: GNATprove does not refuse {claim!r}")
    bad.append(claim)
aliased = next(n for n, text in enumerate(lines, start=1)
               if "Reset (H.Aliased_Part)" in text)
if ("verification_translation_pieces.adb", aliased, "precondition") \
   not in proved:
    fail("translation pieces: GNATprove no longer proves Bad_Aliased")
print(f"translation pieces: {agreed} checks proved here, each proved by "
      f"GNATprove; GNATprove refuses the {len(bad)} claims of the Bad_* "
      "subprograms but Bad_Aliased")
PYTHON

#  What a statement leaves known. Nothing proved in these two fixtures is
#  refused by GNATprove, and it refuses each claim the mutations seed, by
#  the line the manifest gives its operation on. Each was refused here first:
#  FP-135 is a formal read as its actual where the actual slides, FP-136 a
#  function of an access value kept across a write through it, FP-137 what
#  was true on entry taken for true at the exit of a postcondition.
kept_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-kept.XXXXXX")
kept_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-kept.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$kept_results" \
  tests/verification_fp135_sliding_formal.ads \
  tests/verification_fp135_sliding_formal.adb \
  tests/verification_fp137_post_old.ads \
  tests/verification_fp137_post_old.adb \
  tests/verification_mutation_parts_kept.ads \
  tests/verification_mutation_parts_kept.adb \
  tests/verification_mutation_formal_contracts.ads \
  tests/verification_mutation_formal_contracts.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer parts kept run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_fp135_sliding_formal.adb \
  verification_fp137_post_old.adb \
  verification_mutation_parts_kept.adb \
  verification_mutation_formal_contracts.adb >"$kept_log" 2>&1 || true

python3 - "$kept_results" "$kept_log" quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"assertion": "assertion", "precondition": "precondition",
         "division-by-zero": "divide by zero", "index-check": "index check",
         "range-check": "range check"}
units = ("verification_fp135_sliding_formal",
         "verification_fp137_post_old",
         "verification_mutation_parts_kept",
         "verification_mutation_formal_contracts")


def fail(message):
    print("gnatprove differential: " + message, file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z0-9_]+\.ad[bs]):(\d+):\d+: (.*)", line)
    if not found:
        continue
    place = (found.group(1), int(found.group(2)))
    text = found.group(3)
    for kind, words in kinds.items():
        if words in text:
            if text.startswith("info: "):
                proved.add(place + (kind,))
            else:
                refused.add(place + (kind,))

where = {}
agreed = 0
for item in report["proofObligations"]:
    name = os.path.basename(item["file"])
    if not name.startswith(units) or item["kind"] not in kinds:
        continue
    key = (name, item["line"], item["kind"])
    where.setdefault((item["kind"], item["operation"]), key)
    if item["status"] == "proved-safe":
        if key in refused:
            fail(f"parts kept: proved here, refused by GNATprove: {key}")
        if key in proved:
            agreed += 1

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5 or field[1] not in \
       tuple("tests/" + unit + ".adb" for unit in units):
        continue
    if field[2] not in kinds:
        continue
    key = where.get((field[2], field[3]))
    if key is None:
        fail(f"parts kept: no obligation for {field[0]}")
    if key not in refused:
        fail(f"parts kept: GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
print(f"parts kept: {agreed} checks proved here, each proved by GNATprove; "
      f"GNATprove refuses the {seeded} claims the mutations seed")
PYTHON

#  Runtime checks in contracts, ranges and returned values, check by check:
#  each range, overflow and division check proved in the clean fixture is
#  not refused by GNATprove at its line, and GNATprove refuses each claim
#  the mutations of verification_mutation_contract_checks seed.
checks_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-checks.XXXXXX")
checks_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-checks.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$checks_results" \
  tests/verification_contract_checks.ads \
  tests/verification_contract_checks.adb \
  tests/verification_mutation_contract_checks.ads \
  tests/verification_mutation_contract_checks.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer contract checks run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_contract_checks.adb \
  verification_mutation_contract_checks.adb >"$checks_log" 2>&1 || true

python3 - "$checks_results" "$checks_log" quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"range-check": ("range check",),
         "integer-overflow": ("overflow check",),
         "division-by-zero": ("division check", "divide by zero")}
clean = "verification_contract_checks"
broken = "verification_mutation_contract_checks"


def fail(message):
    print("gnatprove differential: contract checks: " + message,
          file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z_]+)\.ad[bs]:(\d+):\d+: (.*)", line)
    if not found:
        continue
    text = found.group(3)
    for kind, words in kinds.items():
        if any(word in text for word in words):
            place = (found.group(1), int(found.group(2)), kind)
            (proved if text.startswith("info: ") else refused).add(place)
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

where = {}
agreed = 0
for item in report["proofObligations"]:
    unit = os.path.basename(item["file"]).split(".")[0]
    if unit not in (clean, broken) or item["kind"] not in kinds:
        continue
    key = (unit, item["line"], item["kind"])
    if unit == broken:
        where.setdefault((item["kind"], item["operation"]), key)
    if unit == clean and item["status"] == "proved-safe":
        if key in refused:
            fail(f"proved here, refused by GNATprove: {key}")
        if key in proved:
            agreed += 1

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5 or \
       field[1] != "tests/" + broken + ".adb":
        continue
    key = where.get((field[2], field[3]))
    if key is None:
        fail(f"no obligation for {field[0]}")
    if key not in refused:
        fail(f"GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
print(f"contract checks: {agreed} checks proved here, each proved by "
      f"GNATprove; GNATprove refuses the {seeded} claims the mutations seed")
PYTHON

#  The frame of a loop, check by check: each range, index, overflow and
#  division check proved in verification_loop_frame is not refused by
#  GNATprove at its line, and GNATprove refuses each claim the mutations
#  of verification_mutation_loop_frame seed.
frame_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-frame.XXXXXX")
frame_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-frame.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log" "$frame_results" "$frame_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$frame_results" \
  tests/verification_loop_frame.ads \
  tests/verification_loop_frame.adb \
  tests/verification_mutation_loop_frame.ads \
  tests/verification_mutation_loop_frame.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer loop frame run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_loop_frame.adb \
  verification_mutation_loop_frame.adb >"$frame_log" 2>&1 || true

python3 - "$frame_results" "$frame_log" quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"range-check": ("range check",),
         "index-check": ("index check",),
         "integer-overflow": ("overflow check",),
         "division-by-zero": ("division check", "divide by zero")}
clean = "verification_loop_frame"
broken = "verification_mutation_loop_frame"


def fail(message):
    print("gnatprove differential: loop frame: " + message,
          file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z_]+)\.ad[bs]:(\d+):\d+: (.*)", line)
    if not found:
        continue
    text = found.group(3)
    for kind, words in kinds.items():
        if any(word in text for word in words):
            place = (found.group(1), int(found.group(2)), kind)
            (proved if text.startswith("info: ") else refused).add(place)
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

where = {}
agreed = 0
for item in report["proofObligations"]:
    unit = os.path.basename(item["file"]).split(".")[0]
    if unit not in (clean, broken) or item["kind"] not in kinds:
        continue
    key = (unit, item["line"], item["kind"])
    if unit == broken:
        where.setdefault((item["kind"], item["operation"]), key)
    if unit == clean and item["status"] == "proved-safe":
        if key in refused:
            fail(f"proved here, refused by GNATprove: {key}")
        if key in proved:
            agreed += 1

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5 or \
       field[1] != "tests/" + broken + ".adb":
        continue
    key = where.get((field[2], field[3]))
    if key is None:
        fail(f"no obligation for {field[0]}")
    if key not in refused:
        fail(f"GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
print(f"loop frame: {agreed} checks proved here, each proved by "
      f"GNATprove; GNATprove refuses the {seeded} claims the mutations seed")
PYTHON

#  What a contract reaches, check by check: each precondition, range,
#  index, overflow and division check proved in verification_contract_reach
#  is not refused by GNATprove at its line, and GNATprove refuses each claim
#  the mutations of verification_mutation_contract_reach seed.
reach_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-reach.XXXXXX")
reach_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-reach.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log" "$frame_results" "$frame_log" "$reach_results" "$reach_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$reach_results" \
  tests/verification_contract_reach.ads \
  tests/verification_contract_reach.adb \
  tests/verification_mutation_contract_reach.ads \
  tests/verification_mutation_contract_reach.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer contract reach run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_contract_reach.adb \
  verification_mutation_contract_reach.adb >"$reach_log" 2>&1 || true

python3 - "$reach_results" "$reach_log" quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"precondition": ("precondition",),
         "range-check": ("range check",),
         "index-check": ("index check",),
         "integer-overflow": ("overflow check",),
         "division-by-zero": ("division check", "divide by zero")}
clean = "verification_contract_reach"
broken = "verification_mutation_contract_reach"


def fail(message):
    print("gnatprove differential: contract reach: " + message,
          file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z_]+)\.(ad[bs]):(\d+):\d+: (.*)",
                     line)
    if not found:
        continue
    text = found.group(4)
    for kind, words in kinds.items():
        if any(word in text for word in words):
            place = (found.group(1), found.group(2), int(found.group(3)),
                     kind)
            (proved if text.startswith("info: ") else refused).add(place)
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

where = {}
agreed = 0
for item in report["proofObligations"]:
    unit, extension = os.path.basename(item["file"]).split(".")
    if unit not in (clean, broken) or item["kind"] not in kinds:
        continue
    key = (unit, extension, item["line"], item["kind"])
    if unit == broken:
        where.setdefault((item["kind"], item["operation"]), key)
    if unit == clean and item["status"] == "proved-safe":
        if key in refused:
            fail(f"proved here, refused by GNATprove: {key}")
        if key in proved:
            agreed += 1

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5 or \
       field[1] != "tests/" + broken + ".adb":
        continue
    key = where.get((field[2], field[3]))
    if key is None:
        fail(f"no obligation for {field[0]}")
    if key not in refused:
        fail(f"GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
print(f"contract reach: {agreed} checks proved here, each proved by "
      f"GNATprove; GNATprove refuses the {seeded} claims the mutations seed")
PYTHON

#  The generic units of an imported project, project by project: no
#  termination or data-dependency check proved here is refused by
#  GNATprove, which proves each of them at its place in the good project
#  (in a seeded one it may stop before reporting one); and GNATprove
#  refuses the check each seeded project leaves unproved here.
imported_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-imported.XXXXXX")
imported_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-imported.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log" "$frame_results" "$frame_log" "$imported_results" "$imported_log"' \
  EXIT HUP INT TERM

imported_agreed=0
for case in good:- spin:Irreflexive counter:Lt homograph:Lt; do
   project=${case%%:*}
   seeded=${case#*:}
   status=0
   "$analyzer" -P "tests/verification_imported_generics/$project.gpr" \
     --verify -q --format=json --output="$imported_results" \
     >/dev/null 2>&1 || status=$?
   if [ "$status" -gt 1 ]; then
      echo "AdaLang Analyzer imported-generics $project run failed with" \
        "status $status" >&2
      exit "$status"
   fi
   "$gnatprove" -P "tests/verification_imported_generics/$project.gpr" \
     --mode=all --level=1 --report=all --output=oneline \
     >"$imported_log" 2>&1 || true
   agreed=$(python3 - "$imported_results" "$imported_log" "$project" \
     "$seeded" <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
project, seeded = sys.argv[3], sys.argv[4]


def fail(message):
    print(f"gnatprove differential: imported generics, {project}: {message}",
          file=sys.stderr)
    sys.exit(1)


proved, refused = set(), []
for line in log:
    found = re.match(r"([a-z_]+\.ad[bs]):(\d+):(\d+): ([a-z]+): (.*)", line)
    if not found:
        continue
    place = (found.group(1), int(found.group(2)), int(found.group(3)))
    if found.group(4) == "info":
        proved.add(place)
    elif found.group(4) in ("low", "medium", "high", "error"):
        refused.append(found.group(5))
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

agreed = 0
for item in report["proofObligations"]:
    if item["kind"] not in ("termination", "data-dependencies"):
        continue
    name = item["operation"].removeprefix("Global of ")
    if item["status"] == "proved-safe":
        place = (os.path.basename(item["file"]), item["line"], item["column"])
        if any(f'"{name}"' in text and ("Global" in text) ==
               (item["kind"] == "data-dependencies") for text in refused):
            fail(f"proved here, refused by GNATprove: {item['operation']}")
        if place in proved:
            agreed += 1
        elif seeded == "-":
            fail(f"proved here, not by GNATprove: {place} {item['operation']}")
    elif name == seeded and not any(f'"{seeded}"' in text
                                    for text in refused):
        fail(f"GNATprove does not refuse the seeded {item['kind']} of "
             f"{seeded}")
if seeded != "-" and not any(f'"{seeded}"' in text for text in refused):
    fail(f"GNATprove does not refuse {seeded}")
print(agreed)
PYTHON
)
   imported_agreed=$((imported_agreed + agreed))
done
echo "imported generics: $imported_agreed termination and data-dependency" \
  "checks proved here, each proved by GNATprove; GNATprove refuses the 3" \
  "seeded ones"

#  Batch 29, check by check: each assertion, non-aliasing, overflow,
#  predicate and precondition check proved in
#  verification_parameter_aliasing, verification_loop_predicates,
#  verification_composite_membership, verification_join_predicates,
#  verification_guaranteed_operands and verification_literal_bounds is not
#  refused by GNATprove at its line, and GNATprove refuses each claim the
#  six mutation fixtures seed.
batch29_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-b29.XXXXXX")
batch29_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-b29.XXXXXX")
abstract_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-abstract.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log" "$frame_results" "$frame_log" "$reach_results" "$reach_log" "$batch29_results" "$batch29_log" "$abstract_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$batch29_results" \
  tests/verification_parameter_aliasing.ads \
  tests/verification_parameter_aliasing.adb \
  tests/verification_mutation_parameter_aliasing.ads \
  tests/verification_mutation_parameter_aliasing.adb \
  tests/verification_loop_predicates.ads \
  tests/verification_loop_predicates.adb \
  tests/verification_mutation_loop_predicates.ads \
  tests/verification_mutation_loop_predicates.adb \
  tests/verification_composite_membership.ads \
  tests/verification_composite_membership.adb \
  tests/verification_mutation_composite_membership.ads \
  tests/verification_mutation_composite_membership.adb \
  tests/verification_join_predicates.ads \
  tests/verification_join_predicates.adb \
  tests/verification_mutation_join_predicates.ads \
  tests/verification_mutation_join_predicates.adb \
  tests/verification_guaranteed_operands.ads \
  tests/verification_guaranteed_operands.adb \
  tests/verification_mutation_guaranteed_operands.ads \
  tests/verification_mutation_guaranteed_operands.adb \
  tests/verification_literal_bounds.ads \
  tests/verification_literal_bounds.adb \
  tests/verification_mutation_literal_bounds.ads \
  tests/verification_mutation_literal_bounds.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer batch 29 run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_parameter_aliasing.adb \
  verification_mutation_parameter_aliasing.adb \
  verification_loop_predicates.adb \
  verification_mutation_loop_predicates.adb \
  verification_composite_membership.adb \
  verification_mutation_composite_membership.adb \
  verification_join_predicates.adb \
  verification_mutation_join_predicates.adb \
  verification_guaranteed_operands.adb \
  verification_mutation_guaranteed_operands.adb \
  verification_literal_bounds.adb \
  verification_mutation_literal_bounds.adb >"$batch29_log" 2>&1 || true

python3 - "$batch29_results" "$batch29_log" quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"assertion": ("assertion",),
         "non-aliasing": ("non-aliasing", "might be aliased"),
         "integer-overflow": ("overflow check",),
         "predicate-check": ("predicate check",),
         "precondition": ("precondition",)}
pairs = {"verification_parameter_aliasing":
             "verification_mutation_parameter_aliasing",
         "verification_loop_predicates":
             "verification_mutation_loop_predicates",
         "verification_composite_membership":
             "verification_mutation_composite_membership",
         "verification_join_predicates":
             "verification_mutation_join_predicates",
         "verification_guaranteed_operands":
             "verification_mutation_guaranteed_operands",
         "verification_literal_bounds":
             "verification_mutation_literal_bounds"}
broken = set(pairs.values())


def fail(message):
    print("gnatprove differential: batch 29: " + message, file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z_]+)\.(ad[bs]):(\d+):\d+: (.*)",
                     line)
    if not found:
        continue
    text = found.group(4)
    for kind, words in kinds.items():
        if any(word in text for word in words):
            place = (found.group(1), found.group(2), int(found.group(3)),
                     kind)
            (proved if text.startswith("info: ") else refused).add(place)
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

where = {}
agreed = 0
for item in report["proofObligations"]:
    unit, extension = os.path.basename(item["file"]).split(".")
    if item["kind"] not in kinds or (unit not in pairs and unit not in broken):
        continue
    key = (unit, extension, item["line"], item["kind"])
    if unit in broken:
        where.setdefault((unit, item["kind"], item["operation"]), key)
    elif item["status"] == "proved-safe":
        if key in refused:
            fail(f"proved here, refused by GNATprove: {key}")
        if key in proved:
            agreed += 1

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5:
        continue
    unit = os.path.basename(field[1]).split(".")[0]
    if unit not in broken:
        continue
    #  The register writes the quotes of an operation as the report does.
    key = where.get((unit, field[2], field[3].replace('\\"', '"')))
    if key is None:
        fail(f"no obligation for {field[0]}")
    if key not in refused:
        fail(f"GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
print(f"batch 29: {agreed} checks proved here, each proved by GNATprove; "
      f"GNATprove refuses the {seeded} claims the mutations seed")
PYTHON

#  The loop walk, check by check: each loop invariant, assertion,
#  precondition and postcondition proved in verification_loop_walk, where
#  the walk of an iteration steps over a nested loop, is proved by
#  GNATprove at its line, and so is each overflow, index and range check
#  GNATprove reports there; GNATprove refuses each claim
#  verification_mutation_loop_walk seeds.
walk_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-walk.XXXXXX")
walk_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-walk.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log" "$frame_results" "$frame_log" "$reach_results" "$reach_log" "$batch29_results" "$batch29_log" "$abstract_log" "$walk_results" "$walk_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$walk_results" \
  tests/verification_loop_walk.ads \
  tests/verification_loop_walk.adb \
  tests/verification_mutation_loop_walk.ads \
  tests/verification_mutation_loop_walk.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer loop walk run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_loop_walk.adb \
  verification_mutation_loop_walk.adb >"$walk_log" 2>&1 || true

python3 - "$walk_results" "$walk_log" quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"loop-invariant-initialization":
             ("loop invariant initialization", "might fail in first"),
         "loop-invariant-preservation":
             ("loop invariant preservation", "might not be preserved"),
         "assertion": ("assertion",),
         "integer-overflow": ("overflow check",),
         "index-check": ("index check",),
         "range-check": ("range check",),
         "precondition": ("precondition",),
         "postcondition": ("postcondition",)}
clean, broken = "verification_loop_walk", "verification_mutation_loop_walk"


def fail(message):
    print("gnatprove differential: loop walk: " + message, file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z_]+)\.(ad[bs]):(\d+):\d+: (.*)",
                     line)
    if not found:
        continue
    text = found.group(4)
    for kind, words in kinds.items():
        if any(word in text for word in words):
            place = (found.group(1), found.group(2), int(found.group(3)),
                     kind)
            (proved if text.startswith("info: ") else refused).add(place)
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

#  A loop invariant is an assertion here too, at the same place; GNATprove
#  names it by what it proves of it.
invariants = {(unit, extension, line)
              for unit, extension, line, kind in proved | refused
              if kind.startswith("loop-invariant")}
where = {}
agreed = 0
for item in report["proofObligations"]:
    unit, extension = os.path.basename(item["file"]).split(".")
    if item["kind"] not in kinds or unit not in (clean, broken):
        continue
    key = (unit, extension, item["line"], item["kind"])
    if unit == broken:
        where.setdefault((unit, item["kind"], item["operation"]), key)
    elif item["status"] == "proved-safe":
        if key in refused:
            fail(f"proved here, refused by GNATprove: {key}")
        if key in proved:
            agreed += 1
        elif item["kind"] in ("integer-overflow", "range-check",
                              "index-check"):
            #  GNATprove does not report a check its front end settles.
            continue
        elif not (item["kind"] == "assertion"
                  and (unit, extension, item["line"]) in invariants):
            fail(f"proved here, not by GNATprove: {key} {item['operation']}")

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5:
        continue
    if os.path.basename(field[1]).split(".")[0] != broken:
        continue
    key = where.get((broken, field[2], field[3].replace('\\"', '"')))
    if key is None:
        fail(f"no obligation for {field[0]}")
    if key not in refused:
        fail(f"GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
if seeded != 5:
    fail(f"{seeded} seeded claims, not 5")
print(f"loop walk: {agreed} checks proved here, each proved by GNATprove; "
      f"GNATprove refuses the {seeded} claims the mutation seeds")
PYTHON

#  The choices of a case statement, check by check: each precondition
#  proved in verification_case_choices, where the selector is one of the
#  choices of the alternative a call is in, is proved by GNATprove at its
#  line, and so is each overflow, index and range check GNATprove reports
#  there; GNATprove refuses each claim
#  verification_mutation_case_choices seeds.
case_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-case.XXXXXX")
case_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-case.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log" "$frame_results" "$frame_log" "$reach_results" "$reach_log" "$batch29_results" "$batch29_log" "$abstract_log" "$walk_results" "$walk_log" "$case_results" "$case_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$case_results" \
  tests/verification_case_choices.ads \
  tests/verification_case_choices.adb \
  tests/verification_mutation_case_choices.ads \
  tests/verification_mutation_case_choices.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer case choices run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_case_choices.adb \
  verification_mutation_case_choices.adb >"$case_log" 2>&1 || true

python3 - "$case_results" "$case_log" quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"loop-invariant-initialization":
             ("loop invariant initialization", "might fail in first"),
         "loop-invariant-preservation":
             ("loop invariant preservation", "might not be preserved"),
         "assertion": ("assertion",),
         "integer-overflow": ("overflow check",),
         "index-check": ("index check",),
         "range-check": ("range check",),
         "precondition": ("precondition",),
         "postcondition": ("postcondition",)}
clean, broken = "verification_case_choices", "verification_mutation_case_choices"


def fail(message):
    print("gnatprove differential: case choices: " + message, file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z_]+)\.(ad[bs]):(\d+):\d+: (.*)",
                     line)
    if not found:
        continue
    text = found.group(4)
    for kind, words in kinds.items():
        if any(word in text for word in words):
            place = (found.group(1), found.group(2), int(found.group(3)),
                     kind)
            (proved if text.startswith("info: ") else refused).add(place)
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

#  A loop invariant is an assertion here too, at the same place; GNATprove
#  names it by what it proves of it.
invariants = {(unit, extension, line)
              for unit, extension, line, kind in proved | refused
              if kind.startswith("loop-invariant")}
where = {}
agreed = 0
for item in report["proofObligations"]:
    unit, extension = os.path.basename(item["file"]).split(".")
    if item["kind"] not in kinds or unit not in (clean, broken):
        continue
    key = (unit, extension, item["line"], item["kind"])
    if unit == broken:
        where.setdefault((unit, item["kind"], item["operation"]), key)
    elif item["status"] == "proved-safe":
        if key in refused:
            fail(f"proved here, refused by GNATprove: {key}")
        if key in proved:
            agreed += 1
        elif item["kind"] in ("integer-overflow", "range-check",
                              "index-check"):
            #  GNATprove does not report a check its front end settles.
            continue
        elif not (item["kind"] == "assertion"
                  and (unit, extension, item["line"]) in invariants):
            fail(f"proved here, not by GNATprove: {key} {item['operation']}")

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5:
        continue
    if os.path.basename(field[1]).split(".")[0] != broken:
        continue
    key = where.get((broken, field[2], field[3].replace('\\"', '"')))
    if key is None:
        fail(f"no obligation for {field[0]}")
    if key not in refused:
        fail(f"GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
if seeded != 8:
    fail(f"{seeded} seeded claims, not 8")
print(f"case choices: {agreed} checks proved here, each proved by GNATprove; "
      f"GNATprove refuses the {seeded} claims the mutation seeds")
PYTHON

#  The contracts of a function of its arguments, check by check: each
#  check proved in verification_result_contracts, where what a callee's
#  postcondition says of its result is assumed under its precondition, a
#  power of a symbolic exponent is a function of it, "2 ** 8" in a type
#  "mod 2 ** 64" is 256 and a formal type "(<>)" has its actual's values in
#  an instance, is proved by GNATprove at its line, and so is each
#  overflow, index and range check GNATprove reports there; GNATprove
#  refuses each claim verification_mutation_result_contracts seeds.
contracts_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-contracts.XXXXXX")
contracts_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-contracts.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log" "$frame_results" "$frame_log" "$reach_results" "$reach_log" "$batch29_results" "$batch29_log" "$abstract_log" "$walk_results" "$walk_log" "$case_results" "$case_log" "$contracts_results" "$contracts_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$contracts_results" \
  tests/verification_result_contracts.ads \
  tests/verification_result_contracts.adb \
  tests/verification_mutation_result_contracts.ads \
  tests/verification_mutation_result_contracts.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer result contracts run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_result_contracts.adb \
  verification_mutation_result_contracts.adb >"$contracts_log" 2>&1 || true

python3 - "$contracts_results" "$contracts_log" quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"loop-invariant-initialization":
             ("loop invariant initialization", "might fail in first"),
         "loop-invariant-preservation":
             ("loop invariant preservation", "might not be preserved"),
         "assertion": ("assertion",),
         "integer-overflow": ("overflow check",),
         "index-check": ("index check",),
         "range-check": ("range check",),
         "precondition": ("precondition",),
         "postcondition": ("postcondition",)}
clean = "verification_result_contracts"
broken = "verification_mutation_result_contracts"


def fail(message):
    print("gnatprove differential: result contracts: " + message,
          file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z_]+)\.(ad[bs]):(\d+):\d+: (.*)",
                     line)
    if not found:
        continue
    text = found.group(4)
    for kind, words in kinds.items():
        if any(word in text for word in words):
            place = (found.group(1), found.group(2), int(found.group(3)),
                     kind)
            (proved if text.startswith("info: ") else refused).add(place)
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

where = {}
agreed = 0
for item in report["proofObligations"]:
    unit, extension = os.path.basename(item["file"]).split(".")
    if item["kind"] not in kinds or unit not in (clean, broken):
        continue
    key = (unit, extension, item["line"], item["kind"])
    if unit == broken:
        where.setdefault((unit, item["kind"], item["operation"]), key)
    elif item["status"] == "proved-safe":
        if key in refused:
            fail(f"proved here, refused by GNATprove: {key}")
        if key in proved:
            agreed += 1
        elif item["kind"] in ("integer-overflow", "range-check",
                              "index-check"):
            #  GNATprove does not report a check its front end settles.
            continue
        else:
            fail(f"proved here, not by GNATprove: {key} {item['operation']}")

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5:
        continue
    if os.path.basename(field[1]).split(".")[0] != broken:
        continue
    key = where.get((broken, field[2], field[3].replace('\\"', '"')))
    if key is None:
        fail(f"no obligation for {field[0]}")
    if key not in refused:
        fail(f"GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
if seeded != 12:
    fail(f"{seeded} seeded claims, not 12")
print(f"result contracts: {agreed} checks proved here, each proved by "
      f"GNATprove; GNATprove refuses the {seeded} claims the mutation seeds")
PYTHON

#  Array bounds, check by check: each check proved in
#  verification_deref_bounds, where the bounds of X.all are those X'First
#  and X'Last give, in verification_declared_bounds, where a local array
#  has the bounds its declaration gives it, and in
#  verification_result_bounds, where F'Result has the bounds of what is
#  returned, X'Old those of X and a component those its discriminant gives,
#  is proved by GNATprove at its line, and so is each overflow, index,
#  range, length and dereference check GNATprove reports there; GNATprove
#  refuses each claim verification_mutation_deref_bounds,
#  verification_mutation_declared_bounds and
#  verification_mutation_result_bounds seed.
bounds_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-bounds.XXXXXX")
bounds_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-bounds.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log" "$frame_results" "$frame_log" "$reach_results" "$reach_log" "$batch29_results" "$batch29_log" "$abstract_log" "$walk_results" "$walk_log" "$case_results" "$case_log" "$contracts_results" "$contracts_log" "$bounds_results" "$bounds_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$bounds_results" \
  tests/verification_deref_bounds.ads \
  tests/verification_deref_bounds.adb \
  tests/verification_mutation_deref_bounds.ads \
  tests/verification_mutation_deref_bounds.adb \
  tests/verification_declared_bounds.ads \
  tests/verification_declared_bounds.adb \
  tests/verification_mutation_declared_bounds.ads \
  tests/verification_mutation_declared_bounds.adb \
  tests/verification_result_bounds.ads \
  tests/verification_result_bounds.adb \
  tests/verification_mutation_result_bounds.ads \
  tests/verification_mutation_result_bounds.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer array bounds run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_deref_bounds.adb verification_mutation_deref_bounds.adb \
  verification_declared_bounds.adb \
  verification_mutation_declared_bounds.adb verification_result_bounds.adb \
  verification_mutation_result_bounds.adb >"$bounds_log" 2>&1 || true

python3 - "$bounds_results" "$bounds_log" quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"assertion": ("assertion",),
         "integer-overflow": ("overflow check",),
         "index-check": ("index check",),
         "range-check": ("range check",),
         "length-check": ("length check",),
         "pointer-dereference": ("pointer dereference check",),
         "precondition": ("precondition",),
         "postcondition": ("postcondition",)}
clean = ("verification_deref_bounds", "verification_declared_bounds",
         "verification_result_bounds")
broken = ("verification_mutation_deref_bounds",
          "verification_mutation_declared_bounds",
          "verification_mutation_result_bounds")


def fail(message):
    print("gnatprove differential: array bounds: " + message,
          file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z_]+)\.(ad[bs]):(\d+):\d+: (.*)",
                     line)
    if not found:
        continue
    text = found.group(4)
    for kind, words in kinds.items():
        if any(word in text for word in words):
            place = (found.group(1), found.group(2), int(found.group(3)),
                     kind)
            (proved if text.startswith("info: ") else refused).add(place)
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

where = {}
agreed = 0
for item in report["proofObligations"]:
    unit, extension = os.path.basename(item["file"]).split(".")
    if item["kind"] not in kinds or unit not in clean + broken:
        continue
    key = (unit, extension, item["line"], item["kind"])
    if unit in broken:
        where.setdefault((unit, item["kind"], item["operation"]), key)
    elif item["status"] == "proved-safe":
        if key in refused:
            fail(f"proved here, refused by GNATprove: {key}")
        if key in proved:
            agreed += 1
        elif item["kind"] in ("integer-overflow", "range-check",
                              "index-check", "length-check",
                              "pointer-dereference"):
            #  GNATprove does not report a check its front end settles.
            continue
        else:
            fail(f"proved here, not by GNATprove: {key} {item['operation']}")

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5:
        continue
    unit = os.path.basename(field[1]).split(".")[0]
    if unit not in broken:
        continue
    key = where.get((unit, field[2], field[3].replace('\\"', '"')))
    if key is None:
        fail(f"no obligation for {field[0]}")
    if key not in refused:
        fail(f"GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
if seeded != 20:
    fail(f"{seeded} seeded claims, not 20")
print(f"array bounds: {agreed} checks proved here, each proved by "
      f"GNATprove; GNATprove refuses the {seeded} claims the mutation seeds")
PYTHON

#  Objects kept across calls, check by check: each postcondition, assertion
#  and index check proved in verification_kept_state, where an object
#  declared outside the subprogram keeps what is known of it across a call
#  that cannot write it, and a summarized loop entered two ways starts from
#  what both say alike, is proved by GNATprove at its line; GNATprove
#  refuses each claim verification_mutation_kept_state seeds.
kept_state_results=$(mktemp "${TMPDIR:-/tmp}/adalang-gnatprove-diff-kept-state.XXXXXX")
kept_state_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-kept-state.XXXXXX")
trap 'rm -f "$results" "$gnatprove_log" "$broken_results" "$broken_gnatprove_log" "$flow_log" "$flow_broken_log" "$pair_results" "$pair_log" "$pieces_results" "$pieces_log" "$kept_results" "$kept_log" "$checks_results" "$checks_log" "$frame_results" "$frame_log" "$reach_results" "$reach_log" "$batch29_results" "$batch29_log" "$abstract_log" "$walk_results" "$walk_log" "$case_results" "$case_log" "$contracts_results" "$contracts_log" "$bounds_results" "$bounds_log" "$kept_state_results" "$kept_state_log"' \
  EXIT HUP INT TERM

status=0
"$analyzer" --verify -q --format=json --output="$kept_state_results" \
  tests/verification_kept_state.ads \
  tests/verification_kept_state.adb \
  tests/verification_mutation_kept_state.ads \
  tests/verification_mutation_kept_state.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "AdaLang Analyzer kept state run failed with status $status" >&2
   exit "$status"
fi
"$gnatprove" -P tests/verification_differential_broken.gpr --mode=prove \
  --level=2 --report=all --output=oneline \
  -u verification_kept_state.adb verification_mutation_kept_state.adb \
  >"$kept_state_log" 2>&1 || true

python3 - "$kept_state_results" "$kept_state_log" \
  quality/verification_mutations.tsv <<'PYTHON'
import json
import os
import re
import sys

report = json.load(open(sys.argv[1]))
log = open(sys.argv[2]).read().split("\n")
kinds = {"loop-invariant-initialization":
             ("loop invariant initialization", "might fail in first"),
         "loop-invariant-preservation":
             ("loop invariant preservation", "might not be preserved"),
         "assertion": ("assertion",),
         "integer-overflow": ("overflow check",),
         "index-check": ("index check",),
         "range-check": ("range check",),
         "precondition": ("precondition",),
         "postcondition": ("postcondition",)}
clean = ("verification_kept_state",)
broken = ("verification_mutation_kept_state",)


def fail(message):
    print("gnatprove differential: kept state: " + message, file=sys.stderr)
    sys.exit(1)


proved, refused = set(), set()
for line in log:
    found = re.match(r"(verification_[a-z_]+)\.(ad[bs]):(\d+):\d+: (.*)",
                     line)
    if not found:
        continue
    text = found.group(4)
    for kind, words in kinds.items():
        if any(word in text for word in words):
            place = (found.group(1), found.group(2), int(found.group(3)),
                     kind)
            (proved if text.startswith("info: ") else refused).add(place)
if not proved:
    fail("GNATprove proved nothing: " + " ".join(log[-5:]))

#  A loop invariant is an assertion here too, at the same place; GNATprove
#  names it by what it proves of it, and proves both.
invariants = {(unit, extension, line)
              for unit, extension, line, kind in proved
              if kind == "loop-invariant-initialization"
              and (unit, extension, line, "loop-invariant-preservation")
              in proved}
where = {}
agreed = 0
for item in report["proofObligations"]:
    unit, extension = os.path.basename(item["file"]).split(".")
    if item["kind"] not in kinds or unit not in clean + broken:
        continue
    key = (unit, extension, item["line"], item["kind"])
    if unit in broken:
        where.setdefault((unit, item["kind"], item["operation"]), key)
    elif item["status"] == "proved-safe":
        if key in refused:
            fail(f"proved here, refused by GNATprove: {key}")
        if key in proved or (item["kind"] == "assertion"
                             and key[:3] in invariants):
            agreed += 1
        elif item["kind"] in ("integer-overflow", "range-check",
                              "index-check"):
            #  GNATprove does not report a check its front end settles.
            continue
        else:
            fail(f"proved here, not by GNATprove: {key} {item['operation']}")

seeded = 0
for row in open(sys.argv[3]):
    field = row.rstrip("\n").split("\t")
    if row.startswith("#") or len(field) < 5:
        continue
    unit = os.path.basename(field[1]).split(".")[0]
    if unit not in broken:
        continue
    key = where.get((unit, field[2], field[3].replace('\\"', '"')))
    if key is None:
        fail(f"no obligation for {field[0]}")
    if key not in refused:
        fail(f"GNATprove does not refuse {field[0]}: {key}")
    seeded += 1
if seeded != 7:
    fail(f"{seeded} seeded claims, not 7")
print(f"kept state: {agreed} checks proved here, each proved by "
      f"GNATprove; GNATprove refuses the {seeded} claims the mutation seeds")
PYTHON

#  The abstract operator: in the good project every subprogram is shown to
#  return here (run_verification.sh), and GNATprove proves each
#  Always_Terminates there.
"$gnatprove" -P tests/verification_abstract_operator/good.gpr --mode=all \
  --level=2 --report=all --output=oneline >"$abstract_log" 2>&1 || true
for subprogram in Walk Use_It; do
   if ! grep -F "Always_Terminates on \"$subprogram\" has been proved" \
     "$abstract_log" >/dev/null
   then
      echo "gnatprove differential: abstract operator: GNATprove does not" \
        "prove the termination of $subprogram" >&2
      exit 1
   fi
done

#  The state constituents: GNATprove proves every check of the good
#  project, which run_verification.sh proves here, and reports the two
#  faults of the bad one, which are not proved here.
state_log=$(mktemp "${TMPDIR:-/tmp}/gnatprove-diff-state.XXXXXX")
"$gnatprove" -P tests/verification_state_constituents/good.gpr --mode=all \
  --level=2 >"$state_log" 2>&1 || true
if ! grep -F 'Success: all checks proved' "$state_log" >/dev/null; then
   cat "$state_log" >&2
   echo "gnatprove differential: state constituents: GNATprove does not" \
     "prove the good project" >&2
   rm -f "$state_log"
   exit 1
fi
"$gnatprove" -P tests/verification_state_constituents/bad.gpr --mode=all \
  --level=2 >"$state_log" 2>&1 || true
for fault in '"Current" constituent of "State" is not an input' \
  '"Clock" constituent of "State" must be listed in the Refined_Global'
do
   if ! grep -F "$fault" "$state_log" >/dev/null; then
      cat "$state_log" >&2
      echo "gnatprove differential: state constituents: GNATprove does not" \
        "report: $fault" >&2
      rm -f "$state_log"
      exit 1
   fi
done
rm -f "$state_log"

echo "GNATprove differential tests passed"
