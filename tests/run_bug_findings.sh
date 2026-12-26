#!/bin/sh
set -eu

analyzer=${ANALYZER:-./bin/adalang_analyzer}
checks='Contradictory_Condition,Identical_Branches,Repeated_Statement,Ineffective_Operation,Constant_Result_Operation,Empty_Loop,Unreachable_Code'
output=$(mktemp "${TMPDIR:-/tmp}/adalang-findings.XXXXXX")
trap 'rm -f "$output"' EXIT HUP INT TERM

assertion_check='Known_Assertion_Failure'
if "$analyzer" -checks="$assertion_check" \
     tests/proof_assertion_findings.adb >"$output" 2>&1
then
   echo "expected proof_assertion_findings.adb to produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Known_Assertion_Failure\]' "$output")" -ne 3 ]; then
   echo "unexpected assertion-proof findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks="$assertion_check" \
     tests/proof_assertion_clean.adb
then
   echo "proof_assertion_clean.adb unexpectedly produced a violation" >&2
   exit 1
fi

runtime_checks='Known_Range_Check_Failure,Known_Index_Check_Failure'
if "$analyzer" -checks="$runtime_checks" \
     tests/runtime_check_findings.adb >"$output" 2>&1
then
   echo "expected runtime_check_findings.adb to produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Known_Range_Check_Failure\]' "$output")" -ne 3 ] \
  || [ "$(grep -c '\[Known_Index_Check_Failure\]' "$output")" -ne 2 ]
then
   echo "unexpected run-time-check findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks="$runtime_checks" \
     tests/runtime_check_clean.adb
then
   echo "runtime_check_clean.adb unexpectedly produced a violation" >&2
   exit 1
fi

overflow_checks='Known_Overflow_Failure,Known_Range_Check_Failure'
if "$analyzer" -checks="$overflow_checks" \
     tests/overflow_findings.adb >"$output" 2>&1
then
   echo "expected overflow_findings.adb to produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Known_Overflow_Failure\]' "$output")" -ne 2 ] \
  || [ "$(grep -c '\[Known_Range_Check_Failure\]' "$output")" -ne 0 ]
then
   echo "unexpected overflow findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks="$overflow_checks" tests/overflow_clean.adb
then
   echo "overflow_clean.adb unexpectedly produced a violation" >&2
   exit 1
fi

if "$analyzer" -checks="$checks" tests/bug_findings.adb >"$output" 2>&1; then
   echo "expected bug_findings.adb to produce violations" >&2
   exit 1
fi

for rule in \
   Contradictory_Condition \
   Identical_Branches \
   Repeated_Statement \
   Ineffective_Operation \
   Constant_Result_Operation \
   Empty_Loop \
   Unreachable_Code
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "missing expected finding: $rule" >&2
      exit 1
   fi
done

if ! "$analyzer" -q -checks="$checks" tests/clean_findings.adb; then
   echo "clean_findings.adb unexpectedly produced a violation" >&2
   exit 1
fi

high_value_checks='No_Unchecked_Conversion,Floating_Equality,Magic_Number'
if "$analyzer" -checks="$high_value_checks" \
     tests/high_value_findings.adb >"$output" 2>&1
then
   echo "expected high_value_findings.adb to produce violations" >&2
   exit 1
fi

for rule in No_Unchecked_Conversion Floating_Equality Magic_Number
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "missing expected finding: $rule" >&2
      exit 1
   fi
done

#  Semantic lookup must use the paths supplied to the analyzer, rather than
#  assuming that sibling units live in the process working directory.  Keep
#  the body first to match shell glob ordering in the original regression.
provider_checks='Floating_Equality,Overwritten_Assignment'
if "$analyzer" -checks="$provider_checks" \
     tests/provider_path_findings.adb \
     tests/provider_path_findings.ads >"$output" 2>&1
then
   echo "expected provider_path_findings.adb to produce violations" >&2
   exit 1
fi

for rule in Floating_Equality Overwritten_Assignment
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "missing path-independent semantic finding: $rule" >&2
      cat "$output" >&2
      exit 1
   fi
