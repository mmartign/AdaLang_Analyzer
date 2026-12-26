#!/bin/sh
set -eu

analyzer=${ANALYZER:-./bin/adalang_analyzer}
clean=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-clean.XXXXXX")
loop=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-loop.XXXXXX")
unsupported=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-unsupported.XXXXXX")
call=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-call.XXXXXX")
many=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-many.XXXXXX")
initialization=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-init.XXXXXX")
initialization_defaults=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-init-defaults.XXXXXX")
initialization_rename=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-init-rename.XXXXXX")
initialization_pragma_unreferenced=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-init-pragma-unref.XXXXXX")
exception_model=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-exception.XXXXXX")
vc_clean=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-clean.XXXXXX")
vc_error=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-error.XXXXXX")
vc_unsupported=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-unsupported.XXXXXX")
vc_unavailable=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-unavailable.XXXXXX")
vc_guarded=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-guarded.XXXXXX")
vc_contracts=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-contracts.XXXXXX")
vc_division=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-division.XXXXXX")
vc_division_refuted=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-division-refuted.XXXXXX")
vc_division_zero_possible=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-division-zero.XXXXXX")
vc_call_inlined=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-call-inlined.XXXXXX")
vc_unsupported_provenance=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-provenance.XXXXXX")
vc_contract_loop_provenance=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-contract-loop-provenance.XXXXXX")
vc_runtime_solver=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-runtime-solver.XXXXXX")
vc_call_statement_body=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-call-stmt.XXXXXX")
vc_conversion=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-conversion.XXXXXX")
vc_conversion_modular=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-conversion-mod.XXXXXX")
vc_quantified=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-quantified.XXXXXX")
vc_quantified_outside=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-quantified-outside.XXXXXX")
vc_enum_assignment=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-enum-assignment.XXXXXX")
vc_enum_error=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-enum-error.XXXXXX")
vc_unsupported_sort=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-unsupported-sort.XXXXXX")
vc_derived_overflow_base=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-vc-derived-overflow-base.XXXXXX")
symbolic_assignment=$(mktemp "${TMPDIR:-/tmp}/adalang-symbolic-assignment.XXXXXX")
symbolic_branch=$(mktemp "${TMPDIR:-/tmp}/adalang-symbolic-branch.XXXXXX")
symbolic_join=$(mktemp "${TMPDIR:-/tmp}/adalang-symbolic-join.XXXXXX")
symbolic_call=$(mktemp "${TMPDIR:-/tmp}/adalang-symbolic-call.XXXXXX")
symbolic_prepost=$(mktemp "${TMPDIR:-/tmp}/adalang-symbolic-prepost.XXXXXX")
symbolic_loop=$(mktemp "${TMPDIR:-/tmp}/adalang-symbolic-loop.XXXXXX")
loop_vc_relational=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-vc-relational.XXXXXX")
loop_vc_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-vc-broken.XXXXXX")
loop_branch_clean=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-clean.XXXXXX")
loop_branch_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-broken.XXXXXX")
loop_branch_elsif_clean=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-elsif-clean.XXXXXX")
loop_branch_elsif_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-elsif-broken.XXXXXX")
loop_branch_nested_if=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-nested-if.XXXXXX")
loop_branch_elsif_nested_if=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-elsif-nested-if.XXXXXX")
loop_branch_sequential_clean=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-sequential-clean.XXXXXX")
loop_branch_sequential_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-sequential-broken.XXXXXX")
loop_branch_third_conditional=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-third-conditional.XXXXXX")
loop_branch_case_clean=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-case-clean.XXXXXX")
loop_branch_case_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-case-broken.XXXXXX")
loop_branch_case_multi_choice=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-case-multi-choice.XXXXXX")
loop_branch_case_no_others=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-case-no-others.XXXXXX")
loop_branch_case_nested_if=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-case-nested-if.XXXXXX")
loop_branch_ite_precision=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-ite-precision.XXXXXX")
loop_branch_ite_unsafe=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-ite-unsafe.XXXXXX")
loop_branch_ite_cond_unsupported=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-ite-cond-unsupported.XXXXXX")
loop_branch_ite_cond_unsupported_precision=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-ite-cond-unsupported-precision.XXXXXX")
loop_branch_ite_cond_unsupported_unsafe=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-branch-ite-cond-unsupported-unsafe.XXXXXX")
loop_invariant_independent_failure=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-invariant-independent-failure.XXXXXX")
loop_array_write=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-array-write.XXXXXX")
loop_record_write=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-record-write.XXXXXX")
loop_length_symbolic=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-length-symbolic.XXXXXX")
length_attribute_unsound=$(mktemp "${TMPDIR:-/tmp}/adalang-length-attribute-unsound.XXXXXX")
loop_variant_dynamic_bound=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-variant-dynamic-bound.XXXXXX")
loop_variant_increases=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-variant-increases.XXXXXX")
loop_variant_succ=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-variant-succ.XXXXXX")
loop_variant_wrong=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-variant-wrong.XXXXXX")
loop_variant_unsupported=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-variant-unsupported.XXXXXX")
loop_variant_leading_order=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-variant-leading-order.XXXXXX")
slice_index_conservative=$(mktemp "${TMPDIR:-/tmp}/adalang-slice-index-conservative.XXXXXX")
assert_false_guarded=$(mktemp "${TMPDIR:-/tmp}/adalang-assert-false-guarded.XXXXXX")
out_forwarding=$(mktemp "${TMPDIR:-/tmp}/adalang-out-forwarding.XXXXXX")
interprocedural_effects=$(mktemp "${TMPDIR:-/tmp}/adalang-interprocedural-effects.XXXXXX")
interprocedural_ordinary=$(mktemp "${TMPDIR:-/tmp}/adalang-interprocedural-ordinary.XXXXXX")
loop_stale_init=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-stale-init.XXXXXX")
loop_stale_range=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-stale-range.XXXXXX")
loop_stale_range_obligation=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-stale-range-ob.XXXXXX")
loop_stale_index=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-stale-index.XXXXXX")
loop_stale_division=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-stale-division.XXXXXX")
loop_stale_overflow=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-stale-overflow.XXXXXX")
loop_stale_assert=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-stale-assert.XXXXXX")
loop_stale_precondition=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-stale-precondition.XXXXXX")
global_aspect_clean=$(mktemp "${TMPDIR:-/tmp}/adalang-global-aspect-clean.XXXXXX")
deferred=$(mktemp "${TMPDIR:-/tmp}/adalang-deferred.XXXXXX")
termination=$(mktemp "${TMPDIR:-/tmp}/adalang-termination.XXXXXX")
flow_contracts=$(mktemp "${TMPDIR:-/tmp}/adalang-flow-contracts.XXXXXX")
expression_functions=$(mktemp "${TMPDIR:-/tmp}/adalang-expression-functions.XXXXXX")
function_terms=$(mktemp "${TMPDIR:-/tmp}/adalang-function-terms.XXXXXX")
call_frame=$(mktemp "${TMPDIR:-/tmp}/adalang-call-frame.XXXXXX")
fp110=$(mktemp "${TMPDIR:-/tmp}/adalang-fp110.XXXXXX")
call_postcondition=$(mktemp "${TMPDIR:-/tmp}/adalang-call-postcondition.XXXXXX")
fp112=$(mktemp "${TMPDIR:-/tmp}/adalang-fp112.XXXXXX")
fp113=$(mktemp "${TMPDIR:-/tmp}/adalang-fp113.XXXXXX")
quantified_invariant=$(mktemp "${TMPDIR:-/tmp}/adalang-quantified-invariant.XXXXXX")
named_values=$(mktemp "${TMPDIR:-/tmp}/adalang-named-values.XXXXXX")
forward_goto=$(mktemp "${TMPDIR:-/tmp}/adalang-forward-goto.XXXXXX")
named_loops=$(mktemp "${TMPDIR:-/tmp}/adalang-named-loops.XXXXXX")
type_size=$(mktemp "${TMPDIR:-/tmp}/adalang-type-size.XXXXXX")
provisional_error=$(mktemp "${TMPDIR:-/tmp}/adalang-provisional-error.XXXXXX")
fp115=$(mktemp "${TMPDIR:-/tmp}/adalang-fp115.XXXXXX")
fp116=$(mktemp "${TMPDIR:-/tmp}/adalang-fp116.XXXXXX")
length_conversion=$(mktemp "${TMPDIR:-/tmp}/adalang-length-conversion.XXXXXX")
length_limits=$(mktemp "${TMPDIR:-/tmp}/adalang-length-limits.XXXXXX")
length_check=$(mktemp "${TMPDIR:-/tmp}/adalang-length-check.XXXXXX")
length_check_state=$(mktemp "${TMPDIR:-/tmp}/adalang-length-check-state.XXXXXX")
standing_values=$(mktemp "${TMPDIR:-/tmp}/adalang-standing-values.XXXXXX")
fp117=$(mktemp "${TMPDIR:-/tmp}/adalang-fp117.XXXXXX")
fp118=$(mktemp "${TMPDIR:-/tmp}/adalang-fp118.XXXXXX")
call_actuals=$(mktemp "${TMPDIR:-/tmp}/adalang-call-actuals.XXXXXX")
array_bounds=$(mktemp "${TMPDIR:-/tmp}/adalang-array-bounds.XXXXXX")
expression_forms=$(mktemp "${TMPDIR:-/tmp}/adalang-expression-forms.XXXXXX")
object_parts=$(mktemp "${TMPDIR:-/tmp}/adalang-object-parts.XXXXXX")
fp119=$(mktemp "${TMPDIR:-/tmp}/adalang-fp119.XXXXXX")
fp120=$(mktemp "${TMPDIR:-/tmp}/adalang-fp120.XXXXXX")
record_actuals=$(mktemp "${TMPDIR:-/tmp}/adalang-record-actuals.XXXXXX")
condition_parts=$(mktemp "${TMPDIR:-/tmp}/adalang-condition-parts.XXXXXX")
predicates=$(mktemp "${TMPDIR:-/tmp}/adalang-predicates.XXXXXX")
fp121=$(mktemp "${TMPDIR:-/tmp}/adalang-fp121.XXXXXX")
access_values=$(mktemp "${TMPDIR:-/tmp}/adalang-access-values.XXXXXX")
fp122=$(mktemp "${TMPDIR:-/tmp}/adalang-fp122.XXXXXX")
generic_instances=$(mktemp "${TMPDIR:-/tmp}/adalang-generic-instances.XXXXXX")
quantified_values=$(mktemp "${TMPDIR:-/tmp}/adalang-quantified-values.XXXXXX")
fp124=$(mktemp "${TMPDIR:-/tmp}/adalang-fp124.XXXXXX")
fp125=$(mktemp "${TMPDIR:-/tmp}/adalang-fp125.XXXXXX")
part_frames=$(mktemp "${TMPDIR:-/tmp}/adalang-part-frames.XXXXXX")
unknown_effects=$(mktemp "${TMPDIR:-/tmp}/adalang-unknown-effects.XXXXXX")
flow_dependencies=$(mktemp "${TMPDIR:-/tmp}/adalang-flow-dependencies.XXXXXX")
predicate_checks=$(mktemp "${TMPDIR:-/tmp}/adalang-predicate-checks.XXXXXX")
old_values=$(mktemp "${TMPDIR:-/tmp}/adalang-old-values.XXXXXX")
unchecked_conversion=$(mktemp "${TMPDIR:-/tmp}/adalang-unchecked-conversion.XXXXXX")
fp129=$(mktemp "${TMPDIR:-/tmp}/adalang-fp129.XXXXXX")
loop_parameter=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-parameter.XXXXXX")
fp130=$(mktemp "${TMPDIR:-/tmp}/adalang-fp130.XXXXXX")
loop_summary=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-summary.XXXXXX")
loop_entry_widening=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-entry-widening.XXXXXX")
declared_bound_division=$(mktemp "${TMPDIR:-/tmp}/adalang-declared-bound-division.XXXXXX")
subtype_clamp=$(mktemp "${TMPDIR:-/tmp}/adalang-subtype-clamp.XXXXXX")
loop_standing_facts=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-standing-facts.XXXXXX")
element_writes=$(mktemp "${TMPDIR:-/tmp}/adalang-element-writes.XXXXXX")
static_constants=$(mktemp "${TMPDIR:-/tmp}/adalang-static-constants.XXXXXX")
static_constants_external=$(mktemp "${TMPDIR:-/tmp}/adalang-static-constants-external.XXXXXX")
instance_passes=$(mktemp "${TMPDIR:-/tmp}/adalang-instance-passes.XXXXXX")
dereferences=$(mktemp "${TMPDIR:-/tmp}/adalang-dereferences.XXXXXX")
dereferences_ada=$(mktemp "${TMPDIR:-/tmp}/adalang-dereferences-ada.XXXXXX")
translation_pieces=$(mktemp "${TMPDIR:-/tmp}/adalang-translation-pieces.XXXXXX")
fp131=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp131.XXXXXX")
outside_objects=$(mktemp "${TMPDIR:-/tmp}/adalang-outside-objects.XXXXXX")
parts_kept=$(mktemp "${TMPDIR:-/tmp}/adalang-parts-kept.XXXXXX")
fp135=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp135.XXXXXX")
fp137=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp137.XXXXXX")
operator_calls=$(mktemp "${TMPDIR:-/tmp}/adalang-operator-calls.XXXXXX")
renamed_contracts=$(mktemp "${TMPDIR:-/tmp}/adalang-renamed-contracts.XXXXXX")
element_ranges=$(mktemp "${TMPDIR:-/tmp}/adalang-element-ranges.XXXXXX")
body_invariants=$(mktemp "${TMPDIR:-/tmp}/adalang-body-invariants.XXXXXX")
array_contents=$(mktemp "${TMPDIR:-/tmp}/adalang-array-contents.XXXXXX")
array_stores=$(mktemp "${TMPDIR:-/tmp}/adalang-array-stores.XXXXXX")
fp138=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp138.XXXXXX")
fp139=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp139.XXXXXX")
fp141=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp141.XXXXXX")
array_loops=$(mktemp "${TMPDIR:-/tmp}/adalang-array-loops.XXXXXX")
array_records=$(mktemp "${TMPDIR:-/tmp}/adalang-array-records.XXXXXX")
array_values=$(mktemp "${TMPDIR:-/tmp}/adalang-array-values.XXXXXX")
loop_entry_records=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-entry-records.XXXXXX")
relaxed_initialization=$(mktemp "${TMPDIR:-/tmp}/adalang-relaxed-initialization.XXXXXX")
relaxed_elements=$(mktemp "${TMPDIR:-/tmp}/adalang-relaxed-elements.XXXXXX")
access_contexts=$(mktemp "${TMPDIR:-/tmp}/adalang-access-contexts.XXXXXX")
discriminants=$(mktemp "${TMPDIR:-/tmp}/adalang-discriminants.XXXXXX")
resource_leaks=$(mktemp "${TMPDIR:-/tmp}/adalang-resource-leaks.XXXXXX")
contract_checks=$(mktemp "${TMPDIR:-/tmp}/adalang-contract-checks.XXXXXX")
imported_generics=$(mktemp "${TMPDIR:-/tmp}/adalang-imported-generics.XXXXXX")
loop_frame=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-frame.XXXXXX")
loop_frame_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-frame-broken.XXXXXX")
contract_reach=$(mktemp "${TMPDIR:-/tmp}/adalang-contract-reach.XXXXXX")
contract_reach_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-contract-reach-broken.XXXXXX")
parameter_aliasing=$(mktemp "${TMPDIR:-/tmp}/adalang-parameter-aliasing.XXXXXX")
parameter_aliasing_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-parameter-aliasing-broken.XXXXXX")
loop_predicates=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-predicates.XXXXXX")
loop_predicates_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-loop-predicates-broken.XXXXXX")
composite_membership=$(mktemp "${TMPDIR:-/tmp}/adalang-composite-membership.XXXXXX")
composite_membership_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-composite-membership-broken.XXXXXX")
abstract_operator=$(mktemp "${TMPDIR:-/tmp}/adalang-abstract-operator.XXXXXX")
join_predicates=$(mktemp "${TMPDIR:-/tmp}/adalang-join-predicates.XXXXXX")
guaranteed_operands=$(mktemp "${TMPDIR:-/tmp}/adalang-guaranteed-operands.XXXXXX")
guaranteed_operands_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-guaranteed-operands-broken.XXXXXX")
join_predicates_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-join-predicates-broken.XXXXXX")
literal_bounds=$(mktemp "${TMPDIR:-/tmp}/adalang-literal-bounds.XXXXXX")
literal_bounds_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-literal-bounds-broken.XXXXXX")
state_constituents=$(mktemp "${TMPDIR:-/tmp}/adalang-state-constituents.XXXXXX")
own_state=$(mktemp "${TMPDIR:-/tmp}/adalang-own-state.XXXXXX")
fp147=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp147.XXXXXX")
fp145=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp145.XXXXXX")
fp150=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp150.XXXXXX")
target_name=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-target-name.XXXXXX")
renaming_reads=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-renaming-reads.XXXXXX")
fp164=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp164.XXXXXX")
fp168=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp168.XXXXXX")
fp165=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp165.XXXXXX")
fp168_unknown=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp168-unknown.XXXXXX")
fp176=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp176.XXXXXX")
fp178=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp178.XXXXXX")
fp199=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp199.XXXXXX")
fp199_stderr=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp199-stderr.XXXXXX")
fp200=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp200.XXXXXX")
fp200_stderr=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp200-stderr.XXXXXX")
fp207=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp207.XXXXXX")
fp216=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp216.XXXXXX")
fp227=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp227.XXXXXX")
fp227_stderr=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp227-stderr.XXXXXX")
term_limit=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-term.XXXXXX")
gnat_base_range=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-gnat-base-range.XXXXXX")
loop_walk=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-loop-walk.XXXXXX")
loop_walk_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-loop-walk-broken.XXXXXX")
case_choices=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-case-choices.XXXXXX")
case_choices_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-case-choices-broken.XXXXXX")
result_contracts=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-result-contracts.XXXXXX")
result_contracts_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-result-contracts-broken.XXXXXX")
deref_bounds=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-deref-bounds.XXXXXX")
deref_bounds_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-deref-bounds-broken.XXXXXX")
declared_bounds=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-declared-bounds.XXXXXX")
declared_bounds_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-declared-bounds-broken.XXXXXX")
result_bounds=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-result-bounds.XXXXXX")
result_bounds_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-result-bounds-broken.XXXXXX")
kept_state=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-kept-state.XXXXXX")
kept_state_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-kept-state-broken.XXXXXX")
formal_contracts=$(mktemp "${TMPDIR:-/tmp}/adalang-formal-contracts.XXXXXX")
formal_contracts_broken=$(mktemp "${TMPDIR:-/tmp}/adalang-formal-contracts-broken.XXXXXX")
termination_iteration=$(mktemp "${TMPDIR:-/tmp}/adalang-termination-iteration.XXXXXX")
global_aspect_guard=$(mktemp "${TMPDIR:-/tmp}/adalang-global-aspect-guard.XXXXXX")
aborted_fixpoint=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-aborted-fixpoint.XXXXXX")
fp086=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp086.XXXXXX")
fp087=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp087.XXXXXX")
fp088=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp088.XXXXXX")
fp089=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp089.XXXXXX")
membership=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-membership.XXXXXX")
own_range=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-own-range.XXXXXX")
fp090=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp090.XXXXXX")
fp091=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp091.XXXXXX")
fp092=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp092.XXXXXX")
fp093=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp093.XXXXXX")
fp094=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp094.XXXXXX")
converged=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-converged.XXXXXX")
completion=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-completion.XXXXXX")
spark_project=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-spark-project.XXXXXX")
spark_bare=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-spark-bare.XXXXXX")
fp097=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp097.XXXXXX")
fp098=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp098.XXXXXX")
fp099=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp099.XXXXXX")
fp100=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp100.XXXXXX")
fp143=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp143.XXXXXX")
symbolic_bounds=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-symbolic-bounds.XXXXXX")
symbolic_dimensions=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-symbolic-dimensions.XXXXXX")
fp101=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-fp101.XXXXXX")
initializer_bounds=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-initializer-bounds.XXXXXX")
pre_globals=$(mktemp "${TMPDIR:-/tmp}/adalang-verify-pre-globals.XXXXXX")
own_name_qualifier=$(mktemp "${TMPDIR:-/tmp}/adalang-own-name-qualifier.XXXXXX")
cross_project=$(mktemp "${TMPDIR:-/tmp}/adalang-cross-project.XXXXXX")
cross_project_stderr=$(mktemp "${TMPDIR:-/tmp}/adalang-cross-project-stderr.XXXXXX")
trap 'rm -f "$clean" "$loop" "$unsupported" "$call" "$many" "$initialization" "$initialization_defaults" "$initialization_rename" "$exception_model" "$vc_clean" "$vc_error" "$vc_unsupported" "$vc_unavailable" "$vc_guarded" "$vc_contracts" "$vc_division" "$vc_division_refuted" "$vc_division_zero_possible" "$vc_call_inlined" "$vc_unsupported_provenance" "$vc_contract_loop_provenance" "$vc_runtime_solver" "$vc_call_statement_body" "$vc_conversion" "$vc_conversion_modular" "$vc_quantified" "$vc_quantified_outside" "$vc_enum_assignment" "$vc_enum_error" "$vc_unsupported_sort" "$vc_derived_overflow_base" "$symbolic_assignment" "$symbolic_branch" "$symbolic_join" "$symbolic_call" "$symbolic_prepost" "$symbolic_loop" "$loop_vc_relational" "$loop_vc_broken" "$loop_branch_clean" "$loop_branch_broken" "$loop_branch_elsif_clean" "$loop_branch_elsif_broken" "$loop_branch_nested_if" "$loop_branch_elsif_nested_if" "$loop_branch_sequential_clean" "$loop_branch_sequential_broken" "$loop_branch_third_conditional" "$loop_branch_case_clean" "$loop_branch_case_broken" "$loop_branch_case_multi_choice" "$loop_branch_case_no_others" "$loop_branch_case_nested_if" "$loop_branch_ite_precision" "$loop_branch_ite_unsafe" "$loop_branch_ite_cond_unsupported" "$loop_branch_ite_cond_unsupported_precision" "$loop_branch_ite_cond_unsupported_unsafe" "$loop_invariant_independent_failure" "$loop_array_write" "$loop_record_write" "$loop_length_symbolic" "$length_attribute_unsound" "$loop_variant_dynamic_bound" "$loop_variant_increases" "$loop_variant_succ" "$loop_variant_wrong" "$loop_variant_unsupported" "$loop_variant_leading_order" "$slice_index_conservative" "$assert_false_guarded" "$out_forwarding" "$interprocedural_effects" "$interprocedural_ordinary" "$loop_stale_init" "$loop_stale_range" "$loop_stale_range_obligation" "$loop_stale_index" "$loop_stale_division" "$loop_stale_overflow" "$loop_stale_assert" "$loop_stale_precondition" "$global_aspect_clean" "$global_aspect_guard" "$initialization_pragma_unreferenced" "$own_name_qualifier" "$aborted_fixpoint" "$fp086" "$fp087" "$fp088" "$fp089" "$membership" "$own_range" "$fp090" "$fp091" "$fp092" "$fp093" "$fp094" "$converged" "$completion" "$spark_project" "$spark_bare" "$fp097" "$fp098" "$fp099" "$fp100" "$symbolic_bounds" "$symbolic_dimensions" "$fp101" "$initializer_bounds" "$pre_globals" "$deferred" "$termination" "$termination_iteration" "$flow_contracts" "$expression_functions" "$function_terms" "$call_frame" "$fp110" "$call_postcondition" "$fp112" "$fp113" "$quantified_invariant" "$named_values" "$forward_goto" "$named_loops" "$type_size" "$provisional_error" "$fp115" "$fp116" "$length_conversion" "$length_limits" "$length_check" "$length_check_state" "$standing_values" "$fp117" "$fp118" "$call_actuals" "$array_bounds" "$expression_forms" "$object_parts" "$fp119" "$fp120" "$record_actuals" "$condition_parts" "$predicates" "$fp121" "$access_values" "$fp122" "$generic_instances" "$quantified_values" "$fp124" "$fp125" "$part_frames" "$unknown_effects" "$flow_dependencies" "$unchecked_conversion" "$predicate_checks" "$old_values" "$fp129" "$loop_parameter" "$fp130" "$loop_summary" "$loop_entry_widening" "$declared_bound_division" "$subtype_clamp" "$loop_standing_facts" "$element_writes" "$static_constants" "$static_constants_external" "$instance_passes" "$dereferences" "$dereferences_ada" "$translation_pieces" "$fp131" "$outside_objects" "$formal_contracts" "$fp137" "$operator_calls" "$renamed_contracts" "$element_ranges" "$body_invariants" "$formal_contracts_broken" "$array_contents" "$fp138" "$fp139" "$array_stores" "$array_loops" "$array_records" "$array_values" "$loop_entry_records" "$relaxed_initialization" "$fp141" "$relaxed_elements" "$access_contexts" "$discriminants" "$resource_leaks" "$contract_checks" "$imported_generics" "$loop_frame" "$loop_frame_broken" "$fp143" "$contract_reach" "$contract_reach_broken" "$parameter_aliasing" "$parameter_aliasing_broken" "$loop_predicates" "$loop_predicates_broken" "$composite_membership" "$composite_membership_broken" "$abstract_operator" "$join_predicates" "$join_predicates_broken" "$guaranteed_operands" "$guaranteed_operands_broken" "$literal_bounds" "$literal_bounds_broken" "$state_constituents" "$own_state" "$fp147" "$fp145" "$fp150" "$target_name" "$renaming_reads" "$fp164" "$fp168" "$fp165" "$fp168_unknown" "$fp176" "$fp178" "$fp199" "$fp199_stderr" "$fp200" "$fp200_stderr" "$gnat_base_range" "$loop_walk" "$loop_walk_broken" "$case_choices" "$case_choices_broken" "$result_contracts" "$result_contracts_broken" "$deref_bounds" "$deref_bounds_broken" "$declared_bounds" "$declared_bounds_broken" "$result_bounds" "$result_bounds_broken" "$kept_state" "$kept_state_broken" "$fp207" "$fp216" "$fp227" "$fp227_stderr" "$term_limit"' EXIT HUP INT TERM

run_json()
{
   output=$1
   source=$2
   status=0
   "$analyzer" --verify -q --format=json --output="$output" "$source" ||
     status=$?
   if [ "$status" -gt 1 ]; then
      echo "verification run failed for $source with status $status" >&2
      exit "$status"
   fi
}

run_json "$clean" tests/verification_clean.adb
grep -F '"provedSafe":' "$clean" >/dev/null
grep -F '"status": "proved-safe"' "$clean" >/dev/null
grep -F '"status": "unreachable"' "$clean" >/dev/null
grep -F '"kind": "postcondition", "status": "proved-safe"' "$clean" >/dev/null

run_json "$loop" tests/verification_loop_clean.adb
grep -F '"kind": "assertion", "status": "proved-safe"' "$loop" >/dev/null
grep -F '"kind": "loop-invariant-initialization"' "$loop" >/dev/null
grep -F '"kind": "loop-invariant-preservation"' "$loop" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop" >/dev/null

run_json "$call" tests/verification_call_clean.adb
grep -F '"kind": "assertion", "status": "proved-safe"' "$call" >/dev/null

run_json "$out_forwarding" tests/verification_diff_modular_call.adb
if grep -F '"kind": "initialization-check", "status": "definite-error"' \
  "$out_forwarding" >/dev/null; then
   echo "out-to-out forwarding was classified as an uninitialized read" >&2
   exit 1
fi

run_json "$interprocedural_effects" \
  tests/interprocedural_effect_summaries.adb
grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$interprocedural_effects" | grep -F '"operation": "Denominator = 0"' \
  >/dev/null
grep -F '"kind": "initialization-check", "status": "proved-safe"' \
  "$interprocedural_effects" | grep -F '"operation": "Result"' >/dev/null
grep -F '"kind": "initialization-check", "status": "unproved"' \
  "$interprocedural_effects" | grep -F '"operation": "Maybe_Result"' \
  >/dev/null
grep -F '"kind": "initialization-check", "status": "definite-error"' \
  "$interprocedural_effects" | grep -F '"operation": "Shadow_Result"' \
  >/dev/null
grep -F '"kind": "assertion", "status": "unproved"' \
  "$interprocedural_effects" | grep -F '"operation": "Changed = 1"' \
  >/dev/null
if grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$interprocedural_effects" | grep -F '"operation": "Changed = 1"' \
  >/dev/null; then
   echo "transitive nonlocal write left stale state in verification" >&2
   exit 1
fi

ordinary_status=0
"$analyzer" -checks=Division_By_Zero \
  tests/interprocedural_effect_summaries.adb >"$interprocedural_ordinary" 2>&1 \
  || ordinary_status=$?
if [ "$ordinary_status" -ne 1 ] \
  || [ "$(grep -c '\[Division_By_Zero\]' "$interprocedural_ordinary")" -ne 1 ]
then
   echo "ordinary flow did not retain an unaffected fact across a known call" \
     >&2
   cat "$interprocedural_ordinary" >&2
   exit 1
fi
if grep -F '"line": 23, "column": 20, "operation": "Result"' \
  "$out_forwarding" >/dev/null; then
   echo "out-to-out forwarding emitted a read obligation for the destination" >&2
   exit 1
fi

run_json "$many" tests/verification_many_variables.adb
grep -F '"kind": "assertion", "status": "proved-safe"' "$many" >/dev/null

run_json "$initialization" tests/verification_initialization_error.adb
grep -F '"kind": "initialization-check", "status": "definite-error"' \
  "$initialization" >/dev/null

run_json "$initialization_defaults" \
  tests/verification_initialization_defaults_clean.adb
if grep -F '"kind": "initialization-check", "status": "definite-error"' \
  "$initialization_defaults" >/dev/null; then
   echo "default-initialized or renamed object was classified as definitely uninitialized" >&2
   exit 1
fi
grep -F '"kind": "initialization-check", "status": "proved-safe"' \
  "$initialization_defaults" | grep -F '"operation": "Copy"' >/dev/null
grep -F '"kind": "initialization-check", "status": "unproved"' \
  "$initialization_defaults" | grep -F '"operation": "Item"' >/dev/null
grep -F '"kind": "initialization-check", "status": "unproved"' \
  "$initialization_defaults" | grep -F '"operation": "Data"' >/dev/null
grep -F '"kind": "initialization-check", "status": "unproved"' \
  "$initialization_defaults" | grep -F '"operation": "Overlay"' >/dev/null

run_json "$initialization_rename" \
  tests/verification_initialization_rename_error.adb
grep -F '"kind": "initialization-check", "status": "definite-error"' \
  "$initialization_rename" >/dev/null

run_json "$initialization_pragma_unreferenced" \
  tests/verification_initialization_pragma_unreferenced_clean.adb
if grep -F '"kind": "initialization-check", "status": "definite-error"' \
  "$initialization_pragma_unreferenced" >/dev/null; then
   echo "pragma Unreferenced argument was classified as a definite read" >&2
   exit 1
