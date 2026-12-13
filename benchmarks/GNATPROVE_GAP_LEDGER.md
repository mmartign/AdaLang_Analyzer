# What separates `--verify` from GNATprove: a ledger

Recorded 2026-12-13 with AdaLang Analyzer 1.20.1, against the GNATprove
output saved by the 2026-10-02 runs of the five fully proved corpora
(`sparknacl`, `saatana`, `libkeccak`, `coap_spark`, `tokeneer`). The ledger
was started on 2026-10-05. What each release has added since is in
`CHANGELOG.md`, and earlier states of the ledger are in the Git history.

The per-corpus comparisons (`<corpus>/RESULTS_2026-12-13.md`) answer one
question: where both tools have exactly one obligation of a kind on a line,
do they ever disagree? This ledger asks the other one: of everything
GNATprove proves, how much does AdaLang prove, and what happens to the rest?
Every check GNATprove reports is a row; none is left out for being hard to
pair.

## Where it stands

Of the 15,043 checks GNATprove proves on the five corpora, AdaLang proves
12,388. It has an obligation that it does not decide for 1,951 more (1,912
unproved, 39 unsupported), finds 1 in code that is never reached, and
has no obligation for 703. In the other
direction it proves 9 of the 22 checks GNATprove leaves unproved, each
of which holds, GNATprove's provers reaching their time or step limit on
it. Two are the preservation of two invariants of one loop in
`sparknacl-sign.adb`: `for all K in Index_64 range I .. 63 => XL (K) = 0`
(line 604) -- the loop's body writes no element above `I` and sets `XL
(I)` to 0 -- and `for all K in Index_64 range I - 11 .. I32'Min (50, I -
1) => XL (K) in PRL` (line 589) -- the loop goes down from 62, an
iteration writes `XL (I - 32 .. I - 12)` and `XL (I)` only, and the inner
loop's invariant at line 502 gives the range at its exit. Seven are the
precondition `Fits_Into (Val, Natural (Field_Size (Ctx, Fld)))` of
`Set_Scalar` in the setters of a 16-bit field that RecordFlux generates
for CoAP-SPARK (`Set_Message_ID`, `Set_Length` three times,
`Set_Option_Delta_Extended16`, `Set_Option_Length_Extended16`,
`Set_Options_And_Payload_Length`): `Val` is of a type `range 0 .. 2**16 -
1`, the field is 16 bits wide, and `Fits_Into (Val, 16)` is `Val < 2**16`.
It reports no definite error on a check GNATprove proves.

By kind, summed over the per-corpus tables below, AdaLang proves:

- 2,561 of GNATprove's 2,938 preconditions, those of the subprogram
  an instance gives a generic formal subprogram among them, which AdaLang
  raises since 1.12.2, those of an operator a generic unit hides behind an
  abstract function and of a renaming, since 1.12.3, and those that read a
  component of an element of an array of records (RecordFlux's
  `Ctx.Cursors (F)`), since 1.13.1, and, since 1.15.2, those the
  precondition of a generic subprogram gives in its body, those that need
  the predicate of a component of a parameter (the message contexts of a
  RecordFlux session) and those that read an expression function through
  a renaming, such as RecordFlux's `Fits_Into`, and, since 1.16.0, those
  that read the bounds of a string literal, of a catenation that starts
  with one or of a component of a constrained subtype (tokeneer's
  `AuditLog.AddElementToLog`, `Ada.Strings.Fixed.Overwrite`), and, since
  1.17.10, those that the choices of an alternative of a `case` statement
  give (CoAP-SPARK's `Get_*` calls, tokeneer's calls chosen by the
  administrator's current operation) and those that need what the
  postcondition of a function of its arguments says of its result
  (RecordFlux's `Fits_Into` of the result of `Mask_Upper`);
- 264 of its 557 postconditions, those that read the bounds
  of the array a function returns (RecordFlux's `Get_Token'Result'Length
  = RFLX_Types.To_Length (Field_Size (Ctx, F_Token))`) and those of
  `X'Old` (`Buffer'First = Buffer'Old'First`) among them since 1.18.1,
  and, since 1.20.1, those that need what is known of an object declared
  outside the subprogram after a call that cannot write it, by the
  callee's `Global` aspect or by what AdaLang knows of its effects
  (Tokeneer's `Status = EnclaveQuiescent` after calls that write the
  audit log only);
- 1,693 of its 2,372 range checks, those on an element of an
  array read at an index whose value is not known among them, which
  AdaLang reads in the contents of the array's value since 1.13.0, and
  those on the value a function returns and on the bounds of the range
  constraint of a `for` loop or a quantified expression, which it raises
  since 1.15.0, and, since 1.17.11, those at the bounds of a slice of what
  an access value designates (RecordFlux's `Ctx.Buffer.all (Ctx.First ..
  Ctx.Last)`) and those that need the bounds a local array's declaration
  gives (Tokeneer's texts of `*_Image` functions), and, since 1.18.1,
  those that need the bounds of an array component that discriminants of
  its record give (CoAP-SPARK's `URI_String : String (1 .. Length)`);
- 408 of its 522 index checks, those at each bound of a slice
  that is the target of an assignment among them, which AdaLang raises
  since 1.11.2, and, since 1.17.11, those into what an access value
  designates and into a local array whose declaration gives its bounds,
  and, since 1.18.1, into such an array component;
- 1,670 of its 1,703 initializations of an object, in
  GNATprove's terms: since 1.12.0 an object a subprogram of SPARK code reads
  from outside is initialized on entry and checked at each call, a global
  of mode `Output` is given a value by the calls that list it so, and
  records and whole arrays are followed part by part;
- 102 of its 136 initialization checks, the reads of an object
  with relaxed initialization, which AdaLang follows as a whole since
  1.13.2 and, for an array, element by element since 1.13.3: an element
  or a slice has a value where it is given one, where an `out` parameter
  gives it one, and where a condition known to hold says so; what
  GNATprove knows of the components of a record, and of elements where
  two ways meet at the head of a loop, it does not yet follow;
- 1,122 of its 1,169 termination checks, those in SPARKlib's generic
  units among them: since 1.15.0 AdaLang verifies the generic units of
  imported projects that a corpus instantiates, as GNATprove does, and
  decides a call to a generic formal subprogram by the subprograms the
  instantiations give it, and since 1.16.0 it takes a call that Libadalang
  resolves to an abstract operator that is not a dispatching operation for
  a call of the other subprograms of its name (RecordFlux's `"+" (Index,
  Index)`);
- 682 of its 696 data-dependency (`Global`) checks, those in
  SPARKlib's generic units among them since 1.15.0 and, since 1.16.0, those
  whose callees name a state abstraction that the refined `Global` covers
  by its constituents, or read it through expression functions completed
  in a package's private part (tokeneer). Since 1.17.1, where a body
  reads a global listed as `Output` only, its data dependencies are
  proved only if every path through it gives the whole global a value
  first (`FP-145`). Since 1.17.6 a record written a component at a time,
  a plain loop and a callee's `Refined_Global` count for that (`FP-189`),
  and three of the five checks 1.17.1 stopped proving are proved again;
  the 2 left give it one an element at a time in a `for` loop. And 332 of its
  357 flow-dependency checks, every `Depends` aspect; those left
  are GNATprove's checks of `Initializes` aspects, for which AdaLang has
  no obligation;
- 244 of its 421 predicate checks, which AdaLang raises since
  1.10.0 at an assignment, a call, a declaration and a return; since
  1.13.4 it decides that of the contexts RecordFlux generates, which reads
  the bounds of the buffer an access component designates, at the writes
  of their parts; since 1.16.0 the predicates of what a loop writes hold
  at its head and where the ways of a statement meet, `X in S` of a record
  or an array is its predicate, and the predicate of an unconstrained
  `String` subtype is decided for a string literal (tokeneer's
  `StringF1`). The predicates it leaves unproved read what it does not
  express (the object an access value designates, arrays of arrays,
  components of arrays of records that are not scalar), are those of a
  whole record given an aggregate, or need facts that do not survive a
  loop;
- 322 of its 336 pointer dereference checks, which AdaLang raises
  since 1.11.0 in SPARK code; of the 14 it leaves, 3 are unproved, in
  CoAP-SPARK's own code and in what RecordFlux generates, 9 in the predicate
  of a subtype or other code it does not analyze for its own checks, and 2
  in subprograms outside the verified subset;
- 129 of its 135 discriminant checks, all in CoAP-SPARK, which
  AdaLang raises since 1.13.5 in SPARK code: the selection of a component
  of a variant part, and the assignment to an object with discriminants,
  whose discriminants may not change if it is constrained. Of the
  6 left, 3 are in subprograms outside the verified subset, 2
  unproved, the guard being in a precondition AdaLang does not translate,
  and 1 at a component of an aggregate that a discriminant constrains,
  where AdaLang raises no check;
- 44 of its 44 non-aliasing checks, which AdaLang raises since
  1.16.0 at a call in SPARK code: two actuals that name parts of one
  object, the formal of one of them written, are proved apart from their
  names (different components, static indexes that differ, slices that
  do not meet);
- 183 of its 211 resource leak checks, all in CoAP-SPARK, which
  AdaLang raises since 1.14.0 in SPARK code: at an assignment to an object
  with owning parts, at an `out` actual, and wherever the scope of an
  owning local ends, each owning part being null or moved. Of the
  28 left, 8 are in a subprogram outside the verified subset, 19
  unproved (what is known is dropped by a call of a generic instance
  declared in the subprogram, or does not survive a loop that writes the
  access value without an invariant saying it is null), and 1 at an
  `out` actual of a call of a generic formal subprogram, where AdaLang
  raises no check.

What is left:

- **Unproved (1,912).** AdaLang has the obligation and does not decide it.
  The per-corpus tables below give the reason it reports for each.
- **Unsupported (39).** The obligation is in a subprogram that
  `--verify` leaves outside the verified subset, almost all for a
  dispatching call; 37 of them are in `coap_spark`.
- **No obligation (703).** Checks AdaLang has no kind for
  (contract cases, refined postconditions, unchecked
  conversions, default initial conditions, type invariants); the
  discriminant check of a component of an aggregate; predicate checks
  at the default value of a type, at an allocator and at a component of
  an aggregate, where it raises none yet; and range, index and
  precondition checks at places it does not yet look. "Where the missing
  obligations are", below, says where.

## How to read it

- A **check** is a GNATprove message about one thing it verified at one
  place. A check of a generic unit, which GNATprove repeats for every
  instance, counts once and is proved when every instance is.
- AdaLang's side of a check is the obligation of the corresponding kind on
  the same line, the one at the same column if there is one. Initialization
  is the exception: GNATprove reports "initialization of X proved" once per
  object, at its declaration, where AdaLang checks every read of X and, for
  an `out` parameter, its state at the subprogram's exit. The ledger takes
  all of AdaLang's obligations about that declaration together, and the
  object is as good as the worst of them.
  - **proved-safe**, **unproved**, **unsupported**: AdaLang has that
    obligation, with that verdict. **unreachable**: AdaLang has it and finds
    it in code that is never executed.
  - **no obligation here**: AdaLang knows the kind of check but raises none
    at this place. The tables say what it has instead: the same kind a few
    lines away (the two tools place the check differently), another kind on
    the line, or nothing.
  - **no such obligation kind**: AdaLang has no obligation of this kind at
    all (predicate and pointer-dereference checks, memory leaks, ...).
  - **file without any obligation**: AdaLang raises nothing in the file,
    usually a specification or a library unit outside the analyzed project.
- The corpora are called fully proved because their authors proved them;
  with the provers and limits of this benchmark's toolchain GNATprove
  leaves 22 checks unproved. AdaLang proves none of those.

Reproduce with the results of the `run.sh` lanes in `benchmark-results/`:

```sh
python3 benchmarks/gnatprove_gap_ledger.py \
  --corpus sparknacl=benchmark-results/sparknacl \
  --corpus saatana=benchmark-results/saatana \
  --corpus libkeccak=benchmark-results/libkeccak \
  --corpus coap_spark=benchmark-results/coap_spark \
  --corpus tokeneer=benchmark-results/tokeneer