done

if [ "$(grep -c '\[Overwritten_Assignment\]' "$output")" -ne 1 ] \
  || ! grep -F \
       "provider_path_findings.adb:8:7: warning:" "$output" >/dev/null
then
   echo "overwritten assignment must identify only the earlier wasted write" >&2
   cat "$output" >&2
   exit 1
fi

precision_checks='Dead_Store,Overwritten_Assignment'
if "$analyzer" -checks="$precision_checks" \
     tests/data_flow_precision_findings.adb >"$output" 2>&1
then
   echo "expected data_flow_precision_findings.adb to produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Dead_Store\]' "$output")" -ne 3 ] \
  || [ "$(grep -c '\[Overwritten_Assignment\]' "$output")" -ne 2 ] \
  || ! grep -F \
       "data_flow_precision_findings.adb:18:4: warning:" "$output" >/dev/null \
  || ! grep -F \
       "data_flow_precision_findings.adb:20:4: warning:" "$output" >/dev/null \
  || ! grep -F \
       "data_flow_precision_findings.adb:22:4: warning:" "$output" >/dev/null
then
   echo "unexpected nested-read or array-component data-flow findings" >&2
   cat "$output" >&2
   exit 1
fi

parameter_mode_checks='Wrong_Parameter_Mode,Dead_Store'
if "$analyzer" -checks="$parameter_mode_checks" \
     tests/parameter_mode_findings.adb >"$output" 2>&1
then
   echo "expected parameter_mode_findings.adb to produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Wrong_Parameter_Mode\]' "$output")" -ne 2 ] \
  || [ "$(grep -c '\[Dead_Store\]' "$output")" -ne 0 ]
then
   echo "unexpected parameter-mode findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks="$parameter_mode_checks" \
     tests/parameter_mode_clean.adb
then
   echo "parameter_mode_clean.adb unexpectedly produced a violation" >&2
   "$analyzer" -checks="$parameter_mode_checks" \
     tests/parameter_mode_clean.adb >&2 || true
   exit 1
fi

if ! "$analyzer" -q -checks='Self_Assignment,Dead_Store' \
     tests/data_flow_loop_clean.adb
then
   echo "loop-carried assignments unexpectedly produced a violation" >&2
   "$analyzer" -checks='Self_Assignment,Dead_Store' \
     tests/data_flow_loop_clean.adb >&2 || true
   exit 1
fi

call_checks='Self_Assignment,Dead_Store,Unused_Variable'
if "$analyzer" -checks="$call_checks" \
     tests/call_and_rename_findings.adb >"$output" 2>&1
then
   echo "expected call_and_rename_findings.adb to produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Self_Assignment\]' "$output")" -ne 1 ] \
  || [ "$(grep -c '\[Dead_Store\]' "$output")" -ne 1 ] \
  || [ "$(grep -c '\[Unused_Variable\]' "$output")" -ne 0 ] \
  || ! grep -F \
       "call_and_rename_findings.adb:19:4: warning:" "$output" >/dev/null \
  || ! grep -F \
       "call_and_rename_findings.adb:25:10: warning:" "$output" >/dev/null
then
   echo "unexpected rename or call-output data-flow findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks="$high_value_checks" tests/high_value_clean.adb; then
   echo "high_value_clean.adb unexpectedly produced a violation" >&2
   exit 1
fi

advanced_checks='Unused_Parameter,Dead_Store,Overwritten_Assignment,Shadowed_Declaration,Unreachable_Case_Alternative,Overlapping_Case_Ranges,Infinite_Loop,Duplicate_Boolean_Operand,Exception_Swallowed,Cyclomatic_Complexity'
if "$analyzer" -complexity-threshold=2 -checks="$advanced_checks" \
     tests/advanced_findings.adb >"$output" 2>&1
then
   echo "expected advanced_findings.adb to produce violations" >&2
   exit 1
fi