fi

run_json "$exception_model" tests/verification_exception_model.adb
grep -F '"kind": "division-by-zero", "status": "unproved"' \
  "$exception_model" >/dev/null
if grep -F '"kind": "division-by-zero", "status": "proved-safe"' \
  "$exception_model" >/dev/null; then
   echo "exceptional call effects left a stale proved-safe fact" >&2
   exit 1
fi

run_json "$vc_clean" tests/verification_vc_clean.adb
grep -F '"kind": "assertion", "status": "proved-safe", "method": "external-prover"' \
  "$vc_clean" >/dev/null
grep -F 'CVC5 and Z3 agreement required' "$vc_clean" >/dev/null

run_json "$vc_error" tests/verification_vc_error.adb
grep -F '"kind": "assertion", "status": "definite-error", "method": "external-prover"' \
  "$vc_error" >/dev/null

run_json "$vc_unsupported" tests/verification_vc_unsupported.adb
grep -F '"kind": "assertion", "status": "unproved"' \
  "$vc_unsupported" >/dev/null

run_json "$vc_guarded" tests/verification_vc_guarded_refutation.adb
grep -F '"kind": "assertion", "status": "unproved"' "$vc_guarded" >/dev/null
if grep -F '"kind": "assertion", "status": "definite-error"' \
  "$vc_guarded" >/dev/null; then
   echo "partial arithmetic expression was reported as a definite assertion" >&2
   exit 1
fi

run_json "$vc_contracts" tests/verification_vc_contracts.adb
grep -F '"kind": "precondition", "status": "proved-safe", "method": "external-prover"' \
  "$vc_contracts" >/dev/null
grep -F '"kind": "postcondition", "status": "proved-safe", "method": "external-prover"' \
  "$vc_contracts" >/dev/null

run_json "$vc_division" tests/verification_vc_division.adb
grep -F '"operation": "X mod Y >= 0"' "$vc_division" |
  grep -F '"status": "proved-safe", "method": "external-prover"' >/dev/null
grep -F '"operation": "X mod Y < Y"' "$vc_division" |
  grep -F '"status": "proved-safe", "method": "external-prover"' >/dev/null
grep -F '"operation": "X rem Y >= 0"' "$vc_division" |
  grep -F '"status": "proved-safe", "method": "external-prover"' >/dev/null

run_json "$vc_division_refuted" tests/verification_vc_division_refuted.adb
grep -F '"kind": "assertion", "status": "definite-error", "method": "external-prover"' \
  "$vc_division_refuted" >/dev/null

#  FP-065: "pragma Assert (False)" under a conditional whose guard the
#  analysis cannot prove taken is not a *definite* failure -- it must be
#  unproved, never definite-error (a straight-line one still fires, see
#  verification_vc_error.adb above). Found on AdaCore SPARK testsuite unit
#  W316-007__string_multidim via benchmarks/spark_testsuite/.
run_json "$assert_false_guarded" tests/verification_assert_false_guarded.adb
grep -F '"kind": "assertion", "status": "unproved"' \
  "$assert_false_guarded" | grep -F '"operation": "False"' >/dev/null
if grep -F '"kind": "assertion", "status": "definite-error"' \
  "$assert_false_guarded" >/dev/null; then
   echo "a conditionally-guarded pragma Assert (False) whose guard could" \
     "not be evaluated was reported as a definite failure (FP-065)" >&2
   exit 1
fi

run_json "$vc_division_zero_possible" \
  tests/verification_vc_division_zero_possible.adb
grep -F '"kind": "assertion", "status": "unproved"' \
  "$vc_division_zero_possible" |
  grep -F '"reasonCode": "unsafe-divisor-semantics"' |
  grep -F '"blockingExpression": "X mod Y"' >/dev/null
if grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$vc_division_zero_possible" >/dev/null; then
   echo "a divisor range spanning zero was treated as provably nonzero" >&2
   exit 1
fi

run_json "$vc_call_inlined" tests/verification_vc_call_inlined.adb
grep -F '"kind": "assertion", "status": "proved-safe", "method": "external-prover"' \
  "$vc_call_inlined" >/dev/null
if [ "$(grep -F -c '"kind": "assertion", "status": "proved-safe", "method": "external-prover"' \
  "$vc_call_inlined")" -ne 2 ]; then
   echo "an inlined record formal did not preserve the actual object's identity" >&2
   exit 1
fi

run_json "$vc_unsupported_provenance" \
  tests/verification_vc_unsupported_provenance.adb
grep -F '"operation": "X ** 2 >= 0"' "$vc_unsupported_provenance" |
  grep -F '"reasonCode": "unsupported-operator"' |
  grep -F '"blockingExpression": "X ** 2"' |
  grep -F '"inlinePath": ""' >/dev/null
grep -F '"operation": "Square (X) >= 0"' "$vc_unsupported_provenance" |
  grep -F '"reasonCode": "unsupported-operator"' |
  grep -F '"blockingExpression": "Value ** 2"' |
  grep -F '"inlinePath": "Square"' >/dev/null
grep -F '"operation": "Outer (X) >= 0"' "$vc_unsupported_provenance" |
  grep -F '"reasonCode": "unsupported-operator"' |
  grep -F '"blockingExpression": "Value ** 2"' |
  grep -F '"inlinePath": "Outer -> Square"' >/dev/null

run_json "$vc_contract_loop_provenance" \
  tests/verification_vc_contract_loop_provenance.adb
for kind in precondition postcondition loop-invariant-initialization \
  loop-invariant-preservation
do
  grep -F "\"kind\": \"$kind\"" "$vc_contract_loop_provenance" |
    grep -F '"reasonCode": "unsupported-operator"' |
    grep -F '"blockingExpression": "' >/dev/null
done

run_json "$vc_runtime_solver" tests/verification_vc_runtime_solver.adb
grep -F '"kind": "range-check", "status": "proved-safe", "method": "external-prover"' \
  "$vc_runtime_solver" | grep -F '"operation": "X - Y"' >/dev/null
grep -F '"kind": "index-check", "status": "proved-safe", "method": "external-prover"' \
  "$vc_runtime_solver" | grep -F '"operation": "X - Y + 10"' >/dev/null
grep -F '"kind": "division-by-zero", "status": "proved-safe", "method": "external-prover"' \
  "$vc_runtime_solver" | grep -F '"operation": "(Y - X)"' >/dev/null
grep -F '"kind": "integer-overflow", "status": "proved-safe", "method": "external-prover"' \
  "$vc_runtime_solver" | grep -F '"operation": "X - Y"' >/dev/null
grep -F '"kind": "range-check", "status": "definite-error", "method": "external-prover"' \
  "$vc_runtime_solver" | grep -F '"operation": "Y - X"' >/dev/null
grep -F '"kind": "range-check", "status": "unproved"' "$vc_runtime_solver" |
  grep -F '"operation": "X ** 2"' |
  grep -F '"reasonCode": "unsupported-operator"' |
  grep -F '"blockingExpression": "X ** 2"' >/dev/null

run_json "$vc_call_statement_body" tests/verification_vc_call_statement_body.adb
grep -F '"kind": "assertion", "status": "unproved"' \
  "$vc_call_statement_body" |
  grep -F '"reasonCode": "callee-not-expression-function"' |
  grep -F '"blockingExpression": "Double (X)"' |
  grep -F '"inlinePath": "Double"' >/dev/null
if grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$vc_call_statement_body" >/dev/null; then
   echo "a statement-bodied function call was inlined like an expression function" >&2
   exit 1
fi

run_json "$vc_conversion" tests/verification_vc_conversion.adb
grep -F '"kind": "assertion", "status": "proved-safe", "method": "external-prover"' \
  "$vc_conversion" >/dev/null

run_json "$vc_conversion_modular" tests/verification_vc_conversion_modular.adb
grep -F '"kind": "assertion", "status": "unproved"' \
  "$vc_conversion_modular" |
  grep -F '"reasonCode": "unsupported-conversion"' |
  grep -F '"blockingExpression": "Byte (X)"' >/dev/null
grep -F '"kind": "range-check", "status": "unproved"' \
  "$vc_conversion_modular" |
  grep -F '"reasonCode": "unsupported-conversion"' |
  grep -F '"blockingExpression": "Byte (X)"' >/dev/null
if grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$vc_conversion_modular" >/dev/null; then
   echo "a modular type conversion was translated as an identity" >&2
   exit 1
fi

run_json "$vc_quantified" tests/verification_vc_quantified.adb
grep -F '"operation": "for all I in 1 .. 10 => I >= 1"' "$vc_quantified" |
  grep -F '"status": "proved-safe", "method": "external-prover"' >/dev/null
grep -F '"operation": "for some I in 1 .. 10 => I = 7"' "$vc_quantified" |
  grep -F '"status": "proved-safe", "method": "external-prover"' >/dev/null

#  A quantified expression used as a value, here an if condition, keeps
#  its subprogram inside the verified subset.
run_json "$vc_quantified_outside" \
  tests/verification_vc_quantified_outside_assertion.adb
if grep -F '"status": "unsupported"' "$vc_quantified_outside" >/dev/null
then
   echo "a quantified expression used as a value put its subprogram outside the verified subset" >&2
   exit 1
fi
grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$vc_quantified_outside" >/dev/null

run_json "$vc_enum_assignment" tests/verification_vc_enum_assignment.adb
for operation in \
  'Input = Admin' \
  'Current = Admin' \
  'Current in Guest | Admin' \
  'Truth /= True'
do
   grep -F "\"operation\": \"$operation\"" "$vc_enum_assignment" |
     grep -F '"status": "proved-safe", "method": "external-prover"' \
       >/dev/null
done

run_json "$vc_enum_error" tests/verification_vc_enum_assignment_error.adb
grep -F '"operation": "Truth = True"' "$vc_enum_error" |
  grep -F '"status": "definite-error", "method": "external-prover"' \
    >/dev/null

run_json "$vc_unsupported_sort" \
  tests/verification_vc_unsupported_scalar_sort.adb
grep -F '"operation": "Copy = Input"' "$vc_unsupported_sort" |
  grep -F '"status": "unproved"' |
  grep -F '"reasonCode": "sort-mismatch"' |
  grep -F '"blockingExpression": "Copy"' >/dev/null
if grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$vc_unsupported_sort" >/dev/null; then
   echo "an unsupported fixed-point scalar sort entered the SMT proof path" >&2
   exit 1
fi

#  RFLX_Types.Index/Length shape (coap_spark): a twice-derived type ("new
#  Length range 1 .. Length'Last", itself "new Natural") whose visible
#  first-subtype constraint is narrower than its true machine base range.
#  "X - 2" (X = Index'First = 1) is -1: outside Index's and Length's own
#  declared constraints, but comfortably inside the true base range every
#  derivation ultimately inherits from Integer. Only a single P_Base_Type
#  hop reaches Length's still-narrow constraint; the overflow check must
#  walk to the derivation root to avoid a false Definite_Error here.
run_json "$vc_derived_overflow_base" \
  tests/verification_vc_derived_overflow_base.adb
grep -F '"operation": "X - 2"' "$vc_derived_overflow_base" |
  grep -F '"kind": "integer-overflow", "status": "proved-safe"' >/dev/null
if grep -F '"status": "definite-error"' "$vc_derived_overflow_base" >/dev/null; then
   echo "a twice-derived type's narrow first-subtype constraint produced a false Definite_Error" >&2
   exit 1
fi

run_json "$symbolic_assignment" tests/verification_symbolic_assignment.adb
grep -F '"kind": "assertion", "status": "proved-safe", "method": "external-prover"' \
  "$symbolic_assignment" >/dev/null
grep -F '"kind": "precondition", "status": "proved-safe", "method": "external-prover"' \
  "$symbolic_assignment" >/dev/null

run_json "$symbolic_branch" tests/verification_symbolic_branch.adb
grep -F '"kind": "assertion", "status": "proved-safe", "method": "external-prover"' \
  "$symbolic_branch" >/dev/null

run_json "$symbolic_join" tests/verification_symbolic_join.adb
grep -F '"operation": "Y = X + 1"' "$symbolic_join" |
  grep -F '"status": "unproved"' >/dev/null
grep -F '"operation": "Z = X + 3"' "$symbolic_join" |
  grep -F '"status": "proved-safe", "method": "external-prover"' >/dev/null

run_json "$symbolic_call" tests/verification_symbolic_call.adb
grep -F '"kind": "assertion", "status": "unproved"' "$symbolic_call" >/dev/null
if grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$symbolic_call" >/dev/null; then
   echo "symbolic fact survived a call without a relational postcondition" >&2
   exit 1
fi

run_json "$symbolic_prepost" tests/verification_symbolic_prepost.adb
grep -F '"kind": "postcondition", "status": "proved-safe", "method": "external-prover"' \
  "$symbolic_prepost" >/dev/null

run_json "$symbolic_loop" tests/verification_symbolic_loop.adb
grep -F '"kind": "assertion", "status": "unproved"' "$symbolic_loop" >/dev/null
if grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$symbolic_loop" >/dev/null; then
   echo "symbolic loop facts bypassed the widening cutoff" >&2
   exit 1
fi

run_json "$loop_vc_relational" tests/verification_loop_vc_relational.adb
grep -F '"kind": "loop-invariant-initialization", "status": "proved-safe"' \
  "$loop_vc_relational" >/dev/null
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_vc_relational" >/dev/null
grep -F '"kind": "postcondition", "status": "proved-safe"' \
  "$loop_vc_relational" >/dev/null

run_json "$loop_vc_broken" tests/verification_loop_vc_broken.adb
grep -F '"kind": "loop-invariant-initialization", "status": "proved-safe"' \
  "$loop_vc_broken" >/dev/null
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_vc_broken" >/dev/null
grep -F '"kind": "postcondition", "status": "unproved"' \
  "$loop_vc_broken" >/dev/null
if grep -F '"kind": "postcondition", "status": "proved-safe"' \
  "$loop_vc_broken" >/dev/null; then
   echo "an unpreserved invariant escaped into the postcondition proof" >&2
   exit 1
fi

#  A loop body containing exactly one non-nested if/else, both arms
#  reconverging on the loop back edge, is a supported subset of loop
#  invariant preservation / variant progress (see the branch-merge design in
#  docs/src/supported-verification-subset.md). Extra is touched only inside the
#  branch and no obligation depends on it, so both arms' merged symbolic
#  state should still let the invariant/variant/postcondition discharge.
run_json "$loop_branch_clean" tests/verification_loop_branch_clean.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_clean" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_branch_clean" >/dev/null
grep -F '"kind": "postcondition", "status": "proved-safe"' \
  "$loop_branch_clean" >/dev/null

#  Same one-level if/else shape, but the invariant also constrains Extra,
#  and the two arms genuinely disagree on it (one increments, the other
#  decrements) -- a real defect, not just analyzer imprecision. The merged
#  symbolic state must stay conservative: preservation (and, as a knock-on
#  consequence of variant progress being gated on a discharged leading
#  invariant, the variant too) must never become proved-safe.
run_json "$loop_branch_broken" tests/verification_loop_branch_vc_broken.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_broken" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_broken" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_broken" >/dev/null; then
   echo "branches disagreeing on Extra escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  An elsif/else chain folds into the same fork-and-join machinery as a
#  single if/else: each Condition_Node in the chain is its own binary
#  Join_On_Condition, right-folded into nested ite terms exactly matching
#  Ada's own elsif desugaring (see
#  docs/src/supported-verification-subset.md).
#  Extra is untouched by the invariant, so every arm's merged symbolic
#  state still lets the invariant/variant/postcondition discharge.
run_json "$loop_branch_elsif_clean" \
  tests/verification_loop_branch_elsif_clean.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_elsif_clean" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_branch_elsif_clean" >/dev/null
grep -F '"kind": "postcondition", "status": "proved-safe"' \
  "$loop_branch_elsif_clean" >/dev/null

#  Same three-arm elsif shape, but the invariant also constrains Extra,
#  and the middle elsif arm genuinely disagrees with the other two -- a
#  real defect, not analyzer imprecision. The chained ite-join must stay
#  conservative: preservation (and, as a knock-on consequence of variant
#  progress being gated on a discharged leading invariant, the variant
#  too) must never become proved-safe.
run_json "$loop_branch_elsif_broken" \
  tests/verification_loop_branch_elsif_vc_broken.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_elsif_broken" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_elsif_broken" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_elsif_broken" >/dev/null; then
   echo "an elsif chain's disagreeing arms escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  A lexically distinct, genuinely nested if inside an else arm -- as
#  opposed to that arm's own elsif/else continuation of the same
#  If_Stmt -- draws on the same Branch_Budget an equivalent sequential
#  conditional would (flow_interp.adb's Advance), so it is no longer
#  rejected on syntax alone; here it must still end up Unproved, but
#  because the outer condition (Flag) tells the solver nothing about the
#  inner one (X = 0), so the two arms' genuinely disagreeing effect on
#  Extra is a real, unrelated defect the budget increase must not paper
#  over. Guards the AST-ancestry check (Continues_Same_If_Chain in
#  flow_interp.adb) that distinguishes a chain continuation from a
#  lexically distinct nested If_Stmt: the nested if's disagreeing arms
#  are crafted so a misclassification would show up as a false proof,
#  not silent imprecision.
run_json "$loop_branch_nested_if" \
  tests/verification_loop_branch_nested_if_unsupported.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_nested_if" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_nested_if" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_nested_if" >/dev/null; then
   echo "a genuinely nested if escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  Same shape, but the nested if lives inside an elsif arm's own body
#  rather than the trailing else -- exercises the true-arm side of the
#  fork, which now also carries forward the remaining Branch_Budget
#  (previously forced to 0 unconditionally). Unlike the sibling case
#  above, this one genuinely must prove: the elsif's own condition
#  (X = 1) already contradicts the nested if's condition (X = 2), so the
#  nested if's disagreeing arms are dead code on this path and the
#  invariant holds regardless -- the solver, not this test, establishes
#  that from the accumulated path facts. Renamed from
#  "..._unsupported" to "..._clean" once this stopped being an
#  unsupported shape.
run_json "$loop_branch_elsif_nested_if" \
  tests/verification_loop_branch_elsif_nested_if_clean.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_elsif_nested_if" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_branch_elsif_nested_if" >/dev/null

#  Two independent, sequential (not nested) if statements in the same
#  loop body -- the other shape Branch_Budget was added for. Both
#  agree on Extra regardless of Flag/X, so preservation must prove.
run_json "$loop_branch_sequential_clean" \
  tests/verification_loop_branch_sequential_clean.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_sequential_clean" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_branch_sequential_clean" >/dev/null

#  Same two-sequential-conditionals shape, but the second conditional's
#  arms genuinely disagree on Extra (X = 0 drives it negative) -- must
#  stay conservative rather than let the first (agreeing) conditional's
#  proof alone carry the whole preservation obligation.
run_json "$loop_branch_sequential_broken" \
  tests/verification_loop_branch_sequential_vc_broken.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_sequential_broken" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_sequential_broken" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_sequential_broken" >/dev/null; then
   echo "a disagreeing second sequential conditional escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  Three independent sequential conditionals exceed Max_Branch_Depth (2):
#  the third one's genuinely disagreeing arms (X = 1 drives Extra
#  sharply negative) must not be silently ignored once the budget is
#  exhausted -- this must stay Unproved by hitting the budget wall, not
#  by accident.
run_json "$loop_branch_third_conditional" \
  tests/verification_loop_branch_third_conditional_unsupported.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_third_conditional" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_third_conditional" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_third_conditional" >/dev/null; then
   echo "a third independent conditional escaped Max_Branch_Depth into a false loop-invariant proof" >&2
   exit 1
fi
#  The budget wall is a documented subset boundary, so both obligations
#  carry it as unsupported provenance naming the blocking conditional.
for kind in loop-invariant-preservation loop-variant; do
   if ! grep -F "\"kind\": \"$kind\", \"status\": \"unproved\"" \
       "$loop_branch_third_conditional" |
     grep -F '"reasonCode": "branch-budget-exceeded"' |
     grep -F '"blockingExpression": "X = 1"' >/dev/null
   then
      echo "$kind past Max_Branch_Depth lacks branch-budget-exceeded provenance" >&2
      exit 1
   fi
done

#  A case statement folds the same way an elsif chain does: every
#  alternative but a trailing, explicit others is walked and joined via
#  VC.Join_On_Range, right-folded so the trailing others is the fold's
#  base case (needing no selector, mirroring elsif's own bare trailing
#  else). Extra is untouched by the invariant, so every alternative's
#  merged symbolic state still lets the invariant/variant/postcondition
#  discharge.
run_json "$loop_branch_case_clean" \
  tests/verification_loop_branch_case_clean.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_case_clean" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_branch_case_clean" >/dev/null
grep -F '"kind": "postcondition", "status": "proved-safe"' \
  "$loop_branch_case_clean" >/dev/null

#  Same case shape, but one alternative genuinely disagrees with the
#  others on Extra -- a real defect. The range-ite join must stay
#  conservative: preservation (and, as a knock-on consequence of variant
#  progress being gated on a discharged leading invariant, the variant
#  too) must never become proved-safe.
run_json "$loop_branch_case_broken" \
  tests/verification_loop_branch_case_vc_broken.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_case_broken" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_case_broken" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_case_broken" >/dev/null; then
   echo "a case alternative's disagreeing effect escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  A multi-choice alternative ("when 0 | 2 =>") must be rejected outright,
#  never folded by widening its choices into one covering range -- that
#  would unsoundly admit selector values (1, here) that actually belong
#  to a different alternative. This guards the structural subset check
#  (every alternative but others must have exactly one choice) that
#  prevents Range_Union-style widening from ever being reached.
run_json "$loop_branch_case_multi_choice" \
  tests/verification_loop_branch_case_multi_choice_unsupported.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_case_multi_choice" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_case_multi_choice" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_case_multi_choice" >/dev/null; then
   echo "a multi-choice case alternative escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  A case statement with no others (even one that is, by inspection,
#  exhaustive over its subtype) must also be rejected outright -- the
#  supported subset requires an explicit trailing others as the fold's
#  base case, and does not itself attempt to prove static exhaustiveness.
run_json "$loop_branch_case_no_others" \
  tests/verification_loop_branch_case_no_others_unsupported.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_case_no_others" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_case_no_others" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_case_no_others" >/dev/null; then
   echo "a case statement with no others escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  A lexically nested if inside a case alternative's own body now draws
#  on the same remaining Branch_Budget an alternative's own body carries
#  forward (the case-statement counterpart of the elsif family's own
#  nested-if shape above), and here it genuinely must prove: the
#  alternative's own selector ("when 0 =>") already establishes Mode = 0,
#  contradicting the nested if's condition (Mode = 2), so its disagreeing
#  arms are dead code on this path. Renamed from "..._unsupported" to
#  "..._clean" once this stopped being an unsupported shape.
run_json "$loop_branch_case_nested_if" \
  tests/verification_loop_branch_case_nested_if_clean.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_case_nested_if" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_branch_case_nested_if" >/dev/null

#  A one-sided if (no else) that increments a counter only on the true
#  arm, with the invariant bound genuinely following from the loop guard,
#  is exactly the shape the precise ite-join (VC.Join_On_Condition) exists
#  for: the merged value keeps its relation to the loop guard through an
#  "(ite <cond> <true-term> <false-term>)" SMT term instead of collapsing
#  to a totally unconstrained fresh symbol.
run_json "$loop_branch_ite_precision" \
  tests/verification_loop_branch_ite_precision.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_ite_precision" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_branch_ite_precision" >/dev/null

#  Same one-sided-if shape, but the increment on the true arm is large
#  enough that the invariant bound is not actually guaranteed by the loop
#  guard -- a real defect. The precise ite-join must never paper over this:
#  it stays unproved, confirming the one-sided (Missing_Term) path of
#  Join_On_Condition doesn't trade soundness for precision.
run_json "$loop_branch_ite_unsafe" \
  tests/verification_loop_branch_ite_unsafe.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_ite_unsafe" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_ite_unsafe" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_ite_unsafe" >/dev/null; then
   echo "an unsafe one-sided branch increment escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  If the branch condition itself doesn't translate to an SMT term (here,
#  an array-indexed read), Join_On_Condition still builds an ite, but with
#  an anonymous placeholder boolean standing in for the real condition
#  (sound for any selector value, per Join_On_Condition's own reasoning)
#  instead of Cond_Term. This fixture's two arms genuinely disagree on a
#  value the invariant depends on (Extra can go negative on the false
#  arm), so it must stay unproved even though the ite path is taken --
#  confirming the placeholder never manufactures a false proof.
run_json "$loop_branch_ite_cond_unsupported" \
  tests/verification_loop_branch_ite_cond_unsupported.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_ite_cond_unsupported" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_branch_ite_cond_unsupported" >/dev/null

#  The placeholder selector is still precise, not just safe: a one-sided
#  branch whose condition doesn't translate (again an array-indexed read,
#  mirroring project_bias's own Chain_Generator.adb shape exactly) but
#  whose increment is genuinely bounded by the loop guard alone must now
#  reach proved-safe -- the whole point of not collapsing all the way to
#  a fresh, unconstrained symbol just because Condition itself is opaque.
run_json "$loop_branch_ite_cond_unsupported_precision" \
  tests/verification_loop_branch_ite_cond_unsupported_precision.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_ite_cond_unsupported_precision" >/dev/null

#  Adversarial counterpart: same one-sided, condition-unsupported shape,
#  but the increment (+2) is not actually guaranteed safe by the loop
#  guard (which only ever proves +1 safe). Must stay unproved -- the
#  placeholder selector's added precision must never paper over a real
#  defect in the one-sided Missing_Term path.
run_json "$loop_branch_ite_cond_unsupported_unsafe" \
  tests/verification_loop_branch_ite_cond_unsupported_unsafe.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_branch_ite_cond_unsupported_unsafe" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_branch_ite_cond_unsupported_unsafe" >/dev/null; then
   echo "an unsafe increment behind an untranslatable condition escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  Two leading invariants on the same loop, straight-line body (no branch
#  at all -- this is about Apply_Loop_Invariants/Prove_Header's own setup,
#  not the branch-merge machinery above): the first is plain and always
#  translatable; the second compares two slices, which the scalar VC
#  language does not express. VC.Assume bails to a totally empty state (VC.Havoc)
#  for the second, and adopting that unconditionally used to erase the
#  first invariant's already-accumulated assumption too, poisoning an
#  otherwise-trivially-provable obligation. The first invariant's own
#  initialization and preservation must both still reach proved-safe;
#  the second, unsupported one is expected to stay unproved for itself.
run_json "$loop_invariant_independent_failure" \
  tests/verification_loop_invariant_independent_failure.adb
grep -F '"kind": "loop-invariant-initialization", "status": "proved-safe"' \
  "$loop_invariant_independent_failure" >/dev/null
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_invariant_independent_failure" >/dev/null
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_invariant_independent_failure" >/dev/null

#  An array-element write inside a loop body must not block invariant
#  preservation / variant progress for obligations that don't depend on the
#  array's contents -- Symbol_For has no support for indexed reads, so
#  skipping the symbolic update for that one statement (while still letting
#  the abstract flow interpreter process it) leaves no stale binding behind.
run_json "$loop_array_write" tests/verification_loop_array_write_clean.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_array_write" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_array_write" >/dev/null
grep -F '"kind": "postcondition", "status": "proved-safe"' \
  "$loop_array_write" >/dev/null

#  A record-component write is different from an array-element write: unlike
#  an array element, VC_Prover *does* plant a symbolic root for Obj.Field
#  reads, so skipping its update would let a later reference to it resolve
#  to a stale pre-write value -- a real soundness trap. This must keep
#  conservatively bailing to unproved, never proved-safe.
run_json "$loop_record_write" \
  tests/verification_loop_record_write_unsupported.adb
grep -F '"kind": "loop-invariant-preservation", "status": "unproved"' \
  "$loop_record_write" >/dev/null
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_record_write" >/dev/null
if grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_record_write" >/dev/null; then
   echo "a record-component write escaped into a false loop-invariant proof" >&2
   exit 1
fi

#  An unconstrained array parameter's 'Length has no literal value to
#  substitute, but it's always >= 0 by the language itself -- represent it
#  as a fresh symbol lower-bounded at 0 rather than refusing the whole
#  obligation, the same way an ordinary unconstrained scalar formal becomes
#  a symbol elsewhere.
run_json "$loop_length_symbolic" \
  tests/verification_loop_length_symbolic_clean.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_length_symbolic" >/dev/null

#  The fresh 'Length symbol must carry only the bound the language actually
#  guarantees (>= 0), never an unwarranted tighter one -- an empty array is
#  legal, so 'Length >= 1 must stay unproved.
run_json "$length_attribute_unsound" \
  tests/verification_length_attribute_unsound.adb
grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$length_attribute_unsound" | grep -F "Chain'Length >= 0" >/dev/null
if grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$length_attribute_unsound" | grep -F "Chain'Length >= 1" >/dev/null; then
   echo "an unconstrained array's 'Length was given an unwarranted lower bound" >&2
   exit 1
fi

#  A loop-variant expression declared with a dynamic range constraint on an
#  otherwise statically-bounded named type (e.g. "Chain_Len : Natural range
#  0 .. Chain'Length", where Chain is an unconstrained array parameter)
#  must not be refused outright for lacking static bounds -- Ada scalar
#  subtyping only narrows, so the named type's own fully-unwound base
#  range is always a sound fallback envelope. This only asserts the bounds
#  gate is cleared (no "missing-static-bounds" reason code); the SMT
#  solver may still not discharge progress itself.
run_json "$loop_variant_dynamic_bound" \
  tests/verification_loop_variant_dynamic_bound.adb
if grep -F '"kind": "loop-variant"' "$loop_variant_dynamic_bound" |
  grep -F '"reasonCode": "missing-static-bounds"' >/dev/null
then
   echo "a dynamically-constrained loop-variant counter on a statically-bounded named type still refused static bounds" >&2
   exit 1
fi

run_json "$loop_variant_increases" \
  tests/verification_loop_variant_increases.adb
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_variant_increases" | grep -F '"operation": "I"' >/dev/null

#  verification_loop_variant_increases.adb with "I := I + 1" replaced by
#  "I := Integer'Succ (I)" (FP-061): a bare 'Succ-based loop counter used
#  to translate to a Definite_Error -- both sides of the before/after
#  progress comparison collapsed to the identical unconstrained SMT
#  placeholder (the unsupported 'Succ RHS Havoc'd every binding, see
#  quality/known_analysis_issues.tsv), so the goal became a tautological
#  contradiction that read as a *proven* variant violation instead of an
#  untranslated expression. This asserts the strongest possible outcome,
#  proved-safe, not merely "not a false positive".
run_json "$loop_variant_succ" \
  tests/verification_loop_variant_succ.adb
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_variant_succ" | grep -F '"operation": "I"' >/dev/null