```

## All corpora

GNATprove proves 15043 checks on these 5 corpora. What AdaLang does with each of them:

| AdaLang | Checks | Share |
| --- | ---: | ---: |
| proved-safe | 12388 | 82.4% |
| unproved | 1912 | 12.7% |
| unsupported | 39 | 0.3% |
| unreachable | 1 | 0.0% |
| no obligation here | 597 | 4.0% |
| no such obligation kind | 101 | 0.7% |
| file without any obligation | 5 | 0.0% |

| Corpus | Proved by GNATprove | AdaLang proved | Unproved | Unsupported | Unreachable | No obligation here | No such kind | File without obligations |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| sparknacl | 2446 | 1973 | 398 | 0 | 0 | 61 | 14 | 0 |
| saatana | 367 | 261 | 97 | 0 | 0 | 9 | 0 | 0 |
| libkeccak | 3321 | 2695 | 512 | 2 | 0 | 82 | 30 | 0 |
| coap_spark | 6795 | 5667 | 756 | 37 | 1 | 301 | 29 | 4 |
| tokeneer | 2114 | 1792 | 149 | 0 | 0 | 144 | 28 | 1 |

Disagreements: 9 checks AdaLang proved that GNATprove did not, 0 definite errors on checks GNATprove proved.

## With GNATprove's verdicts read in

Since 1.8.3 the analyzer does this pairing itself. Given the log of a
GNATprove run on the same sources (`--gnatprove-log`), `--verify` reports
what GNATprove said of each check beside the AdaLang obligation that stands
for it, and lists the checks that have none. Run on the five corpora with
the logs this ledger is made from, it accounts for every check GNATprove
proved, and gives the figures of the table above:

| Corpus | Proved by GNATprove | Proved by AdaLang too | GNATprove's verdict alone, on an AdaLang obligation | GNATprove's verdict alone, no AdaLang obligation | A definite error for AdaLang |
| --- | ---: | ---: | ---: | ---: | ---: |
| sparknacl | 2,446 | 1,973 | 398 | 75 | 0 |
| saatana | 367 | 261 | 97 | 9 | 0 |
| libkeccak | 3,321 | 2,695 | 514 | 112 | 0 |
| coap_spark | 6,795 | 5,667 | 794 | 334 | 0 |
| tokeneer | 2,114 | 1,792 | 149 | 173 | 0 |
| All five | 15,043 | 12,388 | 1,952 | 703 | 0 |

The second column is what AdaLang proves; it is 12,388 with the logs and
without them. The third and fourth are GNATprove's work, reported as
GNATprove's: 1,952 checks on an obligation AdaLang has and did not prove
(the 1,912 unproved, the 39 unsupported and the 1 unreachable above) and
703 for which it
has no obligation. Nothing is left over, which is all that "the gap is
zero" means here: with GNATprove's log beside it, an AdaLang report says
of each of the 15,043 checks who proved it. It does not mean AdaLang proves
them. The logs also hold 13 checks justified in Tokeneer and 22 GNATprove
did not prove (8 in SPARKNaCl, 14 in CoAP-SPARK), of which AdaLang proves
9, the checks said above.

That the analyzer and `gnatprove_gap_ledger.py` pair alike is tested on a
small case by `tests/run_gnatprove_import.sh`; that they give the same
totals on these corpora is what the table shows.

## Where the missing obligations are

701 checks GNATprove proved have no AdaLang obligation at their place. By the construct they are in:

| Construct | Checks |
| --- | ---: |
| argument | 174 |
| object-declaration | 80 |
| in aspect contract_cases | 61 |
| assignment-value | 39 |
| aggregate | 36 |
| component-declaration | 33 |
| in aspect refined_post | 30 |
| subprogram-declaration | 28 |
| in aspect initializes | 25 |
| call-statement | 23 |
| expression-function | 21 |
| in aspect post | 19 |
| slice | 18 |
| instantiation | 15 |
| conditional-expression | 14 |
| subtype-indication | 11 |
| in aspect pre | 11 |
| in aspect dynamic_predicate | 11 |
| qualified-expression | 10 |
| type-declaration | 9 |
| return | 8 |
| subtype-declaration | 4 |
| loop-range | 4 |
| in aspect annotate | 4 |
| condition | 3 |

By GNATprove check, with the constructs it is most often in:

| GNATprove check | Checks | Where |
| --- | ---: | --- |
| range check | 349 | argument 130, object-declaration 73, assignment-value 32, component-declaration 20, expression-function 13 |
| precondition | 92 | subprogram-declaration 21, call-statement 19, in aspect contract_cases 14, argument 11, conditional-expression 8 |
| predicate check | 49 | slice 13, argument 10, type-declaration 8, component-declaration 7, aggregate 6 |
| overflow check | 38 | argument 16, assignment-value 6, in aspect post 5, in aspect pre 3, expression-function 3 |
| contract case | 36 | in aspect contract_cases 36 |
| flow dependencies | 25 | in aspect initializes 25 |
| refined post | 19 | in aspect refined_post 19 |
| index check | 18 | aggregate 15, subtype-indication 2, argument 1 |
| unchecked conversion | 15 | instantiation 15 |
| default initial condition | 12 | component-declaration 6, object-declaration 6 |
| pointer dereference check | 9 | in aspect dynamic_predicate 9 |
| invariant check | 9 | call-statement 4, subprogram-declaration 4, type-declaration 1 |
| initialization check | 5 | argument 5 |
| initialization of | 5 | in aspect abstract_state 3, return 1, subprogram-declaration 1 |
| contract or exit cases | 4 | in aspect contract_cases 4 |
| Container_Aggregates annotation | 4 | in aspect annotate 4 |
| Always_Terminates | 2 | subprogram-declaration 2 |
| data dependencies | 2 | in aspect global 2 |
| postcondition | 2 | in aspect post 2 |
| accessibility check | 2 | expression-function 2 |
| resource or memory leak | 1 | argument 1 |
| discriminant check | 1 | aggregate 1 |
| length check | 1 | conditional-expression 1 |
| assertion | 1 | in pragma postcondition 1 |

Produced by `benchmarks/gnatprove_gap_contexts.py` from the ledger's rows.
It has 701 of the 703 checks without an obligation: the script leaves
out a check whose source file it does not find under the corpus roots it is
given. The construct is read from the syntax alone, from the inside out. What is
left under a `Global` aspect is the initialization of state abstractions
and of globals in sources outside the analyzed project; under a subprogram
declaration, the termination and contract checks of the SPARK library
units, which the lanes do not analyze.

## sparknacl

GNATprove reports 2454 checks (2463 messages, a check of a generic unit being repeated for each instance): 2446 proved, 0 justified by the corpus, 8 not proved. AdaLang raises 10192 obligations.

### Checks GNATprove proved

| AdaLang | Checks | Share |
| --- | ---: | ---: |
| proved-safe | 1973 | 80.7% |
| unproved | 398 | 16.3% |
| no obligation here | 61 | 2.5% |
| no such obligation kind | 14 | 0.6% |

| GNATprove check | Proved | AdaLang proved | Unproved | Unsupported | No obligation | Definite error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| range check | 585 | 466 | 79 | 0 | 40 | 0 |
| initialization of | 356 | 346 | 10 | 0 | 0 | 0 |
| data dependencies | 198 | 197 | 1 | 0 | 0 | 0 |
| assertion | 187 | 111 | 76 | 0 | 0 | 0 |
| overflow check | 155 | 98 | 41 | 0 | 16 | 0 |
| division check | 153 | 153 | 0 | 0 | 0 | 0 |
| index check | 142 | 131 | 11 | 0 | 0 | 0 |
| precondition | 123 | 101 | 22 | 0 | 0 | 0 |
| initialization check | 105 | 90 | 13 | 0 | 2 | 0 |
| Always_Terminates | 103 | 79 | 24 | 0 | 0 | 0 |
| loop invariant initialization | 81 | 46 | 35 | 0 | 0 | 0 |
| loop invariant preservation | 79 | 44 | 35 | 0 | 0 | 0 |
| length check | 67 | 60 | 7 | 0 | 0 | 0 |
| predicate check | 58 | 40 | 15 | 0 | 3 | 0 |
| postcondition | 29 | 10 | 19 | 0 | 0 | 0 |
| loop variant | 10 | 0 | 10 | 0 | 0 | 0 |
| unchecked conversion | 6 | 0 | 0 | 0 | 6 | 0 |
| contract case | 6 | 0 | 0 | 0 | 6 | 0 |
| contract or exit cases | 2 | 0 | 0 | 0 | 2 | 0 |
| flow dependencies | 1 | 1 | 0 | 0 | 0 | 0 |

Where AdaLang has no obligation of the kind at the place:

| What AdaLang has instead | Checks |
| --- | ---: |
| same kind within 3 lines | 35 |
| another kind on this line | 17 |
| fewer obligations of this kind on the line | 5 |
| nothing on this line | 4 |

Reasons AdaLang gives where it has an obligation but no verdict:

| Status | Reason | Checks |
| --- | ---: | ---: |
| unproved | abstract interpretation and the scalar VC portfolio did not certify it | 69 |
| unproved | the invariant is not at the loop-head cut point | 63 |
| unproved | the current range domain does not certify the result | 41 |
| unproved | the current non-relational range domain is inconclusive | 38 |
| unproved | slice bound and array bound ranges remain inconclusive | 21 |
| unproved | current contract transfer does not certify safety | 14 |
| unproved | the object has relaxed initialization and is not known to have a value in every part | 13 |
| unproved | this operator is outside the scalar VC subset | 12 |
| unproved | the callee is not a plain expression function | 11 |
| unproved | the required bounds are not statically known | 10 |
| unproved | this expression form is outside the scalar VC subset | 8 |
| unproved | exit states do not imply the contract | 8 |

### Disagreements

- AdaLang proved, GNATprove did not: 2
  - `sparknacl-sign.adb:589:16` loop invariant
  - `sparknacl-sign.adb:604:55` loop invariant
- AdaLang reports a definite error, GNATprove proved: 0

### AdaLang obligations without a GNATprove check

| Kind | Obligations | Proved | Unproved | Unsupported |
| --- | ---: | ---: | ---: | ---: |
| assertion | 81 | 16 | 65 | 0 |
| division-by-zero | 39 | 39 | 0 | 0 |
| index-check | 953 | 949 | 4 | 0 |
| initialization-check | 2595 | 2581 | 14 | 0 |
| integer-overflow | 1423 | 899 | 524 | 0 |
| postcondition | 1 | 0 | 1 | 0 |
| range-check | 1665 | 1555 | 110 | 0 |

## saatana

GNATprove reports 367 checks (376 messages, a check of a generic unit being repeated for each instance): 367 proved, 0 justified by the corpus, 0 not proved. AdaLang raises 1511 obligations.

### Checks GNATprove proved

| AdaLang | Checks | Share |
| --- | ---: | ---: |
| proved-safe | 261 | 71.1% |
| unproved | 97 | 26.4% |
| no obligation here | 9 | 2.5% |

| GNATprove check | Proved | AdaLang proved | Unproved | Unsupported | No obligation | Definite error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| range check | 103 | 69 | 27 | 0 | 7 | 0 |
| division check | 44 | 44 | 0 | 0 | 0 | 0 |
| overflow check | 31 | 20 | 11 | 0 | 0 | 0 |
| index check | 29 | 22 | 5 | 0 | 2 | 0 |
| precondition | 22 | 10 | 12 | 0 | 0 | 0 |
| length check | 20 | 11 | 9 | 0 | 0 | 0 |
| data dependencies | 20 | 20 | 0 | 0 | 0 | 0 |
| initialization of | 18 | 18 | 0 | 0 | 0 | 0 |
| flow dependencies | 14 | 14 | 0 | 0 | 0 | 0 |
| postcondition | 13 | 3 | 10 | 0 | 0 | 0 |
| assertion | 10 | 2 | 8 | 0 | 0 | 0 |
| Always_Terminates | 10 | 10 | 0 | 0 | 0 | 0 |
| loop invariant initialization | 9 | 4 | 5 | 0 | 0 | 0 |
| loop invariant preservation | 9 | 4 | 5 | 0 | 0 | 0 |
| initialization check | 6 | 5 | 1 | 0 | 0 | 0 |
| predicate check | 5 | 5 | 0 | 0 | 0 | 0 |
| loop variant | 4 | 0 | 4 | 0 | 0 | 0 |

Where AdaLang has no obligation of the kind at the place:

| What AdaLang has instead | Checks |
| --- | ---: |
| same kind within 3 lines | 5 |
| another kind on this line | 2 |
| fewer obligations of this kind on the line | 2 |

Reasons AdaLang gives where it has an obligation but no verdict:

| Status | Reason | Checks |
| --- | ---: | ---: |
| unproved | current contract transfer does not certify safety | 12 |
| unproved | slice bound and array bound ranges remain inconclusive | 12 |
| unproved | the invariant is not at the loop-head cut point | 10 |
| unproved | the slice range is not written as two bounds | 9 |
| unproved | the current non-relational range domain is inconclusive | 9 |
| unproved | this expression form is outside the scalar VC subset | 8 |
| unproved | the current range domain does not certify the result | 7 |
| unproved | static evaluation is inconclusive | 6 |
| unproved | the required bounds are not statically known | 5 |
| unproved | the variant is not at the loop-head cut point | 4 |
| unproved | a record formal requires a plain object-reference actual | 4 |
| unproved | the blocking object is not known to be initialized | 2 |

### Disagreements

- AdaLang proved, GNATprove did not: 0
- AdaLang reports a definite error, GNATprove proved: 0

### AdaLang obligations without a GNATprove check

| Kind | Obligations | Proved | Unproved | Unsupported |
| --- | ---: | ---: | ---: | ---: |
| assertion | 9 | 0 | 9 | 0 |
| division-by-zero | 15 | 15 | 0 | 0 |
| index-check | 166 | 152 | 14 | 0 |
| initialization-check | 529 | 481 | 48 | 0 |
| integer-overflow | 214 | 180 | 34 | 0 |
| length-check | 2 | 0 | 2 | 0 |
| precondition | 26 | 0 | 26 | 0 |
| range-check | 153 | 105 | 48 | 0 |

## libkeccak

GNATprove reports 3321 checks (20673 messages, a check of a generic unit being repeated for each instance): 3321 proved, 0 justified by the corpus, 0 not proved. AdaLang raises 12694 obligations.

### Checks GNATprove proved

| AdaLang | Checks | Share |
| --- | ---: | ---: |
| proved-safe | 2695 | 81.2% |
| unproved | 512 | 15.4% |
| unsupported | 2 | 0.1% |
| no obligation here | 82 | 2.5% |
| no such obligation kind | 30 | 0.9% |

| GNATprove check | Proved | AdaLang proved | Unproved | Unsupported | No obligation | Definite error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| range check | 631 | 480 | 100 | 0 | 51 | 0 |
| overflow check | 569 | 455 | 109 | 0 | 5 | 0 |
| initialization of | 344 | 342 | 1 | 0 | 1 | 0 |
| division check | 306 | 296 | 10 | 0 | 0 | 0 |
| precondition | 273 | 222 | 41 | 1 | 9 | 0 |
| index check | 199 | 136 | 48 | 0 | 15 | 0 |
| data dependencies | 155 | 150 | 5 | 0 | 0 | 0 |
| predicate check | 154 | 122 | 31 | 0 | 1 | 0 |
| loop invariant initialization | 114 | 99 | 15 | 0 | 0 | 0 |
| loop invariant preservation | 114 | 86 | 28 | 0 | 0 | 0 |
| assertion | 90 | 36 | 54 | 0 | 0 | 0 |
| flow dependencies | 81 | 81 | 0 | 0 | 0 | 0 |
| postcondition | 79 | 37 | 41 | 1 | 0 | 0 |
| length check | 74 | 66 | 8 | 0 | 0 | 0 |
| Always_Terminates | 46 | 46 | 0 | 0 | 0 | 0 |
| non-aliasing | 37 | 37 | 0 | 0 | 0 | 0 |
| contract case | 28 | 0 | 0 | 0 | 28 | 0 |
| loop variant | 21 | 0 | 21 | 0 | 0 | 0 |
| initialization check | 4 | 4 | 0 | 0 | 0 | 0 |
| contract or exit cases | 2 | 0 | 0 | 0 | 2 | 0 |

Where AdaLang has no obligation of the kind at the place:

| What AdaLang has instead | Checks |
| --- | ---: |
| another kind on this line | 44 |
| same kind within 3 lines | 21 |
| nothing on this line | 16 |
| fewer obligations of this kind on the line | 1 |

Reasons AdaLang gives where it has an obligation but no verdict:

| Status | Reason | Checks |
| --- | ---: | ---: |
| unproved | the current range domain does not certify the result | 107 |
| unproved | slice bound and array bound ranges remain inconclusive | 61 |
| unproved | the current non-relational range domain is inconclusive | 39 |
| unproved | exit states do not imply the contract | 34 |
| unproved | abstract interpretation and the scalar VC portfolio did not certify it | 34 |
| unproved | the required bounds are not statically known | 31 |
| unproved | the scalar VC portfolio did not certify the predicate | 31 |
| unproved | current contract transfer does not certify safety | 26 |
| unproved | the scalar loop preservation VC was not discharged | 23 |
| unproved | exactly one Increases or Decreases component is required | 19 |
| unproved | Ada division semantics require a provably nonzero divisor | 19 |
| unproved | this operator is outside the scalar VC subset | 14 |

### Disagreements

- AdaLang proved, GNATprove did not: 0
- AdaLang reports a definite error, GNATprove proved: 0

### AdaLang obligations without a GNATprove check

| Kind | Obligations | Proved | Unproved | Unsupported |
| --- | ---: | ---: | ---: | ---: |
| assertion | 141 | 71 | 70 | 0 |
| data-dependencies | 36 | 15 | 21 | 0 |
| division-by-zero | 399 | 390 | 9 | 0 |
| flow-dependencies | 8 | 3 | 5 | 0 |
| index-check | 685 | 658 | 27 | 0 |
| initialization-check | 4680 | 4107 | 569 | 4 |
| integer-overflow | 1026 | 802 | 224 | 0 |
| length-check | 20 | 20 | 0 | 0 |
| loop-invariant-initialization | 17 | 10 | 7 | 0 |
| loop-invariant-preservation | 17 | 3 | 14 | 0 |
| loop-variant | 2 | 0 | 2 | 0 |
| postcondition | 3 | 0 | 3 | 0 |
| precondition | 19 | 4 | 15 | 0 |
| range-check | 1619 | 647 | 972 | 0 |
| termination | 4 | 3 | 1 | 0 |

## coap_spark

GNATprove reports 6809 checks (7423 messages, a check of a generic unit being repeated for each instance): 6795 proved, 0 justified by the corpus, 14 not proved. AdaLang raises 23197 obligations.

### Checks GNATprove proved

| AdaLang | Checks | Share |
| --- | ---: | ---: |
| proved-safe | 5667 | 83.4% |
| unproved | 756 | 11.1% |
| unsupported | 37 | 0.5% |
| unreachable | 1 | 0.0% |
| no obligation here | 301 | 4.4% |
| no such obligation kind | 29 | 0.4% |
| file without any obligation | 4 | 0.1% |

| GNATprove check | Proved | AdaLang proved | Unproved | Unsupported | No obligation | Definite error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| precondition | 2294 | 2036 | 172 | 12 | 74 | 0 |
| Always_Terminates | 869 | 854 | 13 | 0 | 2 | 0 |
| range check | 845 | 605 | 95 | 2 | 143 | 0 |
| postcondition | 379 | 197 | 180 | 0 | 2 | 0 |
| pointer dereference check | 336 | 322 | 3 | 2 | 9 | 0 |
| assertion | 299 | 254 | 41 | 3 | 0 | 0 |
| overflow check | 278 | 194 | 68 | 0 | 16 | 0 |
| initialization of | 277 | 263 | 6 | 7 | 1 | 0 |
| division check | 265 | 265 | 0 | 0 | 0 | 0 |
| resource or memory leak | 211 | 183 | 19 | 8 | 1 | 0 |
| predicate check | 181 | 57 | 79 | 0 | 45 | 0 |
| discriminant check | 135 | 129 | 2 | 3 | 1 | 0 |
| length check | 108 | 94 | 11 | 0 | 3 | 0 |
| index check | 96 | 68 | 27 | 0 | 1 | 0 |
| loop invariant preservation | 47 | 35 | 12 | 0 | 0 | 0 |
| loop invariant initialization | 47 | 40 | 7 | 0 | 0 | 0 |
| data dependencies | 42 | 35 | 5 | 0 | 2 | 0 |
| flow dependencies | 28 | 26 | 0 | 0 | 2 | 0 |
| initialization check | 21 | 3 | 15 | 0 | 3 | 0 |
| default initial condition | 12 | 0 | 0 | 0 | 12 | 0 |
| unchecked conversion | 9 | 0 | 0 | 0 | 9 | 0 |
| non-aliasing | 7 | 7 | 0 | 0 | 0 | 0 |
| Container_Aggregates annotation | 4 | 0 | 0 | 0 | 4 | 0 |
| contract case | 2 | 0 | 0 | 0 | 2 | 0 |
| accessibility check | 2 | 0 | 0 | 0 | 2 | 0 |
| loop variant | 1 | 0 | 1 | 0 | 0 | 0 |

Where AdaLang has no obligation of the kind at the place:

| What AdaLang has instead | Checks |
| --- | ---: |
| same kind within 3 lines | 126 |
| nothing on this line | 97 |
| another kind on this line | 67 |
| fewer obligations of this kind on the line | 11 |

Reasons AdaLang gives where it has an obligation but no verdict:

| Status | Reason | Checks |
| --- | ---: | ---: |
| unproved | current contract transfer does not certify safety | 125 |
| unproved | exit states do not imply the contract | 107 |
| unproved | the required bounds are not statically known | 70 |
| unproved | this expression form is outside the scalar VC subset | 62 |
| unproved | this attribute is outside the scalar VC subset | 46 |
| unproved | the scalar VC portfolio did not certify the predicate | 44 |
| unsupported | outside bounded verification subset | 37 |
| unproved | the callee is not a plain expression function | 28 |
| unproved | the actual of the formal subprogram is given by each instance | 23 |
| unproved | slice bound and array bound ranges remain inconclusive | 22 |
| unproved | abstract interpretation and the scalar VC portfolio did not certify it | 22 |
| unproved | the current range domain does not certify the result | 22 |

### Disagreements

- AdaLang proved, GNATprove did not: 7
  - `rflx-coap_server-options_and_payload_data.adb:323:7` precondition
  - `rflx-coap_client-options_and_payload_data.adb:323:7` precondition
  - `rflx-coap-option_type.adb:353:7` precondition
  - `rflx-coap-option_type.adb:363:7` precondition
  - `rflx-coap_server-definite_message.adb:323:7` precondition
  - `rflx-coap-coap_message.adb:408:7` precondition
  - `rflx-coap_server-application_response.adb:367:7` precondition
- AdaLang reports a definite error, GNATprove proved: 0

### AdaLang obligations without a GNATprove check

| Kind | Obligations | Proved | Unproved | Unsupported |
| --- | ---: | ---: | ---: | ---: |
| assertion | 67 | 35 | 24 | 8 |
| data-dependencies | 17 | 3 | 14 | 0 |
| discriminant-check | 1 | 1 | 0 | 0 |
| division-by-zero | 15 | 15 | 0 | 0 |
| flow-dependencies | 3 | 3 | 0 | 0 |
| index-check | 882 | 838 | 24 | 20 |
| initialization-check | 12284 | 11661 | 253 | 370 |
| integer-overflow | 1119 | 879 | 155 | 85 |
| length-check | 19 | 11 | 2 | 6 |
| non-aliasing | 2 | 2 | 0 | 0 |
| pointer-dereference | 77 | 76 | 1 | 0 |
| postcondition | 44 | 10 | 33 | 1 |
| precondition | 203 | 106 | 76 | 21 |
| predicate-check | 32 | 0 | 32 | 0 |
| range-check | 1327 | 547 | 668 | 111 |
| resource-leak | 9 | 6 | 3 | 0 |
| termination | 70 | 37 | 33 | 0 |

GNATprove messages not counted as checks: function contract feasibility proved (Z3: 1 VC in max 0.0 se (2); function contract feasibility proved (CVC5: 1 VC in max 0.0  (2).

## tokeneer

GNATprove reports 2127 checks (2205 messages, a check of a generic unit being repeated for each instance): 2114 proved, 13 justified by the corpus, 0 not proved. AdaLang raises 10043 obligations.

### Checks GNATprove proved

| AdaLang | Checks | Share |
| --- | ---: | ---: |
| proved-safe | 1792 | 84.8% |
| unproved | 149 | 7.0% |
| no obligation here | 144 | 6.8% |
| no such obligation kind | 28 | 1.3% |
| file without any obligation | 1 | 0.0% |

| GNATprove check | Proved | AdaLang proved | Unproved | Unsupported | No obligation | Definite error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| initialization of | 708 | 701 | 4 | 0 | 3 | 0 |
| data dependencies | 281 | 280 | 1 | 0 | 0 | 0 |
| flow dependencies | 233 | 210 | 0 | 0 | 23 | 0 |
| precondition | 226 | 192 | 25 | 0 | 9 | 0 |
| range check | 208 | 73 | 27 | 0 | 108 | 0 |
| Always_Terminates | 141 | 133 | 8 | 0 | 0 | 0 |
| postcondition | 57 | 17 | 40 | 0 | 0 | 0 |
| index check | 56 | 51 | 5 | 0 | 0 | 0 |
| length check | 42 | 31 | 11 | 0 | 0 | 0 |
| division check | 41 | 41 | 0 | 0 | 0 | 0 |
| overflow check | 29 | 27 | 1 | 0 | 1 | 0 |
| predicate check | 23 | 20 | 3 | 0 | 0 | 0 |
| refined post | 19 | 0 | 0 | 0 | 19 | 0 |
| loop invariant initialization | 19 | 8 | 11 | 0 | 0 | 0 |
| loop invariant preservation | 19 | 7 | 12 | 0 | 0 | 0 |
| invariant check | 9 | 0 | 0 | 0 | 9 | 0 |
| assertion | 3 | 1 | 1 | 0 | 1 | 0 |

Where AdaLang has no obligation of the kind at the place:

| What AdaLang has instead | Checks |
| --- | ---: |
| another kind on this line | 75 |
| nothing on this line | 39 |
| same kind within 3 lines | 30 |

Reasons AdaLang gives where it has an obligation but no verdict:

| Status | Reason | Checks |
| --- | ---: | ---: |
| unproved | exit states do not imply the contract | 33 |
| unproved | current contract transfer does not certify safety | 24 |
| unproved | slice bound and array bound ranges remain inconclusive | 11 |
| unproved | the current non-relational range domain is inconclusive | 10 |
| unproved | the scalar loop preservation VC was not discharged | 9 |
| unproved | the blocking object is not known to be initialized | 9 |
| unproved | the required bounds are not statically known | 8 |
| unproved | this expression form is outside the scalar VC subset | 7 |
| unproved | the expression conflicts with its symbolic scalar sort | 5 |
| unproved | some path to the exit does not assign the whole object, or it is a state abstraction | 4 |
| unproved | a record formal requires a plain object-reference actual | 4 |
| unproved | the scalar loop initialization VC was not discharged | 4 |

### Disagreements

- AdaLang proved, GNATprove did not: 0
- AdaLang reports a definite error, GNATprove proved: 0

### AdaLang obligations without a GNATprove check

| Kind | Obligations | Proved | Unproved | Unsupported |
| --- | ---: | ---: | ---: | ---: |
| assertion | 19 | 5 | 14 | 0 |
| division-by-zero | 10 | 10 | 0 | 0 |
| index-check | 270 | 194 | 66 | 10 |
| initialization-check | 5202 | 4809 | 353 | 40 |
| integer-overflow | 230 | 134 | 94 | 2 |
| length-check | 56 | 16 | 40 | 0 |
| postcondition | 4 | 2 | 2 | 0 |
| precondition | 96 | 44 | 52 | 0 |
| predicate-check | 10 | 10 | 0 | 0 |
| range-check | 1446 | 433 | 1004 | 9 |