for rule in \
   Unused_Parameter \
   Dead_Store \
   Overwritten_Assignment \
   Shadowed_Declaration \
   Unreachable_Case_Alternative \
   Overlapping_Case_Ranges \
   Infinite_Loop \
   Duplicate_Boolean_Operand \
   Exception_Swallowed \
   Cyclomatic_Complexity
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "missing expected finding: $rule" >&2
      cat "$output" >&2
      exit 1
   fi
done

if ! "$analyzer" -q -complexity-threshold=20 \
     -checks="$advanced_checks" tests/advanced_clean.adb
then
   echo "advanced_clean.adb unexpectedly produced a violation" >&2
   exit 1
fi

new_checks='No_Recursion,No_Multiple_Return,Non_Short_Circuit_Condition,Address_Clause,Too_Many_Parameters,Deep_Nesting,Unused_Variable,Empty_If_Body,Unnecessary_Else_After_Return,Function_Side_Effect,Redundant_Boolean_Comparison,Long_Line,Trailing_Whitespace'
new_checks_opts='-parameter-threshold=3 -nesting-threshold=3 -line-length-threshold=80'
if "$analyzer" $new_checks_opts -checks="$new_checks" \
     tests/new_checks_findings.adb >"$output" 2>&1
then
   echo "expected new_checks_findings.adb to produce violations" >&2
   exit 1
fi

for rule in \
   No_Recursion \
   No_Multiple_Return \
   Non_Short_Circuit_Condition \
   Address_Clause \
   Too_Many_Parameters \
   Deep_Nesting \
   Unused_Variable \
   Empty_If_Body \
   Unnecessary_Else_After_Return \
   Function_Side_Effect \
   Redundant_Boolean_Comparison \
   Long_Line \
   Trailing_Whitespace
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "missing expected finding: $rule" >&2
      cat "$output" >&2
      exit 1
   fi
done

if ! "$analyzer" -q $new_checks_opts -checks="$new_checks" \
     tests/new_checks_clean.adb
then
   echo "new_checks_clean.adb unexpectedly produced a violation" >&2
   "$analyzer" $new_checks_opts -checks="$new_checks" tests/new_checks_clean.adb >&2 || true
   exit 1
fi

flow_checks='Division_By_Zero,Constant_Condition'
if "$analyzer" -checks="$flow_checks" tests/flow_findings.adb >"$output" 2>&1
then
   echo "expected flow_findings.adb to produce violations" >&2
   exit 1
fi

for rule in Division_By_Zero Constant_Condition
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "missing expected finding: $rule" >&2
      cat "$output" >&2
      exit 1
   fi
done

if ! "$analyzer" -q -checks="$flow_checks" tests/flow_clean.adb; then
   echo "flow_clean.adb unexpectedly produced a violation" >&2
   "$analyzer" -checks="$flow_checks" tests/flow_clean.adb >&2 || true
   exit 1
fi

spark_checks='SPARK_Mode,Constant_Condition,Division_By_Zero,Known_Precondition_Failure,Known_Postcondition_Failure'
if "$analyzer" -checks="$spark_checks" tests/spark_findings.adb \
     >"$output" 2>&1
then
   echo "expected spark_findings.adb to produce violations" >&2
   exit 1
fi

for rule in \
   SPARK_Mode \
   Constant_Condition \
   Division_By_Zero \
   Known_Precondition_Failure \
   Known_Postcondition_Failure
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "missing expected SPARK finding: $rule" >&2
      cat "$output" >&2
      exit 1
   fi
done

if [ "$(grep -c '\[Known_Precondition_Failure\]' "$output")" -ne 1 ] \
  || [ "$(grep -c '\[Known_Postcondition_Failure\]' "$output")" -ne 1 ]
then
   echo "unexpected duplicate or disabled-region contract finding" >&2
   cat "$output" >&2
   exit 1
fi

if "$analyzer" --spark tests/spark_findings.adb >"$output" 2>&1; then
   echo "the SPARK preset unexpectedly found no violations" >&2
   exit 1
fi

for rule in Known_Precondition_Failure Known_Postcondition_Failure
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "the --spark preset is missing $rule" >&2
      cat "$output" >&2
      exit 1
   fi