run_json "$loop_variant_wrong" \
  tests/verification_loop_variant_wrong_direction.adb
grep -F '"kind": "loop-variant", "status": "definite-error", "method": "external-prover"' \
  "$loop_variant_wrong" | grep -F '"operation": "I"' >/dev/null

run_json "$loop_variant_unsupported" \
  tests/verification_loop_variant_unsupported.adb
grep -F '"kind": "loop-variant", "status": "unproved"' \
  "$loop_variant_unsupported" |
  grep -F '"operation": "I ** 2"' |
  grep -F '"reasonCode": "unsupported-operator"' |
  grep -F '"blockingExpression": "I ** 2"' >/dev/null

#  FP-064: indexing into an array slice -- Items (1 .. Last) (1) -- used to
#  be proved safe against the array *type*'s index subtype (Positive),
#  ignoring that the slice's own bounds are 1 .. Last and empty when
#  Last = 0. The scalar domain does not model slice bounds, so the
#  index-check obligation must stay conservative (unproved), never
#  proved-safe. Found on AdaCore SPARK testsuite unit
#  OB26-006__ctex_array_ret_func via benchmarks/spark_testsuite/.
run_json "$slice_index_conservative" \
  tests/verification_slice_index_conservative.adb
grep -F '"kind": "index-check", "status": "unproved"' \
  "$slice_index_conservative" | grep -F '"operation": "1"' >/dev/null
if grep -F '"kind": "index-check", "status": "proved-safe"' \
  "$slice_index_conservative" >/dev/null; then
   echo "an index into an array slice was proved safe against the array" \
     "type's index subtype instead of the slice bounds (FP-064)" >&2
   exit 1
fi

#  A Loop_Invariant is only ever discharged when every loop-body statement
#  before it is itself a leading loop-invariant/loop-variant pragma (see
#  Is_Leading_Loop_Proof_Pragma in flow_interp.adb). This fixture is
#  verification_loop_variant_increases.adb with its two pragmas swapped --
#  Loop_Variant first, Loop_Invariant second, the dominant real-world style
#  (e.g. every one of the EliAvila10/project_bias corpus's 26 loops; see
#  benchmarks/project_bias/). Ada/SPARK attaches no
#  meaning to that ordering, but a prior version of the leading-invariant
#  check only tolerated preceding loop-invariant pragmas, not a preceding
#  loop-variant, so this exact reordering used to leave the invariant
#  non-leading and its preservation permanently unproved -- which then
#  starved the loop-variant progress check of the discharged leading
#  invariant it depends on, even though the variant's own leading check
#  already tolerated either pragma order.
run_json "$loop_variant_leading_order" \
  tests/verification_vc_variant_leading_invariant_order.adb
grep -F '"kind": "loop-invariant-preservation", "status": "proved-safe"' \
  "$loop_variant_leading_order" >/dev/null
grep -F '"kind": "loop-variant", "status": "proved-safe", "method": "external-prover"' \
  "$loop_variant_leading_order" >/dev/null

vc_status=0
ADALANG_CVC5=/nonexistent/cvc5 ADALANG_Z3=/nonexistent/z3 \
  "$analyzer" --verify -q --format=json --output="$vc_unavailable" \
  tests/verification_vc_clean.adb || vc_status=$?
if [ "$vc_status" -gt 1 ]; then
   echo "solver-unavailable run failed with status $vc_status" >&2
   exit "$vc_status"
fi
grep -F '"kind": "assertion", "status": "unproved"' \
  "$vc_unavailable" >/dev/null
if grep -F '"method": "external-prover"' "$vc_unavailable" >/dev/null; then
   echo "unavailable solver produced an external proof result" >&2
   exit 1
fi

#  A goto back up to a label makes a cycle no loop header cuts.
run_json "$unsupported" tests/verification_unsupported.adb
grep -F '"status": "unsupported"' "$unsupported" >/dev/null
if grep -F '"status": "proved-safe"' "$unsupported" >/dev/null; then
   echo "incomplete CFG produced a proved-safe result" >&2
   exit 1
fi

run_json "$loop_stale_init" tests/verification_loop_stale_initialization.adb
grep -F '"kind": "initialization-check", "status": "unproved"' \
  "$loop_stale_init" >/dev/null
if grep -F '"kind": "initialization-check", "status": "definite-error"' \
  "$loop_stale_init" >/dev/null; then
   echo "a read after a dynamically-bounded for-loop write was stuck at" \
     "a Definite_Error recorded from the CFG fixed point's intermediate," \
     "pre-convergence state instead of Verify_Subprogram's final one" >&2
   exit 1
fi

range_status=0
"$analyzer" --verify tests/verification_loop_stale_range_check.adb \
  >"$loop_stale_range" 2>&1 || range_status=$?
if [ "$range_status" -ne 1 ] \
  || [ "$(grep -c '\[Known_Range_Check_Failure\]' "$loop_stale_range")" -ne 1 ]
then
   echo "a range-check violation downstream of a dynamically-bounded" \
     "for-loop was reported more than once, because Verify_Subprogram's" \
     "CFG fixed point revisited the same statement while converging and" \
     "Report_Rule_Violation has no per-run deduplication" >&2
   cat "$loop_stale_range" >&2
   exit 1
fi

run_json "$loop_stale_range_obligation" tests/verification_loop_stale_range.adb
grep -F '"kind": "range-check", "status": "unproved"' \
  "$loop_stale_range_obligation" | grep -F '"operation": "Val"' >/dev/null
if grep -F '"kind": "range-check", "status": "proved-safe"' \
  "$loop_stale_range_obligation" | grep -F '"operation": "Val"' >/dev/null; then
   echo "a range-check downstream of a dynamically-bounded for-loop was" \
     "stuck at a Proved_Safe recorded from the CFG fixed point's" \
     "intermediate, pre-convergence state instead of Verify_Subprogram's" \
     "final one" >&2
   exit 1
fi

run_json "$loop_stale_index" tests/verification_loop_stale_index.adb
grep -F '"kind": "index-check", "status": "unproved"' \
  "$loop_stale_index" | grep -F '"operation": "Idx"' >/dev/null
if grep -F '"kind": "index-check", "status": "proved-safe"' \
  "$loop_stale_index" | grep -F '"operation": "Idx"' >/dev/null; then
   echo "an index-check downstream of a dynamically-bounded for-loop was" \
     "stuck at a Proved_Safe recorded from the CFG fixed point's" \
     "intermediate, pre-convergence state instead of Verify_Subprogram's" \
     "final one" >&2
   exit 1
fi

run_json "$loop_stale_division" tests/verification_loop_stale_division.adb
grep -F '"kind": "division-by-zero", "status": "unproved"' \
  "$loop_stale_division" | grep -F '"operation": "Divisor"' >/dev/null
if grep -F '"kind": "division-by-zero", "status": "proved-safe"' \
  "$loop_stale_division" | grep -F '"operation": "Divisor"' >/dev/null; then
   echo "a division-by-zero check downstream of a dynamically-bounded" \
     "for-loop was stuck at a Proved_Safe recorded from the CFG fixed" \
     "point's intermediate, pre-convergence state instead of" \
     "Verify_Subprogram's final one" >&2
   exit 1
fi

run_json "$loop_stale_overflow" tests/verification_loop_stale_overflow.adb
grep -F '"kind": "integer-overflow", "status": "unproved"' \
  "$loop_stale_overflow" | grep -F '"operation": "X + 1"' >/dev/null
if grep -F '"kind": "integer-overflow", "status": "proved-safe"' \
  "$loop_stale_overflow" | grep -F '"operation": "X + 1"' >/dev/null; then
   echo "an overflow check downstream of a dynamically-bounded for-loop" \
     "was stuck at a Proved_Safe recorded from the CFG fixed point's" \
     "intermediate, pre-convergence state instead of Verify_Subprogram's" \
     "final one" >&2
   exit 1
fi

run_json "$loop_stale_assert" tests/verification_loop_stale_assert.adb
grep -F '"kind": "assertion", "status": "unproved"' \
  "$loop_stale_assert" | grep -F '"operation": "Val <= 2"' >/dev/null
if grep -F '"kind": "assertion", "status": "proved-safe"' \
  "$loop_stale_assert" | grep -F '"operation": "Val <= 2"' >/dev/null; then
   echo "a pragma Assert condition downstream of a dynamically-bounded" \
     "for-loop was stuck at a Proved_Safe recorded from" \
     "Interpret_Proof_Pragma's live, pre-convergence CFG visit instead of" \
     "Verify_Subprogram's final one" >&2
   exit 1
fi

run_json "$loop_stale_precondition" tests/verification_loop_stale_precondition.adb
grep -F '"kind": "precondition", "status": "unproved"' \
  "$loop_stale_precondition" | grep -F '"operation": "Helper (Val)"' >/dev/null
if grep -F '"kind": "precondition", "status": "proved-safe"' \
  "$loop_stale_precondition" >/dev/null; then
   echo "a call precondition downstream of a dynamically-bounded for-loop" \
     "was stuck at a Proved_Safe recorded from Check_Call_Precondition's" \
     "live, pre-convergence CFG visit instead of Verify_Subprogram's" \
     "final one" >&2
   exit 1
fi

run_json "$global_aspect_clean" \
  tests/verification_global_aspect_reference_clean.adb
if grep -F '"status": "definite-error"' "$global_aspect_clean" >/dev/null; then
   echo "a scalar named only in a nested subprogram declaration's Global" \
     "aspect (never executed at that textual position) was misread as a" \
     "read of the outer object before its real initializing assignment" \
     "later in the enclosing body" >&2
   exit 1
fi

run_json "$global_aspect_guard" \
  tests/verification_global_aspect_reference_guard.adb
grep -F '"kind": "initialization-check", "status": "definite-error"' \
  "$global_aspect_guard" | grep -F '"operation": "Y"' >/dev/null

#  FP-046: "Subp_Name.Param := ...;" inside "procedure Subp_Name (Param :
#  out ...)" -- Ada's general unit-name qualification (RM 8.3), typically
#  used to reach a formal that a same-named component of an enclosing
#  protected/task object would otherwise shadow for simple-name
#  visibility -- was misread by Flow_Interp's own initialization
#  tracking as a read of the (still-uninitialized) parameter rather than
#  a write to it. SPARK_Readiness.Same_Parameter already recognized this
#  shape for --recommended/Uninitialized_Output (FP-011); --verify's own,
#  separate tracking had never received the equivalent fix.
run_json "$own_name_qualifier" tests/verification_own_name_qualifier.adb
if grep -F '"kind": "initialization-check", "status": "definite-error"' \
  "$own_name_qualifier" >/dev/null; then
   echo "an out parameter written through its own subprogram's" \
     "name-qualified form was misread as an uninitialized read (FP-046)" \
     >&2
   cat "$own_name_qualifier" >&2
   exit 1
fi

#  FP-040: a call whose callee is declared in a separate, with'd GNAT
#  project can make Libadalang's own CallExpr.P_Kind raise Property_Error
#  ("undetermined CallExpr kind") when its precise overload resolution
#  fails across the project boundary. Finalize_Node's whole-body walk
#  called P_Kind a second time directly in an if-condition, outside any
#  begin/exception block, so the failure escaped Finalize_Node entirely
#  and aborted the whole file via Process_File's outer handler instead of
#  just this one obligation -- confirmed on a two-project fixture and on
#  cubesatlab/cubedos (benchmarks/cubedos/), where it undercounted
#  --verify's proof obligations on 21 of 49 files. -P is required here
#  (unlike every other fixture in this file) since the bug only manifests
#  across a real project boundary; a project-less bare-file run never
#  exercises it.
status=0
"$analyzer" -P tests/verification_cross_project/main.gpr --verify -q \
  --format=json --output="$cross_project" \
  tests/verification_cross_project/verification_cross_project_clean.adb \
  2>"$cross_project_stderr" || status=$?
if [ "$status" -gt 1 ]; then
   echo "verification run failed for" \
     "verification_cross_project_clean.adb with status $status" >&2
   exit "$status"
fi
if grep -F "Error processing" "$cross_project_stderr" >/dev/null; then
   echo "a call into a separate with'd project aborted the whole file's" \
     "--verify processing instead of just skipping the one affected" \
     "obligation (FP-040)" >&2
   cat "$cross_project_stderr" >&2
   exit 1
fi

#  FP-084: an exception inside the fixed-point run (here a Libadalang
#  property error on a parameter type declared in a spec that is not
#  available) used to finalize with the partial Reachable array, reporting
#  every node the worklist had not yet reached as Unreachable. An aborted
#  run must leave its obligations Unsupported, never Unreachable.
run_json "$aborted_fixpoint" tests/verification_fp084_missing_spec.adb
if grep -F '"status": "unreachable"' "$aborted_fixpoint" >/dev/null; then
   echo "an aborted fixed-point run reported Unreachable obligations (FP-084)" >&2
   exit 1
fi
if ! grep -F '"operation": "Z.F + 1"' "$aborted_fixpoint" |
  grep -F '"status": "unsupported"' >/dev/null
then
   echo "an aborted fixed-point run did not leave its obligation Unsupported (FP-084)" >&2
   exit 1
fi

#  An obligation of the given kind and operation must exist and must not be
#  Proved_Safe: the seeded defect makes it fail at run time, or leaves it
#  beyond what the analysis may claim.
must_not_prove()
{
   report=$1
   kind=$2
   operation=$3
   issue=$4
   found=$(grep -F "\"kind\": \"$kind\"" "$report" |
     grep -F "\"operation\": \"$operation\"" || true)
   if [ -z "$found" ]; then
      echo "$issue: no $kind obligation for '$operation'" >&2
      exit 1
   fi
   if printf '%s\n' "$found" | grep -F '"status": "proved-safe"' >/dev/null
   then
      echo "$issue: false-safe $kind for '$operation'" >&2
      exit 1
   fi
}

#  The positive sibling: the same obligation must still prove, by the named
#  method.
must_prove()
{
   report=$1
   kind=$2
   operation=$3
   method=$4
   issue=$5
   if ! grep -F "\"kind\": \"$kind\"" "$report" |
     grep -F "\"operation\": \"$operation\"" |
     grep -F '"status": "proved-safe"' |
     grep -F "\"method\": \"$method\"" >/dev/null
   then
      echo "$issue: $kind for '$operation' no longer proves by $method" >&2
      exit 1
   fi
}

#  FP-086: "X not in S" where S carries a predicate was translated as a
#  range test, so the solver proved a non-member outside S's range and a
#  division by a value that can be zero safe.
run_json "$fp086" tests/verification_fp086_predicate_membership.adb
for operation in '(Value - 1)' '(Value - 3)' '(Value - 5)' '(Value - 2)'; do
   must_not_prove "$fp086" division-by-zero "$operation" FP-086
done
must_prove "$fp086" division-by-zero '(Value - 11)' abstract-interpretation \
  FP-086
must_prove "$fp086" division-by-zero '(Value - 7)' external-prover FP-086

#  FP-087: a subtype or array bound that reads a variable was re-evaluated
#  with the variable's current value instead of its value at elaboration.
run_json "$fp087" tests/verification_fp087_stale_bound.adb
must_not_prove "$fp087" range-check 50 FP-087
must_not_prove "$fp087" index-check 60 FP-087
must_prove "$fp087" range-check 7 abstract-interpretation FP-087
must_prove "$fp087" index-check 8 abstract-interpretation FP-087

#  FP-088: an array whose bounds no declaration fixes was checked against
#  its index subtype, and a target range with one unknown bound was proved
#  from the other alone.
run_json "$fp088" tests/verification_fp088_unknown_array_bounds.adb
must_not_prove "$fp088" index-check Position FP-088
must_not_prove "$fp088" index-check 2 FP-088
must_not_prove "$fp088" index-check 3 FP-088
must_not_prove "$fp088" range-check Position FP-088
must_not_prove "$fp088" assertion "Text'First = 1" FP-088
must_prove "$fp088" index-check 4 abstract-interpretation FP-088
must_prove "$fp088" index-check 6 abstract-interpretation FP-088
for operation in 20 30; do
   if ! grep -F '"kind": "index-check"' "$fp088" |
     grep -F "\"operation\": \"$operation\"" |
     grep -F '"status": "definite-error"' >/dev/null
   then
      echo "an index outside an object's own static index constraint was" \
        "not reported as a definite error (FP-088)" >&2
      exit 1
   fi
done

#  FP-089: Standard's character types were bounded by the single
#  placeholder literal of Libadalang's own declaration, so any two
#  Character values were provably equal.
run_json "$fp089" tests/verification_fp089_character_positions.adb
must_not_prove "$fp089" assertion 'Left = Right' FP-089
must_not_prove "$fp089" assertion "Wide = Wide_Character'Val (65)" FP-089
must_prove "$fp089" assertion 'Tint in Red .. Blue' external-prover FP-089

#  Membership tests narrow the tested identifier's interval on both
#  outcomes, without ever narrowing past what the test establishes.
run_json "$membership" tests/verification_membership_narrowing.adb
for operation in Divisor Free '(Free - 11)' '(Free + 1)' '(Bounded - 2)' \
  '(Bounded - 6)' '(Bounded + 1)'
do
   must_prove "$membership" division-by-zero "$operation" \
     abstract-interpretation "membership narrowing"
done
for operation in '(Free - 5)' '(Free - 9)' '(Free - 20)' '(Free - 7)' \
  '(Bounded - 8)' '(Bounded - 1)' '(Bounded - 3)'
do
   must_not_prove "$membership" division-by-zero "$operation" \
     "membership narrowing"
done

#  The parameter of a loop over an array object's own range indexes that
#  object; nothing else about a loop makes an index safe.
run_json "$own_range" tests/verification_pp_index_own_range.adb
for operation in Own Spelled Backward Row Column; do
   must_prove "$own_range" index-check "$operation" static-evaluation \
     "own-range index"
done
for operation in Foreign Mixed 'Shifted + 1' Shadowed Swapped; do
   must_not_prove "$own_range" index-check "$operation" "own-range index"
done
#  Inside a loop over the second dimension that dimension is not empty, so
#  its own first index is within it.
must_prove "$own_range" index-check "Cells'First (2)" external-prover \
  "own-range index"

#  FP-090: a symbol minted at a merge point kept the bounds of the first
#  visit, so a variable changed on a later loop iteration was still
#  confined to its pre-loop value at the loop exit.
run_json "$fp090" tests/verification_fp090_loop_exit_roots.adb
for operation in Early Late '(Count - 3)'; do
   must_not_prove "$fp090" division-by-zero "$operation" FP-090
done
must_prove "$fp090" division-by-zero Kept abstract-interpretation FP-090

#  FP-091: modular "+", "-" and "*" were evaluated as mathematical
#  integers, on both the abstract path and the solver path, so a sum that
#  wraps to zero was a provably nonzero divisor.
run_json "$fp091" tests/verification_fp091_modular_wrap.adb
for operation in '(Top + 1)' '(Half * 2)' '(Any + 1)' 'Integer (Any + 2)'; do
   must_not_prove "$fp091" division-by-zero "$operation" FP-091
done
must_prove "$fp091" division-by-zero '(Low + 1)' abstract-interpretation \
  FP-091
must_prove "$fp091" division-by-zero 'Integer (Any * 2 + 1)' \
  external-prover FP-091

#  FP-092: facts were kept about objects that another name can change (a
#  renaming, an address overlay) or that can change with no name at all
#  (volatile, atomic).
run_json "$fp092" tests/verification_fp092_untracked_objects.adb
for operation in Renamed View Overlaid Device Shared; do
   must_not_prove "$fp092" division-by-zero "$operation" FP-092
done
must_prove "$fp092" division-by-zero Plain abstract-interpretation FP-092

#  FP-093: a function called inside an expression was assumed to change
#  nothing, so a fact about an object it writes survived the call.
run_json "$fp093" tests/verification_fp093_function_side_effects.adb
for operation in Level '(Level + 0)' '(Level - 0)' '(0 + Level)' \
  '(Level * 1)'
do
   must_not_prove "$fp093" division-by-zero "$operation" FP-093
done
must_prove "$fp093" division-by-zero Other abstract-interpretation FP-093

#  FP-094: Initialize and Finalize of a controlled object, and component
#  defaults that call a function, run where the source shows no call.
status=0
"$analyzer" --verify -q --format=json --output="$fp094" \
  tests/verification_fp094_implicit_code.ads \
  tests/verification_fp094_implicit_code.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "verification run failed for verification_fp094_implicit_code" \
     "with status $status" >&2
   exit "$status"
fi
for operation in '(Level + 0)' '(Level - 0)' '(0 + Level)'; do
   must_not_prove "$fp094" division-by-zero "$operation" FP-094
done
must_prove "$fp094" division-by-zero Level abstract-interpretation FP-094

#  Rule findings under --verify are reported from converged states only:
#  the fixed-point run first reaches the code after a loop, and a while
#  loop's own condition, with the values from before the loop, which made
#  a divisor look like a known zero and the condition look constant.
run_json "$converged" tests/verification_converged_rule_findings.adb
for finding in '"line": 17' '"line": 20'; do
   if grep -E '"ruleId": "(Division_By_Zero|Constant_Condition)"' \
     "$converged" | grep -F "$finding," >/dev/null
   then
      echo "a rule finding was reported from a state the fixed point had" \
        "not converged on ($finding)" >&2
      exit 1
   fi
done
grep -F '"ruleId": "Constant_Condition"' "$converged" |
  grep -F '"line": 24,' >/dev/null
grep -F '"ruleId": "Division_By_Zero"' "$converged" |
  grep -F '"line": 27,' >/dev/null

#  A call that resolves to a null procedure or an expression function
#  completing an earlier declaration is checked against the precondition on
#  that declaration; it used to get no precondition obligation at all.
status=0
"$analyzer" --verify -q --format=json --output="$completion" \
  tests/verification_null_completion_contracts.ads \
  tests/verification_null_completion_contracts.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "verification run failed for" \
     "verification_null_completion_contracts with status $status" >&2
   exit "$status"
fi
must_prove "$completion" precondition 'Needs_Positive (7)' \
  contract-transfer "completion contracts"
must_prove "$completion" precondition 'Needs_Ordered (1, 2)' \
  contract-transfer "completion contracts"
must_prove "$completion" precondition 'Half (4)' contract-transfer \
  "completion contracts"
must_not_prove "$completion" precondition 'Needs_Positive (N)' \
  "completion contracts"
for operation in 'Needs_Ordered (High => 1, Low => 2)' 'Half (1)'; do
   if ! grep -F '"kind": "precondition"' "$completion" |
     grep -F "\"operation\": \"$operation\"" |
     grep -F '"status": "definite-error"' >/dev/null
   then
      echo "a false precondition on a completed declaration was not" \
        "reported: $operation" >&2
      exit 1
   fi
done

#  A function in SPARK has no side effects. SPARK_Mode can come from a
#  pragma before the unit or from the project's configuration pragmas; a
#  unit that opts out, or the same sources read without the project, get
#  no such credit.
status=0
"$analyzer" -P tests/verification_spark_mode_sources/main.gpr --verify -q \
  --format=json --output="$spark_project" \
  tests/verification_spark_mode_sources/verification_spark_mode_sources.adb \
  || status=$?
if [ "$status" -gt 1 ]; then
   echo "verification run failed for verification_spark_mode_sources" \
     "with status $status" >&2
   exit "$status"
fi
must_prove "$spark_project" division-by-zero Unit_Level \
  abstract-interpretation "SPARK_Mode before the unit"
must_prove "$spark_project" division-by-zero Project_Level \
  abstract-interpretation "SPARK_Mode from configuration pragmas"
must_not_prove "$spark_project" division-by-zero Unmarked_Level \
  "SPARK_Mode (Off)"

status=0
"$analyzer" --verify -q --format=json --output="$spark_bare" \
  tests/verification_spark_mode_sources/by_project.ads \
  tests/verification_spark_mode_sources/by_unit.ads \
  tests/verification_spark_mode_sources/unmarked.ads \
  tests/verification_spark_mode_sources/verification_spark_mode_sources.adb \
  || status=$?
if [ "$status" -gt 1 ]; then
   echo "verification run failed for verification_spark_mode_sources" \
     "(no project) with status $status" >&2
   exit "$status"
fi
must_prove "$spark_bare" division-by-zero Unit_Level \
  abstract-interpretation "SPARK_Mode before the unit"
must_not_prove "$spark_bare" division-by-zero Project_Level \
  "no project, no configuration pragmas"

#  FP-097: an expanded name ("Pkg.Obj", "Subp.Local") was not recognized
#  as the object it denotes, so a write through it left the fact held
#  under the direct name in place.
run_json "$fp097" tests/verification_fp097_expanded_names.adb
must_not_prove "$fp097" division-by-zero Level FP-097
must_not_prove "$fp097" division-by-zero Local FP-097
must_prove "$fp097" division-by-zero State.Other abstract-interpretation \
  FP-097

#  FP-098: a symbol minted on a path the interval domain found infeasible
#  (the body of a loop over an empty range) kept its empty bounds after
#  the join, which made every later goal follow from a contradiction.
run_json "$fp098" tests/verification_fp098_infeasible_roots.adb
for operation in '(Kept - 1)' Divisor '(Divisor - 1)'; do
   must_not_prove "$fp098" division-by-zero "$operation" FP-098
done
must_prove "$fp098" division-by-zero '(Kept + 1)' abstract-interpretation \
  FP-098

#  FP-099: a function call in a condition writes its "out" actuals, so a
#  later read of one is not a read of an uninitialized object; it is not
#  proved either. A read of an object nothing writes is
#  still a definite error.
run_json "$fp099" tests/verification_fp099_function_out_actual.adb
for operation in Found Later; do
   must_not_prove "$fp099" initialization-check "$operation" FP-099
   if grep -F '"kind": "initialization-check"' "$fp099" |
     grep -F "\"operation\": \"$operation\"" |
     grep -F '"status": "definite-error"' >/dev/null
   then
      echo "FP-099: the actual of a function's writable parameter" \
        "('$operation') was reported as uninitialized" >&2
      exit 1
   fi
done
if ! grep -F '"kind": "initialization-check"' "$fp099" |
  grep -F '"operation": "Never"' |
  grep -F '"status": "definite-error"' >/dev/null
then
   echo "FP-099: a read of an object nothing writes is no longer a" \
     "definite error" >&2
   exit 1
fi

#  FP-100: an initial value whose computation always overflows never
#  reaches its range check, so the overflow is the only definite error
#  there. A value computed without overflow that is outside the subtype
#  still fails its range check.
run_json "$fp100" tests/verification_fp100_overflow_before_range.adb
grep -F '"kind": "integer-overflow"' "$fp100" |
  grep -F "\"operation\": \"Ident (Integer'Last) + 1\"" |
  grep -F '"status": "definite-error"' >/dev/null
if grep -F '"kind": "range-check"' "$fp100" |
  grep -F "\"operation\": \"Ident (Integer'Last) + 1\"" |
  grep -F '"status": "definite-error"' >/dev/null
then
   echo "FP-100: a range check behind an overflow that always occurs was" \
     "reported as a second definite error" >&2
   exit 1
fi
if ! grep -F '"kind": "range-check"' "$fp100" |
  grep -F '"operation": "Ident (5) + 20"' |
  grep -F '"status": "definite-error"' >/dev/null
then
   echo "FP-100: a value outside its subtype, computed without overflow," \
     "is no longer a definite range-check error" >&2
   exit 1
fi

#  FP-143: the same for the value an expression function returns, which
#  is in parentheses: the overflow alone is the definite error.
run_json "$fp143" tests/verification_fp143_overflow_before_result.ads
if ! grep -F '"kind": "integer-overflow"' "$fp143" |
  grep -F "\"operation\": \"Ident (Integer'Last) + 1\"" |
  grep -F '"status": "definite-error"' >/dev/null
then
   echo "FP-143: the overflow of a returned value that always overflows" \
     "is not a definite error" >&2
   exit 1
fi
if grep -F '"kind": "range-check"' "$fp143" |
  grep -F "\"operation\": \"(Ident (Integer'Last) + 1)\"" >/dev/null
then
   echo "FP-143: the range check of a returned value behind an overflow" \
     "that always occurs was raised" >&2
   exit 1
fi
if ! grep -F '"kind": "range-check"' "$fp143" |
  grep -F '"operation": "(Ident (-5) + 2)"' |
  grep -F '"status": "definite-error"' >/dev/null
then
   echo "FP-143: a returned value outside the result subtype, computed" \
     "without overflow, is no longer a definite range-check error" >&2
   exit 1
fi

#  An index into an object whose bounds no declaration fixes proves
#  against the object's own 'First and 'Last, and only against those.
run_json "$symbolic_bounds" tests/verification_pp_index_symbolic_bounds.adb
for operation in Given Probe "Data'First + 1" 'Step + 1'; do
   must_prove "$symbolic_bounds" index-check "$operation" external-prover \
     "symbolic array bounds"
done
for operation in 'Given + 1' 'Given + 0' 'Probe + 0' "Data'Last + 1" \
  'Step + 2'
do
   must_not_prove "$symbolic_bounds" index-check "$operation" \
     "symbolic array bounds"
done

#  Each dimension of such an object has bounds of its own: a fact about
#  the second dimension proves an index there, and nothing about the first.
run_json "$symbolic_dimensions" tests/verification_symbolic_bounds_dimensions.adb
for operation in Row Col Probe "Data'First (2) + 1" 'C + 1'; do
   must_prove "$symbolic_dimensions" index-check "$operation" \
     external-prover "symbolic array bounds, second dimension"
done
for operation in 'Col + 0' 'Row + 0' 'Probe + 0' "Data'Last (2) + 1" \
  "Data'First (1) + 1" 'C + 2' 'C + 1 - 0'
do
   must_not_prove "$symbolic_dimensions" index-check "$operation" \
     "symbolic array bounds, second dimension"
done

#  An object of an unconstrained array subtype has the bounds of its
#  initial value: a string literal's, or those of the object it copies. An
#  index outside them is a definite error; an object initialized from a
#  formal has bounds nothing fixes.
run_json "$initializer_bounds" tests/verification_initializer_bounds.adb
for operation in 4 3 6 15; do
   must_prove "$initializer_bounds" index-check "$operation" \
     abstract-interpretation "initializer bounds"
done
for operation in 5 '2 + 2' 2 1 '1 + 0'; do
   must_not_prove "$initializer_bounds" index-check "$operation" \
     "initializer bounds"
done

#  FP-101: the statements after an "if" whose branch has two statements
#  were visited before the branches were joined, and the second visit
#  joined its state with the first, which left related objects unrelated.
#  A branch that cannot be taken then looked live, and a division by an
#  always-zero divisor in it was a definite error. The same division where
#  it can run still is one.
run_json "$fp101" tests/verification_fp101_branch_then_related.adb
must_prove "$fp101" division-by-zero '(Y - X + 1)' external-prover FP-101
must_not_prove "$fp101" division-by-zero '(X - 1)' FP-101
if grep -F '"kind": "division-by-zero"' "$fp101" |
  grep -F '"operation": "(N - N)"' |
  grep -F '"status": "definite-error"' >/dev/null