done

if ! "$analyzer" -q -checks="$spark_checks" tests/spark_clean.adb; then
   echo "spark_clean.adb retained stale state across a contracted call" >&2
   "$analyzer" -checks="$spark_checks" tests/spark_clean.adb >&2 || true
   exit 1
fi

if ! "$analyzer" --help | grep -F -- '--spark' >/dev/null; then
   echo "--spark is missing from command help" >&2
   exit 1
fi

spark_readiness_checks='Missing_Global_Contract,Global_Contract_Mismatch,Missing_Depends_Contract,Incomplete_Depends_Contract,Uninitialized_Output'
if "$analyzer" -checks="$spark_readiness_checks" \
     tests/spark_readiness_findings.adb >"$output" 2>&1
then
   echo "expected spark_readiness_findings.adb to produce violations" >&2
   exit 1
fi

for rule in \
   Missing_Global_Contract \
   Global_Contract_Mismatch \
   Missing_Depends_Contract \
   Incomplete_Depends_Contract \
   Uninitialized_Output
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "missing expected SPARK readiness finding: $rule" >&2
      cat "$output" >&2
      exit 1
   fi
done

if "$analyzer" --spark tests/spark_readiness_findings.adb \
     >"$output" 2>&1
then
   echo "the SPARK readiness preset unexpectedly found no violations" >&2
   exit 1
fi

for rule in \
   Missing_Global_Contract \
   Global_Contract_Mismatch \
   Missing_Depends_Contract \
   Incomplete_Depends_Contract \
   Uninitialized_Output
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "the --spark preset is missing readiness check $rule" >&2
      cat "$output" >&2
      exit 1
   fi
done

if ! "$analyzer" -q -checks="$spark_readiness_checks" \
     tests/spark_readiness_clean.adb
then
   echo "spark_readiness_clean.adb unexpectedly produced a violation" >&2
   "$analyzer" -checks="$spark_readiness_checks" \
      tests/spark_readiness_clean.adb >&2 || true
   exit 1
fi

if ! "$analyzer" -q --spark tests/spark_readiness_clean.adb; then
   echo "the clean SPARK readiness fixture fails the full preset" >&2
   "$analyzer" --spark tests/spark_readiness_clean.adb >&2 || true
   exit 1
fi

if "$analyzer" -checks='Depends_Contract_Mismatch' \
     tests/spark_dependency_findings.adb >"$output" 2>&1
then
   echo "expected spark_dependency_findings.adb to produce violations" >&2
   exit 1
fi

if ! grep -F '[Depends_Contract_Mismatch]' "$output" >/dev/null; then
   echo "missing inferred Depends mismatch findings" >&2
   cat "$output" >&2
   exit 1
fi

for text in \
   "may depend on input 'B'" \
   "no such flow is inferred" \
   "may depend on input 'Flag'" \
   "may depend on input 'X'" \
   "input 'B' is missing from the Depends relation" \
   "may depend on input 'A'" \
   "may depend on input 'N'"
do
   if ! grep -F "$text" "$output" >/dev/null; then
      echo "missing expected dependency diagnostic: $text" >&2
      cat "$output" >&2
      exit 1
   fi
done

if ! grep -F "depends on Proof_In global 'Proof'" "$output" >/dev/null; then
   echo "missing Proof_In dependency diagnostic" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks='Depends_Contract_Mismatch' \
     tests/spark_dependency_clean.adb
then
   echo "spark_dependency_clean.adb unexpectedly produced a violation" >&2
   "$analyzer" -checks='Depends_Contract_Mismatch' \
      tests/spark_dependency_clean.adb >&2 || true
   exit 1
fi

if ! "$analyzer" -q -checks='Depends_Contract_Mismatch' \
     tests/spark_dependency_separate_clean.ads \
     tests/spark_dependency_separate_clean.adb
then
   echo "separate spec/body Depends mapping produced a false positive" >&2
   "$analyzer" -checks='Depends_Contract_Mismatch' \
      tests/spark_dependency_separate_clean.ads \
      tests/spark_dependency_separate_clean.adb >&2 || true
   exit 1