then
   echo "FP-101: a division in a branch that cannot be taken was reported" \
     "as a definite error" >&2
   exit 1
fi
if ! grep -F '"kind": "division-by-zero"' "$fp101" |
  grep -F '"operation": "(N - N - 0)"' |
  grep -F '"status": "definite-error"' >/dev/null
then
   echo "FP-101: a division by an always-zero divisor on a live branch is" \
     "no longer a definite error" >&2
   exit 1
fi

#  A precondition is evaluated in the caller's state, so one that reads a
#  global is decided; on a recursive call the formals take the actuals'
#  values instead of keeping what the caller knows about its own.
status=0
"$analyzer" --verify -q --format=json --output="$pre_globals" \
  tests/verification_precondition_globals.ads \
  tests/verification_precondition_globals.adb || status=$?
if [ "$status" -gt 1 ]; then
   echo "verification run failed for verification_precondition_globals" \
     "with status $status" >&2
   exit "$status"
fi
must_prove "$pre_globals" precondition 'Needs_Above (4)' contract-transfer \
  "precondition over a global"
must_not_prove "$pre_globals" precondition 'Needs_Above (5)' \
  "precondition over a global"
must_not_prove "$pre_globals" precondition 'Needs_Above (3)' \
  "precondition over a global"
must_not_prove "$pre_globals" precondition 'Count_Down (X - X)' \
  "recursive precondition"

# FP-108: a nested expression function is evaluated where it is called, not
# where it is declared. Divisor is zero at the declarations and two at the
# calls, so the division and the indexing are neither certain failures nor
# proved.
run_json "$deferred" tests/verification_deferred_evaluation.adb
if grep -F '"status": "definite-error"' "$deferred" >/dev/null; then
   echo "a nested expression function was checked in the state at its" \
     "declaration instead of the unknown one at its calls" >&2
   exit 1
fi
must_not_prove "$deferred" division-by-zero 'Divisor' \
  "division in a nested expression function"
must_not_prove "$deferred" index-check 'Divisor' \
  "indexing in a nested expression function"

# Termination: a function, and a procedure with Always_Terminates, is shown
# to return when its loops are bounded, it is not recursive and what it
# calls returns. The subprograms that are not are in the mutation manifest.
run_json "$termination" tests/verification_termination.adb
for subprogram in Leaf Counted Through_Calls Settle; do
   must_prove "$termination" termination "$subprogram" flow-analysis \
     "termination of a subprogram that returns"
done
run_json "$termination_iteration" tests/verification_termination_iteration.adb
for subprogram in Largest All_Small; do
   must_prove "$termination_iteration" termination "$subprogram" \
     flow-analysis "termination of an iteration over an array"
done

# Global aspects: each one below covers what its subprogram reads and
# writes, directly, through the aspects of what it calls, or through the
# body of a callee that has none. The ones that do not are in the mutation
# manifest.
run_json "$flow_contracts" tests/verification_flow_contracts.adb
for subprogram in Copy Bump Checked Scaled Through By_Body Nothing; do
   must_prove "$flow_contracts" data-dependencies "Global of $subprogram" \
     flow-analysis "a Global aspect that holds"
done
must_prove "$flow_contracts" initialization-check Result flow-analysis \
  "an Output global assigned on every path"

# An expression function is verified from its own entry state: the subtypes
# of its parameters and its precondition. A call inside a precondition is
# checked on entry, under the guard that stands before it; one inside a
# postcondition at the exit. The unprotected variants are in the mutation
# manifest.
run_json "$expression_functions" tests/verification_expression_functions.adb
must_prove "$expression_functions" division-by-zero Divisor \
  abstract-interpretation "division under an expression function's precondition"
must_prove "$expression_functions" index-check Position \
  abstract-interpretation "indexing under an expression function's precondition"
must_prove "$expression_functions" range-check Bounded \
  abstract-interpretation "actual parameter under an expression function's precondition"
must_prove "$expression_functions" precondition 'Needs (Value)' \
  contract-transfer "guarded call in a precondition"
must_prove "$expression_functions" precondition 'Ratio (Value, 2)' \
  contract-transfer "call in a postcondition"

# A call to a function of its arguments is a term. What the caller's
# precondition says of an object is what the callee's asks of it, the
# arguments given by name or by position; inside a precondition, the
# operand before a call is the call's own precondition. The cases where the
# object has changed, or the function is not one of its arguments, are in
# the mutation manifest.
run_json_pair()
{
   output=$1
   unit=$2
   status=0
   "$analyzer" --verify -q --format=json --output="$output" \
     "$unit.ads" "$unit.adb" || status=$?
   if [ "$status" -gt 1 ]; then
      echo "verification run failed for $unit with status $status" >&2
      exit "$status"
   fi
}

run_json_pair "$function_terms" tests/verification_function_terms
for operation in 'Step (Whole)' 'Fill (Both, Need)' \
  'Fill (Need => Need, Ctx => Named)' 'Step (Kept)' 'Left (Kept)' \
  'Step (Again)' 'Trust (Passed)'
do
   must_prove "$function_terms" precondition "$operation" external-prover \
     "a function of its arguments as a term"
done
# Ready is an expression function whose body, read through the private
# type, names the component Used alone: an element of Data that is written
# leaves it as it was.
for operation in 'Step (Written)' 'Step (Joined)'; do
   must_prove "$function_terms" precondition "$operation" external-prover \
     "a component another part of the record's writing leaves alone"
done
for operation in 'Step (Ctx => Again)' 'Step (Other)' 'Fill (Sized, More)' \
  'Trust (Marked)' 'Step (Changed)' 'Step (Replaced)' 'Step (Repeated)' \
  'Trust (Merged)' 'Left (Loose)' 'Fire (Aimed)'
do
   must_not_prove "$function_terms" precondition "$operation" \
     "a function term about another value"
done

# A procedure call with known effects leaves what is known of the caller's
# own scalars that it does not name, in straight-line code and in a loop
# whose invariant relates them.
run_json_pair "$call_frame" tests/verification_call_frame
must_prove "$call_frame" assertion 'Offset + Remaining = Length' \
  external-prover "a relation between locals after a call"
must_prove "$call_frame" assertion 'Remaining = Length - Offset' \
  external-prover "a relation between locals after two calls"
must_prove "$call_frame" loop-invariant-preservation \
  'Offset + Remaining = Length' external-prover \
  "a loop invariant over locals with calls in the body"

# FP-110: the symbols of two objects declared at the same line and column
# of two files had one name, and what the precondition says of one
# parameter was taken for the other.
run_json_pair "$fp110" tests/verification_fp110_same_position
must_not_prove "$fp110" assertion 'Other > 5' FP-110
must_prove "$fp110" assertion 'Checked > 5' abstract-interpretation FP-110

# The postcondition of a callee is assumed after the call, of the object
# the call wrote and of the scalars it cannot have changed: a chain of
# calls is proved link by link, after a callee of which nothing else is
# known too, and a loop invariant is preserved by the call that
# re-establishes it. The cases where the fact is about something else are
# in the mutation manifest.
run_json_pair "$call_postcondition" tests/verification_call_postcondition
for operation in 'Step (First)' 'Step (Ctx => First)' \
  'Reserve (Sized, Count)' 'Fill (Sized, Count)' 'Step (Loaded)' \
  'Step (Turning)'
do
   must_prove "$call_postcondition" precondition "$operation" \
     external-prover "a callee's postcondition after the call"
done
must_prove "$call_postcondition" loop-invariant-preservation \
  'Ready (Turning)' external-prover \
  "a loop invariant re-established by a callee's postcondition"

# FP-112: the checks inside the prefix of 'Old and of 'Loop_Entry were
# decided in the state of the place where the attribute is written. The
# prefix of 'Old is evaluated on entry, where the precondition is all that
# holds, and that of 'Loop_Entry when the loop is entered.
run_json_pair "$fp112" tests/verification_fp112_earlier_prefix
must_not_prove "$fp112" division-by-zero Divisor FP-112
must_not_prove "$fp112" integer-overflow 'Addend + 1' FP-112
must_not_prove "$fp112" range-check Converted FP-112
must_not_prove "$fp112" precondition 'Positive_Only (Passed)' FP-112
must_not_prove "$fp112" initialization-check Late FP-112
must_not_prove "$fp112" division-by-zero Zeroed FP-112
must_not_prove "$fp112" division-by-zero Inner FP-112
must_prove "$fp112" precondition 'Positive_Only (Required)' \
  contract-transfer FP-112
must_prove "$fp112" division-by-zero Nonzero abstract-interpretation FP-112
must_prove "$fp112" division-by-zero Steady abstract-interpretation FP-112
must_prove "$fp112" initialization-check Kept flow-analysis FP-112
# An 'Old prefix is decided on entry, where nothing makes its checks fail.
for operation in Divisor 'Addend + 1' Converted 'Positive_Only (Passed)'; do
   if grep -F "\"operation\": \"$operation\"" "$fp112" |
     grep -F '"status": "definite-error"' >/dev/null
   then
      echo "FP-112: a check inside an 'Old prefix is a definite error in the" \
        "state of the exit" >&2
      exit 1
   fi
done
# A 'Loop_Entry prefix is decided where its loop is entered: Late has no
# value there, and Zeroed and Inner are zero, whenever the loop is entered.
for operation in Late Zeroed Inner; do
   if ! grep -F "\"operation\": \"$operation\"" "$fp112" |
     grep -F '"status": "definite-error"' >/dev/null
   then
      echo "FP-112: the check of $operation in a 'Loop_Entry prefix is no" \
        "longer a definite error where the loop is entered" >&2
      exit 1
   fi
done

# FP-113: a subtype bound written with the arithmetic of a modular type
# was computed without wrapping: 200 + 100 of a "mod 256" type is 44, and
# was taken for 300.
run_json_pair "$fp113" tests/verification_fp113_modular_bound
for operation in Summed Negated Doubled Chained; do
   must_not_prove "$fp113" range-check "$operation" FP-113
done
must_not_prove "$fp113" index-check Position FP-113
must_prove "$fp113" range-check Fitting abstract-interpretation FP-113
must_prove "$fp113" range-check Small abstract-interpretation FP-113
must_prove "$fp113" index-check Inside abstract-interpretation FP-113
#  A named number written with that arithmetic: Libadalang gives every
#  operator of a number declaration as universal_integer.
must_not_prove "$fp113" range-check Numbered FP-113
must_not_prove "$fp113" range-check Passed FP-113
must_prove "$fp113" range-check Tiny abstract-interpretation FP-113
if grep -F '"status": "definite-error"' "$fp113" >/dev/null; then
   echo "FP-113: a value within a wrapped bound is a definite error" >&2
   exit 1
fi

# A quantified expression in a Loop_Invariant or in an Assert_And_Cut put
# the whole subprogram outside the verification subset: the pragma names
# were compared in a spelling they are never given in.
run_json_pair "$quantified_invariant" tests/verification_quantified_invariant
if grep -F '"status": "unsupported"' "$quantified_invariant" >/dev/null; then
   echo "a quantified loop invariant puts its subprogram outside the" \
     "verification subset" >&2
   exit 1
fi
for kind in loop-invariant-initialization loop-invariant-preservation; do
   must_prove "$quantified_invariant" "$kind" \
     'for all I in 1 .. 10 => I < Steady' external-prover \
     "a quantified loop invariant"
done
must_prove "$quantified_invariant" division-by-zero Steady \
  abstract-interpretation "a quantified loop invariant"
must_not_prove "$quantified_invariant" loop-invariant-preservation \
  'for all J in 1 .. 10 => J < Falling' "a quantified loop invariant"
must_not_prove "$quantified_invariant" loop-invariant-preservation \
  'for all K in 1 .. Growing => K <= 10' "a quantified loop invariant"
must_not_prove "$quantified_invariant" loop-invariant-initialization \
  'for all L in 1 .. 10 => Low > L' "a quantified loop invariant"
must_not_prove "$quantified_invariant" division-by-zero Low \
  "a quantified loop invariant"
must_not_prove "$quantified_invariant" division-by-zero '(M - 5)' \
  "a quantified loop invariant"
must_not_prove "$quantified_invariant" assertion \
  'for all N in 1 .. 10 => Short > N' "a quantified Assert_And_Cut"
must_not_prove "$quantified_invariant" division-by-zero Short \
  "a quantified Assert_And_Cut"

# A name written with its package in front of it is the entity it names,
# an enumeration literal or a named number as much as an object, and a
# named number is its value: what is said of "Pkg.Literal" is said of the
# literal, and "Value < Limit" bounds Value.
run_json_pair "$named_values" tests/verification_named_values
must_prove "$named_values" precondition \
  'Size (Ctx, Verification_Named_Values.F_B)' external-prover \
  "an expanded name of a literal"
must_prove "$named_values" assertion \
  'Copy = Verification_Named_Values.F_B' external-prover \
  "an expanded name of a literal"
must_prove "$named_values" assertion \
  'Copy /= Verification_Named_Values.F_C' external-prover \
  "an expanded name of a literal"
must_prove "$named_values" assertion 'Value < Limit' \
  abstract-interpretation "the value of a named number"
must_prove "$named_values" assertion 'Small < 3' external-prover \
  "the value of a named number"
must_prove "$named_values" division-by-zero \
  '(Verification_Named_Values.Limit - Value)' abstract-interpretation \
  "the value of a named number"
must_not_prove "$named_values" precondition \
  'Size (Ctx, Verification_Named_Values.F_C)' \
  "an expanded name of another literal"
must_not_prove "$named_values" assertion \
  'Copy = Verification_Named_Values.F_A' \
  "an expanded name of another literal"
for operation in 'Above < Limit - 1' 'Middle < 2' 'Octet <= Wrapped' \
  'Integer (Ratio) = 2'
do
   must_not_prove "$named_values" assertion "$operation" \
     "the value of a named number"
done
must_not_prove "$named_values" division-by-zero '(Exact - Limit + 1)' \
  "the value of a named number"

# A goto to a label further down is one more way into that label, and no
# longer puts the subprogram outside the verification subset. What holds at
# the label is what holds on every way in; what follows the goto is reached
# only another way.
run_json_pair "$forward_goto" tests/verification_forward_goto
if grep -F '"status": "unsupported"' "$forward_goto" >/dev/null; then
   echo "a goto to a label further down puts its subprogram outside the" \
     "verification subset" >&2
   exit 1
fi
must_prove "$forward_goto" division-by-zero Either abstract-interpretation \
  "a goto to a label further down"
must_prove "$forward_goto" division-by-zero Five abstract-interpretation \
  "a goto to a label further down"
must_prove "$forward_goto" postcondition 'Same = 2' abstract-interpretation \
  "a goto to a label further down"
grep -F '"kind": "range-check"' "$forward_goto" |
  grep -F '"operation": "0"' |
  grep -F '"status": "unreachable"' >/dev/null
for operation in Skipped Last Value Guarded; do
   must_not_prove "$forward_goto" division-by-zero "$operation" \
     "a goto to a label further down"
done
must_not_prove "$forward_goto" initialization-check Unset_Result \
  "a goto to a label further down"
must_not_prove "$forward_goto" postcondition 'Differs = 2' \
  "a goto to a label further down"
must_not_prove "$forward_goto" loop-invariant-preservation 'Kept >= 0' \
  "a goto to a label further down"

# A loop or a block with a name, and an exit that names the loop it leaves,
# no longer put the subprogram outside the verification subset. An exit
# that names an outer loop goes past what the outer loop's body does after
# the inner loop.
run_json_pair "$named_loops" tests/verification_named_loops
if grep -F '"status": "unsupported"' "$named_loops" >/dev/null; then
   echo "a named loop or block puts its subprogram outside the" \
     "verification subset" >&2
   exit 1
fi
must_prove "$named_loops" division-by-zero Passed abstract-interpretation \
  "an exit that names a loop"
must_not_prove "$named_loops" division-by-zero Skipped \
  "an exit that names a loop"
must_not_prove "$named_loops" initialization-check Unset_Result \
  "an exit that names a loop"
must_not_prove "$named_loops" postcondition 'Differs = 2' \
  "an exit that names a loop"

# T'Size of a static discrete subtype is a number: the Size its first
# subtype is given, or the bits its values take (RM 13.3(55)). The values
# asked for are those GNAT gives.
run_json_pair "$type_size" tests/verification_type_size
for size in "Byte'Size = 8" "Verification_Type_Size.Byte'Size = 8" \
  "Wide'Size = 64" "Decimal'Size = 4" "Percent'Size = 7" "Signed'Size = 4" \
  "Stored'Size = 16" "Claused'Size = 24" "Colour'Size = 2" "Same'Size = 8" \
  "Nibble'Size = 4" "Kept'Size = 16" "Cut'Size = 2" "Nothing'Size = 0" \
  "Derived'Size = 16" "Tight'Size = 2" "Shorter'Size = 4" \
  "Length'Size = 31" "Natural'Size = 31" "Integer'Size = 32" \
  "Boolean'Size = 1"
do
   must_prove "$type_size" assertion "$size" abstract-interpretation \
     "the size of a static discrete subtype"
done
must_prove "$type_size" division-by-zero "Byte'Size" \
  abstract-interpretation "the size of a static discrete subtype"
for size in "Nibble'Size = 8" "Cut'Size = 16" "Percent'Size = 8" \
  "Signed'Size = 3" "Shorter'Size = 7" "Decimal'Size = 8" \
  "Positive'Size = 32" "Stored'Size = 7" "Tight'Size = 16" \
  "Coded'Size = 1" "Warm'Size = 2" "Character'Size = 1" "Item'Size = 4"
do
   must_not_prove "$type_size" assertion "$size" \
     "the size of a static discrete subtype"
done

# FP-114: a state seen while a loop is iterated to its fixed point has not
# settled. An assertion that is false of it is not a definite error, and a
# proof of the same assertion from another such state is no contradiction.
# The subprogram used to be given up for one, every obligation Unsupported
# but the definite errors recorded until then.
run_json_pair "$provisional_error" tests/verification_provisional_error
if grep -F '"status": "unsupported"' "$provisional_error" >/dev/null; then
   echo "a provisional definite error put the subprogram outside the" \
     "verification subset" >&2
   exit 1
fi
if grep -F '"status": "definite-error"' "$provisional_error" >/dev/null; then
   echo "an assertion that holds is a definite error on the showing of a" \
     "state that had not settled" >&2
   exit 1
fi
must_prove "$provisional_error" loop-invariant-initialization \
  "Factor_Index - Product_Index = Data'Last - Product_Pivot + 1" \
  external-prover "a state that has not settled"
must_not_prove "$provisional_error" assertion 'Count >= 1' FP-114
must_prove "$provisional_error" division-by-zero Count \
  abstract-interpretation FP-114

# FP-115: True and False were recognized by their spelling. A parameter or
# a constant so named hides the literal, and holds what it holds.
run_json "$fp115" tests/verification_fp115_hidden_literal.adb
must_not_prove "$fp115" assertion 'not False' FP-115
must_not_prove "$fp115" assertion 'True' FP-115
must_not_prove "$fp115" division-by-zero Count FP-115
if grep -F '"operation": "Count"' "$fp115" |
  grep -F '"status": "unreachable"' >/dev/null
then
   echo "FP-115: the branch a parameter named False guards is unreachable" >&2
   exit 1
fi
must_prove "$fp115" assertion 'Standard.True' abstract-interpretation FP-115
must_prove "$fp115" assertion 'not Standard.False' abstract-interpretation \
  FP-115

# FP-116: an operator symbol was read as the operation it stands for where
# a declaration defines a function for it. None of the functions of the
# fixture computes what its symbol says, and no claim that reads true by
# the symbols holds.
run_json_pair "$fp116" tests/verification_fp116_declared_operator
for claim in 'Integer (Two + Three) = 5' 'Integer (Two * Three) = 6' \
  'Integer (Two mod Three) = 2' 'Integer (Two ** Exponent) = 4' \
  'Integer (-Two) /= 2' 'Integer (abs Two) = 2' 'Two < Three' \
  'Integer (Left) >= Integer (Right)' 'Two = Two' 'not (Two /= Two)' \
  'Integer (Left) /= Integer (Right)' 'Two + Three > Two' \
  'Two + Three in Fifth' "Buffer'Last = 5" 'Integer (Low + High) = 5' \
  'Integer (Two + Offset) = 5' 'Small + Large = 5' 'Yes and Yes' \
  'not (No or No)' 'not Off' 'On xor Idle'
do
   must_not_prove "$fp116" assertion "$claim" FP-116
done
must_not_prove "$fp116" index-check 4 FP-116
must_not_prove "$fp116" range-check 4 FP-116
# The claims that hold are not refuted, and a right operand of zero is no
# error of a function called "/". Since the operation is a call of its
# function, read through its expression, those claims are proved where the
# function says what the operands give: three of the four.
for claim in 'Integer (Two + Three) = 1' 'not (Two < Three)' 'Two /= Two' \
  'Integer (Share) = 2'
do
   if grep -F '"status": "definite-error"' "$fp116" |
     grep -F "\"operation\": \"$claim\"" >/dev/null
   then
      echo "FP-116: the claim '$claim', which holds, refuted" >&2
      exit 1
   fi
done
for claim in 'Integer (Two + Three) = 1' 'not (Two < Three)' \
  'Integer (Share) = 2'
do
   must_prove "$fp116" assertion "$claim" external-prover FP-116
done
if grep -F '"status": "definite-error"' "$fp116" |
  grep -F '"kind": "division-by-zero"' >/dev/null
then
   echo "FP-116: a division error where a declared operator is called" >&2
   exit 1
fi
# Such a call has no division check and no overflow check of its own: what
# the function asks of its operands is its precondition, an obligation at
# the operator.
if grep -F '"kind": "division-by-zero"' "$fp116" >/dev/null ||
  grep -F '"kind": "integer-overflow"' "$fp116" |
    grep -F 'verification_fp116_declared_operator.adb"' >/dev/null
then
   echo "FP-116: a division or overflow check on a declared operator" >&2
   exit 1
fi
if [ "$(grep -F '"kind": "precondition"' "$fp116" |
          grep -Fc '"operation": "/"')" -ne 2 ]
then
   echo "FP-116: no precondition obligation at a declared operator" >&2
   exit 1
fi

# The length of an array is converted to the integer type its context
# expects, and the conversion is checked. One range check at each length
# of the first procedure of the fixture, none at those of the second but
# the check that was there before: the assignment's, the actual's, the
# conversion's.
run_json "$length_conversion" tests/verification_length_conversion.adb
for prefix in Compared Added Bound Tested Counted Scaled Qualified \
  Shortened Capped
do
   must_not_prove "$length_conversion" range-check "$prefix'Length" \
     "length conversion"
done
for prefix in Compared Added Bound Tested Counted Scaled Qualified \
  Shortened Capped Brief Few Assigned Passed Cast
do
   if [ "$(grep -F '"kind": "range-check"' "$length_conversion" |
             grep -Fc "\"operation\": \"$prefix'Length\"")" -ne 1 ]
   then
      echo "length conversion: not one range check at $prefix'Length" >&2
      exit 1
   fi
done
for prefix in Universal Summed Other Fixed
do
   if grep -F '"kind": "range-check"' "$length_conversion" |
     grep -F "\"operation\": \"$prefix'Length\"" >/dev/null
   then
      echo "length conversion: a range check at $prefix'Length" >&2
      exit 1
   fi
done
# An array has no more components than its index subtype has values: that
# proves the check where the type has room for them all, in the base range
# of Integer and in the range Short is declared with.
must_prove "$length_conversion" range-check "Brief'Length" \
  abstract-interpretation "length conversion"
must_prove "$length_conversion" range-check "Few'Length" \
  abstract-interpretation "length conversion"

# The limits themselves: the length of each dimension is no more than the
# number of values of its own index subtype, and nothing more is known --
# not of the other dimension, not one component less, not where the bounds
# of the index subtype are not static, and not that an array is not empty.
run_json "$length_limits" tests/verification_length_limits.adb
for claim in "Grid'Length (1) <= 10" "Grid'Length (2) <= 1000" \
  "Bytes'Length <= 256" "Text'Length <= 1000" \
  "Whole (Whole'First .. Whole'Last)'Length <= 1000"
do
   must_prove "$length_limits" assertion "$claim" abstract-interpretation \
     "length limits"
done
for claim in "Grid'Length (2) <= 10" "Grid'Length <= 9" \
  "Octets'Length <= 255" "Items'Length <= 10" "Cells'Length >= 1"
do
   must_not_prove "$length_limits" assertion "$claim" "length limits"
done
if grep -F '"status": "definite-error"' "$length_limits" >/dev/null; then
   echo "length limits: a definite error on a claim that may hold" >&2
   exit 1
fi

# The length check of an array given to a target. GNATprove has one at
# each place the fixture has one, at the same line and column, and proves
# what is proved here.
run_json "$length_check" tests/verification_length_check.adb
must_prove "$length_check" length-check 'Target := (others => 0);' \
  abstract-interpretation "length check"
must_prove "$length_check" length-check '(others => 0)' \
  abstract-interpretation "length check"
must_prove "$length_check" length-check 'and' abstract-interpretation \
  "length check"
for claim in 'Left (1 .. Count) := Right (1 .. Count);' \
  'Right (1 .. Count)' 'Data (2 .. Count) := Data (1 .. Count - 1);' \
  'Data (1 .. Count - 1)' 'Whole := Other;' 'Source' \
  'Buffer (8 * Slot .. 8 * Slot + 7) := Word_Of (Slot);' 'Word_Of (Slot)' \
  'Loose'
do
   must_prove "$length_check" length-check "$claim" external-prover \
     "length check"
done
for claim in 'Front (1 .. Count) := Back (1 .. Count + 1);' \
  'Back (1 .. Count + 1)' 'Head (2 .. Count) := Tail (1 .. Count);' \
  'Tail (1 .. Count)' 'Sink := Origin;' 'Given' 'Long' \
  'Part (1 .. Count)' \
  'Store (8 * Place .. Last) := Word_Of (Place);' \
  'Word_Of (Place)' 'Seed' 'Result_Source' 'Argument' 'Operand' \
  'Bits or More' 'or'
do
   must_not_prove "$length_check" length-check "$claim" "length check"
done
# Never a definite error, and no check where both lengths are static and
# the same or where no constrained subtype receives the value.
if grep -F '"kind": "length-check"' "$length_check" |
  grep -F '"status": "definite-error"' >/dev/null
then
   echo "length check: a definite error" >&2
   exit 1
fi
for claim in 'Kept := Again;' 'Again' 'Again := (others => 0);' \
  'Plenty (1 .. 5)' 'Kept (1 .. 2) := Plenty (3 .. 4);' 'Plenty (3 .. 4)' \
  '(1, 2, 3, 4, 5)' 'Shades := Tints;' 'Tints' '(others => 1)' 'Kept' \
  'Plenty' "(if Plenty'Last = 5 then Again else Kept)"
do
   if grep -F '"kind": "length-check"' "$length_check" |
     grep -F "\"operation\": \"$claim\"" >/dev/null
   then
      echo "length check: an obligation at '$claim'" >&2
      exit 1
   fi
done
# The check of the assignment itself is reported at its ":=".
if ! grep -F '"kind": "length-check"' "$length_check" |
  grep -F '"operation": "Whole := Other;"' |
  grep -F '"line": 53, "column": 13,' >/dev/null
then
   echo "length check: not at the assignment symbol" >&2
   exit 1
fi
# An array has the bounds it was declared with, a slice those of its range
# where it is written: a variable changed since proves nothing.
run_json "$length_check_state" tests/verification_length_check_state.adb
for claim in 'Goal (1 .. Size) := Local;' 'Local' \
  'Into (1 .. Count) := From (1 .. Limit);' 'From (1 .. Limit)' 'Kept'
do
   must_not_prove "$length_check_state" length-check "$claim" \
     "length check"
done

# A constant, a generic formal object of mode "in", an "in" parameter and
# the parameter of a loop or of a quantified expression hold a value
# wherever they are read, within their subtype: a division by one of
# subtype Positive is safe, an index that is one is within an array of its
# range, and neither needs a solver. The parameter of "for I in T range
# L .. H" is within T and within what L and H can be. A named number has
# its value as an operand of a product. An object first named as the
# actual of an inlined call is declared to the solvers like any other.
run_json_pair "$standing_values" tests/verification_standing_values
for operation in Bits Width Step Ceiling; do
   must_prove "$standing_values" division-by-zero "$operation" \
     abstract-interpretation "an object that always holds a value"
done
for operation in Bits Width Ceiling Chosen; do
   if ! grep -F '"kind": "initialization-check"' "$standing_values" |
     grep -F "\"operation\": \"$operation\"" |
     grep -F '"status": "proved-safe"' >/dev/null
   then
      echo "an object that always holds a value: '$operation' is not" \
        "known to hold one" >&2
      exit 1
   fi
done
must_prove "$standing_values" range-check Bits abstract-interpretation \
  "an object that always holds a value"
for operation in Each Done Tail Slot Place Spot Chosen Seen Held Turn; do
   must_prove "$standing_values" index-check "$operation" \
     abstract-interpretation "the parameter of a loop or of a quantifier"
done
must_prove "$standing_values" integer-overflow 'Scale * (Left + Right)' \
  abstract-interpretation "the range of a named number"
must_prove "$standing_values" integer-overflow "Natural'Last - Used" \
  external-prover "the actual of an inlined call"
must_prove "$standing_values" integer-overflow 'Used + Extra' \
  external-prover "the actual of an inlined call"
# Within a subtype is not away from zero; a variable, a formal object of
# mode "in out" and an aliased constant are not known to hold a value.
# That a subprogram of SPARK code takes one from outside initialized is
# something else: the business of its callers, raised at each call.
for operation in Spare Count Shared Level Anchor; do
   must_not_prove "$standing_values" division-by-zero "$operation" \
     "an object that always holds a value"
done
must_not_prove "$standing_values" index-check 'Next + 1' \
  "the parameter of a loop or of a quantifier"
must_not_prove "$standing_values" range-check Step \
  "the parameter of a loop or of a quantifier"
must_not_prove "$standing_values" range-check Far \
  "the parameter of a loop or of a quantifier"
for operation in 'Seen = 0' 'Held <= 5' 'Turn <= 6' 'Mark = 5'; do
   must_not_prove "$standing_values" assertion "$operation" \
     "an object that always holds a value"
done
must_not_prove "$standing_values" integer-overflow 'Huge * Both' \
  "the range of a named number"

# FP-117: an out actual was initialized after a call whose callee returns
# without writing the parameter -- from a loop, from a block, past the
# write by a goto, or after a handler ended what was raised before it.
run_json "$fp117" tests/verification_fp117_unwritten_out.adb
for operation in Looped Jumped Blocked Swallowed; do
   must_not_prove "$fp117" initialization-check "$operation" FP-117
done
must_prove "$fp117" initialization-check Whole flow-analysis FP-117