fi

if "$analyzer" -checks='Depends_Contract_Mismatch' \
     tests/spark_dependency_separate_findings.ads \
     tests/spark_dependency_separate_findings.adb >"$output" 2>&1
then
   echo "separate spec/body dependency mismatch was not detected" >&2
   exit 1
fi

if ! grep -F "may depend on input 'A'" "$output" >/dev/null; then
   echo "missing separate spec/body dependency diagnostic" >&2
   cat "$output" >&2
   exit 1
fi

if "$analyzer" --spark tests/spark_dependency_findings.adb \
     >"$output" 2>&1
then
   echo "the SPARK preset unexpectedly missed dependency mismatches" >&2
   exit 1
fi

if ! grep -F '[Depends_Contract_Mismatch]' "$output" >/dev/null; then
   echo "the --spark preset is missing Depends_Contract_Mismatch" >&2
   cat "$output" >&2
   exit 1
fi

general_checks2='Identical_Case_Alternative,Redundant_Type_Conversion,Handler_Order'
if "$analyzer" -checks="$general_checks2" \
     tests/general_checks2_findings.adb >"$output" 2>&1
then
   echo "expected general_checks2_findings.adb to produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Identical_Case_Alternative\]' "$output")" -ne 1 ] \
  || [ "$(grep -c '\[Redundant_Type_Conversion\]' "$output")" -ne 1 ] \
  || [ "$(grep -c '\[Handler_Order\]' "$output")" -ne 1 ]
then
   echo "unexpected general_checks2 findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks="$general_checks2" \
     tests/general_checks2_clean.adb
then
   echo "general_checks2_clean.adb unexpectedly produced a violation" >&2
   "$analyzer" -checks="$general_checks2" \
      tests/general_checks2_clean.adb >&2 || true
   exit 1
fi

spark_checks2='Aliasing_Between_Parameters,Missing_Loop_Variant,Potentially_Blocking_Operation'
if "$analyzer" -checks="$spark_checks2" \
     tests/spark_checks2_findings.adb >"$output" 2>&1
then
   echo "expected spark_checks2_findings.adb to produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Aliasing_Between_Parameters\]' "$output")" -ne 1 ] \
  || [ "$(grep -c '\[Missing_Loop_Variant\]' "$output")" -ne 1 ] \
  || [ "$(grep -c '\[Potentially_Blocking_Operation\]' "$output")" -ne 1 ]
then
   echo "unexpected spark_checks2 findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks="$spark_checks2" \
     tests/spark_checks2_clean.adb
then
   echo "spark_checks2_clean.adb unexpectedly produced a violation" >&2
   "$analyzer" -checks="$spark_checks2" \
      tests/spark_checks2_clean.adb >&2 || true
   exit 1
fi

if "$analyzer" --spark tests/spark_checks2_findings.adb >"$output" 2>&1; then
   echo "the SPARK preset unexpectedly missed the new SPARK checks" >&2
   exit 1
fi

for rule in \
   Aliasing_Between_Parameters \
   Missing_Loop_Variant \
   Potentially_Blocking_Operation
do
   if ! grep -F "[$rule]" "$output" >/dev/null; then
      echo "the --spark preset is missing $rule" >&2
      cat "$output" >&2
      exit 1
   fi
done

if "$analyzer" -checks='Known_Discriminant_Check_Failure' \
     tests/discriminant_check_findings.adb >"$output" 2>&1
then
   echo "expected discriminant_check_findings.adb to produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Known_Discriminant_Check_Failure\]' "$output")" -ne 1 ]
then
   echo "unexpected discriminant-check findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks='Known_Discriminant_Check_Failure' \
     tests/discriminant_check_clean.adb
then
   echo "discriminant_check_clean.adb unexpectedly produced a violation" >&2
   "$analyzer" -checks='Known_Discriminant_Check_Failure' \
      tests/discriminant_check_clean.adb >&2 || true
   exit 1
fi

if "$analyzer" --spark tests/discriminant_check_findings.adb >"$output" 2>&1
then
   echo "the SPARK preset unexpectedly missed Known_Discriminant_Check_Failure" >&2
   exit 1
fi

if ! grep -F '[Known_Discriminant_Check_Failure]' "$output" >/dev/null; then
   echo "the --spark preset is missing Known_Discriminant_Check_Failure" >&2
   cat "$output" >&2
   exit 1
fi

if "$analyzer" -checks='Potentially_Blocking_Operation' \
     tests/interprocedural_blocking_findings.adb >"$output" 2>&1
then
   echo "expected transitive blocking call to produce a violation" >&2
   exit 1
fi

if [ "$(grep -c '\[Potentially_Blocking_Operation\]' "$output")" -ne 1 ] \
  || ! grep -F "call may reach a blocking operation" "$output" >/dev/null
then
   echo "unexpected interprocedural blocking findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks='Potentially_Blocking_Operation' \
     tests/interprocedural_blocking_clean.adb
then
   echo "non-blocking call chain unexpectedly produced a violation" >&2
   exit 1
fi

if "$analyzer" -checks='Uninitialized_Read' \
     tests/uninitialized_read_findings.adb >"$output" 2>&1
then
   echo "expected uninitialized_read_findings.adb to produce a violation" >&2
   exit 1
fi
if [ "$(grep -c '\[Uninitialized_Read\]' "$output")" -ne 1 ] \
  || ! grep -F \
       "uninitialized_read_findings.adb:7:7: warning:" "$output" >/dev/null
then
   echo "unexpected uninitialized-read findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks='Uninitialized_Read' \
     tests/uninitialized_read_clean.adb
then
   echo "assign-before-read fixture unexpectedly produced a violation" >&2
   exit 1
fi

if ! "$analyzer" -q -checks='Uninitialized_Read' \
     tests/uninitialized_read_unresolved_call_clean.adb
then
   echo "unresolved call was bypassed to report a later definite read" >&2
   exit 1
fi

if "$analyzer" -checks='Uninitialized_Read' \
     tests/uninitialized_read_unresolved_call_guard.adb >"$output" 2>&1
then
   echo "expected resolved input actual to produce an uninitialized read" >&2
   exit 1
fi
if [ "$(grep -c '\[Uninitialized_Read\]' "$output")" -ne 1 ] \
  || ! grep -F \
       "uninitialized_read_unresolved_call_guard.adb:12:4: warning:" \
       "$output" >/dev/null
then
   echo "unexpected unresolved-call guard findings" >&2
   cat "$output" >&2
   exit 1
fi

#  FP-146, FP-148: a write made by a nested procedure the subprogram calls,
#  a read in an expression function, a read under a guard in a loop that
#  writes the object later in its body: none is a read before any value.
if ! "$analyzer" -q -checks='Uninitialized_Read' \
     tests/uninitialized_read_nested_clean.adb
then
   echo "FP-146/FP-148: a read after a write through a nested call, or" \
     "from an earlier iteration, was reported" >&2
   "$analyzer" -checks='Uninitialized_Read' \
     tests/uninitialized_read_nested_clean.adb >&2 || true
   exit 1
fi
if "$analyzer" -checks='Uninitialized_Read' \
     tests/uninitialized_read_nested_findings.adb >"$output" 2>&1
then
   echo "expected uninitialized_read_nested_findings.adb to produce" \
     "violations" >&2
   exit 1
fi
if [ "$(grep -c '\[Uninitialized_Read\]' "$output")" -ne 2 ] \
  || ! grep -F "uninitialized_read_nested_findings.adb:16:7: warning:" \
       "$output" >/dev/null \
  || ! grep -F "uninitialized_read_nested_findings.adb:19:4: warning:" \
       "$output" >/dev/null
then
   echo "FP-146/FP-148: a read before any value is no longer reported" >&2
   cat "$output" >&2
   exit 1
fi