# FP-118: an expression function that completes an earlier declaration was
# translated with the formals of the declaration bound and those its
# expression names left to themselves, so that a contract about one object
# held for every object. A formal the call leaves to its default is bound
# to nothing either.
run_json_pair "$fp118" tests/verification_fp118_completed_function
for operation in 'Need (Other)' 'Need_Low (Other_N)' 'Need_Single (Doubled)'
do
   must_not_prove "$fp118" precondition "$operation" FP-118
done
for operation in 'Need (Known)' 'Need_Low (Known_N)'; do
   must_prove "$fp118" precondition "$operation" external-prover FP-118
done

# What a call leaves known. An in out actual that was initialized is so
# after the call, and an out actual where the callee writes its parameter
# on every path: as its statements show, or as SPARK asks of a callee that
# is SPARK code. After a call of SPARK code a scalar actual is within the
# subtype of the parameter, and in SPARK code a scalar component of a
# record is within its subtype. A generic unit is SPARK code where every
# instantiation of it is. A callee declared outside a subprogram that
# declares no code leaves that subprogram's objects alone. A bound a loop
# moves is taken to that of the object's subtype before it is given up.
run_json_pair "$call_actuals" tests/verification_call_actuals
for operation in Given Bumped Started Fresh Carried Apart; do
   must_prove "$call_actuals" initialization-check "$operation" \
     flow-analysis "the actual of a call"
done
for operation in Started Fresh Carried; do
   must_prove "$call_actuals" index-check "$operation" \
     abstract-interpretation "the actual of a call to SPARK code"
done
must_prove "$call_actuals" division-by-zero Apart abstract-interpretation \
  "an object a call cannot reach"
for operation in C.Count C.Step; do
   must_prove "$call_actuals" index-check "$operation" external-prover \
     "a component of a record in SPARK code"
done
must_prove "$call_actuals" index-check Turn abstract-interpretation \
  "a loop bound within the declared subtype"
# Outside SPARK code the actual is initialized and nothing more.
must_not_prove "$call_actuals" range-check Given "the actual of a call"
# An object a callee is given an access value to is not one the call
# cannot reach: it is not known to be initialized, nor known not to be.
must_not_prove "$call_actuals" initialization-check Told \
  "an object a call cannot reach"
if grep -F '"status": "definite-error"' "$call_actuals" >/dev/null; then
   echo "the actual of a call: a definite error where nothing is wrong" >&2
   exit 1
fi

# What is known of the bounds of an array whatever they are. A formal of
# an unconstrained array type has the bounds of its actual: of an object a
# declaration fixes them for, of a string literal, of the result of a
# function, a conversion or a qualified expression of a constrained
# subtype. Each bound is a value of the index type, and both belong to the
# index subtype unless the array is null. A result within the part of a
# base range that the language guarantees does not overflow.
run_json_pair "$array_bounds" tests/verification_array_bounds
for operation in 'Log (Blank)' 'Log (Kept)' 'Log (Made)' \
  'Log (Line (Other))'
do
   must_prove "$array_bounds" precondition "$operation" external-prover \
     "the bounds of an actual"
done
if ! grep -F '"kind": "precondition"' "$array_bounds" |
  grep -F '"operation": "Log (\"a string literal' |
  grep -F '"status": "proved-safe"' >/dev/null
then
   echo "the bounds of an actual: a string literal does not start at the" \
     "first value of its index subtype" >&2
   exit 1
fi
must_prove "$array_bounds" integer-overflow "Data'Last - Data'First" \
  external-prover "the bounds of an array within its index type"
must_prove "$array_bounds" integer-overflow 'Left + Right' \
  abstract-interpretation "the guaranteed part of a base range"

# Expression forms of the scalar VC language. A conditional expression has
# the value of the dependent expression its conditions select, and a case
# expression that of the alternative what selects is in: the alternative
# itself where that value is known. A component and a discriminant of a
# record are read alike, Boolean ones too, and in SPARK code a discriminant
# is within its subtype. A parameter of mode in out is constrained where
# its actual is, whatever is written to it meanwhile, and a variable
# declared with the name alone of a type whose discriminants all have
# defaults is not. An access value is compared with null. A divisor whose
# value is known is not zero. The claims that do not hold are in the
# mutation manifest.
run_json_pair "$expression_forms" tests/verification_expression_forms
for operation in 'Need_If (Flag, Chosen)' 'Need_Case (Small, Sized)' \
  'Need_Case (Which, Wide)'
do
   must_prove "$expression_forms" precondition "$operation" external-prover \
     "a conditional or case expression in a precondition"
done
for operation in 'Signed (True, Risen)' 'not Signed (False, Sunk)' \
  'Sign (Any) in -1 .. 1' 'Sign (Product) * Product >= 0' \
  'Fits (Shape, Roomy)' 'Fits (Medium, Eleven)' 'Rank (Given) in 1 .. 2'
do
   must_prove "$expression_forms" assertion "$operation" external-prover \
     "a conditional or case expression as the body of a function"
done
for operation in 'Need_Open (Frame)' 'Need_Span (Span)'; do
   must_prove "$expression_forms" precondition "$operation" external-prover \
     "a component or a discriminant of a record"
done
must_prove "$expression_forms" assertion 'Based.Low >= 0' external-prover \
  "a discriminant within its subtype in SPARK code"
for operation in 'Refill (Loose)' 'Refill (Twice)' 'Refill (Fresh)'; do
   must_prove "$expression_forms" precondition "$operation" external-prover \
     "whether an object is constrained"
done
if grep -F '"kind": "precondition"' "$expression_forms" |
  grep -F '"operation": "Refill (Twice)"' |
  grep -v -F '"status": "proved-safe"' >/dev/null
then
   echo "whether an object is constrained: not known after the object" \
     "has been written" >&2
   exit 1
fi
for operation in 'Need_Cell (Held)' 'Need_Cell (Packed.Inside)'; do
   must_prove "$expression_forms" precondition "$operation" external-prover \
     "an access value compared with null"
done
must_prove "$expression_forms" precondition 'Aligned (Whole)' \
  external-prover "a divisor whose value is known"
if grep -F '"status": "definite-error"' "$expression_forms" >/dev/null; then
   echo "expression forms: a definite error where nothing is wrong" >&2
   exit 1
fi

# The parts of an object that its name settles. A component of a record
# that is itself a component, and the element of an array at an index
# whose value is known -- a literal, a constant, what the state holds, the
# position of an enumeration literal -- have symbols of their own, scalar
# elements too. A record or array formal of an expression function stands
# for the part of the caller's object that is its actual, through a
# private type to its full declaration. The claims that do not hold are in
# the mutation manifest.
run_json_pair "$object_parts" tests/verification_object_parts
for operation in 'Same (1).Count = Same (1).Count' 'Kept (1).Count = 5' \
  'Line (Start).Count = 5' 'Run (Position).Count = 5' 'Deep.Left.Count = 5'
do
   must_prove "$object_parts" assertion "$operation" external-prover \
     "a part of an object"
done
for operation in 'Tall (1).Count = 5' 'Both (2).Count = 5' \
  'Is_Five (Whole (1))' 'Set (Second).Count = 5' 'Is_Five (Inner.Left)' \
  'Box.Inner.Left.Count = 5'
do
   must_prove "$object_parts" assertion "$operation" external-prover \
     "a formal that stands for a part of an object"
done
for operation in 'Grade (3) > 0' 'Bits (2)'; do
   must_prove "$object_parts" assertion "$operation" external-prover \
     "a scalar element of an array"
done
#  The range of an element is that of the subtype of the components, at
#  whatever index it is read: no solver is needed.
must_prove "$object_parts" assertion 'Score (2) >= 0' abstract-interpretation \
  "a scalar element of an array"
if grep -F '"status": "definite-error"' "$object_parts" >/dev/null; then
   echo "parts of an object: a definite error where nothing is wrong" >&2
   exit 1
fi

# FP-119: a component read in an element of an array was one symbol for
# every element of the array. Two elements were proved to hold the same
# value, and a condition on two of them that no array contradicts was taken
# for one that cannot hold: a division it guards was called safe.
run_json_pair "$fp119" tests/verification_fp119_element_component
must_not_prove "$fp119" assertion 'Row (1).Count = Row (2).Count' FP-119
must_not_prove "$fp119" division-by-zero 'Mixed (2).Limit' FP-119
must_prove "$fp119" assertion 'Same (1).Count = Same (1).Count' \
  external-prover FP-119

# FP-120: the value of a whole object, or of a part of one, and a component
# with the object's own name were one symbol. Two records that agree in
# that component were one value, and a function of each gave one result:
# an assertion and a precondition that do not hold were called safe.
run_json_pair "$fp120" tests/verification_fp120_shared_name
must_not_prove "$fp120" assertion 'Get_Y (X) = Get_Y (Inner_Object.X)' FP-120
must_not_prove "$fp120" precondition 'Needs (X.Left, X.Right)' FP-120
must_not_prove "$fp120" assertion "X'Constrained" FP-120
must_prove "$fp120" assertion 'Get_Y (X) = Get_Y (X)' external-prover FP-120

# A record given to a callee is the caller's object where the callee's
# contract is read: a component the precondition reads is that of the
# object given -- a whole one, a component of another, an element of an
# array -- and what the postcondition says of a parameter the callee writes
# is said of the component of a record given for it. The calls and claims
# that do not hold are in the mutation manifest.
run_json_pair "$record_actuals" tests/verification_record_actuals
for operation in 'Wants (Given)' 'Wants (Outer.Left)' \
  'Wants_Ready (Nest.Right)' 'Wants (Line (2))' 'Wants_Ready (Tried)'
do
   must_prove "$record_actuals" precondition "$operation" external-prover \
     "a record formal read as the object given"
done
for operation in 'Kept.Left.Count = 7' 'Held.Right.Count = 7'; do
   must_prove "$record_actuals" assertion "$operation" external-prover \
     "a postcondition about a component given to write"
done
must_prove "$record_actuals" precondition 'Wants_Ready (Sent.Right)' \
  external-prover "a postcondition about a component given to write"
if grep -F '"status": "definite-error"' "$record_actuals" >/dev/null; then
   echo "record actuals: a definite error where nothing is wrong" >&2
   exit 1
fi

# A condition that holds is taken part by part: what a conditional
# expression selects under its condition, a quantified expression over a
# few values of each of them, the body of an expression function that
# returned True of its actuals. A part that has no term does not cost the
# others. The claims that do not hold are in the mutation manifest.
run_json_pair "$condition_parts" tests/verification_condition_parts
for operation in 'Chosen > 0' 'Right > 0'; do
   must_prove "$condition_parts" assertion "$operation" external-prover \
     "a conditional expression taken part by part"
done
for operation in 'Graded (Second) > 0' 'Scored (Third) > 0' 'Filled (3) >= 0'
do
   must_prove "$condition_parts" assertion "$operation" external-prover \
     "a quantified expression taken value by value"
done
for operation in 'Kept > 0' 'Ranked (Third) > 0' 'Sorted (Second) > 0'; do
   must_prove "$condition_parts" assertion "$operation" external-prover \
     "the body of an expression function taken part by part"
done
if grep -F '"status": "definite-error"' "$condition_parts" >/dev/null; then
   echo "condition parts: a definite error where nothing is wrong" >&2
   exit 1
fi

# The predicate of a subtype is known of a parameter of SPARK code where
# the subprogram is entered, and of an object a callee that is SPARK code
# was given to write where the call returns. The claims that do not hold,
# and the places where no predicate is known, are in the mutation
# manifest.
run_json_pair "$predicates" tests/verification_predicates
for operation in 'Get_A (Entered)' 'Get_A (Called)' 'Get_A (Box.Inner)' \
  'Get_A (Posted)'
do
   must_prove "$predicates" precondition "$operation" external-prover \
     "the predicate of a subtype"
done
for operation in 'Sized.Cur (F_B).First <= Sized.Cur (F_B).Last' \
  'Sized.Cur (F_B).Last <= 1000' 'Brief.Limit <= 10' 'Brief.Limit <= 1000'
do
   must_prove "$predicates" assertion "$operation" external-prover \
     "the predicate of a subtype"
done
must_prove "$predicates" integer-overflow 'Wide.Cur (F_B).Last + 1' \
  external-prover "the predicate of a subtype"
if grep -F '"status": "definite-error"' "$predicates" >/dev/null; then
   echo "predicates: a definite error where nothing is wrong" >&2
   exit 1
fi

#  FP-121: an aliased parameter changes through an access value, or by a
#  call that writes the object it is part of, without being named.
run_json_pair "$fp121" tests/verification_fp121_aliased_parameter
must_not_prove "$fp121" assertion 'Seen = 1' FP-121
must_not_prove "$fp121" assertion 'Read = 1' FP-121
must_prove "$fp121" assertion 'Kept = 1' abstract-interpretation FP-121

#  Dereferences, allocators and anonymous access types are in the subset:
#  a write through "P.all", an allocator and a call through an access value
#  leave no fact standing that they may have changed.
run_json_pair "$access_values" tests/verification_access_values
for operation in 'Was = 1' 'Own = 1' 'Counter = 0' 'Counter + 0 = 0' \
  'Counter - 0 = 0' '0 = Counter' 'Global = 1'
do
   must_not_prove "$access_values" assertion "$operation" "access values"
done
must_prove "$access_values" assertion 'Mine = 1' abstract-interpretation \
  "access values"
must_prove "$access_values" assertion 'V = 1' abstract-interpretation \
  "access values"
must_prove "$access_values" assertion 'C.Last = First' external-prover \
  "access values"
if grep -F '"status": "unsupported"' "$access_values" >/dev/null; then
   echo "access values: an obligation outside the subset" >&2
   exit 1
fi

#  FP-122: the item of 'Read is written by it, not read.
run_json "$fp122" tests/verification_fp122_read_item.adb
if grep -F '"kind": "initialization-check", "status": "definite-error"' \
     "$fp122" | grep -F '"line": 11,' >/dev/null
then
   echo "FP-122: the item of 'Read taken for a read" >&2
   exit 1
fi
if ! grep -F '"kind": "initialization-check", "status": "definite-error"' \
     "$fp122" | grep -F '"line": 12,' >/dev/null
then
   echo "FP-122: the argument of 'Write is no longer a read" >&2
   exit 1
fi

#  Instances of generic subprograms are in the subset: a call to one is the
#  call of a subprogram whose effects are not known, which reaches the
#  objects of the subprogram that declares it through its actuals.
run_json_pair "$generic_instances" tests/verification_generic_instances
for operation in 'Counter = 0' 'Other = 0' 'A = 7' 'Local = 0' 'A = B' \
  'Calls = 0'
do
   must_not_prove "$generic_instances" assertion "$operation" \
     "generic instances"
done
must_prove "$generic_instances" assertion 'X > 0' abstract-interpretation \
  "generic instances"
if grep -F '"status": "unsupported"' "$generic_instances" >/dev/null; then
   echo "generic instances: an obligation outside the subset" >&2
   exit 1
fi

#  Quantified expressions used as values are in the subset.
run_json_pair "$quantified_values" tests/verification_quantified_values
for operation in 'Calls = 0' 'A (10) > 0' 'not B' 'B'
do
   must_not_prove "$quantified_values" assertion "$operation" \
     "quantified values"
done
must_prove "$quantified_values" assertion 'Last <= 10' \
  abstract-interpretation "quantified values"
if grep -F '"status": "unsupported"' "$quantified_values" >/dev/null; then
   echo "quantified values: an obligation outside the subset" >&2
   exit 1
fi

#  FP-124: an iteration with an iterator, or over an Iterable type, calls
#  user code that the source shows no call to.
run_json_pair "$fp124" tests/verification_fp124_iteration
for operation in 'Calls = 0' 'Calls + 0 = 0' '0 = Calls'
do
   must_not_prove "$fp124" assertion "$operation" FP-124
done
must_prove "$fp124" assertion 'Calls - 0 = 0' abstract-interpretation FP-124
must_prove "$fp124" assertion 'Calls * 1 = 0' abstract-interpretation FP-124

#  FP-125: elaborating a package declared in a subprogram evaluates the
#  initial values of its declarations and runs the statements of its body,
#  or those of a generic package's instance, where it is declared.
run_json_pair "$fp125" tests/verification_fp125_package_elaboration
for operation in 'Calls = 0' 'Calls + 0 = 0' 'Calls * 1 = 0' '0 + Calls = 0'
do
   must_not_prove "$fp125" assertion "$operation" FP-125
done
must_prove "$fp125" assertion 'Calls - 0 = 0' abstract-interpretation FP-125

#  The parts of a record object: what is known of one stands where another
#  is written, where a call writes another or none, and past a condition or
#  an assertion the translation takes nothing from; a function called
#  without arguments is its body there.
run_json_pair "$part_frames" tests/verification_part_frames
for operation in 'Entry_Free' 'Exit_Free' 'Ctx.P.Count = 5' \
  'Free (Ctx.P.Slots)' 'Ctx.P.Slots.S2 = null' 'Positive_X' 'not Positive_X'
do
   must_prove "$part_frames" assertion "$operation" external-prover \
     "part frames"
done
for operation in 'Needs_Free (Ctx.P.Slots)' 'Bump (Ctx.P.Count)'; do
   must_prove "$part_frames" precondition "$operation" external-prover \
     "part frames"
done
must_prove "$part_frames" loop-invariant-preservation 'Ctx.P.Count = 0' \
  external-prover "part frames"
for operation in 'Ctx.P.Count = 0' 'Ctx.P.Count + 0 = 0' '0 = Ctx.P.Count' \
  'not (not Positive_X)' 'Calls = 0'
do
   must_not_prove "$part_frames" assertion "$operation" "part frames"
done
must_not_prove "$part_frames" loop-invariant-preservation 'Ctx.P.Next = 1' \
  "part frames"
for operation in 'R1.X' 'R.Y'; do
   must_not_prove "$part_frames" division-by-zero "$operation" "part frames"
done

#  A call whose effects are not known leaves what is known of the objects
#  it is not given, in SPARK code whose own subprograms and instances only
#  it can name; not where a local instance runs a local procedure, a local
#  primitive is reached by dispatching, or a local procedure is handed out
#  by 'Access. An expression function is read eight bodies deep, and where
#  two paths meet, what each states alike of the values it gives a part
#  stands.
run_json_pair "$unknown_effects" tests/verification_unknown_effects
must_prove "$unknown_effects" assertion 'Kept' external-prover \
  "unknown effects"
must_prove "$unknown_effects" assertion 'L = 7' abstract-interpretation \
  "unknown effects"
must_prove "$unknown_effects" assertion 'R.A > 0' external-prover \
  "unknown effects"
#  The preconditions by line: Deep_Right 115, Loop_Join_Right 153 hold;
#  Deep_Wrong 122, Loop_Join_Wrong 166 fail.
for line in 115 153; do
   if ! grep -F '"kind": "precondition"' "$unknown_effects" |
     grep -F "\"line\": $line," | grep -F '"status": "proved-safe"' |
     grep -F '"method": "external-prover"' >/dev/null
   then
      echo "unknown effects: the precondition at line $line no longer" \
        "proves by external-prover" >&2
      exit 1
   fi
done
for operation in 'Given' 'L + 0 = 7' 'L + 1 = 8' 'L + 2 = 9' 'R.A + 0 > 0'; do
   must_not_prove "$unknown_effects" assertion "$operation" "unknown effects"
done
for line in 122 166; do
   if grep -F '"kind": "precondition"' "$unknown_effects" |
     grep -F "\"line\": $line," | grep -F '"status": "proved-safe"' >/dev/null
   then
      echo "unknown effects: false-safe precondition at line $line" >&2
      exit 1
   fi
done

#  Each output depends on what the Depends aspect lists for it and on
#  nothing else: what each may depend on is worked out path by path, from
#  the conditions, loops and returns of the body and the contracts or
#  bodies of its callees. The aspects of the Ok_* subprograms hold, those
#  of the Bad_* subprograms do not, each for the reason the fixture says;
#  GNATprove's flow analysis agrees (tests/run_gnatprove_differential.sh).
run_json_pair "$flow_dependencies" tests/verification_flow_dependencies
for subprogram in Ok_Plain Ok_Cond Ok_Loop Ok_Exit Ok_Init Ok_Part_Out \
  Ok_Part Ok_Call Ok_Set Ok_F Ok_Nested Ok_Fill Ok_State Ok_Swap Ok_Table \
  Ok_Deferred Ok_View Ok_Formal Ok_Local_Bounds Set Swap Callee Increment \
  Increment_G Count
do
   must_prove "$flow_dependencies" flow-dependencies "Depends of $subprogram" \
     flow-analysis "a Depends aspect that holds"
done
for subprogram in Bad_Cond Bad_Return Bad_Loop Bad_Exit Bad_Part Bad_Call \
  Bad_Bump Bad_F Bad_Nested Bad_Bounds Bad_Case Bad_State Bad_For Bad_Mid \
  Bad_Swap Bad_Table Bad_Extra Bad_View Bad_Entry Bad_Formal Bad_Local_Bounds
do
   must_not_prove "$flow_dependencies" flow-dependencies \
     "Depends of $subprogram" "a Depends aspect that does not hold"
done

#  An instance of Unchecked_Conversion touches nothing and returns what its
#  argument is made of.
run_json "$unchecked_conversion" tests/verification_unchecked_conversion.adb
for subprogram in Converted Renamed; do
   must_prove "$unchecked_conversion" data-dependencies \
     "Global of $subprogram" flow-analysis "Unchecked_Conversion"
   must_prove "$unchecked_conversion" flow-dependencies \
     "Depends of $subprogram" flow-analysis "Unchecked_Conversion"
done

#  Predicate checks: a value given to an object whose subtype has a
#  predicate, or to a part of one, keeps the predicate. The checks of the
#  Ok_* subprograms hold and are proved, those of the Bad_* ones do not;
#  GNATprove agrees (tests/run_gnatprove_differential.sh). No check is
#  raised where the value already has the predicates of its own subtype.
run_json_pair "$predicate_checks" tests/verification_predicate_checks
for operation in 'N * 8' Ok_P Ok_T Ok_W Ok_I '8 * N' '2 * N * 4' '4 * N * 2'
do
   must_prove "$predicate_checks" predicate-check "$operation" \
     external-prover "a predicate check that holds"
done
for operation in 'N * 8 + 1' Bad_P Bad_W Bad_I 'N * 4'; do
   must_not_prove "$predicate_checks" predicate-check "$operation" \
     "a predicate check that does not hold"
done
if grep -F '"kind": "predicate-check"' "$predicate_checks" |
  grep -F '"operation": "S"' >/dev/null
then
   echo "a predicate check raised for a value of the target's own subtype" >&2
   exit 1
fi

#  X'Old: on entry for the subprogram's own postcondition, before the call
#  for a callee's. The postconditions and assertions of the Ok_*
#  subprograms are proved, those of the Bad_* ones are not; GNATprove
#  agrees (tests/run_gnatprove_differential.sh).
run_json_pair "$old_values" tests/verification_old
for operation in "Y = Y'Old + 1" "Two_X = Two_X'Old + 2" \
  "Kept_X = Kept_X'Old + Y - Y" "Z = In_X'Old" \
  "Rate_Of (C) = Rate_Of (C'Old)" "Rate_Of (Ok_O.I) = Rate_Of (Ok_O.I'Old)"
do
   must_prove "$old_values" postcondition "$operation" external-prover \
     "a postcondition with 'Old that holds"
done
for operation in "Rate_Of (Assert_O.I) = R" "Rate_Of (Assert_O.I) /= R"; do
   must_prove "$old_values" assertion "$operation" external-prover \
     "a callee's postcondition with 'Old assumed"
done
for operation in "Bad_X = Bad_X'Old + 1" "Unknown_X = Unknown_X'Old + 1" \
  "Loop_X = Loop_X'Old" "Moved_X = Moved_X'Old + 1" \
  "Rate_Of (Bad_O.I) = Rate_Of (Bad_O.I'Old)"
do
   must_not_prove "$old_values" postcondition "$operation" \
     "a postcondition with 'Old that does not hold"
done

#  FP-129: a loop whose invariants were proved was summarized by them on
#  the second run, from the state it was entered in less the objects it
#  assigns. An object written only through a call, a Global output among
#  them, kept its value from before the loop: an assertion that does not
#  hold after it was called safe. What the loop does not write is kept.
run_json_pair "$fp129" tests/verification_fp129_summarized_loop
for operation in 'X = 0' 'G = 0'; do
   must_not_prove "$fp129" assertion "$operation" FP-129
done
must_prove "$fp129" loop-invariant-preservation 'X <= C' external-prover \
  FP-129
must_prove "$fp129" assertion 'Kept = 5' abstract-interpretation FP-129

#  The invariants of a loop over a range hold where an iteration starts:
#  the parameter is the first value of the range on the first one, and
#  the value after the one it had on the next. They are known there only,
#  not where the loop is left: before any iteration, when the range is
#  empty, or after the last one. GNATprove agrees on all of them.
run_json_pair "$loop_parameter" tests/verification_loop_parameter
for operation in 'X = I' 'Y = 8 - J' 'Z = L - 1'; do
   must_prove "$loop_parameter" loop-invariant-initialization "$operation" \
     external-prover "loop parameter"
   must_prove "$loop_parameter" loop-invariant-preservation "$operation" \
     external-prover "loop parameter"
done
must_not_prove "$loop_parameter" assertion 'Z <= 9' \
  "an invariant of a loop over a range assumed after its last iteration"
must_not_prove "$loop_parameter" assertion 'N >= 1' \
  "an invariant of a loop over a range assumed when the range is empty"
must_not_prove "$loop_parameter" loop-invariant-preservation 'M <= N' \
  "a loop range taken from bounds changed in the loop"
if grep -F '"kind": "postcondition", "status": "definite-error"' \
  "$loop_parameter" >/dev/null
then
   echo "a postcondition that holds after a loop over a range was refuted" >&2
   exit 1
fi

#  FP-130: the precondition of a call with no actual in parentheses
#  ("Bump") was decided on each visit of the fixed-point run only, never
#  again on the converged state, and the first visit's proof stood. In a
#  loop, G = 0 on that visit, and a precondition that fails on the 1001st
#  iteration was called safe. One that holds at the fixed point is still
#  proved, and one that fails where it is decided is a definite error.
run_json_pair "$fp130" tests/verification_fp130_parameterless_call
must_not_prove "$fp130" precondition 'Bump' FP-130
must_prove "$fp130" precondition 'Check_G' contract-transfer FP-130
if ! grep -F '"kind": "precondition", "status": "definite-error"' "$fp130" |
  grep -F '"operation": "Bump"' >/dev/null
then
   echo "FP-130: a failing precondition of a call with no actual is not refuted" >&2
   exit 1
fi

#  The summary a while loop with proved invariants is given is the same on
#  every visit of its head: made from what the first visit brings, it froze
#  that visit's values (I = 0, so Y = X + 0 where later visits had
#  Y = X + I), and a join in the body kept neither. The increments after
#  the join are proved again. GNATprove agrees.
for fixture in clean elsif_clean case_clean case_nested_if_clean \
  elsif_nested_if_clean sequential_clean; do
   run_json "$loop_summary" tests/verification_loop_branch_$fixture.adb
   for kind in integer-overflow range-check; do
      must_prove "$loop_summary" "$kind" 'Y + 1' external-prover \
        "loop summary ($fixture)"
   done
done
run_json "$loop_summary" tests/verification_loop_branch_ite_precision.adb
for kind in integer-overflow range-check; do
   must_prove "$loop_summary" "$kind" 'I + 1' external-prover \
     "loop summary (ite_precision)"
done

#  Widening at a loop head is for what the back edge brings. Where the
#  worklist reaches the head before the code ahead of the loop has settled,
#  widening what the edge into the loop brings gave up the bounds of
#  objects the loop does not write (S and T), or writes within them (W,
#  whose loop comes after three others). GNATprove agrees.
run_json "$loop_entry_widening" tests/verification_loop_entry_widening.adb
for operation in 'S + T' 'S + T + W'; do
   must_prove "$loop_entry_widening" integer-overflow "$operation" \
     abstract-interpretation "loop entry widening"
done
run_json "$loop_entry_widening" tests/verification_pp_join_budget.adb
for operation in 'S + T' 'S + T + U' 'S + T + U + W'; do
   must_prove "$loop_entry_widening" integer-overflow "$operation" \
     abstract-interpretation "loop entry widening (pp_join_budget)"
done
must_prove "$loop_entry_widening" loop-invariant-initialization \
  'W <= 1 and then W >= 0' abstract-interpretation \
  "loop entry widening (pp_join_budget)"

#  The bound of a declared subtype written with "/", "mod" or "rem" over an
#  attribute ("Positive'Last / 8") is static and is known. One past it is
#  not taken for it. GNATprove agrees (tests/run_gnatprove_differential.sh).
run_json_pair "$declared_bound_division" \
  tests/verification_declared_bound_division
for operation in 'Ctx.Block_Size - 1' 'Ctx.Block_Size * 8' 'Initial + 1' \
  'Ctx.H * 2' "Ctx.M + (Integer'Last - 7)" "Ctx.R - (Integer'Last - 7)"; do
   must_prove "$declared_bound_division" integer-overflow "$operation" \
     external-prover "declared bound division"
done
for operation in 'Ctx.HP * 2' "Ctx.M + (Integer'Last - 6)" \
  "Ctx.R - (Integer'Last - 6)"; do
   must_not_prove "$declared_bound_division" integer-overflow "$operation" \
     "declared bound division"
done

#  A value stored in a scalar object is within the object's subtype after
#  the store, whatever range the stored expression has: the store's range
#  check raises otherwise. What is stored through a renaming is checked
#  against the subtype of the renamed object, and a bound that reads a
#  variable is that variable's value at the subtype's elaboration, which is
#  not taken for its value later. GNATprove agrees on the subprograms that
#  are SPARK (tests/run_gnatprove_differential.sh).
run_json_pair "$subtype_clamp" tests/verification_subtype_clamp
for operation in 'Y - 1' 'Y - 2' 'Y * 1_000' 'Y * 3' 'Count - 4'; do
   must_prove "$subtype_clamp" integer-overflow "$operation" \
     abstract-interpretation "subtype of the stored value"
done
must_prove "$subtype_clamp" integer-overflow 'Count + 1' external-prover \
  "subtype of the stored value"
must_not_prove "$subtype_clamp" integer-overflow 'Y + 1' \
  "subtype of the stored value"
must_not_prove "$subtype_clamp" integer-overflow 'R + 1' \
  "subtype of the stored value (renaming)"
must_not_prove "$subtype_clamp" division-by-zero '(R + 1)' \
  "subtype of the stored value (renaming)"
must_not_prove "$subtype_clamp" division-by-zero '(6 - Y)' \
  "subtype of the stored value (bound read at elaboration)"

#  What a precondition on "in" parameters or the declaration of a constant
#  ahead of a loop says holds all through the loop, together with the loop
#  invariant. Not what holds of a constant the loop declares again, of the
#  parameter of an enclosing loop, of an "in out" parameter the loop
#  changes, nor what holds on one way through the body only. GNATprove
#  agrees (tests/run_gnatprove_differential.sh).
run_json_pair "$loop_standing_facts" tests/verification_loop_standing_facts
for operation in "Data'First + Offset" "Data'First + Offset + 7" \
  'Last - Natural (X)'; do
   must_prove "$loop_standing_facts" integer-overflow "$operation" \
     external-prover "standing facts in a loop"