#  FP-149: outside SPARK, an out parameter Ada gives a value is not an
#  output left without one; a scalar, a record with no default, and any
#  output of code declared SPARK still are.
if ! "$analyzer" -q -checks='Uninitialized_Output' \
     tests/uninitialized_output_defaults_clean.adb
then
   echo "FP-149: an out parameter of a type that keeps a value was" \
     "reported" >&2
   "$analyzer" -checks='Uninitialized_Output' \
     tests/uninitialized_output_defaults_clean.adb >&2 || true
   exit 1
fi
if "$analyzer" -checks='Uninitialized_Output' \
     tests/uninitialized_output_defaults_findings.adb >"$output" 2>&1
then
   echo "expected uninitialized_output_defaults_findings.adb to produce" \
     "violations" >&2
   exit 1
fi
if [ "$(grep -c '\[Uninitialized_Output\]' "$output")" -ne 3 ]
then
   echo "FP-149: an output left without a value is no longer reported" >&2
   cat "$output" >&2
   exit 1
fi

if "$analyzer" -checks='Missing_Overriding_Indicator' \
     tests/overriding_indicator_findings.ads >"$output" 2>&1
then
   echo "expected overriding_indicator_findings.ads to produce a violation" >&2
   exit 1
fi
if [ "$(grep -c '\[Missing_Overriding_Indicator\]' "$output")" -ne 1 ] \
  || ! grep -F \
       "overriding_indicator_findings.ads:6:4: warning:" "$output" >/dev/null
then
   echo "unexpected missing-overriding-indicator findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks='Missing_Overriding_Indicator' \
     tests/overriding_indicator_clean.ads
then
   echo "explicit overriding fixture unexpectedly produced a violation" >&2
   exit 1
fi

if ! "$analyzer" -q -checks='Missing_Overriding_Indicator' \
     src/adalang_analyzer-spark_dependency_analysis.adb >"$output" 2>&1
then
   echo "dependency analysis source unexpectedly produced a violation" >&2
   cat "$output" >&2
   exit 1
fi
if grep -F 'recoverable analysis failure' "$output" >/dev/null
then
   echo "missing-overriding check raised a recoverable semantic failure" >&2
   cat "$output" >&2
   exit 1
fi

if "$analyzer" -checks='Inefficient_String_Concatenation' \
     tests/string_concatenation_findings.adb >"$output" 2>&1
then
   echo "expected string_concatenation_findings.adb to produce a violation" >&2
   exit 1
fi
if [ "$(grep -c '\[Inefficient_String_Concatenation\]' "$output")" -ne 1 ] \
  || ! grep -F \
       "string_concatenation_findings.adb:5:7: warning:" "$output" >/dev/null
then
   echo "unexpected string-concatenation findings" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks='Inefficient_String_Concatenation' \
     tests/string_concatenation_clean.adb
then
   echo "string_concatenation_clean.adb unexpectedly produced a violation" >&2
   exit 1
fi

if "$analyzer" -checks='Non_Short_Circuit_Condition' \
     tests/non_short_circuit_chain_findings.adb >"$output" 2>&1
then
   echo "expected non_short_circuit_chain_findings.adb to produce a violation" >&2
   exit 1
fi
if [ "$(grep -c '\[Non_Short_Circuit_Condition\]' "$output")" -ne 1 ]; then
   echo "a chain of plain 'and' operators was reported once per nested" \
     "operator instead of once, because every nested operator in a" \
     "left-associative chain shares the same Sloc_Range start position" \
     "and Report_Rule_Violation had no per-run deduplication" >&2
   cat "$output" >&2
   exit 1
fi

if ! "$analyzer" -q -checks='Non_Short_Circuit_Condition' \
     tests/non_short_circuit_modular_clean.adb
then
   echo "non_short_circuit_modular_clean.adb unexpectedly produced a" \
     "violation (FP-041): a bitwise 'and'/'or' on a modular type was" \
     "told to use 'and then'/'or else', which is not legal Ada for a" \
     "non-Boolean operand" >&2
   exit 1
fi

if "$analyzer" -checks='Identical_Branches,Non_Short_Circuit_Condition' \
     tests/non_short_circuit_positional_call_findings.adb >"$output" 2>&1
then
   echo "expected non_short_circuit_positional_call_findings.adb to" \
     "produce violations" >&2
   exit 1
fi

if [ "$(grep -c '\[Identical_Branches\]' "$output")" -ne 1 ]; then
   echo "Identical_Branches finding lost with Non_Short_Circuit_Condition" \
     "enabled (FP-081): a positional call in the if condition has a null" \
     "designator child, whose Kind raised and abandoned the if statement's" \
     "other checks" >&2
   cat "$output" >&2
   exit 1
fi

# A named number is known to be its value, and a test of one is how code
# is selected for a configuration: neither Constant_Condition nor
# Unreachable_Branch reports it. A condition that is constant as written
# is still reported, once.
configuration_checks='Constant_Condition,Unreachable_Branch'
if "$analyzer" -checks="$configuration_checks" \
     tests/named_number_configuration_test.adb >"$output" 2>&1
then
   echo "expected named_number_configuration_test.adb to produce the" \
     "finding of its literal condition" >&2
   exit 1
fi

if [ "$(grep -c '\[Constant_Condition\]' "$output")" -ne 1 ] ||
   ! grep -F ':23:' "$output" | grep -F '[Constant_Condition]' >/dev/null
then
   echo "a test of a named number is reported as a constant condition," \
     "or the literal condition is not" >&2
   cat "$output" >&2
   exit 1
fi

if [ "$(grep -c '\[Unreachable_Branch\]' "$output")" -ne 1 ]; then
   echo "a branch that a named number leaves out is reported unreachable," \
     "or the one of the literal condition is not" >&2
   cat "$output" >&2
   exit 1
fi

#  FP-222: the with clause of a declaration serves its body too. It is not
#  reported when only the body uses the unit and has no clause of its own
#  for it, and is when the body has one. Both files are given: the body of
#  a declaration analyzed on its own is not looked for.
if ! "$analyzer" -q -checks="-*,Unused_With_Clause" \
     tests/unused_with_clause_body_use.ads \
     tests/unused_with_clause_body_use.adb
then
   echo "a with clause that only the body needs is reported" >&2
   exit 1
fi

for unit in own child
do
   if "$analyzer" -checks="-*,Unused_With_Clause" \
        "tests/unused_with_clause_body_$unit.ads" \
        "tests/unused_with_clause_body_$unit.adb" >"$output" 2>&1
   then
      echo "expected unused_with_clause_body_$unit.ads to produce a" \
        "finding" >&2
      exit 1
   fi

   if [ "$(grep -c '\[Unused_With_Clause\]' "$output")" -ne 1 ] ||
      ! grep -F "body_$unit.ads:" "$output" |
        grep -F '[Unused_With_Clause]' >/dev/null
   then
      echo "a with clause that the body does not need is not reported" \
        "once, on the declaration ($unit)" >&2
      cat "$output" >&2
      exit 1
   fi
done

#  FP-226: the with clause of a body serves its subunits too, at any depth.
#  It is reported when the subunit that uses the unit has its own, and not
#  when the subunit is not among the files given and so cannot be asked.
for unit in use nested
do
   if ! "$analyzer" -q -checks="-*,Unused_With_Clause" \
        tests/unused_with_clause_subunit_"$unit"*.adb
   then
      echo "a with clause that only a subunit needs is reported ($unit)" >&2
      exit 1
   fi
done

if "$analyzer" -checks="-*,Unused_With_Clause" \
     tests/unused_with_clause_subunit_own*.adb >"$output" 2>&1
then
   echo "a with clause that no subunit needs is not reported" >&2
   exit 1
fi
grep -F "subunit_own.adb:3:" "$output" |
  grep -F '[Unused_With_Clause]' >/dev/null

if ! "$analyzer" -q -checks="-*,Unused_With_Clause" \
     tests/unused_with_clause_subunit_use.adb
then
   echo "a with clause is reported though a subunit was not found" >&2
   exit 1
fi

echo "bug-finding regression tests passed"