done
for operation in "Data'First + Offset + 7" 'Last - Natural (X)'; do
   must_prove "$loop_standing_facts" index-check "$operation" \
     external-prover "standing facts in a loop"
done
for operation in '(4 - C)' '(Integer (Y) - Integer (X))' '(11 - N)'; do
   must_not_prove "$loop_standing_facts" division-by-zero "$operation" \
     "standing facts in a loop"
done

#  A write to elements of an array, in SPARK code that takes no 'Access or
#  'Address of anything, leaves what a predicate says of the elements of
#  another array; a division by a named number is translated. What was
#  known of the array written, directly or through a renaming, is not
#  kept, nor, outside SPARK code, of an array that may be the same one by
#  another name. GNATprove agrees (tests/run_gnatprove_differential.sh).
run_json_pair "$element_writes" tests/verification_element_writes
must_prove "$element_writes" assertion 'C <= 610' external-prover \
  "element writes"
for operation in "Integer (D (0)) / LM" "Integer (D (1)) + C"; do
   must_prove "$element_writes" integer-overflow "$operation" \
     external-prover "element writes"
done
must_not_prove "$element_writes" division-by-zero '(A (0) - 1)' \
  "element writes"
#  Bad_Same stores 1 into A (0): its division is by zero whatever A was.
#  Through a renaming or another name the store is not known.
if [ "$(grep -F '"kind": "division-by-zero"' "$element_writes" |
  grep -F '"operation": "(A (0) - 1)"' | grep -c -F '"status": "unproved"')" \
  -ne 2 ] ||
   [ "$(grep -F '"kind": "division-by-zero"' "$element_writes" |
  grep -F '"operation": "(A (0) - 1)"' |
  grep -c -F '"status": "definite-error"')" -ne 1 ]; then
   echo "element writes: the divisions by A (0) - 1 are not one definite error and two unproved" >&2
   exit 1
fi

#  A constant declared outside the subprogram has the value of its
#  initializer when that is written with literals, named numbers and other
#  such constants, taken in the constant's own type, so that a modular one
#  wraps. Not a variable, a constant initialized from one, nor a constant
#  whose value can change behind its name: a volatile one, one laid over a
#  variable. GNATprove agrees on the SPARK fixture
#  (tests/run_gnatprove_differential.sh).
run_json_pair "$static_constants" tests/verification_static_constants
for operation in '(Bits / 8)' '(Lane - 32)' '(Bytes - 7)'; do
   must_prove "$static_constants" division-by-zero "$operation" \
     external-prover "static constants"
done
for operation in 'Bits = 64 and Bytes = 8 and Lane = 40' 'Wrap = 22' \
  'Top = 255'; do
   must_prove "$static_constants" assertion "$operation" \
     abstract-interpretation "static constants"
done
must_prove "$static_constants" index-check 'Bits / 8 * 5' external-prover \
  "static constants"
for operation in '(Counter - 8)' '(From_Var - 8)' 'Hidden'; do
   must_not_prove "$static_constants" division-by-zero "$operation" \
     "static constants"
done
must_not_prove "$static_constants" assertion 'Wrap = 150' "static constants"
run_json_pair "$static_constants_external" \
  tests/verification_static_constants_external
for operation in '(Port - 7)' '(Overlay - 7)'; do
   must_not_prove "$static_constants_external" division-by-zero \
     "$operation" "static constants (volatile, overlay)"
done

#  A generic unit is analysed once more for each instance of it in the run,
#  with the values its actuals give its formal objects and the subtypes they
#  give its formal scalar types, those of the instance of its parent a child
#  is instantiated from and of the instance a formal package is given; an
#  obligation it leaves unproved is proved when it is for every instance. Not
#  where one instance makes the check fail, and not for a unit also
#  instantiated inside a generic unit. GNATprove agrees
#  (tests/run_gnatprove_differential.sh). In N6_Tiny, C + 1 can be 6, past
#  Count'Last: the range check of the result fails, while the operation
#  does not overflow Tiny's base range (8 bits with GNAT).
status=0
"$analyzer" --verify -q --format=json --output="$instance_passes" \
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
   echo "verification run failed for the instance passes with status $status" >&2
   exit "$status"
fi
#  The obligation of Kind for Operation in File, which several of these
#  files have.
instance_obligation()
{
   grep -F "\"file\": \"tests/$1\"" "$instance_passes" |
     grep -F "\"kind\": \"$2\"" | grep -F "\"operation\": \"$3\"" || true
}
must_prove_instances()
{
   if ! instance_obligation "$1" "$2" "$3" |
     grep -F '"status": "proved-safe"' |
     grep -F '"abstractState": "instances of the generic unit in this run' \
       >/dev/null
   then
      echo "instance passes: $2 for '$3' in $1 is not proved for every instance" >&2
      exit 1
   fi
}
must_not_prove_instances()
{
   found=$(instance_obligation "$1" "$2" "$3")
   if [ -z "$found" ]; then
      echo "instance passes: no $2 obligation for '$3' in $1" >&2
      exit 1
   elif printf '%s\n' "$found" | grep -F '"status": "proved-safe"' >/dev/null
   then
      echo "instance passes: false-safe $2 for '$3' in $1" >&2
      exit 1
   fi
}
must_prove_instances verification_generic_lanes.adb division-by-zero '(Bits / 8)'
must_prove_instances verification_generic_lanes.adb integer-overflow 'C + 1'
must_prove_instances verification_generic_lanes-wide.adb division-by-zero \
  '(Bits / 32)'
must_prove_instances verification_generic_user.adb division-by-zero \
  '(Lanes.Bits / 8)'
must_not_prove_instances verification_generic_narrow.adb division-by-zero \
  '(Bits / 8)'
must_not_prove_instances verification_generic_narrow.adb range-check 'C + 1'
must_prove_instances verification_generic_narrow.adb integer-overflow 'C + 1'
must_not_prove_instances verification_generic_inner.adb division-by-zero \
  '(Bits / 8)'

#  Dereference checks: the access value a dereference reads is not null.
#  Those of the Ok_* subprograms are proved: by a precondition, a guard, a
#  callee's postcondition, across a write through the access value or to
#  another component; those of the Bad_* ones are not. GNATprove agrees
#  (tests/run_gnatprove_differential.sh). None is raised where the subtype
#  excludes null, nor outside SPARK code.
run_json_pair "$dereferences" tests/verification_dereferences
for operation in "Ok_G'Length" "Ok_P'Length" "Ok_S (Ok_S'First .. Ok_S'Last)" \
  "Ok_S'First" "Ok_S'Last" Ok_C.Value "Ok_W.Buffer'Length" Ok_W.Buffer.all \
  "Ok_W.Buffer'First" "Ok_W.Buffer (Ok_W.Buffer'Last)" "Ok_W.Buffer'Last" \
  "Ok_B.Buffer'Length" "Taken'Length" "Bad_S.Items (1).View'First"
do
   must_prove "$dereferences" pointer-dereference "$operation" \
     external-prover "a dereference of an access value that is not null"
done
for operation in "Bad_O'Length" "Bad_U'Length" Bad_C.all \
  "Bad_B.Buffer'Length" "Bad_K.Buffer'Length" "Bad_M.Buffer'Length" \
  "Bad_S.Items (1).View'Last"
do
   must_not_prove "$dereferences" pointer-dereference "$operation" \
     "a dereference of an access value that may be null"
done
if grep -F '"kind": "pointer-dereference"' "$dereferences" |
  grep -F "\"operation\": \"Sure_B'Length\"" >/dev/null
then
   echo "a dereference check raised for a subtype that excludes null" >&2
   exit 1
fi
run_json "$dereferences_ada" tests/verification_dereferences_ada.adb
if grep -F '"kind": "pointer-dereference"' "$dereferences_ada" >/dev/null
then
   echo "a dereference check raised outside SPARK code" >&2
   exit 1
fi

#  Pieces of the scalar VC language: an operator a declaration defines,
#  called where Libadalang takes an abstract function for it; T'Pos and
#  T'Val; X'Constrained of a component; F'Result; a mask of low bits and a
#  power of known operands; Interfaces.Shift_Right and Shift_Left. The
#  claims of the Ok_* subprograms are proved, those of the Bad_* ones not.
#  GNATprove agrees (tests/run_gnatprove_differential.sh) but on
#  Bad_Aliased, which it proves.
run_json_pair "$translation_pieces" tests/verification_translation_pieces
must_prove "$translation_pieces" assertion 'D = Len (A) - Len (B)' \
  external-prover "an operator a declaration defines"
must_prove "$translation_pieces" assertion "A - B <= Idx'Last - 1" \
  external-prover "an operator settled by the other operand"
must_not_prove "$translation_pieces" assertion 'D = Len (A) - Len (B) + 1' \
  "a false claim about an operator a declaration defines"
must_prove "$translation_pieces" postcondition 'P <= 2' external-prover \
  "T'Pos"
must_not_prove "$translation_pieces" postcondition 'P <= 1' "T'Pos"
must_prove "$translation_pieces" postcondition 'C = Green' external-prover \
  "T'Val"
for operation in 'Reset (O.Inner.Plain)' 'Reset (H.Same)'; do
   must_prove "$translation_pieces" precondition "$operation" \
     external-prover "X'Constrained of an unconstrained component"
done
for operation in 'Reset (H.Fixed)' 'Reset (H.Named)' \
  'Reset (H.Aliased_Part)'
do
   must_not_prove "$translation_pieces" precondition "$operation" \
     "X'Constrained of a constrained or aliased component"
done
for operation in "Ok_Next'Result = X + 1" "Ok_Half'Result <= X" \
  "Ok_Negation'Result = not B"
do
   must_prove "$translation_pieces" postcondition "$operation" \
     external-prover "F'Result"
done
for operation in "Bad_Next'Result = X" "Bad_Split'Result = 1"; do
   must_not_prove "$translation_pieces" postcondition "$operation" \
     "a false claim about F'Result"
done
must_prove "$translation_pieces" range-check 'Y and 16#FF#' external-prover \
  "a mask of low bits"
must_not_prove "$translation_pieces" range-check 'Y and 16#1F0#' \
  "a mask that is not of low bits"
must_not_prove "$translation_pieces" postcondition 'R <= 100' \
  "a false claim about a mask of low bits"
must_prove "$translation_pieces" postcondition 'R * 2 ** 8 <= Y' \
  external-prover "a power of known operands"
must_prove "$translation_pieces" range-check 'Shift_Right (Y, 24)' \
  external-prover "Interfaces.Shift_Right"
must_not_prove "$translation_pieces" range-check 'Shift_Right (Y, 16)' \
  "a false claim about Interfaces.Shift_Right"
must_prove "$translation_pieces" postcondition 'R mod 2 = 0' \
  external-prover "Interfaces.Shift_Left"
must_not_prove "$translation_pieces" postcondition 'R < 128' \
  "a false claim about Interfaces.Shift_Left"

#  FP-131: a formal object of mode in is a constant, so X'Constrained is
#  True of it and of its components.
run_json_pair "$fp131" tests/verification_fp131_formal_object
must_not_prove "$fp131" assertion "not Whole'Constrained" FP-131
must_not_prove "$fp131" assertion "not Outer.Part'Constrained" FP-131

#  What a subprogram takes from outside it is the caller's to initialize,
#  and raised at the call; a call of SPARK code gives a global its contract
#  lists as Output a value and takes none away; records and arrays are
#  followed part by part. The negative side is the mutation campaign
#  (verification_mutation_outside_objects).
run_json_pair "$outside_objects" tests/verification_outside_objects
for operation in 'Read_Shared reads Shared' 'Keep_Shared reads Shared' \
  'Shared_Value reads Shared' 'Inner reads Local'
do
   must_prove "$outside_objects" initialization-check "$operation" \
     flow-analysis "an object a call reads"
done
for operation in Shared Seeded Local; do
   must_prove "$outside_objects" initialization-check "$operation" \
     flow-analysis "an object a subprogram takes from outside"
done
for operation in By_Assignment By_Actuals Deep Extended_Value Partly \
  Filled Backward Indexed Field Unset R Taken Unlisted Slice_Index
do
   must_prove "$outside_objects" initialization-check "$operation" \
     flow-analysis "parts of an object"
done

#  What a statement does not touch stays known, and what names a value says
#  what is known of it (verification_parts_kept). The claims that do not
#  follow are verification_mutation_parts_kept.
run_json_pair "$parts_kept" tests/verification_parts_kept
for operation in 'Ctx.First = 3' 'Ctx.Cursor (F_B).State = 7' 'Tmp.X = 1'; do
   must_prove "$parts_kept" assertion "$operation" external-prover \
     "parts kept"
done
for operation in 'Needs_B (F)' 'Needs_Late (F)' 'Needs_Small (N)' \
  'Needs_Other (N)' + - 'Ready (Ctx.Cursor)' 'Log (S (2 .. 5))' \
  'Log_Nothing (S (1 .. 0))'
do
   must_prove "$parts_kept" precondition "$operation" external-prover \
     "parts kept"
done

#  FP-135: a formal of a constrained array subtype slides its actual to its
#  own bounds. Nothing of the elements of the one is known of the elements
#  of the other with the same indexes, but where the actual is of that very
#  subtype.
run_json_pair "$fp135" tests/verification_fp135_sliding_formal
must_not_prove "$fp135" assertion 'First_Of (Slid) = 20' FP-135
must_not_prove "$fp135" assertion 'Slid (1) = 20' FP-135
must_not_prove "$fp135" precondition 'Needs_Twenty (Slid)' FP-135
must_prove "$fp135" assertion 'First_Of (A) = 20' external-prover FP-135
must_prove "$fp135" precondition 'Needs_Twenty (A)' external-prover FP-135

#  FP-137: a check of a postcondition is decided in the state of the exit,
#  not by what X'Old brings in of the state on entry.
run_json_pair "$fp137" tests/verification_fp137_post_old
must_not_prove "$fp137" division-by-zero 'Divisor' FP-137
must_not_prove "$fp137" index-check 'Slot' FP-137
must_not_prove "$fp137" range-check 'Count' FP-137
for operation in 'Get (Element_Ctx)' 'Get (Whole_Ctx)' 'Get (Update_Ctx)'; do
   must_not_prove "$fp137" precondition "$operation" FP-137
done
must_prove "$fp137" precondition 'Get (Kept_Ctx)' external-prover FP-137
must_prove "$fp137" division-by-zero 'Kept_Divisor' abstract-interpretation FP-137
must_prove "$fp137" index-check 'Kept_Slot' abstract-interpretation FP-137
#  One obligation for a call: at the call, with its actuals.
if grep -F '"kind": "precondition"' "$fp137" |
  grep -F '"operation": "Get"' >/dev/null
then
   echo "a call with actuals has an obligation of its own at its name" >&2
   exit 1
fi
must_prove "$fp137" precondition 'Cells_Of (Indexed_Ctx)' external-prover FP-137
if ! grep -F '"kind": "postcondition"' "$fp137" |
  grep -F '"operation": "Cells_Of (Indexed_Ctx) (1) > 0"' >/dev/null
then
   echo "an index into what a call returns cost the subprogram its" \
     "postcondition" >&2
   exit 1
fi

#  An operator a generic unit hides behind an abstract function calls the
#  function of its symbol that takes the operands. Its precondition is
#  checked at the operator, the formals taken by position, and the checks
#  of the arithmetic stay: in an instance GNAT may call the predefined
#  operator of the actual. The operand of a conversion whose operands are
#  both of the formal type calls that operator there, and has no
#  precondition.
run_json_pair "$operator_calls" tests/verification_operator_calls
for line in 8 14 24; do
   if ! grep -F '"kind": "precondition", "status": "proved-safe"' \
     "$operator_calls" |
     grep -F '"file": "tests/verification_operator_calls.adb", '"\"line\": $line," \
       >/dev/null
   then
      echo "the precondition of the operator at line $line is no longer" \
        "proved" >&2
      exit 1
   fi
done
must_prove "$operator_calls" integer-overflow 'I + 9' external-prover \
  'operator calls'
if grep -F '"kind": "precondition"' "$operator_calls" |
  grep -F '"file": "tests/verification_operator_calls.adb", "line": 29,' \
    >/dev/null
then
   echo "the conversion of an operation on the formal type has a" \
     "precondition no instance asks" >&2
   exit 1
fi

#  A call of a renaming asks what the subprogram it renames asks, whose
#  formals take the renaming's by position, through renamings of renamings.
run_json_pair "$renamed_contracts" tests/verification_renamed_contracts
for operation in 'Same (X, 4)' 'Crossed (X, 4)' 'Twice (X, 4)'; do
   must_prove "$renamed_contracts" precondition "$operation" \
     contract-transfer 'renamed contracts'
done

#  In SPARK code an element of an array read at whatever index is a value
#  of the subtype of the array's components.
run_json_pair "$element_ranges" tests/verification_element_ranges
must_prove "$element_ranges" range-check 'X (K)' abstract-interpretation \
  'element ranges'

#  A loop invariant that does not lead its loop holds on entry and after
#  every iteration where the state it stands in, which assumes nothing of
#  it, proves it.
run_json_pair "$body_invariants" tests/verification_body_invariants
for kind in loop-invariant-initialization loop-invariant-preservation; do
   must_prove "$body_invariants" "$kind" 'X = 5' abstract-interpretation \
     'invariants in the body'
   must_prove "$body_invariants" "$kind" 'X in 1 .. 10' external-prover \
     'invariants in the body'
   must_prove "$body_invariants" "$kind" 'Y = A + K' external-prover \
     'invariants in the body'
done
#  Otherwise the loop is cut where the invariant stands.
for kind in loop-invariant-initialization loop-invariant-preservation; do
   must_prove "$body_invariants" "$kind" 'S = K' external-prover \
     'a loop cut where its invariant stands'
done
for operation in 'N + C + 1 = 10' 'C + N + 1 = 10' 'N + 1 + C = 10'; do
   must_prove "$body_invariants" loop-invariant-initialization \
     "$operation" abstract-interpretation \
     'a loop cut where its invariant stands'
   must_prove "$body_invariants" loop-invariant-preservation "$operation" \
     external-prover 'a loop cut where its invariant stands'
done
#  The walk of the cut knows a proof pragma it passes where it stands, as
#  the rest of the analysis does: S <= K is kept through the Assume only.
#  GNATprove proves both; with T in 0 .. 2 neither (mutation
#  cut-invariant-assumed).
must_prove "$body_invariants" loop-invariant-initialization 'S <= K' \
  abstract-interpretation 'a loop cut that knows the pragmas on its way'
must_prove "$body_invariants" loop-invariant-preservation 'S <= K' \
  external-prover 'a loop cut that knows the pragmas on its way'

#  An element at an index whose value is not known is the element at that
#  index of the contents of the array's value: a quantified precondition,
#  one at that index, a predicate of the array's subtype or of a formal the
#  array was the actual of, and X'Old speak of it. An element at a known
#  index is the element of the contents there. What makes each wrong is in
#  verification_mutation_array_contents and _array_aliases.
run_json_pair "$array_contents" tests/verification_array_contents
for operation in 'Q (K)' 'P (K)' 'R (K)' 'H (I - 16)' 'T (K)' 'L (K)' \
  'O (K)' 'M (K + 2)' 'F.A (K)' 'X (K)' 'V (K)' 'N (K)' 'Nk (3)' 'D (K)' \
  'W (K)'
do
   must_prove "$array_contents" range-check "$operation" external-prover \
     'the contents of arrays'
done
for operation in 'A (K) in 0 .. 100' 'for some I in Index => A (I) <= 100'
do
   must_prove "$array_contents" assertion "$operation" external-prover \
     'the contents of arrays'
done
must_prove "$array_contents" postcondition "E'Old (K) in 0 .. 100" \
  external-prover 'the contents of arrays'

#  A store into an element gives the array the contents of before with
#  that element; an aggregate, a copy or 'Update gives it the contents they
#  say. What makes each wrong is in verification_mutation_array_stores.
run_json_pair "$array_stores" tests/verification_array_stores
for operation in 'A1 (I)' 'A2 (3)' 'A3 (K)' 'A4 (I)' 'A5 (K)' 'R6.A (K)' \
  'A8 (K)' 'G1 (K)' 'G2 (K)' 'G3 (K)' 'G4 (K)' 'G5 (K)' 'G6 (K)' 'G7 (K)' \
  'H1 (K)' 'H2 (J)' 'H3 (K)' 'Sy (K)'
do
   must_prove "$array_stores" range-check "$operation" external-prover \
     'stores into arrays'
done
for operation in 'F7 (J)' 'not F9 (K)'; do
   must_prove "$array_stores" assertion "$operation" external-prover \
     'stores into arrays'
done
for operation in "A9 (K) = A9'Old (K)" 'B1 (I) in 1 .. 51'; do
   must_prove "$array_stores" postcondition "$operation" external-prover \
     'stores into arrays'
done

#  FP-138: the predicate of a formal's array subtype was taken of an actual
#  that slides to its bounds, element by element at the same indexes.
run_json_pair "$fp138" tests/verification_fp138_predicate_slide
must_not_prove "$fp138" range-check 'X (1)' FP-138
must_not_prove "$fp138" range-check 'U (K)' FP-138
must_prove "$fp138" range-check 'Z (K)' external-prover FP-138

#  FP-139: an invariant's preservation was checked with the loop parameter
#  at the value it had where the step to the next one could not be told:
#  over "T range L .. H", and over a range with a bound the loop may change.
run_json_pair "$fp139" tests/verification_fp139_loop_step
must_not_prove "$fp139" loop-invariant-preservation \
  'X = I32 (I) or else I = 0' FP-139
must_not_prove "$fp139" loop-invariant-preservation \
  'X = I32 (I) + 1 or else I = 0' FP-139
must_prove "$fp139" loop-invariant-preservation 'X = I32 (I)' \
  external-prover FP-139

#  FP-141: the value written to an element of an array, or to the whole
#  array, was translated in the state before the write, where a read of an
#  element could give the element its first symbol, which the state after
#  the write then took for the element's value: "Bump (2) := Bump (2) + 1"
#  made Bump (2) equal to itself plus one, and both "Bump (2) = 6" and
#  "Bump (2) = 5" were proved. GNATprove proves the first of each pair
#  below and refutes the second.
run_json_pair "$fp141" tests/verification_fp141_element_symbols
for operation in 'Bump (2) = 5' 'Swap (1) = 1' 'Holder.C (2) = 5' \
  'Wide (3) = 5'
do
   must_not_prove "$fp141" assertion "$operation" FP-141
done
for operation in 'Bump (2) = 6' 'Swap (1) = 2' 'Wide (I) = 6' \
  'Keep (3) = 5' 'Keep (2) = 6'
do
   must_prove "$fp141" assertion "$operation" external-prover FP-141
done

#  Arrays in loops: what the precondition says of an array the loop does
#  not write holds all through it, a quantified invariant at the start or at
#  the end of the body is proved and assumed, X'Loop_Entry is X where the
#  loop was entered, and where a loop over a range that is never empty is
#  left by its head what holds is what holds at the end of its last
#  iteration. What makes each wrong is in verification_mutation_array_loops.
run_json_pair "$array_loops" tests/verification_array_loops
for operation in 'for all K in Index range 0 .. I - 1 => A (K) = 0' \
  'for all J in Index range 0 .. I => R (J) in Limb' \
  "for all K in Index range I .. 15 => A (K) = A'Loop_Entry (K)" \
  'T in 0 .. 100 * I32 (I)' 'for all K in Index => B (K) in Small' \
  "X = X'Loop_Entry" 'X = I32 (I)'; do
   must_prove "$array_loops" loop-invariant-preservation "$operation" \
     external-prover 'arrays in loops'
done
for operation in 'T + A (I)' 'R (3)' 'A (12)' 'B (5)'; do
   must_prove "$array_loops" range-check "$operation" external-prover \
     'arrays in loops'
done
must_prove "$array_loops" integer-overflow 'T + A (I)' external-prover \
  'arrays in loops'
must_prove "$array_loops" assertion 'for all J in Index => R (J) in Limb' \
  external-prover 'arrays in loops'
for operation in '(for all K in Index => A (K) = 0)' 'X = 16' 'X = -1'; do
   must_prove "$array_loops" postcondition "$operation" external-prover \
     'arrays in loops'
done

#  Arrays of records: each scalar component of the elements has contents of
#  its own, read and written at any index; an element write keeps the other
#  elements, '"'"'Update the components it does not name; elements compare
#  component by component, through a call'"'"'s frame and a loop over an
#  enumeration with X'"'"'Loop_Entry. What makes each wrong is in
#  verification_mutation_array_records.
run_json_pair "$array_records" tests/verification_array_records
for operation in 'C (F_A).St = S_Valid and C (F_B).St = S_Well_Formed' \
  'X.Cur (F_A).St = S_Valid and X.Cur (F_A).First = 3 and X.Cur (F_C).St = S_Well_Formed and X.Cur (F_C).Last = 7' \
  'X.Cur2 (F_A).St = S_Valid and X.Cur (F_A).First = 0' \
  'X.Cur (F_A).St = S_Valid and X.Cur (F).St = S_Invalid' \
  'X.Cur (F_A).St = S_Valid and X.Cur (F_B).Last = 4 and X.A (F_B) = 7' \
  'X.Cur (F_A).St = S_Valid and X.Len = 5' \
  "X.Len = X.B'Old and X.B = X.Len'Old" \
  'First.Cur (F_A).St = S_Valid and Second.Cur (F_A).St = S_Invalid'; do
   must_prove "$array_records" postcondition "$operation" external-prover \
     'arrays of records'
done
for kind in loop-invariant-initialization loop-invariant-preservation; do
   must_prove "$array_records" "$kind" \
     "(for all F in Field => (if F <= L then X.Cur (F) = X.Cur'Loop_Entry (F) else X.Cur (F).St = S_Invalid))" \
     external-prover 'arrays of records'
done
must_prove "$array_records" precondition 'Need_Valid (X, F)' external-prover \
  'arrays of records'

#  An array given to an array subtype -- the operand of a conversion, the
#  initial value of an object, an assigned value -- has no range check as a
#  scalar has: its length and the bounds of a slice are what is checked, and
#  the check of each slice here is proved.
run_json_pair "$array_values" tests/verification_array_values
for operation in 'N (0 .. 15)' 'N (2 .. 9)' 'N (4 .. 19)'; do
   if grep -F '"kind": "range-check"' "$array_values" |
     grep -F "\"operation\": \"$operation\"" >/dev/null
   then
      echo "array values: a range check of the array $operation as a scalar" >&2
      exit 1
   fi
done
if [ "$(grep -F '"kind": "range-check"' "$array_values" |
        grep -F '"operation": "N"' |
        grep -c -F '"status": "proved-safe"')" -ne 4 ]
then
   echo "array values: the check of a slice no longer proves" >&2
   exit 1
fi
#  An object declared with a slice has its bounds; one declared with a
#  concatenation starts where its left operand does.
for operation in "Head'Length = 8" "Literal'First = 1" "Char'First = 1" \
  "Image'First = 1"; do
   must_prove "$array_values" assertion "$operation" external-prover \
     'bounds of an array value'
done

#  A loop that resets the elements of an array of records from a field on:
#  what the precondition says of the elements on entry reaches the loop head
#  through the contents of Ctx.Cursors'Loop_Entry, the prefix of a
#  'Loop_Entry is decided where the loop is entered, and the end of the loop
#  keeps what the frame invariant says. What makes each wrong is in
#  verification_mutation_loop_entry_records.
run_json_pair "$loop_entry_records" tests/verification_loop_entry_records
for kind in loop-invariant-initialization loop-invariant-preservation; do
   for operation in "Field_First (Ctx, Fld) = Field_First (Ctx, Fld)'Loop_Entry" \
     "(for all F in Field => (if F <= Fld_Loop then Ctx.Cursors (F) = Ctx.Cursors'Loop_Entry (F) else Invalid (Ctx, F)))"
   do
      must_prove "$loop_entry_records" "$kind" "$operation" external-prover \
        'elements through a loop'
   done
done
must_prove "$loop_entry_records" assertion 'L >= F_B and then L <= F_C' \
  external-prover 'enumeration subtypes'
if [ "$(grep -F '"kind": "precondition"' "$loop_entry_records" |
        grep -F '"operation": "Field_First (Ctx, Fld)"' |
        grep -c -F '"status": "proved-safe"')" -ne 4 ]
then
   echo "elements through a loop: a precondition of Field_First is no longer" \
     "proved on entry, at the head or after the loop" >&2
   exit 1
fi

#  What a call of a generic formal subprogram asks is what each instance
#  gives it asks: proved when every instance proves it, whatever the names
#  of the formals, and for a generic unit inside a generic unit, which has
#  the actuals of both. What is proved of an actual is not proved of another
#  (verification_mutation_formal_contracts), nor is an actual that asks in a
#  way that is not an aspect Pre taken to ask nothing.
run_json_pair "$formal_contracts" tests/verification_formal_contracts
for operation in 'Plain (V, 2)' 'Plain (N => 2, V => V)' 'Plain (V, K)' \
  'Mixed (V, 5)' 'Cross (Value, 2)' 'Picked (V, 0)' 'Step (V, 1)' \
  'Step (V, K + 1)' 'Twice (V, 2)' 'Rot (V, Steps)'
do
   must_prove "$formal_contracts" precondition "$operation" \
     contract-transfer "formal contracts"
done
run_json_pair "$formal_contracts_broken" \
  tests/verification_mutation_formal_contracts
for operation in 'Some_Hold (V, 5)' 'Some_Hold (V, K)' 'Free_Beside (V, K)' \
  'Cross (0, K)' 'Picked (V, 3)' 'By_Other (V, 2)' 'By_Class (V, 2)' \
  'By_Instance (V, 2)' 'Twice (V, 5)' 'Step (V, 7)' 'Rot (V, Steps)' \
  'Rot (V, 7)' 'Default (V, 2)'
do
   must_not_prove "$formal_contracts_broken" precondition "$operation" \
     "formal contracts"
done

#  An object with relaxed initialization has a value in every part where it
#  is given a value that has, and where a condition known to hold says
#  X'Initialized of the whole object: a precondition, an assumption, under
#  "and then" or a double "not". A whole copy into a relaxed object reads no
#  value, and a relaxed out parameter is not checked at exit. GNATprove
#  agrees on each; verification_mutation_relaxed_initialization has the
#  reads it refutes (FP-140) and the conditions that say nothing of the
#  whole object.
run_json_pair "$relaxed_initialization" tests/verification_relaxed_initialization
for operation in Given Typed First Second Hoped Twice Counter Set; do
   must_prove "$relaxed_initialization" initialization-check "$operation" \
     flow-analysis 'relaxed initialization'
done
must_prove "$relaxed_initialization" assertion "Whole'Initialized" \
  abstract-interpretation 'relaxed initialization'
must_prove "$relaxed_initialization" postcondition "Filled'Initialized" \
  abstract-interpretation 'relaxed initialization'
for operation in Origin Target Filled; do
   if grep -F '"kind": "initialization-check"' "$relaxed_initialization" |
     grep -F "\"operation\": \"$operation\"" >/dev/null
   then
      echo "relaxed initialization: an initialization check of $operation," \
        "which SPARK does not ask" >&2
      exit 1
   fi
done

#  The elements of an array with relaxed initialization: an element given
#  a value of a scalar type has one, a slice given a full value has one in
#  every element, and so has a slice passed to an out parameter that has a
#  value on return; X'Initialized of an element, a slice or the whole array
#  follows, so does a read of an element, and so does what a precondition,
#  an assertion or a loop invariant says of X (I)'Initialized, also inside
#  a quantified expression. GNATprove proves each;
#  verification_mutation_relaxed_elements has what it does not.
run_json_pair "$relaxed_elements" tests/verification_relaxed_elements
for operation in Row Given_Rows Band Lane Ranged; do
   must_prove "$relaxed_elements" initialization-check "$operation" \
     external-prover 'relaxed elements'
done
for operation in "Row (1)'Initialized" "Row (1 .. 2)'Initialized" \
  "Row'Initialized" "Band (1 .. 2)'Initialized" \
  "Strip (0 .. 1)'Initialized" "Strip'Initialized" \
  "Lane (1 .. 3)'Initialized" "Spot (At_Index)'Initialized"
do
   must_prove "$relaxed_elements" assertion "$operation" external-prover \
     'relaxed elements'
done
must_prove "$relaxed_elements" loop-invariant-preservation \
  "for all K in 1 .. I => Lane (K)'Initialized" external-prover \
  'relaxed elements'

#  A record that holds an access value, as RecordFlux contexts do: the
#  bounds of the array an access value designates are functions of that
#  value, an access formal of an expression function stands for its actual,
#  a write of an access value (null among them) keeps what is known of the
#  rest, and a quantified expression over a few values whose body gives a
#  record formal the element at the parameter is taken value by value. The
#  predicate check of each write follows from the predicate on entry.
#  GNATprove proves each; verification_mutation_access_contexts has what it
#  does not.
run_json_pair "$access_contexts" tests/verification_access_contexts
for operation in Taken Cleared Verified Placed \
  "Updated'Update (Verified_Last => L, Written_Last => L)"
do
   must_prove "$access_contexts" predicate-check "$operation" \
     external-prover 'access contexts'
done
for operation in "Holder.Buffer'Length > 0" \
  "for some F in Field => Well_Formed (Placed.Cursors (F))"
do
   must_prove "$access_contexts" assertion "$operation" external-prover \
     'access contexts'
done
must_prove "$access_contexts" range-check "Holder.Buffer'Last" \
  external-prover 'access contexts'
for operation in 'not Has_Buffer (Taken)' 'Last = Holder.Buffer_Last'; do
   if ! grep -F '"kind": "postcondition", "status": "proved-safe", "method": "external-prover"' \
     "$access_contexts" | grep -F "\"operation\": \"$operation" >/dev/null
   then
      echo "access contexts: postcondition '$operation' no longer proves" >&2
      exit 1
   fi
done

#  Discriminant checks: a component of a variant part read, written or
#  given as an actual under what selects its variant (an if, an else, an
#  "and then", a case alternative, a precondition, a return on the other
#  variant, a call that cannot change a discriminant), an out parameter's
#  discriminants, a private type's partial and full views, and the
#  assignment of a record with discriminants to what is not constrained or
#  keeps them. GNATprove proves each; verification_mutation_discriminants
#  has what does not hold.
run_json_pair "$discriminants" tests/verification_discriminants
for operation in Item_If.X Item_If.Y Item_Pre.X Item_Call.X Opt_Ret.V \
  Hold.O.V Local.V Item_Out.X Item_Out.Y Chan_Pre.Ssl Chan_Out.Ssl \
  Chan_Out.Client Opt_And.V Item_Case.X Item_Case.Y Chan_Valid.Result \
  'Hold.O := (Exists => True, V => 1);' \
  'Local := (Exists => True, V => 5);' 'Ctx_Init := (F, L, 0);' \
  "Ctx_Upd := Ctx_Upd'Update (Cur => 1);" \
  'Ctx_Same := (Ctx_Same.First, Ctx_Same.Last, F);' \
  'Hold_Tmp.O := Saved;' 'Opt := (Exists => True, V => 1);' \
  "(Last => Data'Length, Data => Data, Fmt => Fmt)" \
  '(Exists => True, V => V)'
do
   must_prove "$discriminants" discriminant-check "$operation" \
     external-prover 'discriminants'
done

#  FP-142: the discriminants of a function's value, and those of a global
#  nothing gives on entry, are not known: the assignment to a constrained
#  object holds or not, it is never a definite error (GNATprove proves
#  both; the goal "not Target'Constrained" alone was refuted and reported
#  as one).
for operation in 'Made (V)' 'Made (Shared.V)'; do
   found=$(grep -F '"kind": "discriminant-check"' "$discriminants" |
     grep -F "\"operation\": \"$operation\"" || true)
   if [ -z "$found" ]; then
      echo "discriminants: no discriminant-check for '$operation'" >&2
      exit 1
   fi
   if printf '%s\n' "$found" | grep -F '"status": "definite-error"' >/dev/null
   then
      echo "discriminants: false definite error for '$operation'" >&2
      exit 1
   fi
done

#  Configure declares a local of a type whose objects run code declared
#  elsewhere (an Unbounded_String in a variant): in SPARK code that code
#  sees none of the subprogram's objects, and what is known of them stands.
for operation in Chan.Client Choice.Level Chan.Result Chan.Ssl \
  Chan.Attached.V 'Chan.Attached := (Exists => False);' \
  'Choice := (Named => False, Level => 1);'
do
   must_prove "$discriminants" discriminant-check "$operation" \
     external-prover 'implicit code declared elsewhere'
done

#  Resource leaks: the owning parts of an assignment's target, of an out
#  actual, and of a local wherever its scope ends (a goto among the ways
#  out), null or moved -- an out parameter on entry, a local declared
#  without a value, a move, a precondition, a postcondition, Free and an
#  instance of Ada.Unchecked_Deallocation; and a value that moves the
#  target's own parts. GNATprove proves each;
#  verification_mutation_resource_leaks has what does not hold.
run_json_pair "$resource_leaks" tests/verification_resource_leaks
for operation in 'Ctx := (Buffer => Buffer, Last => 0);' \
  'Buffer := Ctx.Buffer;' 'Ctx.Buffer := null;' 'Ctx.Buffer := Buffer;' \
  'Ctx.Buffer := Update_Buffer;' 'O.Inner := Step_Tmp;' \
  'M.Slot.S1 := Stop_1;' 'M.Slot.S2 := Stop_2;' 'Start_1 := M.Slot.S1;' \
  Step_Tmp Switch_Buffer Data_Buffer Update_Buffer Elem Sdu M.Slot M.A M.B \
  Start_1 Start_2 Stop_1 Stop_2 Enc_Cxt Enc_Buf Join_Buffer Direct_Buffer
do
   must_prove "$resource_leaks" resource-leak "$operation" external-prover \
     'resource leaks'
done
for operation in "Ctx := Ctx'Update (Last => 1);" 'Ctx := (Ctx.Buffer, 2);' \
  'Ctx := (Buffer => Ctx.Buffer, Last => 0);'
do
   must_prove "$resource_leaks" resource-leak "$operation" flow-analysis \
     'value that moves the target'
done

#  An access value or a record has no range to check: none is raised.
if grep -F '"kind": "range-check"' "$resource_leaks" |
  grep -E '"operation": "(null|\(Buffer => |Ctx\.Buffer"|new )' >/dev/null
then
   echo "resource leaks: a range check on an access value or a record" >&2
   exit 1
fi

#  Runtime checks where GNATprove raises and proves them: a division by a
#  static value in a predicate, a default initial condition and a contract
#  case; a 'Length the other operand's type converts; the bounds of the
#  range constraint of a quantified expression and of a for loop (the
#  range is reported with its parameter); the value a function returns;
#  the arithmetic of a loop invariant, in each state it is evaluated in,
#  while another invariant of the loop is not proved.
#  verification_mutation_contract_checks has what does not hold.
run_json_pair "$contract_checks" tests/verification_contract_checks
for operation in 8 "Byte'Size" 16; do
   must_prove "$contract_checks" division-by-zero "$operation" \
     static-evaluation 'static divisor in a contract'
done
for operation in "Data'Length" 'K1 in Index_16 range 1 .. I' \
  'K2 in Index_16 range 3 .. I' 'K7 in Index_64 range 0 .. J' \
  'K8 in Index_64 range J + 1 .. 63' 'F1 in Natural range 0 .. Count - 1' \
  'X / 2 + 1'
do
   must_prove "$contract_checks" range-check "$operation" \
     abstract-interpretation 'contract checks'
done
for operation in 'K9 in Index_16 range 0 .. I + J' \
  "K10 in N32 range X'First .. I" \
  '(Ctx.Verified_Last - Ctx.First + 1)' '(Ctx.Last_Read - Ctx.Start + 1)'
do
   must_prove "$contract_checks" range-check "$operation" external-prover \
     'contract checks'
done
must_prove "$contract_checks" integer-overflow 'Offset + Remaining' \
  external-prover 'overflow in a loop invariant'

#  The frame of a loop: what is known of an object a loop does not write
#  holds in the loop and after it (an outer invariant inside an inner
#  loop, a fact across a for loop); a bound of a for loop's range that the
#  loop does not write keeps its value on entry; the bounds of a non-null
#  designated array belong to its index subtype; T'Min and T'Max; a call
#  whose actual is a slice writes the array, not what the bounds read; a
#  loop summarized by its proved invariants keeps what holds on every
#  iteration. GNATprove 16.1.0 proves each. verification_mutation_loop_frame
#  has what does not hold: an object the loop assigns, passes as an in out
#  actual, writes through a nested procedure or a renaming, or in a while
#  loop; elements the loop writes; a bound the loop writes; a designated
#  array that may be null, the second dimension of one; 'Max of two
#  values; an index variable that is an actual of its own; an object a
#  summarized loop writes.
run_json_pair "$loop_frame" tests/verification_loop_frame
for operation in "Data'First + Offset + I" "A'First + I" "B'First + I" \
  "Digest'First + Offset"
do
   must_prove "$loop_frame" index-check "$operation" external-prover \
     'loop frame'
done
for operation in 'K + RK' "Natural'Min (Left, 4)" 'Left - Step' \
  '(P'"'"'First)' 'Offset + Rate' 'Remaining - Rate' 'Offset + 8'
do
   must_prove "$loop_frame" range-check "$operation" external-prover \
     'loop frame'
done
#  Each Digest'Length, those in the invariants of the two summarized loops
#  included, which the head of such a loop knows only from the
#  precondition (Digest'Last < Natural'Last).
if grep -F '"kind": "range-check"' "$loop_frame" |
  grep -F '"operation": "Digest'"'"'Length"' |
  grep -vF '"status": "proved-safe"' >/dev/null
then
   echo "loop frame: a summarized loop lost what holds on every" \
     "iteration (Digest'Length)" >&2
   exit 1
fi
must_prove "$loop_frame" integer-overflow 'Offset + Remaining' \
  external-prover 'loop frame: a slice actual'
must_prove "$loop_frame" loop-invariant-preservation \
  "Offset + Remaining = Digest'Length" external-prover \
  'loop frame: a slice actual'
run_json_pair "$loop_frame_broken" tests/verification_mutation_loop_frame
for operation in 'K + RA' 'K + RP' 'K + RN' 'K + RM' 'K + RW' 'I' \
  "Natural'Max (A, B) - A" 'Offset' 'X' '(P'"'"'First)' \
  '(P'"'"'First (2))' 'A (0)'
do
   must_not_prove "$loop_frame_broken" range-check "$operation" \
     'loop frame: mutation'
done

#  What a contract reaches: the precondition of a generic subprogram, which
#  its declaration names in its own names, holds in the body; the predicate
#  of the subtype of a component of a parameter holds of that part on
#  entry (a component of a component, one of a private type whose full
#  view has it); an expression function called through a renaming is the
#  one it renames; a power whose exponent is a formal bound to a numeral
#  is a number. GNATprove 16.1.0 proves each.
#  verification_mutation_contract_reach has what does not hold: a
#  precondition that does not give what the body needs, a predicate that
#  allows Low = High, a component without one, a value that needs five
#  bits, a renaming whose formals are named in another order, a modular
#  power that wraps to 0.
run_json_pair "$contract_reach" tests/verification_contract_reach
must_prove "$contract_reach" precondition 'Half (X)' external-prover \
  'contract reach: generic precondition'
must_prove "$contract_reach" range-check 'X' abstract-interpretation \
  'contract reach: generic precondition'
for operation in 'H.P.High - H.P.Low' 'O.H.P.High - O.H.P.Low'; do
   must_prove "$contract_reach" integer-overflow "$operation" \
     external-prover 'contract reach: component predicate'
   must_prove "$contract_reach" range-check "$operation" external-prover \
     'contract reach: component predicate'
done
must_prove "$contract_reach" range-check 'S.W.Last - S.W.First' \
  external-prover 'contract reach: component predicate of a full view'
must_prove "$contract_reach" precondition 'Store (Base_Integer (N))' \
  external-prover 'contract reach: renamed expression function, power'
run_json_pair "$contract_reach_broken" \
  tests/verification_mutation_contract_reach
for operation in 'Half (X)' 'Store (Base_Integer (N))' \
  'Need_Positive (Swapped (3, 10))' 'Need_Nonzero (Power (8))'
do
   must_not_prove "$contract_reach_broken" precondition "$operation" \
     'contract reach: mutation'
done
for operation in 'H.L.High - H.L.Low' 'H.P.High - H.P.Low'; do
   must_not_prove "$contract_reach_broken" range-check "$operation" \
     'contract reach: mutation'
done

#  The generic units of an imported project that SPARK code of the run
#  instantiates: their proof obligations are part of the run, as they are
#  for GNATprove, and nothing in them is reported. A generic package
#  instantiated in one with Always_Terminates must terminate; a call to a
#  generic formal subprogram returns when the subprogram that every
#  instantiation gives it does; a null default returns; a <> default takes
#  the subprogram of its name visible at the instantiation. Each case is a
#  project of its own, since -P analyzes all the sources of the project.
#  GNATprove 16.1.0 proves every check of the good project, and reports
#  the termination of Irreflexive in the spin project and the data
#  dependencies of Lt in the counter and homograph projects.
run_imported_generics()
{
   status=0
   "$analyzer" -P "tests/verification_imported_generics/$1.gpr" --verify \
     -q --format=json --output="$imported_generics" >/dev/null 2>&1 ||
     status=$?
   if [ "$status" -gt 1 ]; then
      echo "verification run failed for the imported-generics $1 project" \
        "with status $status" >&2
      exit "$status"
   fi
}
run_imported_generics good
for operation in Irreflexive Lt Key_Reflexive Key_Symmetric Lt_Irreflexive \
  Is_Sorted
do
   must_prove "$imported_generics" termination "$operation" flow-analysis \
     'imported generics'
done
for operation in 'Global of Irreflexive' 'Global of Lt'; do
   must_prove "$imported_generics" data-dependencies "$operation" \
     flow-analysis 'imported generics'
done
if ! grep -F '"operation": "Irreflexive"' "$imported_generics" |
  grep -F 'verification_imported_generics/lib/imported_checks.ads' >/dev/null
then
   echo "imported generics: the obligations of the imported generic unit" \
     "are not raised in its file" >&2
   exit 1
fi
if grep -F '"ruleId": "Floating_Equality"' "$imported_generics" >/dev/null
then
   echo "imported generics: a finding was reported in a file of the" \
     "imported project" >&2
   exit 1
fi
run_imported_generics spin
must_not_prove "$imported_generics" termination Irreflexive \
  'imported generics: an actual that does not return'
must_prove "$imported_generics" termination Lt flow-analysis \
  'imported generics: an actual that does not return'
run_imported_generics counter
must_not_prove "$imported_generics" data-dependencies 'Global of Lt' \
  'imported generics: the primitive taken by <> reads a global'
run_imported_generics homograph
must_not_prove "$imported_generics" data-dependencies 'Global of Lt' \
  'imported generics: <> takes a homograph that reads a global'

#  Non-aliasing of actual parameters (SPARK RM 6.4.2): two actuals naming
#  parts of one object, one of them written, are apart -- different
#  components, elements at static indexes that differ, slices with static
#  bounds that do not meet -- and that is proved from the names.
#  verification_mutation_parameter_aliasing has indexes that are not
#  static and slices that may meet. GNATprove 16.1.0 proves the first three
#  and reports the other two as possibly aliased.
run_json_pair "$parameter_aliasing" tests/verification_parameter_aliasing
for operation in 'C.A' 'G (0, 0)' 'C.A (0 .. 7)'; do
   must_prove "$parameter_aliasing" non-aliasing "$operation" \
     static-evaluation 'non-aliasing: parts apart'
done
run_json_pair "$parameter_aliasing_broken" \
  tests/verification_mutation_parameter_aliasing
for operation in 'G (I, 0)' 'C.A (0 .. 7)'; do
   must_not_prove "$parameter_aliasing_broken" non-aliasing "$operation" \
     'non-aliasing: mutation'
done

#  The predicate of what a loop writes holds at the head of the loop, in a
#  loop summarized by its invariant and in one whose head joins the ways
#  into it, and after the loop. verification_mutation_loop_predicates
#  asks more than the predicate gives, and of a type without one.
#  GNATprove 16.1.0 proves the first and refuses the second.
run_json_pair "$loop_predicates" tests/verification_loop_predicates
for operation in 'C.Len <= 200' 'C.Len * 8 <= C.Rate'; do
   must_prove "$loop_predicates" assertion "$operation" external-prover \
     'loop predicates: the predicate at the head of a loop'
done
run_json_pair "$loop_predicates_broken" \
  tests/verification_mutation_loop_predicates
for operation in 'C.Len <= 100' 'C.Len <= 200'; do
   must_not_prove "$loop_predicates_broken" assertion "$operation" \
     'loop predicates: mutation'
done

#  An operation of a type declared range L .. H does not overflow when its
#  result and each operand that is an operation are within the guaranteed
#  part of the base range, the solvers proving the operands as well.
#  verification_mutation_guaranteed_operands lets the sum leave it.
#  GNATprove 16.1.0 proves the first and refuses the second.
run_json_pair "$guaranteed_operands" tests/verification_guaranteed_operands
must_prove "$guaranteed_operands" integer-overflow \
  'Millis (Hour) * In_Hour + Millis (Minute) * In_Minute' external-prover \
  'guaranteed operands: operands the solvers prove within'
run_json_pair "$guaranteed_operands_broken" \
  tests/verification_mutation_guaranteed_operands
must_not_prove "$guaranteed_operands_broken" integer-overflow \
  'Millis (Hour) * In_Hour + Millis (Minute) * In_Minute' \
  'guaranteed operands: mutation'

#  With GNAT, an operation of a type declared range L .. H does not
#  overflow when its result is within the base range GNAT chooses for the
#  type: R + 1 just past the declared range, Ironclad's (M - 14) / 12 with
#  an operand outside it. Outside it nothing is said: M - 14 stays
#  unproved, and the product of root_integer M'Length * 8, to which an
#  8-bit base would have given an overflow, is no error.
#  tests/run_objectada_projects.sh checks that an ObjectAda project keeps
#  the guaranteed part. FP-203: Level, derived from Reading, was given
#  Reading's declared range for a base range, and L + 20 past it was a
#  definite error. GNATprove 16.1.0 proves all but M - 14.
run_json_pair "$gnat_base_range" tests/verification_gnat_base_range
must_prove "$gnat_base_range" integer-overflow 'R + 1' \
  abstract-interpretation 'GNAT base range: a result past the declared range'
must_prove "$gnat_base_range" integer-overflow '(M - 14) / 12' \
  abstract-interpretation 'GNAT base range: an operand outside it'
must_prove "$gnat_base_range" integer-overflow 'L + 20' \
  abstract-interpretation 'FP-203: a type derived from a declared range type'
must_not_prove "$gnat_base_range" integer-overflow 'M - 14' \
  'GNAT base range: M - 14 where M is the first value'
must_not_prove "$gnat_base_range" integer-overflow "M'Length * 8" \
  'GNAT base range: root_integer'
if grep -F '"status": "definite-error"' "$gnat_base_range" >/dev/null; then
   echo "GNAT base range: a definite error where nothing is wrong" >&2
   exit 1
fi

#  The walk of one iteration that proves a loop invariant preserved steps
#  over a loop nested in the body: what the nested loop writes has a value
#  of its own after it, and where its leading invariants are proved and no
#  exit statement of its own leaves it, what holds where it is left is
#  known -- of a while loop, its invariants and its condition false; of a
#  loop over a range that is not empty, the end of its last iteration.
#  A loop over a modular type mod N starts at 0; an instance of a generic
#  procedure has the generic's postcondition. GNATprove 16.1.0 proves each
#  check of verification_loop_walk and refuses each claim of
#  verification_mutation_loop_walk: a nested loop that breaks the
#  invariant, one with an exit statement of its own, one over a range
#  that may be empty, a call in one that writes a counter, and the
#  postcondition of an instance that names a formal object.
run_json_pair "$loop_walk" tests/verification_loop_walk
for operation in "Offset + Remaining = Data'Length" \
  'Offset + Remaining = Len' 'Offset = Natural (Y) * 8'
do
   must_prove "$loop_walk" loop-invariant-preservation "$operation" \
     external-prover 'loop walk'
done
must_prove "$loop_walk" loop-invariant-preservation 'T = 100' \
  abstract-interpretation 'loop walk: a range that is not empty'
must_prove "$loop_walk" loop-invariant-initialization \
  'Offset = Natural (Y) * 8' external-prover 'loop walk: a modular range'
must_prove "$loop_walk" assertion 'C.N < 101' external-prover \
  'loop walk: the postcondition of an instance'
if grep -F '"status": "unproved"' "$loop_walk" >/dev/null ||
  grep -F '"status": "definite-error"' "$loop_walk" >/dev/null
then
   echo "loop walk: an obligation GNATprove proves is not proved" >&2
   exit 1
fi
run_json_pair "$loop_walk_broken" tests/verification_mutation_loop_walk
for operation in 'Offset + Remaining = Len' 'Z = 0' 'T = 100' \
  'Remaining + Offset = Len'
do
   must_not_prove "$loop_walk_broken" loop-invariant-preservation \
     "$operation" 'loop walk: mutation'
done
must_not_prove "$loop_walk_broken" assertion 'A = B' \
  'loop walk: the postcondition of an instance names a formal object'

#  In an alternative of a case statement the selector is one of the
#  alternative's choices, values or ranges, and in an alternative "others"
#  none of the choices of the rest. GNATprove 16.1.0 proves each check of
#  verification_case_choices and refuses each claim of
#  verification_mutation_case_choices: a choice that is not the value the
#  callee needs, "others" for every value but that one, a selector changed
#  in the alternative, directly or by a call, a choice that is a subtype, a
#  range that goes past the callee's, a choice too many, and the selector
#  past the end of the case statement.
run_json_pair "$case_choices" tests/verification_case_choices
for operation in 'Need_Two (Y)' 'Need_Busy' 'Need_Two (Current)' \
  'Need_Active (S)' 'Need_Small (Y)' 'Need_Other (Y)' 'Need_Limit (Y)'
do
   must_prove "$case_choices" precondition "$operation" external-prover \
     'case statement choices'
done
must_prove "$case_choices" range-check Y external-prover \
  'case statement choices: a range of values'
if grep -F '"status": "unproved"' "$case_choices" >/dev/null ||
  grep -F '"status": "definite-error"' "$case_choices" >/dev/null
then
   echo "case statement choices: an obligation GNATprove proves is not" \
     "proved" >&2
   exit 1
fi
run_json_pair "$case_choices_broken" tests/verification_mutation_case_choices
for operation in 'Need_Two (A)' 'Need_Two (B)' 'Need_Two (V)' 'Need_Busy' \
  'Need_Two (D)' 'Need_Small (E)' 'Need_Active (S)' 'Need_Two (H)'
do
   must_not_prove "$case_choices_broken" precondition "$operation" \
     'case statement choices: mutation'
done

#  What the postcondition of a function of its arguments says of its
#  result is assumed under its precondition, the formals standing for the
#  actuals; a power of a base Eval knows and an exponent that is not static
#  is a function of the exponent; "2 ** 8" in a type "mod 2 ** 64" is 256;
#  in an instance a formal type "(<>)" has the values of its actual.
#  GNATprove 16.1.0 proves each check of verification_result_contracts
#  and refuses each claim of verification_mutation_result_contracts: the
#  call not made, a claim the postcondition does not make, an argument
#  changed between two calls, a postcondition naming a generic formal
#  object, a renaming with another default, three of a power of a symbolic
#  exponent, a postcondition with 'Old, a precondition given by a pragma,
#  an instance whose actual has values of nine bits, and 256 in 8 bits.
run_json_pair "$result_contracts" tests/verification_result_contracts
for operation in 'Need_At_Most (T, 10)' 'Need_At_Most (Clamp (X, L), L)' \
  'Need_At_Most (T, L)' 'Halve (T)' 'Need_At_Most (T, 50)' \
  'Need_Zero (N)' 'Keep (V, Bits)' 'Need_Fits (Keep (V, Bits), Bits)' \
  "Need_Fits_8 (Byte'Pos (B))" 'Need_Fits_Any (V, Size)' \
  "Need_Fits_8 (Element'Pos (E))"
do
   must_prove "$result_contracts" precondition "$operation" external-prover \
     'result contracts'
done
for operation in 'Clamp (X, 10)' 'Clamp (X, L)' 'Count_First (B, 7)'; do
   must_prove "$result_contracts" range-check "$operation" external-prover \
     'result contracts: the range a postcondition gives'
done
must_prove "$result_contracts" assertion 'Y = X + 1' external-prover \
  'result contracts: a relation of the result and an argument'
#  Left unproved: the overflow check of a power of a modular type whose
#  exponent is not static, which GNATprove does not raise.
if grep -F '"status": "unproved"' "$result_contracts" |
  awk 'index($0, "\"kind\": \"integer-overflow\"") &&
       (index($0, "\"operation\": \"2 ** Bits\"") ||
        index($0, "\"operation\": \"2 ** Size\"")) { next }
       { found = 1 }
       END { exit !found }' ||
  grep -F '"status": "definite-error"' "$result_contracts" >/dev/null
then
   echo "result contracts: an obligation GNATprove proves is not proved" >&2
   exit 1
fi
run_json_pair "$result_contracts_broken" \
  tests/verification_mutation_result_contracts
for operation in 'Z >= 0' 'Y = X + 2' 'Before = After' 'One = Two' \
  'Three = Four' '2 ** P < 2 ** Q' '2 ** R = 4' 'V >= 0'
do
   must_not_prove "$result_contracts_broken" assertion "$operation" \
     'result contracts: mutation'
done
must_not_prove "$result_contracts_broken" integer-overflow '2 ** S' \
  'result contracts: mutation'
must_not_prove "$result_contracts_broken" postcondition \
  "First_Of (P) = P.A'Old" 'result contracts: mutation'
for operation in "Need_Fits_8 (Element'Pos (E))" 'Need_Fits_8 (V)'; do
   must_not_prove "$result_contracts_broken" precondition "$operation" \
     'result contracts: mutation'
done

#  The bounds of an array an access value designates, named X.all, are
#  those X'First and X'Last give. GNATprove 16.1.0 proves each check of
#  verification_deref_bounds and refuses each claim of
#  verification_mutation_deref_bounds: a slice nothing places in the
#  buffer, one past its last bound, the bounds of one buffer asked of
#  another, a bound of the buffer the record held before, and a target
#  slice one longer than the buffer allows.
run_json_pair "$deref_bounds" tests/verification_deref_bounds
must_prove "$deref_bounds" range-check 'Ctx.Buffer.all' external-prover \
  'dereference bounds: a slice of X.all'
for operation in 'Ctx.First' 'Ctx.Last' 'I'; do
   must_prove "$deref_bounds" index-check "$operation" external-prover \
     'dereference bounds: an index of X.all'
done
for operation in "Ctx.Buffer.all'Length >= 4" \
  "Ctx.Buffer.all'First = Ctx.Buffer'First"
do
   must_prove "$deref_bounds" assertion "$operation" external-prover \
     "dereference bounds: X.all'Length and X.all'First"
done
if grep -F '"status": "unproved"' "$deref_bounds" >/dev/null ||
  grep -F '"status": "definite-error"' "$deref_bounds" >/dev/null
then
   echo "dereference bounds: an obligation GNATprove proves is not proved" >&2
   exit 1
fi
run_json_pair "$deref_bounds_broken" tests/verification_mutation_deref_bounds
must_not_prove "$deref_bounds_broken" range-check 'Ctx.Buffer.all' \
  'dereference bounds: mutation'
must_not_prove "$deref_bounds_broken" range-check 'B.all' \
  'dereference bounds: mutation'
for operation in "Ctx.Buffer'Last + 1" '1' '10' 'Last + 1'; do
   must_not_prove "$deref_bounds_broken" index-check "$operation" \
     'dereference bounds: mutation'
done

#  The bounds of a local array are those its declaration gives it: its
#  index constraint, L .. H or X'Range, or for an unconstrained subtype
#  its initial value, a slice, an array object, what an access value
#  designates, an image, or a call, of an expression function too, whose
#  result subtype states its bounds in a predicate. GNATprove 16.1.0 proves
#  each check of verification_declared_bounds and refuses each claim of
#  verification_mutation_declared_bounds: one past the upper bound of the
#  constraint, one past and one before the slice, an image that would
#  start at 2, a predicate that allows more than the target holds, through
#  a function and through an expression function, and an array elaborated
#  again in each iteration of a loop with a new bound.
run_json_pair "$declared_bounds" tests/verification_declared_bounds
for operation in 'N - 1' 'Size - 1' 'Rate - 1' "X'First" "X'Last" 'L' 'F' \
  "Buf'First" "P'Last" "S'Last"
do
   must_prove "$declared_bounds" index-check "$operation" external-prover \
     'declared bounds'
done
must_prove "$declared_bounds" assertion "S'First = 1" external-prover \
  'declared bounds: an image starts at 1'
must_prove "$declared_bounds" length-check "R (1 .. S'Last) := S;" \
  external-prover 'declared bounds: a result subtype predicate'
if grep -F '"status": "unproved"' "$declared_bounds" >/dev/null ||
  grep -F '"status": "definite-error"' "$declared_bounds" >/dev/null
then
   echo "declared bounds: an obligation GNATprove proves is not proved" >&2
   exit 1
fi
run_json_pair "$declared_bounds_broken" \
  tests/verification_mutation_declared_bounds
for operation in 'N' 'L + 1' 'F - 1' "S'Last" 'N + J'; do
   must_not_prove "$declared_bounds_broken" index-check "$operation" \
     'declared bounds: mutation'
done
for operation in 'R' 'T'; do
   must_not_prove "$declared_bounds_broken" range-check "$operation" \
     'declared bounds: mutation'
done
must_not_prove "$declared_bounds_broken" assertion "S'First = 2" \
  'declared bounds: mutation'

#  The bounds of F'Result are those of the value each return gives: a
#  local array, a slice, a parameter, string literals, a slice of X.all,
#  aggregates, a qualified expression, a call, whose function's
#  postcondition gives them, and a call's are those where its value is
#  kept. X'Old has the bounds of X. A component whose index constraint is
#  a discriminant has the bounds that discriminant of its record gives.
#  GNATprove 16.1.0 proves each check of verification_result_bounds and
#  refuses each claim of verification_mutation_result_bounds: a first
#  bound a slice does not give, returns that disagree, bounds that would
#  move, a bound the function called does not state, a component that may
#  be empty, a mutable record whose discriminant changes, the component of
#  another record, and a slice past the discriminant.
run_json_pair "$result_bounds" tests/verification_result_bounds
for operation in "Same'Result'First = B'First and Same'Result'Length = B'Length" \
  "Word'Result'First = 1" "Window'Result'Length = Integer (L - F) + 1" \
  "Triple'Result'First = 0 and Triple'Result'Length = 3" \
  "Pair'Result'First = 5 and Pair'Result'Last = 6" \
  "Qualified'Result'Last = B'Last" \
  "B'First = B'Old'First and B'Last = B'Old'Last" \
  "Again'Result'Length = Integer (N)"
do
   must_prove "$result_bounds" postcondition "$operation" external-prover \
     'result bounds'
done
if [ "$(grep -F '"kind": "postcondition"' "$result_bounds" |
  grep -F '"status": "proved-safe"' | grep -cF '"method": "external-prover"')" \
  -ne 10 ]
then
   echo "result bounds: a postcondition is not proved" >&2
   exit 1
fi
for operation in "X'Length = Integer (N)" "X'First = 0"; do
   must_prove "$result_bounds" assertion "$operation" external-prover \
     'result bounds: a call kept in an object'
done
for operation in '1' 'N + 1'; do
   must_prove "$result_bounds" index-check "$operation" external-prover \
     'result bounds: a component'
done
must_prove "$result_bounds" range-check 'T.Data' external-prover \
  'result bounds: a slice of a component'
must_prove "$result_bounds" range-check "O.Value'Length" external-prover \
  'result bounds: the length of a component'
if grep -F '"status": "unproved"' "$result_bounds" >/dev/null ||
  grep -F '"status": "definite-error"' "$result_bounds" >/dev/null
then
   echo "result bounds: an obligation GNATprove proves is not proved" >&2
   exit 1
fi
run_json_pair "$result_bounds_broken" tests/verification_mutation_result_bounds
for operation in "Low'Result'First = 0" "Mixed'Result'First = 1" \
  "B'Last = B'Old'Last + 1"
do
   must_not_prove "$result_bounds_broken" postcondition "$operation" \
     'result bounds: mutation'
done
must_not_prove "$result_bounds_broken" assertion "X'First = 1" \
  'result bounds: mutation'
for operation in '1' '5' '2'; do
   must_not_prove "$result_bounds_broken" index-check "$operation" \
     'result bounds: mutation'
done
must_not_prove "$result_bounds_broken" range-check 'T.Data' \
  'result bounds: mutation'

#  An object declared outside the subprogram keeps what is known of it
#  across a call that cannot write it: the callee's Global names another
#  package's state (Twice, Related) or the callee only writes another
#  state (Valued, through Counter.Value); and the head of a loop summarized
#  by its proved invariant, reached from an if without else, starts from
#  what both ways say alike (Copy: the precondition's lengths). GNATprove
#  16.1.0 proves each check of verification_kept_state and refuses each
#  claim of verification_mutation_kept_state: callees that name Mode under
#  In_Out or Output, an actual that renames it, a callee without Global
#  that writes it, a call that writes the state Count or Status is a
#  constituent of, and K, which the two ways into the loop disagree on.
run_json_pair "$kept_state" tests/verification_kept_state
for operation in "Mode = Mode'Old" "Counter.Value = Counter.Value'Old" \
  "Mode = Other + 1" "Mode in 0 .. 5" "Mode in 0 .. 2" "Status in 0 .. 2"
do
   must_prove "$kept_state" postcondition "$operation" external-prover \
     'kept state'
done
for operation in 'Mode = 3' 'Mode = 4' 'Mode = 7' 'Status = 3'; do
   must_prove "$kept_state" postcondition "$operation" \
     abstract-interpretation 'kept state'
done
must_prove "$kept_state" index-check "A'First + I" external-prover \
  'kept state: a loop entered two ways'
must_prove "$kept_state" integer-overflow "A'First + I" external-prover \
  'kept state: a loop entered two ways'
if [ "$(grep -F '"kind": "postcondition"' "$kept_state" |
  grep -cF '"status": "proved-safe"')" -ne 10 ]
then
   echo "kept state: a postcondition is not proved" >&2
   exit 1
fi
run_json_pair "$kept_state_broken" tests/verification_mutation_kept_state
for operation in "Mode = Mode'Old" 'Mode = 5' 'Mode in 0 .. 4' \
  "Mode >= Mode'Old" "Counter.Value = Counter.Value'Old" \
  "Status = Status'Old"
do
   must_not_prove "$kept_state_broken" postcondition "$operation" \
     'kept state: mutation'
done
must_not_prove "$kept_state_broken" assertion 'K = 1' 'kept state: mutation'

#  The predicate of an object holds where the ways of an if statement meet,
#  a call in one branch having changed a part of it.
#  verification_mutation_join_predicates asks more than the predicate
#  gives, and of a type without one. GNATprove 16.1.0 proves the first and
#  refuses the second.
run_json_pair "$join_predicates" tests/verification_join_predicates
must_prove "$join_predicates" assertion 'Rate_Of (C.In_Ctx) = 132' \
  external-prover 'join predicates: the predicate where ways meet'
run_json_pair "$join_predicates_broken" \
  tests/verification_mutation_join_predicates
for operation in 'C.Len = 0' 'Rate_Of (C.In_Ctx) = 132'; do
   must_not_prove "$join_predicates_broken" assertion "$operation" \
     'join predicates: mutation'
done

#  The bounds of a value that is no object: a string literal, a catenation
#  that starts with one and a component of a constrained subtype, given to
#  a formal of an unconstrained String subtype (RM 4.2(11), 4.5.3(6)).
#  verification_mutation_literal_bounds has a literal too long for its
#  subtype, catenations that start with an object or a null literal, one of
#  the wrong length and a component with other bounds. GNATprove 16.1.0
#  proves the first and none of the second.
run_json_pair "$literal_bounds" tests/verification_literal_bounds
#  The report escapes the quotes of an operation: \" in the patterns.
for operation in '\"./System/cert.dat\"' '\"\"' '\"abc\"'; do
   must_prove "$literal_bounds" predicate-check "$operation" external-prover \
     'literal bounds: the predicate of a string literal'
done
for operation in 'Log (\"abc\" & \"def\")' 'Log (\"abc\" & S)' \
  "Log (\\\"ab\\\" & 'c' & S)" 'Log_Three (\"a\" & \"bc\")' \
  'Need_Line (M.Data)' 'Need_Line (M.Line)'
do
   must_prove "$literal_bounds" precondition "$operation" external-prover \
     'literal bounds: the bounds of the actual'
done
run_json_pair "$literal_bounds_broken" \
  tests/verification_mutation_literal_bounds
must_not_prove "$literal_bounds_broken" predicate-check '\"abcdefg\"' \
  'literal bounds: mutation'
for operation in 'Log (S & \"abc\")' 'Log (\"\" & S)' \
  'Log_Three (\"ab\" & \"cd\")' 'Need_Line (M.Data)'
do
   must_not_prove "$literal_bounds_broken" precondition "$operation" \
     'literal bounds: mutation'
done

#  A state abstraction whose constituents are read through expression
#  functions completed in the private part of its package: inside the
#  package their Refined_Global is the contract (data dependencies of
#  Relock); outside, a constituent has a value where the state has one,
#  and a function that returns a constituent stands for it (the
#  preconditions in State_User). In the bad project Lock reads a
#  constituent its refined Global gives as Output, and Relock's refined
#  Global misses one that Now reads. GNATprove 16.1.0 proves the first
#  and reports both of the second.
for project in good bad; do
   status=0
   "$analyzer" -P "tests/verification_state_constituents/$project.gpr" \
     --verify -q --format=json --output="$state_constituents" \
     >/dev/null 2>&1 || status=$?
   if [ "$status" -gt 1 ]; then
      echo "verification run failed for the state-constituents $project" \
        "project with status $status" >&2
      exit "$status"
   fi
   for operation in 'Need (State_Latch.Is_Locked)' \
     'Need (State_Latch.After (State_Latch.Now, State_Latch.Now))'
   do
      must_prove "$state_constituents" precondition "$operation" \
        external-prover 'state constituents: outside the package'
   done
   if [ "$project" = good ]; then
      must_prove "$state_constituents" data-dependencies 'Global of Relock' \
        flow-analysis 'state constituents: refined contract of the callee'
      must_prove "$state_constituents" initialization-check \
        'Is_Locked reads State' flow-analysis \
        'state constituents: the declared Global on entry'
   else
      must_not_prove "$state_constituents" data-dependencies \
        'Global of Relock' 'state constituents: mutation'
      #  FP-145: Lock reads Current, which its refined Global gives as
      #  Output only, before it writes it.
      must_not_prove "$state_constituents" data-dependencies \
        'Global of Lock' FP-145
      #  Lock's read of Current, on line 6 of the body.
      found=$(grep -F '"kind": "initialization-check"' "$state_constituents" |
        grep -F '"operation": "Current"' | grep -F 'bad/state_latch.adb' |
        grep -F '"line": 6,' || true)
      if [ -z "$found" ] ||
         printf '%s\n' "$found" | grep -F '"status": "proved-safe"' >/dev/null
      then
         echo "state constituents: mutation: the read of an Output" \
           "constituent before it is written is not left unproved" >&2
         exit 1
      fi
   fi
done

#  FP-182, FP-188: a state abstraction of a package, Part_Of a state of
#  its parent whose refinement the package does not see, is what the
#  package names, not the parent's state, and so is it in a sibling that
#  withs the package (libhwbase's HW.Time.Timer.Abstract_Time; libgfxinit's
#  Registers.Register_State in DP_Aux_Request). In the good project each
#  Depends aspect is what the body does; in the bad one Raw_Value_Max and
#  Sample depend on nothing, though they say Abstract_Time.
for project in good bad; do
   status=0
   "$analyzer" -P "tests/verification_own_state/$project.gpr" \
     --verify -q --format=json --output="$own_state" \
     >/dev/null 2>&1 || status=$?
   if [ "$status" -gt 1 ]; then
      echo "verification run failed for the own-state $project project" \
        "with status $status" >&2
      exit "$status"
   fi
   must_prove "$own_state" flow-dependencies 'Depends of Raw_Value_Min' \
     flow-analysis 'FP-182: own state'
   if [ "$project" = good ]; then
      must_prove "$own_state" flow-dependencies 'Depends of Raw_Value_Max' \
        flow-analysis 'FP-182: own state through a call'
      must_prove "$own_state" flow-dependencies 'Depends of Sample' \
        flow-analysis 'FP-188: a state of a with-ed sibling'
      if grep -F '"ruleId": "Depends_Contract_Mismatch"' "$own_state" \
        >/dev/null
      then
         echo "FP-182: a Depends mismatch is reported on the own-state" \
           "project" >&2
         exit 1
      fi
   else
      must_not_prove "$own_state" flow-dependencies \
        'Depends of Raw_Value_Max' 'FP-182: mutation'
      must_not_prove "$own_state" flow-dependencies 'Depends of Sample' \
        'FP-188: mutation'
   fi
done

#  The membership of a record or an array object in its own type, or in a
#  subtype that adds a predicate, is the predicate of the object.
#  verification_mutation_composite_membership has an element outside the
#  subtype of the elements and a component that may exceed its bound.
#  GNATprove 16.1.0 proves the first and refuses the second.
run_json_pair "$composite_membership" tests/verification_composite_membership
for operation in 'X in Normal_GF' 'D in Product' 'R in Pair'; do
   must_prove "$composite_membership" assertion "$operation" \
     external-prover 'composite membership: the predicate of the object'
done
run_json_pair "$composite_membership_broken" \
  tests/verification_mutation_composite_membership
for operation in 'X in Normal_GF' 'D in Product'; do
   must_not_prove "$composite_membership_broken" assertion "$operation" \
     'composite membership: mutation'
done

#  A call Libadalang resolves to an abstract subprogram that is not a
#  dispatching operation denotes another subprogram of its name (RM
#  6.4(8/2)): RecordFlux's "+" (Index, Index), declared abstract so that
#  index arithmetic goes through an operator taking a Length. In the good
#  project that operator is an expression function, and every subprogram
#  returns; in the bad one it loops, and none of its callers is shown to
#  return. GNATprove 16.1.0 proves the first and reports the loop.
for project in good bad; do
   status=0
   "$analyzer" -P "tests/verification_abstract_operator/$project.gpr" \
     --verify -q --format=json --output="$abstract_operator" \
     >/dev/null 2>&1 || status=$?
   if [ "$status" -gt 1 ]; then
      echo "verification run failed for the abstract-operator $project" \
        "project with status $status" >&2
      exit "$status"
   fi
   for operation in 'Walk' 'Use_It'; do
      if [ "$project" = good ]; then
         must_prove "$abstract_operator" termination "$operation" \
           flow-analysis 'abstract operator: the operator called instead'
      else
         must_not_prove "$abstract_operator" termination "$operation" \
           'abstract operator: mutation'
      fi
   done
done

#  FP-147: a call whose actuals make the precondition false is a definite
#  error only where it is reached, as a false assertion is (FP-065). Found
#  on Alire: a call under "if On_Windows" of a procedure whose precondition
#  is On_Windows, the constant False on the host analyzed, in a subprogram
#  that declares a tagged object, which drops the symbolic state and the
#  guard with it. The call under the guard is unproved; the same call where
#  it is always reached is still a definite error.
run_json_pair "$fp147" tests/verification_fp147_guarded_call
if grep -F '"kind": "precondition", "status": "definite-error"' "$fp147" |
  grep -F '"operation": "Windows_Only (Count)"' >/dev/null
then
   echo "FP-147: a precondition refuted under a guard that is not" \
     "established was reported as a definite error" >&2
   exit 1
fi
must_not_prove "$fp147" precondition 'Windows_Only (Count)' FP-147
if ! grep -F '"kind": "precondition", "status": "definite-error"' "$fp147" |
  grep -F '"operation": "Windows_Only (Total)"' >/dev/null
then
   echo "FP-147: a precondition that fails where the call is always" \
     "reached is no longer a definite error" >&2
   exit 1
fi

#  FP-145: the data dependencies of a subprogram whose body may read the
#  value on entry of a global listed as Output only are not proved;
#  GNATprove reports the global as not an input. Where the body writes the
#  whole global first, by an assignment or a call of a subprogram that
#  lists it as Output, they still are.
run_json_pair "$fp145" tests/verification_fp145_output_globals
#  FP-190: a for loop over a static range that is not empty goes round at
#  least once; a global with relaxed initialization may be left as it was
#  on a path that does not read it, one that leaves a loop before the
#  write. FP-196: a subprogram with no Global aspect that gives the
#  global a value on every path to its end writes it first; one that may
#  return before does not.
for operation in Init Write_Then_Read Call_Then_Read \
  Both_Branches_Then_Read Out_Actual_Then_Read Loop_Once_Then_Read \
  Exit_Then_Write_Relaxed Callee_Write_Then_Read
do
   must_prove "$fp145" data-dependencies "Global of $operation" \
     flow-analysis 'FP-145: written before it is read'
done
for operation in Read_Then_Write Write_Under_Guard Read_Only \
  Loop_Maybe_Then_Read Exit_Then_Write Callee_Return_Then_Read
do
   must_not_prove "$fp145" data-dependencies "Global of $operation" FP-145
done

#  FP-150 to FP-155, found on Alire crates: the item of T'Read and the
#  object of T'Asm_Output, the out actuals of a call through an access
#  value and those of a view conversion, an object imported or whose
#  access value or address is given away, the object a renaming names, and
#  an assertion of False after a call were definite initialization errors
#  or definite assertion failures. Only the two kept in the fixture, a read
#  of an object with no value and an assertion of False reached for sure,
#  still are.
run_json "$fp150" tests/verification_fp150_outside_writes.adb
python3 - "$fp150" <<'PY'
import json, sys
found = sorted((o["line"], o["kind"], o["operation"])
               for o in json.load(open(sys.argv[1]))["proofObligations"]
               if o["status"] == "definite-error")
wanted = [(121, "initialization-check", "Y"), (126, "assertion", "False")]
if found != wanted:
    sys.exit("FP-150..155: definite errors %r, expected %r" % (found, wanted))
stop = sorted((o["line"], o["status"])
              for o in json.load(open(sys.argv[1]))["proofObligations"]
              if o["kind"] == "initialization-check" and o["operation"] == "Stop")
if not stop or any(status != "proved-safe" for _, status in stop):
    sys.exit("FP-150: the index of a 'Read item lost its value: %r" % stop)
PY

#  "@" reads the target of its assignment: an initialization check for each,
#  a definite error where the target has no value on any path, unproved
#  where it may have none, proved where it has one.
run_json "$target_name" tests/verification_target_name_read.adb
python3 - "$target_name" <<'PY'
import json, sys
obligations = json.load(open(sys.argv[1]))["proofObligations"]
found = sorted((o["line"], o["status"]) for o in obligations
               if o["kind"] == "initialization-check" and o["operation"] == "@")
wanted = [(13, "definite-error"), (20, "proved-safe"), (28, "proved-safe"),
          (39, "unproved"), (47, "proved-safe"), (48, "unproved"),
          (54, "proved-safe")]
if found != wanted:
    sys.exit("target names: initialization checks %r, expected %r" % (found, wanted))
errors = sorted((o["line"], o["kind"]) for o in obligations
                if o["status"] == "definite-error")
if errors != [(13, "initialization-check")]:
    sys.exit("target names: definite errors %r" % errors)
PY

#  A renaming of an object reads none of it; one of what a call or a
#  dereference gives reads what the call or the dereference reads.
run_json "$renaming_reads" tests/verification_renaming_reads.adb
python3 - "$renaming_reads" <<'PY'
import json, sys
found = sorted((o["line"], o["operation"], o["status"])
               for o in json.load(open(sys.argv[1]))["proofObligations"]
               if o["kind"] == "initialization-check" and 31 <= o["line"] <= 39)
wanted = [(35, "N", "definite-error"), (36, "Item", "unproved"),
          (37, "Ref", "unproved"), (38, "RP", "unproved"),
          (39, "AP", "unproved")]
if found != wanted:
    sys.exit("renamings: initialization checks %r, expected %r" % (found, wanted))
PY

#  FP-164: a call through an access object named with a package prefix
#  writes its out actual and reads no formal's name.
run_json "$fp164" tests/verification_fp164_access_call_prefix.adb
python3 - "$fp164" <<'PY'
import json, sys
obligations = json.load(open(sys.argv[1]))["proofObligations"]
found = sorted((o["line"], o["operation"], o["status"]) for o in obligations
               if o["kind"] == "initialization-check" and o["line"] in (14, 19))
wanted = [(14, "Gen_Buffers", "unproved"), (19, "Gen_Buffers", "unproved")]
if found != wanted:
    sys.exit("FP-164: initialization checks %r, expected %r" % (found, wanted))
if any(o["status"] == "definite-error" for o in obligations):
    sys.exit("FP-164: a definite error")
PY

run_json "$fp168" tests/verification_fp168_nested_out_write.adb
python3 - "$fp168" <<'PY'
import json, sys
obligations = json.load(open(sys.argv[1]))["proofObligations"]
found = sorted((o["line"], o["operation"], o["status"]) for o in obligations
               if o["kind"] == "initialization-check"
               and (o["line"], o["operation"]) in
                   ((33, "Valid"), (46, "OK"), (47, "I"), (49, "I")))
wanted = [(33, "Valid", "unproved"), (46, "OK", "unproved"),
          (47, "I", "unproved"), (49, "I", "unproved")]
if found != wanted:
    sys.exit("FP-168: initialization checks %r, expected %r" % (found, wanted))
if any(o["status"] == "definite-error" for o in obligations):
    sys.exit("FP-168: a definite error")
PY

run_json "$fp165" tests/verification_fp165_machine_code.adb
python3 - "$fp165" <<'PY'
import json, sys
obligations = json.load(open(sys.argv[1]))["proofObligations"]
found = [(o["line"], o["operation"], o["status"]) for o in obligations
         if o["kind"] == "postcondition"]
wanted = [(32, "Privileged", "unproved")]
if found != wanted:
    sys.exit("FP-165: postconditions %r, expected %r" % (found, wanted))
if any(o["status"] == "definite-error" for o in obligations):
    sys.exit("FP-165: a definite error")
PY

run_json "$fp168_unknown" tests/verification_fp168_unknown_effects.adb
python3 - "$fp168_unknown" <<'PY'
import json, sys
obligations = json.load(open(sys.argv[1]))["proofObligations"]
found = [(o["line"], o["status"]) for o in obligations
         if o["kind"] == "initialization-check" and o["line"] == 31
         and o["operation"] == "Is_Valid"]
if found != [(31, "unproved")]:
    sys.exit("FP-168: Is_Valid after the nested call %r, expected unproved"
             % found)
if any(o["status"] == "definite-error" for o in obligations):
    sys.exit("FP-168: a definite error")
PY

#  FP-176: "-1" written for a modular type was the integer -1, not the
#  type's last value: the branch under "V = -1" was unreachable, "-1 + 1"
#  a nonzero divisor and "V /= -1" true of every V (false-safe results).
run_json "$fp176" tests/verification_fp176_modular_negative_literal.adb
python3 - "$fp176" <<'PY'
import json, sys
obligations = json.load(open(sys.argv[1]))["proofObligations"]
def status(line, kind, operation):
    found = {o["status"] for o in obligations
             if o["line"] == line and o["kind"] == kind
             and o["operation"] == operation}
    if len(found) != 1:
        sys.exit("FP-176: %s at line %d (%s): %r" % (kind, line, operation,
                                                     found))
    return found.pop()
for line in (20, 23):
    if status(line, "division-by-zero", "Zero") != "definite-error":
        sys.exit("FP-176: the division under the branch at line %d is not "
                 "a definite error" % line)
if status(25, "division-by-zero", "Integer (Last + 1)") != "definite-error":
    sys.exit("FP-176: Last + 1 is not a zero divisor")
if status(26, "division-by-zero", "Integer (Mask)") != "proved-safe":
    sys.exit("FP-176: Mask, 255, no longer proves")
if status(27, "assertion", "V /= -1") == "proved-safe":
    sys.exit("FP-176: false-safe assertion V /= -1")
PY

#  FP-178: the object of a parenthesized T'Asm_Output was read, not stored
#  into: a definite initialization error at the Asm.
run_json "$fp178" tests/verification_fp178_asm_output_parenthesized.adb
python3 - "$fp178" <<'PY'
import json, sys
obligations = json.load(open(sys.argv[1]))["proofObligations"]
if any(o["status"] == "definite-error" for o in obligations):
    sys.exit("FP-178: a definite error")
found = [o["status"] for o in obligations
         if o["kind"] == "initialization-check" and o["line"] == 17]
if found != ["proved-safe"]:
    sys.exit("FP-178: Result where it is returned %r, expected proved-safe"
             % found)
PY

#  FP-199: the units of a run-time library a project names with a Runtime
#  attribute resolved against the toolchain's: a call of what only the
#  project's run-time declares (System.Atomic_Operations.Atomic_Test_And_Set,
#  Ironclad's kernel run-time) did not resolve, and the obligations at it
#  were left unsupported ("undetermined CallExpr kind"). The run-time's
#  sources serve name resolution only: nothing is reported in them.
status=0
"$analyzer" -P tests/verification_custom_runtime/kernel.gpr --verify -q \
  --format=json --output="$fp199" >/dev/null 2>"$fp199_stderr" || status=$?
if [ "$status" -gt 1 ]; then
   echo "verification run failed for the custom-runtime project with" \
     "status $status" >&2
   cat "$fp199_stderr" >&2
   exit "$status"
fi
if grep -F "recoverable analysis failure" "$fp199_stderr" >/dev/null; then
   echo "FP-199: a call of the project's run-time did not resolve" >&2
   cat "$fp199_stderr" >&2
   exit 1
fi
must_prove "$fp199" initialization-check Done flow-analysis \
  'FP-199: the call of the project run-time'
python3 - "$fp199" <<'PY'
import json, sys
report = json.load(open(sys.argv[1]))
if any(o["status"] == "unsupported" for o in report["proofObligations"]):
    sys.exit("FP-199: an obligation at the call of the project run-time is "
             "unsupported")
if any("/rts/" in item["file"]
       for item in report["findings"] + report["proofObligations"]):
    sys.exit("FP-199: a source of the run-time library was analyzed")
PY

#  FP-202: the same run-time declares System.Address_To_Access_Conversions
#  with no Global aspect, as Ironclad's does; in a subprogram that takes an
#  address, a call of To_Pointer or To_Address discarded what was known of
#  every object, and the inputs of a SPARK subprogram without a Global
#  aspect whose body calls one through another (Registry.Is_Empty) were not
#  worked out. RM 13.7.2 has them change nothing, whatever the run-time
#  says; a write through the access value To_Pointer gives still changes
#  what it designates, and a To_Pointer that is not the language's
#  (Conversions) still has effects that are not known.
must_prove "$fp199" initialization-check Blocks_Seen flow-analysis \
  'FP-202: the call of To_Pointer'
must_prove "$fp199" initialization-check Headers_Seen flow-analysis \
  'FP-202: the call of To_Address'
must_prove "$fp199" initialization-check Table flow-analysis \
  'FP-202: the inputs of a body calling To_Pointer'
must_not_prove "$fp199" division-by-zero '(Local - 1)' FP-202
must_not_prove "$fp199" initialization-check Others_Seen FP-202

#  FP-200: a unit that only preprocessing makes legal, by symbols of
#  -gnateD and no directive (Ironclad's config.ads), was found from another
#  unit only when the analyzer ran in its directory; run from elsewhere, a
#  call naming one of its constants did not resolve. Its value is what the
#  precondition of Log is proved with.
status=0
"$analyzer" -P tests/verification_preprocessed_symbols/symbols.gpr --verify \
  -q --format=json --output="$fp200" >/dev/null 2>"$fp200_stderr" ||
  status=$?
if [ "$status" -gt 1 ]; then
   echo "verification run failed for the preprocessed-symbols project with" \
     "status $status" >&2
   cat "$fp200_stderr" >&2
   exit "$status"
fi
if grep -F "recoverable analysis failure" "$fp200_stderr" >/dev/null; then
   echo "FP-200: a unit that preprocessing makes legal was not found" >&2
   cat "$fp200_stderr" >&2
   exit 1
fi
must_prove "$fp200" precondition 'Log (Labels.Product)' external-prover \
  'FP-200: the value of a preprocessor symbol'

#  FP-207: an object declared with others in one declaration, whose access
#  value an imported function called inside an expression is given, is not
#  known to have no value after the call (adi2). The read of the object of
#  such a declaration that no access value designates stays a definite
#  error.
run_json "$fp207" tests/verification_fp207_access_several_names.adb
python3 - "$fp207" <<'PY'
import json, sys
found = sorted((o["line"], o["operation"])
               for o in json.load(open(sys.argv[1]))["proofObligations"]
               if o["status"] == "definite-error")
wanted = [(47, "A")]
if found != wanted:
    sys.exit("FP-207: definite errors %r, expected %r" % (found, wanted))
PY

#  FP-216: "Post => False" of a lemma with a precondition says that the
#  precondition cannot hold: proved when it contradicts itself, unproved
#  when it does not, a definite error in neither case. The two
#  postconditions the bodies do violate stay definite errors. FP-215: a
#  division by 1.0e-20 is no division by zero.
run_json "$fp216" tests/verification_fp216_contradiction_lemma.adb
python3 - "$fp216" <<'PY'
import json, sys
found = {(o["line"], o["kind"]): o["status"]
         for o in json.load(open(sys.argv[1]))["proofObligations"]
         if o["kind"] in ("postcondition", "division-by-zero")}
source = open("tests/verification_fp216_contradiction_lemma.adb").readlines()


def line(text, after=0):
    return next(n for n, l in enumerate(source, 1) if n > after and text in l)


lemma = line("Post => False;")
wanted = {
    (lemma, "postcondition"): "proved-safe",
    (line("Pre => Large (X), Post => False;"), "postcondition"): "unproved",
    (line("Post => X = 2;"), "postcondition"): "definite-error",
    (line("with Global => null, Post => False;"), "postcondition"):
        "definite-error"}
for key, status in wanted.items():
    if found.get(key) != status:
        sys.exit("FP-216: %r is %r, expected %r" %
                 (key, found.get(key), status))
if "definite-error" in (s for (n, k), s in found.items()
                        if k == "division-by-zero"):
    sys.exit("FP-215: a division by 1.0e-20 is a definite error")
PY

#  A formula that the expansion of nested expression functions makes too
#  large is given up with a reason of its own; a smaller one is expanded.
run_json "$term_limit" tests/verification_term_too_large.adb
must_prove "$term_limit" assertion 'Step_2 (X) = X - 2' external-prover \
  'the expansion of two calls of an expression function'
if ! grep -F "term-too-large" "$term_limit" >/dev/null; then
   echo "a formula of 5 ** 8 operands was not given up as too large" >&2
   exit 1
fi

#  FP-227: the checks of an assignment that Libadalang cannot resolve, for
#  a target name in it, are recorded as not supported.
run_json "$fp227" tests/verification_target_name_dereferenced.adb \
  2>"$fp227_stderr"
if grep -F "recoverable analysis failure" "$fp227_stderr" >/dev/null; then
   echo "FP-227: a target name that is dereferenced makes a check fail" >&2
   cat "$fp227_stderr" >&2
   exit 1
fi
python3 - "$fp227" <<'PY'
import json, sys
found = {(o["line"], o["kind"]): o["status"]
         for o in json.load(open(sys.argv[1]))["proofObligations"]}
source = open("tests/verification_target_name_dereferenced.adb").readlines()
at = next(n for n, l in enumerate(source, 1) if "@.all.Next" in l)
for kind in ("initialization-check", "pointer-dereference"):
    if found.get((at, kind)) != "unsupported":
        sys.exit("FP-227: %s of @.all is %r, expected unsupported" %
                 (kind, found.get((at, kind))))
PY

echo "bounded verification tests passed"
