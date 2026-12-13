# Supported Verification Subset

This document is the behavioral contract for `--verify`. It defines the
source constructs and proof claims that AdaLang Analyzer currently supports.
The implementation and regression corpus take precedence over aspirational
examples elsewhere in the documentation.

It goes from what a result means to what it rests on:

- [Meaning of a result](#meaning-of-a-result) and the
  [enumerated obligations](#enumerated-obligations): what `--verify`
  raises, where, and what each obligation is proved from.
- The [scalar VC language](#scalar-vc-language): the expressions the
  provers are given.
- What is known of an object and what a call does to it:
  [parts of an object](#parts-of-an-object),
  [objects that always hold a value](#objects-that-always-hold-a-value),
  [what a call leaves known of its actuals](#what-a-call-leaves-known-of-its-actuals),
  [objects and effects the analysis does not follow](#objects-and-effects-the-analysis-does-not-follow),
  [calls as terms](#calls-as-terms) and
  [the postcondition of a callee](#the-postcondition-of-a-callee).
- [Assertions as assumptions](#assertions-as-assumptions) and the
  [supported control flow](#supported-control-flow).
- What is [outside the subset](#outside-the-subset), and the
  [evidence and change control](#evidence-and-change-control) behind this
  document.

## Meaning of a result

The unit of verification is one enumerated proof obligation at one source
location. A `Proved_Safe` result means only that the named obligation was
discharged for every state represented by the supported analysis at that
location. It is not a whole-program proof and says nothing about unenumerated
checks, target representation, unchecked conversion, concurrency, or code the
front end could not resolve.

`Definite_Error` means the represented state establishes failure.
`Unproved` means neither safety nor failure was established. `Unreachable`
means no represented path reaches the operation. `Unsupported` means the
subprogram or control-flow boundary is outside this contract. An unsupported
scalar translation within an otherwise supported boundary remains `Unproved`
and carries a reason code and blocking expression.

No missing, `Unproved`, `Unsupported`, or ordinary rule-finding result may be
interpreted as proof of safety.

## Enumerated obligations

The table names every obligation. A row whose name is a link is a summary:
the section it links to has the whole of its proof basis and boundary.

| Obligation | Supported proof basis | Current boundary |
|---|---|---|
| Division by zero | Exact/range exclusion of zero; otherwise scalar `divisor /= 0` VC; where no body the analysis walks has the division (a contract, a predicate, a default initial condition of a declaration), a divisor whose static value is not 0 | Integer scalar divisor only |
| [Integer overflow](#integer-overflow) | Operation base-type range; otherwise scalar bounds VC | Integer `+`, `-`, `*`, `/`, and selected power checks |
| [Range](#range) | Both bounds of the target subtype, resolved as of its elaboration; otherwise scalar bounds VC against those same two bounds | Integer scalar initialization, assignment, and conversion; the bounds of a slice; an actual parameter and what an `out` or `in out` formal gives back; the conversion of `X'Length`; the value a function returns; the bounds of a range constraint of a `for` loop or a quantified expression |
| [Index](#index) | The indexed object's own bounds per dimension; otherwise scalar bounds VC against those bounds, an own-range `for` loop, or the object's own `'First` and `'Last` taken as symbols | Array objects and scalar indices; each bound of a slice that is the target of an assignment |
| [Length](#length) | An aggregate with an `others` choice; otherwise a scalar VC that the two lengths are equal in each dimension | An array given to a target, where a compiler keeps the check; the operands of `and`, `or` and `xor` on arrays |
| [Predicate](#predicates) | The predicate of the subtype as a scalar Boolean VC, of the value given or of the object as the state knows its components once it is written | A value given to an object, to a part of one or to a formal, in SPARK code; none where the value already has the predicates of its own subtype |
| [Dereference](#dereferences) | The access value is not null, as a scalar VC over its token | An explicit `.all`, and an access value as the prefix of a component, an indexed component, a slice or an array attribute, in SPARK code; none where the subtype of the access value excludes null |
| [Discriminant](#discriminants) | The prefix object's own static discriminant constraint selects the variant declaring the component; otherwise a scalar VC that the discriminant selects it, or that the target of an assignment is not constrained or keeps its discriminants | A component of a variant part read, written or given as an actual, and the assignment of a record with known discriminants, in SPARK code; elsewhere a component selected directly from an object declared with an explicit discriminant constraint |
| [Resource leak](#resource-leaks) | The owning parts of the object are null or moved, as a scalar VC over their tokens; a value that moves the target's own owning parts | The target of an assignment, an `out` actual, and a local wherever its scope ends, of a type with owning parts, in SPARK code |
| [Non-aliasing](#non-aliasing-of-actual-parameters) | The two actuals denote parts of one object that cannot overlap: different components, elements at static indexes that differ, slices with static bounds that do not meet | A call in SPARK code that gives two actuals naming parts of one object, the formal of at least one of them written |
| [Initialization](#initialization) | Flow-sensitive definite-initialization state | Each read of a tracked scalar object; each `out` parameter and `Output` global at the subprogram's normal exit |
| Assertion | Abstract Boolean evaluation; otherwise scalar Boolean VC | `Assert`, `Assert_And_Cut`, and `Check` conditions |
| [Precondition](#preconditions-and-postconditions) | Formal-to-actual substitution and scalar Boolean VC | Resolved calls with supported scalar contracts, an operator that a declaration defines and a renaming among them |
| [Postcondition](#preconditions-and-postconditions) | Joined normal-exit state and scalar Boolean VC | Supported scalar exits and contract expressions, `X'Old` among them |
| [Loop invariant initialization](#loop-invariants-and-loop-variants) | Entry-edge abstract/symbolic state | Leading invariants on supported loops; an invariant inside the body, from each entry state up to it |
| [Loop invariant preservation](#loop-invariants-and-loop-variants) | Generic one-iteration abstract/symbolic VC | A straight-line scalar loop body, with at most two independent conditionals along a path and nested loops stepped over; for an invariant inside the body, from it back to it |
| [Loop variant progress](#loop-invariants-and-loop-variants) | Strict two-state scalar progress VC plus static base-type bounds | One leading, single-component `Increases` or `Decreases` variant, on the loop bodies invariant preservation covers |
| [Termination](#termination) | The body is seen to return | Each function, and each procedure under `Always_Terminates` |
| [Data dependencies](#data-and-flow-dependencies) | An over-approximation of what the body touches is within what its `Global` aspect allows | Each subprogram body and expression function that has a `Global` aspect |
| [Flow dependencies](#data-and-flow-dependencies) | What each output may depend on, worked out from the body path by path, is what its `Depends` aspect lists for it | Each subprogram body and expression function that has a `Depends` aspect |

### Integer overflow

**Proof basis.** Operation base-type range; otherwise scalar bounds VC. For
a type declared `range L .. H`, or derived from one, whose base range the
compiler chooses: with
GNAT (a GNAT project, or files named on the command line), the base range
GNAT chooses, the smallest of the 8, 16, 32 and 64-bit ranges that holds
the part of it the language guarantees (RM 3.5.4 (9)); with an ObjectAda
project, or Rational Apex views named with `--apex-view` or
`--apex-import`, that guaranteed part, a result within it not overflowing
provided each operand that is itself an operation is within it too, as the
state knows it or, where the result was proved, as the solvers prove it.
Either way a result outside it is `Unproved`, never a `Definite_Error`: the
compiler, its switches and RM 4.5 (10) may let it be computed. The
universal and root types keep the guaranteed part of their declared range.
In an instance, a generic formal integer type has the base range of the
type of its actual, not the range of the actual subtype.

**Boundary.** Integer `+`, `-`, `*`, `/`, and selected power checks.

Machine-width safety is a separate overflow obligation. A solver refutation
of an assertion containing potentially overflowing arithmetic is not promoted
to `Definite_Error` merely from mathematical-integer semantics. The base
range an overflow check tests against is resolved to the full derivation
root, not one immediate-parent hop: a twice-derived type (RecordFlux's
`Index is new Length range 1 .. Length'Last`, itself `Length is new
Natural`, for instance) would otherwise be checked against an intermediate
ancestor's own narrower first-subtype constraint rather than the true
machine range every derivation ultimately inherits. The same base-range
fallback also applies when an ordinary (non-derived) subtype's own declared
constraint isn't statically known — e.g. `N : Natural range 0 ..
Arr'Length`, where `Arr` is an unconstrained array parameter — by widening
to the named type's own fully-unwound base subtype; Ada scalar subtyping
only ever narrows, so this is always a sound, if looser, envelope. This
resolves the *base-range gate* that loop-variant progress and overflow
checks require before attempting a proof; it does not by itself guarantee
the proof succeeds, and does not affect loop-variant obligations already
blocked upstream by an undischarged leading invariant.

### Range

**Proof basis.** Both bounds of the target subtype, resolved as of its
elaboration; otherwise scalar bounds VC against those same two bounds.

**Boundary.** The check is raised in six places:

- **Initialization, assignment and conversion.** Integer scalar
  initialization, assignment, and conversion into a signed or modular
  subtype whose two bounds are both known; a subtype with a bound that is
  not (`range 1 .. N` for a variable or unconstrained `N`) is `Unproved`.
  An array given to an array subtype has no such check: its length is
  checked (see [Length](#length)), and the bounds of a slice where it is
  written, below. Nor has an access value or a record given to a target:
  such a check could never fail.
- **The bounds of a slice.** The two bounds of a slice written
  `A (L .. H)`, against the bounds of `A` as an index check takes them,
  at `A`: proved when both bounds are within them, when the slice is known
  to be null, which Ada does not check, or when a scalar VC shows that
  they are within them whenever `L <= H`. A slice given by a subtype name
  or a `'Range` is `Unproved`. A slice that is the target of an assignment
  has an [index check](#index) at each bound as well.
- **Actual parameters.** An actual parameter against the subtype of its
  integer formal, and what an `out` or `in out` formal gives back against
  the subtype of the actual: raised only where the check is needed, that is
  not when the receiving subtype has every value of its type nor when the
  form of the actual alone says it fits (a name of that subtype or of one
  declared from it, a static value, arithmetic whose interval over the
  operands' subtypes fits). The way in is decided as an assignment is; the
  way back is `Unproved` whenever it is raised, nothing being known of the
  value the callee leaves beyond the formal's subtype.
- **The conversion of `X'Length`.** The conversion of `X'Length`, a
  universal integer, to the integer type its context expects, at the
  attribute: against the base range of the type where the length is an
  operand of one of the type's own operators, a comparison, a membership
  test or a range among them, and against the subtype anywhere else -- a
  qualified expression, or the operand of an operator that a declaration
  defines, whose formal gives the subtype. None where nothing is converted
  (both operands universal, or a length that is a static value), and none
  beside the check of an assignment, an actual parameter or a conversion,
  which is the one raised there. Where the type is declared with a range of
  its own its base range is the implementation's to choose: the check is
  proved when the length is within the declared range and its opposites,
  which every base range has (RM 3.5.4 (9)), and is `Unproved` otherwise.
  The type is that of the other operand where the length is an operand of a
  binary operator and Libadalang resolves the operation as universal: in
  `(Bit_Len + 7) / 8 <= Data'Length` the first operand inside it that has
  one (`Bit_Len`), never the right operand of `**`, which is a `Natural`
  whatever the type of the power.
- **The value a function returns.** The expression of a `return`
  statement, or that of an expression function, against the result
  subtype of a function with an integer result; decided as an assignment
  is. None where the value is a name, a call, a conversion or a qualified
  expression whose own subtype is statically within the result subtype:
  a compiler makes none there.
- **The bounds of a range constraint.** In `for K in T range L .. H`, of a
  loop or a quantified expression, `T` an integer subtype with static
  bounds: a range that is not null has both its bounds in `T`. The check
  is raised at `K` and reported as `K in T range L .. H`. It is proved when
  the range is always null, or when `L >= T'First` and `H <= T'Last` each
  hold, which is stronger: from the intervals of the bounds, from the
  subtype of a bound that is a name, a call, a conversion or a qualified
  expression (never from that of an operation, whose value is of the base
  type, nor from `'First` or `'Last`, which a null array need not have in
  its index subtype), or by a scalar VC. Never a `Definite_Error`. A loop's
  range is evaluated once, on entry, and decided in each state the loop is
  entered with; that of a quantified expression where the expression is
  evaluated, after the guards before it.

The range a stored value is checked against is the one the declaration of
the target gives: the constraint of `Held : Integer range 1 .. 5`, of a
record component or of an array type's components declared that way, of an
access type's designated subtype, and, through a renaming, that of the
renamed object. The check is `Unproved` when the two bounds of that range
are not both known as of its elaboration, and for a target of any other
form.

### Index

**Proof basis.** The indexed object's own bounds per dimension -- the index
constraint on its declaration, or its constrained array type or subtype --
otherwise scalar bounds VC against those bounds; or, with no bounds a
declaration fixes, either the index is the parameter of a `for` loop over
that same dimension of that same object (`for I in A'Range`, `A'Range (N)`,
or `A'First .. A'Last`), or a scalar VC places it between the object's own
`'First` and `'Last` taken as symbols, one pair per dimension.

**Boundary.** Array objects whose bounds a declaration fixes, and scalar
indices. An array whose type is constrained by an enumeration subtype whose
bounds are literals -- the type itself, `Field` of `subtype Field is
Virtual_Field range F_Ver .. F_Last` -- has the positions of those bounds,
and an index of that enumeration is its position. An object of an
unconstrained array type that takes its bounds from a string literal, from
another object whose bounds are known, or from a slice whose bounds a
declaration fixes (`Head : constant Bytes := N (2 .. 9)`), has those bounds;
one declared with a concatenation whose left operand is a string literal
that is not empty, a component or a `'Image` (`"Issuer: " & Image`) starts
where that operand does (RM 4.5.3), its last bound unknown. One with no
bounds anything fixes (a formal parameter, or an
object initialized from one, from a call or from an aggregate) proves only
in the own-range loop form or against those symbols: its index subtype says
what its bounds may be, not what they are.

In SPARK code, the symbols of a one-dimensional local array are tied to
what its declaration gives, read where the declaration is elaborated: the
two bounds of its index constraint, `L .. H` or `X'Range`
(`Buffer : Bytes (0 .. Buffer_Size - 1)`), and for an object of an
unconstrained subtype those of its initial value -- the bounds a slice is
written with (`Data : constant Bytes := Buffer (First .. Last)`), those of
an array object or of what an access value designates, 1 as the first
bound of an image, and what the predicate of the result subtype of a
function it is a call of, an expression function too, says of the bounds
or the length of the current instance against a static value (`StringF1'First = 1`,
`StringF1L12'Last <= 12`), where the callee is SPARK code, and what the
postcondition of that function says of `F'Result'First` and
`F'Result'Length` where its precondition holds
(`X : constant Bytes := Declared (N)` has the length `N` where
`Declared'Result'Length = Integer (N)`). Nothing is
tied for an array one of whose bounds is a product of two values neither
of which is static, nor a division by such a value
(`CV_N : Byte_Array (1 .. CV_Size_Bytes * N)`): in the context of every
check that follows, a nonlinear fact can keep a solver from a proof it
finds without it, and so could the other bound alone. Nothing is tied for
a declaration in a loop or in a body with a `goto` either: elaborated
again, it is a new object with bounds of its own, under the same symbols.

The array an access value designates, `X.all`, has the bounds and the
length `X'First`, `X'Last` and `X'Length` give (see
[Dereferences](#dereferences)): `Ctx.Buffer.all (Ctx.First .. Ctx.Last)`
is within the buffer where a precondition places `Ctx.First` and
`Ctx.Last` between `Ctx.Buffer'First` and `Ctx.Buffer'Last`. A component
`R.C` declared with an index constraint `L .. H` of one range, each bound
static or a discriminant of the record, has the bounds that constraint
gives, the discriminant read as that of `R`: `T.Data (1)` of
`Data : String (1 .. Len)` is within bounds where `T.Len > 0`. And `X'Old`
and `X'Loop_Entry`, `X` an array object or a parameter, have the bounds of
`X`, which do not change while `X` exists (not so of a component or of
what an access value designates).

**The bounds of a target slice.** A slice that is the target of an
assignment, `A (L .. H) := ...`, has an index check at `L` and one at `H`,
where GNATprove has them, besides the [range check](#range) of the slice at
`A`; a target slice given by a subtype name or a `'Range` has one, at the
range, which is `Unproved`. Each bound is decided on its own, as the check
of the slice is: proved when it is within the bounds of `A`, when the slice
is known to be null, or when a scalar VC shows that it is within them
whenever `L <= H`. It is never a definite error, a bound outside the array
being legal in a null slice. A slice that is read, or given to a formal,
has the check at `A` alone, as in GNATprove.

### Length

**Proof basis.** The value is an aggregate with an `others` choice, which
has the bounds of what it is given to, in every dimension where the two
lengths are not static and the same; otherwise a scalar VC that the two
lengths are equal in each dimension. The length of an object or a component
is a number where a declaration fixes its bounds and a symbol of its own
otherwise, that of a slice is worked out from its two bounds, or is that of
`Y` for a slice over `Y'Range`, and that of a call or a conversion is the
number its subtype gives; a length that is a number on one side is asked of
the other.

**Boundary.** An array given to a target, where a compiler keeps the check,
which is where GNATprove reports one.

Where it is raised:

- In an assignment the value is converted to the subtype of the target when
  the target has a constrained one -- a slice, a component, an object or a
  formal declared with one: checked at the value.
- The same for the initial value of an object declared with a constrained
  subtype, the value a function with a constrained result subtype returns,
  an actual parameter for a formal of a constrained subtype, the operand of
  a conversion to one, and a component given by name in a record aggregate.
- Where the bounds of the target of an assignment are not static the
  assignment has a check of its own, reported at the `:=`.
- The operands of `and`, `or` and `xor` on arrays, at the operator, static
  lengths or not.

None where both lengths are static and the same, or where the two are of
one and the same constrained subtype. A bound is static when it is written
with static values or with `X'First`, `X'Last` or `X'Length` of an object or
a subtype named outright whose bounds are, as a compiler folds it; an object
declared with an unconstrained subtype has the bounds of its initial value,
which are not static whatever that is; a slice has the length of its range,
not that of what it is a slice of; a conditional expression has a static
length when its dependent expressions all have the same.

Its verdicts:

- Never a `Definite_Error`: lengths known to differ are `Unproved`.
- `Unproved` for a value that is a call of a function with an unconstrained
  result or a concatenation, for a conditional expression whose dependent
  expressions are not all of one static length, and where a length depends
  on a record component the analysis does not follow.
- A generic unit is analyzed as it is written: a length that is static only
  in its instances has its check, which GNATprove, analyzing the instances,
  does not have.

### Predicates

SPARK keeps the predicate of the subtype of an object wherever the object,
or a part of it, is given a value, and GNATprove checks it there. In SPARK
code (see "SPARK code") `--verify` raises the same predicate check:

- at an assignment, of the value assigned, for the subtype of the target;
  and, once it is written, of each object the target is a part of whose
  subtype has a predicate (`Ctx.Rate := R` checks the predicate of `Ctx`);
- at a call, of each actual of mode `in` or `in out`, for the subtype of
  the formal, when the call is made; and, once a procedure call returns,
  of each actual of mode `out` or `in out`, for the predicates of its own
  subtype that the formal's do not give, and of each object it is a part
  of;
- at the declaration of an object with an initial value;
- at a `return` statement and at the expression of an expression
  function, for the result subtype;
- at a conversion or a qualified expression whose subtype has a
  predicate.

No check is raised for a predicate the value already has: the value of an
object, of a part of one or of a call keeps the predicates of its own
subtype, which were checked where it was given that value. `T := S`, the
two of one subtype, and `Get (Ctx)` where `Ctx` has the subtype of the
formal have no check, as they have none from GNATprove.

The check is decided by the solvers, the name of the type standing for the
value in the predicate: the value itself for a scalar subtype, the object
for any other, as the state knows its components once it is written. A
component named alone in the predicate of a record type ("Rate >
Min_Padding_Bits") is the component of the object. Every part of the
predicate has to be expressed in the scalar VC language -- a check cannot
leave out what it does not express, as an assumption can -- and the check
is `Unproved` otherwise: a predicate that reads the object an access value
designates, one quantified over the elements of an array that is not taken
value by value (see "Quantified expressions and loop parameters"). For a
string literal of an unconstrained `String` subtype, whose bounds are the
first value of the index subtype and that plus its length minus one (RM
4.2(11)), a predicate written with `and`, `or`, `not`, comparisons, `+`,
`-`, integer literals and the `'First`, `'Last` and `'Length` of the
current instance is evaluated (tokeneer's `StringF1'First = 1 and
StringF1'Last >= 0` at `File.SetName (..., "./System/cert.dat")`); any
other predicate of a string literal is `Unproved`. The bounds of the array an access component
designates are expressed (see "Scalar VC language"): the predicate of the
contexts RecordFlux generates, `Valid_Context (..., Context.Buffer,
Context.Cursors)`, is checked at `Ctx.Buffer := null`, at
`Ctx.Cursors (Fld) := (...)`, at `Ctx.Verified_Last := ...` and at
`Ctx := Ctx'Update (...)`, from the predicate `Ctx` has on entry. A
component of an object of mode `out` that is not written
yet is a value of its subtype, as GNATprove takes it: after `C.Count := 0`
the predicate `Count < Limit` holds whatever `Limit` is. Where the solvers
find the predicate false the check is `Unproved` too, never a definite
error.

No check is raised yet at the default value of a type or of an object
declared without an initial value, at an allocator, nor at a component of
an aggregate.

### Dereferences

A dereference raises `Constraint_Error` when the access value it reads is
null, and GNATprove checks that it is not. In SPARK code (see "SPARK code")
`--verify` raises the same check, at the dereference:

- `P.all`, of `P`;
- `P.C`, `P (I)`, `P (I .. J)`, and `P'First`, `P'Last`, `P'Length` and
  `P'Range`, where `P` is of an access type: the dereference is implicit.

No check is raised where the subtype of the access value excludes null --
an object, a parameter or a component declared `not null`, or of a subtype
or an access type that is -- as GNATprove raises none: the value is
checked where it is given. Nor is one raised outside SPARK code, where what
an access value designates can be reached by names the analysis does not
follow, nor in the predicate of a subtype, which is not analyzed for its
own checks.

The check is decided by the solvers: `P /= null` as the translation of
that condition has it (see "Access values"). It is proved from a
precondition, from the left operand of `and then` or the condition of an
`if` that tests the access value, from a callee's postcondition, and from
an expression function such as RecordFlux's `Has_Buffer (Ctx)` whose body
says so. A write through the access value, `P.all (I) := X` or
`P (I .. J) := X`, leaves it as it was, and so does a write to an element of
another array. An assignment to the access object gives it the value
assigned (see "Access values"): after `P := Q` what is known of `Q` is
known of `P`, after `P := new T` it is not null, and after `P := null` a
dereference of `P` is a definite error. The check is `Unproved` where the access value is a part of
an object reached through another dereference, or the element of an array,
or the result of a call: the translation has no name for it.

### Discriminants

Reading or writing a component of a variant part raises `Constraint_Error`
when the discriminant of the record does not select the variant that
declares it, and an assignment to a constrained record raises it when the
value has other discriminants (RM 4.1.3(15), 5.2(10)). GNATprove checks
both. A component selected from an object declared with a static
discriminant constraint that selects its variant is proved wherever it is,
and one that the constraint excludes is a definite error. In SPARK code
(see "SPARK code") `--verify` raises the other checks too, decided by the
solvers:

- at `R.C`, read, written or given as an actual of any mode, `C` a
  component of a variant part: the discriminant of `R` is one of the
  choices of the variant, and of each variant around it, `others` standing
  for none of the choices of the other variants. It is proved from the
  condition of an `if` or a `case` alternative, from the left operand of
  `and then`, from a precondition (`Pre => Socket.Is_Secure`), and after a
  return on the other variant;
- at `T := V`, `T` a record with known discriminants: `T` is not
  constrained (see `'Constrained`, in "Objects that always hold a value"),
  or each discriminant of `V` is that of `T`. The discriminants of `V` are
  those an aggregate gives, by name or position, those of the record a
  name, an `'Update` or a delta aggregate starts from -- neither changes a
  discriminant. Where `T` is an object declared with a constraint the check
  is at `V`, as GNATprove reports it; at the statement otherwise.

A discriminant has a value wherever the object has been elaborated: that of
an `out` parameter is its actual's, and is read before anything is
written. One without a default never changes, so what is known of it stands
across every write and call (see "Parts of an object"); one with a default
changes when the whole object is given another value, a call that writes
the object among them, where the object is not constrained. After an
assignment of an aggregate the discriminants are those it gives, and after a
declaration with a discriminant constraint those of the constraint. The
check is a definite error only where both `T'Constrained` and the
discriminants of `T` and `V` are known: discriminants that differ fail it
only if `T` is constrained, and a constrained `T` only if they differ
(those of a function's value, or of a global nothing gives a value on
entry, are not known). Otherwise it is proved or `Unproved`. A component
of a prefix the translation has no name for (see "Parts of an object"), and
a choice that is a subtype with a predicate, leave it `Unproved`; outside
SPARK code only the static constraint is taken.

### Resource leaks

An object of an owning type -- a named access-to-variable type that is
pool-specific (neither `access all` nor `access constant`), a record that
has a component of one, through a private type whose full view is SPARK
code -- must not be overwritten or go out of scope while it designates
something: what it designates could no longer be freed. GNATprove checks
this ("resource or memory leak"), and in SPARK code (see "SPARK code")
`--verify` raises the same checks, each part of the object that is of an
owning access type being null or moved:

- at `T := V`, `T` of a type with owning parts: before the assignment,
  where `V` does not move them itself -- `Ctx := Ctx'Update (Last => 0)`,
  `Ctx := (Ctx.Buffer, 0)` and `Ctx := (Buffer => Ctx.Buffer, ...)` move
  the parts they name, and that is proved without the solvers; a
  component `'Update` or a delta aggregate replaces is not moved;
- at an actual of a formal of mode `out`: before the call;
- at a local, reported on its declaration: on every way out of its scope
  that is not an exception -- its end, a `goto`, an `exit`, a `return` --
  each decided in the state that way carries.

What makes a part null or moved is what the state knows (see "Access
values"): a precondition, a postcondition, an assertion, an assignment of
`null`, a move, `Free`, a local declared without a value, an `out`
parameter on entry. The check is never a definite error: a move the
translation does not see (in a conditional expression, an allocator, an
actual) leaves the part as it was. It is `Unproved` where the owning parts
are not all known -- an array of owning values, a tagged type, a private
type whose full view SPARK does not see and that is annotated `Ownership`
-- and where the state was dropped between the move and the check (a
call of a generic instance declared in the subprogram, a loop that the
part is written in without an invariant that says it is null). A private
type whose full view SPARK does not see and that is not so annotated has
no owning parts, as for GNATprove.

Two facts this rests on are rules that SPARK code obeys and GNATprove
checks: an object moved out of is not read before it is assigned again,
so the state takes it as null; and an `out` parameter is not read before
it is written, so its owning parts are null on entry, its actual being
checked at the call.

### Non-aliasing of actual parameters

SPARK forbids a call to pass two actuals that may denote overlapping parts
of one object where the formal of at least one of them is written (mode
`out` or `in out`), unless the other is an `in` formal of a type passed by
copy (SPARK RM 6.4.2). GNATprove checks it at each call where the two
actuals name parts of the same object ("non-aliasing of formal
parameters"), and in SPARK code (see "SPARK code") `--verify` raises the
same check: one obligation at the actual of the first such formal, in the
order of the formals, for every pair that actual is the first of.

**Proof basis.** Each pair denotes parts that cannot overlap: at the first
step where the two names differ, components of different names
(`Ctx.Inner_Ctx` and `Ctx.In_Data`), elements at static indexes of which
one differs (`S (0, 0)` and `S (1, 0)`), an element at a static index
outside a slice with static bounds, two slices with static bounds that do
not meet, or a null slice. Decided from the names alone, without the
solvers.

**Boundary.** `Unproved` where one name is the other or a part of it, and
where an index or a bound that decides it is not static
(`Swap (G (I, 0), G (J, 0))`). An actual that is not the name of a part of
an object -- an expression, a function call, a dereference, an attribute,
a renaming -- gives no pair, and two names of different objects none
either: SPARK code passes distinct objects. Never a `Definite_Error`.

### Initialization

**Proof basis.** Flow-sensitive definite-initialization state; an object
that always holds a value (see "Objects that always hold a value") is
`Proved_Safe` whatever the state.

**Boundary.**

- Tracked scalar objects and documented composite write summaries, at each
  read. A target name, `@`, is a read of the object, or of the part of it,
  that the target of its assignment names; its operation reads `@`.
- Each `out` parameter at the subprogram's normal exit, proved when every
  path that returns has assigned the whole parameter, passed it to a callee
  that always writes it, or given a value to each of its parts (see "Parts
  of a record and of an array").
- A global of mode `Output` in a `Global` or `Refined_Global` aspect has the
  same obligation as an `out` parameter, at its name in the aspect: proved
  when the state at the normal exit has the whole object initialized,
  whether the body assigned it or a call did. A state abstraction is proved
  through the calls that name it as an `Output`; its `Output` in a `Global`
  aspect whose body has a `Refined_Global` stays `Unproved`, the obligations
  being at the constituents.
- Each object a call takes as it finds it, at the call (below).

**What comes from outside.** In SPARK code an object declared outside a
subprogram and read by it is the business of its callers, as it is for
GNATprove. On entry to a subprogram that is SPARK code, `--verify` takes as
initialized every object its contract lists with a mode other than `Output`
-- the `Refined_Global` where the body has one -- and, with no `Global`
aspect, every object the body and all it calls were followed to the end and
found only to read; nothing is taken of an object such a body writes, which
it is not known to read first, nor when the body was not followed to the end.
The same list, as the caller sees it, is raised at each call as one
`initialization-check` per object, whose operation reads "`P` reads `G`"
and whose subject is the object: at a call statement, a call in an
expression, a function called with no actuals, and an operator a declaration
defines, in a declaration, an assertion or a contract alike. A callee that is
not SPARK code and has no `Global` aspect is not asked about: its body was
not entered on any understanding. Such an obligation that does not hold is
`Unproved`, never a definite error: whether the callee reads the object on
the way this call takes it is not known at the call.

Nothing is taken on entry to a subprogram passed as a generic actual, or by
`'Access`: it is called where the call names something else, and no call says
what it reads. Its reads stay `Unproved`.

This is an assumption of a verdict, and these are its limits. A call made
while a package is elaborated is not verified, so nothing is raised there,
and the objects a main subprogram reads are not checked against what
elaboration initializes, which GNATprove does; a body with `SPARK_Mode => Off`
that calls SPARK code raises nothing either.

**`Relaxed_Initialization`.** SPARK code can leave such an object with parts
that have no value: for GNATprove its initialization is a matter of proof, and
an `Output` or an `out` parameter says nothing of it. So an object with that
aspect, or of a type that has it or is made of something that has it, or a
parameter the aspect of its subprogram names, is left out of all of the above
and followed as a whole: it is known to have a value in every part where it
is given, as a whole, a value that has one -- a value of a scalar type, an
object that does not have relaxed initialization or is known to have a value
in every part, the result of a function that does not have relaxed
initialization, or an aggregate, a conditional expression or a concatenation
of such values -- and where a `for` loop gives every element a value of a
scalar type (as below). It is also known to have one where a condition known
to hold says `X'Initialized` of the whole object: a precondition on entry, an
assertion or an assumption after it, a loop invariant where it is assumed,
under `and`, `and then` and `not`, and under `or` and `or else` where the
condition is false. Nothing else gives it one: an `in` or `in out` parameter
may come with parts that have none -- but for one of a scalar type, which
has a value, its actual being checked at the call as GNATprove checks it --
and a call, or the write of a part with a value that may have parts with
none, leaves it unknown. A read of a scalar
part of it is an `initialization-check`, proved where the whole object is
known to have a value in every part and `Unproved` otherwise; GNATprove
proves some of those from what it knows of each part. Copying the whole
object, or a part of it that is not a scalar, into an object with relaxed
initialization or as the actual of a formal with it reads no value and has no
obligation, nor has such a parameter or `Output` at the exit. In a
verification condition a part read directly is taken to have a value, its own
check being decided where it stands, as GNATprove does. `X'Initialized` of
the whole object is true where it is known to have a value in every part.

Where such an object is an array of one dimension, the verification
condition also follows which of its elements have a value. An element given
a value of a scalar type has one; so has every element of a slice given a
value with no part that has none, and every element of an element or a
slice passed as the actual of an `out` or `in out` parameter that has a
value in every part on return -- one without relaxed initialization, or one
whose `X'Initialized` is a conjunct of the callee's postcondition. A
precondition, an assertion or an assumption after it, and a loop invariant
where it is assumed, that say `X (I)'Initialized`, `X (L .. H)'Initialized`
or `X'Initialized`, also inside a quantified expression, say it of those
elements. Then `X'Initialized` of an element, of a slice or of the whole
array is decided from what was said, and so is the `initialization-check`
of a read of an element, of a slice or of the whole array. Nothing is ever
said of an element having no value, and a write of the whole object, or a
call that may leave parts of it without one, gives its value a new name of
which nothing is known. Two ways that meet after an `if`, or at the head of
a loop, keep only what both said of the same value, which is often nothing
where the elements were written on one of them: such a read is `Unproved`
where GNATprove proves it. A copy of a slice of such an object into another
one gives the target nothing either. `X.C'Initialized` of a component is not
decided. The other parameters of that subprogram are not concerned, nor is
an object an index or a slice bound of the actual reads. A state abstraction
is not such an object: GNATprove takes one as initialized by its `Output`,
whatever its constituents.

**What a call leaves of the globals it writes.** After a call of SPARK code
-- a formal subprogram of a generic that is SPARK code and an instance
included -- a global its contract lists as `Output` is initialized, which is
the callee's own obligation, raised at the aspect when its body is verified.
An object that was initialized before such a call still is: every value SPARK
code stores is one. Its value is gone, as it was.

**Parts of a record and of an array.** In SPARK code the components of a
record are followed one by one, at any depth, as GNATprove follows them: a
component is given a value by an assignment and as the actual of an `out` or
`in out` parameter of a call of SPARK code, for which naming it is no read. A
read of a component is proved where that component has a value, and the object
is initialized once every component has. A join keeps what every path gave a
value to. That needs one shape and every component in sight: a record with a
variant part is not followed through a branch on its discriminant, and one with
a private ancestor is not complete, the components of that ancestor being out
of sight. A default is not taken for a component, as GNATprove does not take
it for an `out` parameter. A discriminant has a value wherever the object has
been elaborated, and `X'Constrained` reads no value.

An array is followed as a whole. A `for` loop gives one a value as a whole when
it visits every index of the array, `for I in A'Range` or `for I in S` where
`S` is the subtype the array's type is indexed by -- by that declaration, not
another subtype of the same type; it holds no `exit`, `return`, `raise` or
`goto`; and on every path through its body it assigns `A (I)`, with `I` the
loop parameter itself. `A` can be a component. GNATprove goes further on some
loops: a range with the static bounds of the array, a second array of the
loop, a nested loop. Those stay `Unproved`. Elements assigned by name do not
make the array initialized.

### Preconditions and postconditions

**Precondition.** Proved from formal-to-actual substitution and scalar
Boolean VC, for resolved calls with supported scalar contracts. An operation
whose operator a declaration defines is such a call, and its obligation is
at the operator, the operands standing for the formals in order. A call of
a renaming asks what the subprogram it renames asks, past renamings, the
renaming's actuals standing for that subprogram's formals by position.

A parameter of a record type is, in the precondition, the object that is
its actual: a whole object, or a part of one that its name settles (see
"Parts of an object"), that is initialized where the call is made. What
`Valid (Ctx, F)` reads of `Ctx` in the precondition of `Get (Box.Inner)`
are the components of `Box.Inner`, those the caller's state says something
of and those it does not. Any other actual of a record type -- a call, an
aggregate, an element at an index that is not known -- leaves the
parameter with what is known of the actual as a whole. On a call a
subprogram makes of itself no parameter is read as an object of the
caller: those are the parameters themselves.

**Postcondition.** Proved from the joined normal-exit state and scalar
Boolean VC, for supported scalar exits and contract expressions. `X'Old`
is the value `X` had on entry, once the precondition holds (see "`'Old`
and `'Loop_Entry`"). `F'Result`, of a scalar result, is the value each
return statement gives, or the expression of an expression function; where
the returns give values the join at the exit does not keep apart, it is a
value of the result's sort of which nothing is known. Where the result
subtype is an unconstrained array subtype of one integer index,
`F'Result'First`, `F'Result'Last` and `F'Result'Length` are the bounds of
what each return statement gives, where it has terms for them: an array
object or a slice, a dereference, a string literal or a positional
aggregate (whose first bound is that of the index subtype), a named
aggregate of static choices, a conversion or a qualified expression of
one of those, or a call of a function whose postcondition says what the
bounds of its result are. Returns that give bounds the join does not keep
apart leave the postcondition unproved.

The checks inside the precondition and the postcondition of a verified
subprogram are obligations too. The precondition is evaluated on entry,
before it is assumed: nothing is known there but the subtypes of the
parameters -- in SPARK code their predicates too (see "Predicates of
subtypes in SPARK code") -- and what the precondition itself establishes
operand by operand. The postcondition is evaluated in the state at the normal exit.
Where the subprogram is outside the verified subset these obligations are
`Unsupported`.

A precondition or postcondition written on a separate spec -- the generic
declaration of a generic subprogram among them -- applies to the
body only when the spec resolves precisely and conforms to the body
parameter by parameter (same names, modes, and type text, in order); each
spec parameter then denotes the same value as its body counterpart, at entry
and at the normal exit. Otherwise the spec contract contributes no facts.

### Loop invariants and loop variants

**Loop invariant initialization.** Proved from the entry-edge
abstract/symbolic state, for leading invariants on supported loops. For a
loop over a range (`for I in ...`), the state is that of the start of the
first iteration: the range is not empty and the parameter is its first
value (its last, with `reverse`).

**Loop invariant preservation.** Proved by a generic one-iteration
abstract/symbolic VC, for these loop bodies:

- a straight-line scalar body;
- a straight-line scalar body containing a non-nested `if`/`elsif`/`else`
  chain (the `else`, and any number of `elsif` parts, may be omitted) whose
  arms each independently reach the loop's back edge;
- a straight-line scalar body containing a single non-nested `case`
  statement whose alternatives each independently reach the loop's back
  edge;
- one further conditional, nested in an arm or sequential after the first,
  within the branch budget described below;
- any of these with `while` and `for` loops nested in it, which the walk
  steps over (see "A loop nested in the body").

**An invariant inside the body.** A `Loop_Invariant` that is not first in
its loop is checked in the state where it stands, which every iteration
reaches and which assumes nothing of it: what that state proves holds on
entry and after every iteration. Otherwise, when the pragma is a statement
of the loop body itself and reads no `'Old`, the loop is
cut where it stands: initialization is proved from each state the loop is
entered with (sixteen at most) through the body up to the invariant, and
preservation from the invariant through the rest of the body, the loop head
and the body up to it again, on the paths the walk below follows, which
steps over a loop nested in the body as below. None of
these invariants is assumed at the loop head: SPARK has a loop's invariants
in one place.

An `exit`, `exit when`, `return` or `raise` in the body ends the path that
takes it out of the loop, which then asks nothing of the invariant: the
invariant is checked on the paths that come back to the loop's head, an
`exit when` being walked past with its condition false, and an `if` one of
whose arms leaves the loop through its other arm. Declarations in the body
are walked as the analysis of the subprogram goes through them, and so are
the proof pragmas (`Assert`, `Assume`, `Assert_And_Cut`, `Check`, and the
loop's other invariants): the walk goes on knowing the condition, which is
checked where the pragma stands as everywhere else.

**A loop nested in the body.** The walk steps over a `while` or `for`
loop nested in the body, and goes on where that loop is left. What the
nested loop writes -- what "What every iteration starts from" below counts
as written -- has a value of its own after it, of which nothing is known
but its subtype; where the loop makes a call or writes through an access
value, so has everything a call could change. What it does not write keeps
what the walk knew of it. Where every invariant leading the nested loop is
proved (its own walk is done first) and no `exit` statement of its own
leaves it, what holds where it is left is known too: of a `while` loop, its
leading invariants, which hold at its head, and its condition false; of a
loop over a range that is shown not to be empty where it is entered, the
end of its last iteration, walked as below for "Where a loop over a range
is left" from its leading invariants and its parameter in the range. An
`exit` of the nested loop to the loop walked, or out of it, leaves the
walk's iteration as any other. A nested loop with a `goto` in it, or one
that writes through a renaming or names a subprogram declared in a body,
ends the walk, and the invariant stays unproved.

For a loop over a range, the invariant is checked at the start of the next
iteration: the parameter had a value other than the last one of the range
and now has the one after it (before it, with `reverse`), the range being
that of the bounds where the loop was entered. A bound is that of entry
where it is built from literals, constants and parameters of mode `in`,
bounds of arrays, and objects the loop does not write (see "What every
iteration starts from"): Ada evaluates the range once, where the loop is
entered, so `for I in 0 .. M - 1`, `M` a variable the loop leaves alone,
knows `I < M` in its body. Where a bound may change during the loop, or the
range is not one of these forms, the parameter has a value of its own there
that nothing relates to the one before (FP-139: 1.12.3 checked the next
iteration with the value it had). A range is
`L .. H`, `X'Range`, a subtype (`0 .. N - 1` for a modular type declared
`mod N`), or `T range L .. H`.

**What every iteration starts from.** The head of a loop knows, each time
round, the bounds of arrays, and what is known of the value of an object
declared outside the loop that holds the one it was declared with: a
constant, or a formal parameter or generic formal object of mode `in` -- of
an array only in SPARK code, where no other name writes it, its contents
included. Under `--verify` it knows as well what is known where the loop is
entered of a local object or a parameter of the subprogram that nothing in
the loop writes, as GNATprove does: a loop changes only what it writes. The
loop writes an object it assigns or a part of, passes as the actual of an
`out` or `in out` parameter, or names in a write reference; and every
object, when it makes a dispatching call or one of an unknown callee,
instantiates a generic, names a subprogram declared in a body (which may
write the objects around it) or writes through a renaming. An object of a
type other than a scalar or an array of scalars keeps what is known of it
only where the loop makes no call and writes nothing through an access
value; a renaming, an aliased parameter, an object that is not tracked or
one that may share storage with another keeps nothing. What is known of
such an object holds after the loop too, its exit being its head. The
proofs of preservation above, and those of an invariant inside the body,
start from that and from the leading invariants; what the code before the
loop established of anything else is not known there. A loop whose leading
invariants are proved, which the second pass of the run summarizes by
them, starts each iteration from the same and the invariants, taken from
the edge into the loop; where more than one edge from outside the loop
reaches its head (an `if` without `else` just before the loop), from what
the edges say alike, each edge with what it brought the last time the
analysis went along it.

**Where a loop over a range is left.** A `for` loop over a range whose
bounds cannot change during the loop, shown not to be empty where the loop
is entered, is left by its head after its last iteration: where every
invariant leading its body is proved, what holds there is what holds at the
end of that iteration -- one iteration walked from its head, as for
preservation, with the parameter at the last value of the range (the first,
with `reverse`), and each invariant proved where it stands that only
pragmas follow in the body. A postcondition, an assertion or a check after
the loop is decided from that. A `while` loop and a plain loop are left with
their leading invariants, which hold at their head. An `exit` statement
leaves any loop by its own way, with the state where it stands.

A missing or non-final `others`, a multi-choice or discontiguous case
alternative, a third independent conditional along any single path (nested
or sequential), a nested loop the walk cannot step over, or unsupported
transfers remain outside this subset.

**The checks of a leading invariant.** An overflow check inside a leading
invariant is decided at the head, as the invariant is evaluated there; when
the head does not decide it -- it assumes the loop's invariants only when
each is proved, so one that is not leaves it knowing little -- it is
decided in each state the loop is entered with and at the start of the
next iteration of the walk above, which assumes the leading invariants at
the head as GNATprove does, and proved when proved in every one of them.
So the overflow of `Offset + Remaining` in `Offset + Remaining =
Data'Length` is proved where another invariant of the loop is not.

**Loop variant progress.** Proved by a strict two-state scalar progress VC
plus static base-type bounds, for one leading, single-component `Increases`
or `Decreases` variant on the same iteration subset as invariant
preservation (straight-line, or with a non-nested `if`/`elsif`/`else` chain
or single-choice-per-alternative `case`); usable leading invariants must
first discharge.

A leading `Loop_Invariant` or `Loop_Variant` pragma is one preceded, within
the loop body, only by other leading loop-invariant/loop-variant pragmas --
either may come first. `Loop_Variant (Increases => I); Loop_Invariant (I <=
N);` and the reverse order both leave the invariant leading, since Ada/SPARK
attaches no meaning to their relative order.

When a loop carries more than one leading invariant, each is assumed
independently before the loop body is walked: one invariant's condition
failing to translate to the scalar VC language contributes nothing on its
own (that invariant's own obligations stay `Unproved`), but never discards
the facts already assumed from the loop's *other*, independently
translatable leading invariants -- a loop guard or sibling invariant
outside the scalar subset does not, by itself, block preservation or
variant progress for an otherwise-provable one.

The walk that proves a leading loop invariant preserved goes through the
loop body with the same effects as the analysis of the subprogram: a
procedure call, and a function call that may change state, change what they
may change (see "Objects and effects the analysis does not follow") before
the invariant is checked again.

For a supported loop variant, the expression is translated in both the state
before the generic iteration and the state after its back edge. `Decreases`
requires a nonnegative entry value and a strictly smaller exit value;
`Increases` requires a strictly larger exit value. Both values must remain
within the expression base type's static bounds, which supplies the finite
lower or upper bound needed for the corresponding termination argument.

#### How an `if` chain is joined

The arms are joined with the same merge machinery used at ordinary CFG
merge points -- one `Join_On_Condition` call per `Condition_Node` in the
chain, right-folded so an N-arm chain yields N-1 nested `ite` terms, exactly
matching Ada's own `elsif` desugaring.

- A scalar binding on which two arms disagree is represented at each fold
  as an SMT `(ite <selector> <true-term> <false-term>)` term, letting facts
  already established before the branch (such as the loop guard) carry
  through the disjunction regardless of which arm actually ran.
- The selector is the branch's own condition when that condition translates
  to the scalar VC language (correlating it with any of the condition's own
  free variables appearing elsewhere in the obligation), or otherwise an
  anonymous, totally unconstrained boolean symbol standing in for it (sound
  for any selector value, but unable to correlate with anything else in the
  obligation).
- A fresh, unconstrained symbol is used instead of an `ite` only when a
  binding's own sort disagrees between arms, an unreachable defensive case.
- Array-element and pointer-dereference writes are tolerated (never
  symbolically tracked, so skipping them leaves no stale binding), and so
  is a record-component write whose name settles which part is written,
  which renews that part as an assignment outside a loop does (see "Parts
  of an object"); any other record-component write is not, since that
  *is* symbolically tracked and could otherwise resolve to a stale
  pre-write value.
- An `elsif`/`else` part is folded only when it continues the *same*
  `If_Stmt` as the branch that reached it, distinguished by walking the
  branch condition's AST ancestry back to its owning `If_Stmt`.

#### The branch budget

A lexically distinct, genuinely nested `If_Stmt`/`Case_Stmt` inside any
arm's own body (as opposed to that arm's own `elsif`/`else` continuation),
or an independent, sequential `if`/`elsif`/`else`/`case` construct reached
after the first one's own arms rejoin, draws on the same per-path
`Branch_Budget` (initially 2, spent once per independent chain or case
statement entered, never for a chain's own `elsif`/`else` continuations or a
case's own sibling alternatives) that the first, outermost conditional
itself spent one unit of.

So exactly one such nested-or-sequential second conditional is folded the
same way the first is, by the same one-level soundness argument applied
recursively (each arm's own recursive walk must still independently reach
the loop's back edge before anything is joined). A third independent
conditional along any single path exhausts the budget and conservatively
bails to `Unproved` with `branch-budget-exceeded` provenance naming the
blocking condition, the same as every genuinely nested or sequential
conditional did before this budget existed.

#### How a `case` statement is joined

The alternatives are joined via one `VC.Join_On_Range` call per alternative
(bar a trailing, explicit `others`, the fold's base case needing no
selector, exactly mirroring `elsif`'s own bare trailing `else`),
right-folded the same way the `elsif` chain is.

- Every alternative but `others` must have exactly one choice in its
  `F_Choices` (a single expression or a single `..` range, never a
  `|`-separated or discontiguous set: unioning multiple choices into one
  covering range would unsoundly admit selector values that belong to a
  different, or no, alternative, so a multi-choice alternative is rejected
  outright rather than range-unioned) and that choice's bounds must be
  statically known (`Choice_Interval.Known`).
- The selector for each alternative's `ite` is a range-membership predicate
  over the case selector's own translated term (`Integer_Term`) rather than
  a boolean condition, falling back to the same anonymous, totally
  unconstrained boolean symbol `Join_On_Condition` uses when a selector or
  bound doesn't translate.
- A lexically nested `If_Stmt`/`Case_Stmt` inside any one alternative's own
  body draws on the remaining `Branch_Budget` the same way as for `elsif`,
  up to the same two-independent-conditionals-per-path limit.

### Termination

**Proof basis.** The body is seen to return:

- no loop but a `for` loop over a discrete range or an array (the same for
  a quantified expression);
- no `goto`, tasking or `delay`;
- no call through an access value or by dispatching;
- no recursion, direct or through what it calls;
- and every subprogram it calls seen to return in the same way from its own
  body.

A call to a generic formal subprogram returns when the subprogram that each
instantiation of its generic in the run gives it is seen to return,
following a formal given another formal of an enclosing generic to that
one's instantiations: the actual it names, the null procedure of a `null`
default, or, for a `<>` default, the subprogram of its name visible at the
instantiation. That one is taken to be the primitive of the actual type of
the formal's first parameter that has the formal's name and number of
parameters; with none, for `=` and `/=` of a nonlimited type whose
equality is that of its scalar and access parts (no record with a variant
part) and for an ordering operator of a scalar type or of an array of
discrete components, the predefined operator. A `<>` default is not
resolved when another subprogram or entry of that name and number of
parameters, whose first parameter may be of that type, is declared in a
declarative region around the instantiation, in the generic formal part
of one, in a parent unit, or in a package or among the primitives of a
type that a use clause there names: it could be the one visible.

A predefined operation, an intrinsic, an instance of `Unchecked_Conversion`
or `Unchecked_Deallocation` and a function of a language-defined or GNAT
library unit are taken to return.

A call never denotes an abstract subprogram that is not a dispatching
operation: overload resolution leaves such a declaration out (RM 6.4(8/2)).
Libadalang can still resolve a call to one -- RecordFlux declares `"+"
(Index, Index)` abstract so that index arithmetic goes through an operator
of its `Operators` package that takes a `Length`, and Libadalang takes
`First + 1` for the abstract one. Such a call is taken for a call of one
of the other subprograms of its name visible at the call: it returns when
at least one such subprogram that is not abstract is found and every one
found is seen to return.

**Boundary.** Raised for each function, and for each procedure that has the
aspect `Always_Terminates` or is declared in a package that has it -- or in
a generic package without it that an instantiation of the run puts in such
a package --, at the name in its first declaration, unless `SPARK_Mode` is
`Off` there. Raised as well, and proved, at a generic formal procedure
whose default is `null`, in a generic package that must terminate, when an
instantiation of the run takes the default: the null procedure returns.

`Unproved`:

- for a `while` or plain loop, even one with a loop variant;
- for iteration through a user-defined iterator;
- for a call to a generic formal subprogram that an instantiation gives a
  subprogram not shown to return, or a `<>` default not resolved, or whose
  generic the run does not instantiate;
- for a call to a library procedure, an imported subprogram or one whose
  body is not among the sources;
- and for a caller of any subprogram that is not itself shown to return,
  which GNATprove proves on the assumption that the callee does.

Calls the source does not show (a subtype predicate, a default
initialization, a finalization) are not followed. Never a `Definite_Error`.

### Data and flow dependencies

**Data dependencies, proof basis.** An over-approximation of what the body
touches is within what its `Global` aspect allows: every name in the body
that denotes an object declared outside it, through renamings and
dereferences, and the effects of every subprogram it calls, taken from that
subprogram's `Global` aspect (its `Refined_Global` where the body is
visible) or, when it has none, worked out from its body in the same way.

- An object that is read must be listed with a mode other than `Proof_In`,
  unless it is read in assertions only; one that may be written, or whose
  `'Access` or `'Address` is taken, must be listed as `Output` or `In_Out`.
- A constituent is accepted under the state abstraction that the
  `Refined_State` of an enclosing package body, or its own `Part_Of`, puts
  it in.
- A state abstraction that a callee's `Global` names is accepted where the
  body has a `Refined_Global` that lists every constituent the
  `Refined_State` gives the state, each with a mode that allows what the
  call does to it.
- A call goes by the callee's `Refined_Global` where the caller is inside
  the package body that holds the callee's body, or, for an expression
  function completed in the private part of a package declaration, inside
  that private part or the package's body.
- A constant whose value depends on no variable is not a global: a deferred
  constant by the value its completion gives it, a generic formal object of
  mode `in` seen from an instance by the actual of the instantiation.
- A generic formal subprogram without a `Global` aspect touches nothing
  when every instantiation of its generic among the sources gives it a
  subprogram that touches nothing: a `null` default touches nothing, a
  `<>` default is the subprogram it is resolved to under
  [Termination](#termination), and one that is not resolved touches what
  is not known. An instance of a generic subprogram
  touches what the generic's `Global` aspect says; an instance of
  `Unchecked_Conversion` or `Unchecked_Deallocation` touches nothing but
  its parameters.

**Data dependencies, boundary.** Raised for each subprogram body and
expression function that has a `Global` aspect, at the aspect, unless
`SPARK_Mode` is `Off` there. It is GNATprove's check: an entry of the aspect
that the body does not use, or uses less than its mode allows, does not fail
it.

`Unproved` when something the body touches is not allowed, and whenever the
effects of a callee are not known: no aspect and no body among the sources,
an imported or library subprogram without an aspect, a generic formal
subprogram without one that some instantiation gives a subprogram touching
something, an instance of a generic subprogram without one, a call that
dispatches or goes through an access value, recursion without an aspect,
tasking. Aliasing through access
values and reads the source does not show (a default initialization) are not
followed. Never a `Definite_Error`: `Global_Contract_Mismatch` reports a
violation.

**Flow dependencies, proof basis.** What each output may depend on is
worked out from the body, path by path, as the inputs whose values on entry
can reach its value on exit:

- An assignment gives its target what its expression and the indexes of
  the target are made of, and the conditions the assignment is under: those
  of the enclosing `if` and `case` statements, those a loop goes round and
  is left under (worked out to a fixed point), and those under which an
  earlier `return` was taken. A raise ends a path that gives the outputs
  nothing.
- The components of a record object are followed one by one, an array as a
  whole: an assignment to one component replaces that component, one to an
  element adds to the array. The bounds of an array are worked out apart
  from its elements, and are a part of the value of the whole array, its
  attributes `'First`, `'Last`, `'Length` and `'Range` nothing else: those
  of a parameter or global of an unconstrained type are an input, those of
  a local what its declaration reads, those of a subtype constrained by an
  expression that reads no variable none.
- A call makes of each of its outputs what the callee's `Depends` aspect
  says (its `Refined_Depends` where the refinement is visible); a callee
  without one is worked out from its body when that is SPARK code, or from
  its `Global` aspect, or from what its body touches, each output then
  depending on every input. A generic formal subprogram is followed as one
  that touches nothing when every instantiation gives it such a subprogram
  (see data dependencies). What a callee reads of a state abstraction is
  what the caller holds of it; a constituent the caller does not see stands
  for its state.
- A function's result is what its return expressions are made of, under
  the conditions they are reached under.
- The value on entry of an `out` parameter, and of an object the `Global`
  aspect lists as `Output`, is no input: reading it is an initialization
  error, the business of the initialization obligations. A constant whose
  value depends on no variable is no input. A read of an object with
  `Async_Writers` may bring in its value from outside, a read of one with
  `Effective_Reads` writes it, and a write to one with `Effective_Writes`
  keeps what was written before.
- A constituent maps to the state abstraction the aspect names, through the
  `Refined_State` of its package body or its own `Part_Of`.

Proved when each output may depend on what the aspect lists for it and on
nothing else: no flow is missing, none listed is shown not to exist, and no
object the `Global` aspect lists as `Proof_In` reaches an output. It is
GNATprove's check, which reports a missing dependency and an "incorrect
dependency" alike.

**Flow dependencies, boundary.** Raised for each subprogram body and
expression function that has a `Depends` aspect, at the aspect (for a
subprogram declared apart from its body, at the declaration's), unless
`SPARK_Mode` is `Off` there; a body with a `Refined_Depends` is checked
against the `Depends` aspect, through the refinement.
`Unproved` when the dependencies differ from the aspect and whenever they
are not worked out: a callee whose dependencies are not known (as for data
dependencies), an exception handler, a `goto`, a package declared in the
body, a procedure call in prefix notation, a call through an access value
or that dispatches, `'Access` or `'Address`, tasking (an entry, or an
operation of a protected object, which reads and writes the object without
naming it). Never a `Definite_Error`: `Depends_Contract_Mismatch` reports each
difference where the dependencies are worked out, and
`Incomplete_Depends_Contract` what the aspect leaves out.

## Scalar VC language

The external prover portfolio operates on mathematical integers and Booleans.
The supported translation includes initialized scalar names, integer and
Boolean literals, unary negation and `not`, arithmetic `+`, `-`, and `*`,
comparisons, equality, Boolean connectives, conditional and case
expressions, supported integer conversions, bounded quantifiers, the scalar
parts of an object that its name settles (see "Parts of an object"), and
side-effect-free expression functions that can be inlined within the depth
limit of eight bodies -- called with arguments or without an argument list (`Inv`,
`Pkg.Ready`), the body being read where the call stands, with what is known
there of the objects it names. A call of a function renaming (`function Fits
(V : U64; Bits : Natural) return Boolean renames Fits_Into`) is a call of
the function it renames, where the formals of both have the same names in
the same order; otherwise it is opaque, the formals of a renaming standing
for those of the renamed function by position. A power `B ** N` whose base
has a known value and whose exponent is a numeral where the body is read --
a formal bound to one, as `Bits` of `(if Bits < U64'Size then V < 2 **
Bits)` is in `Fits_Into (V, 4)` -- is its value, of any size; in a modular
type only below the modulus, which for a type declared `mod 2 ** K`, `K`
63 or more (RecordFlux's `U64`), is above any value of at most 18 digits.
With any other exponent, a power whose base is a known value from 2 to 16
is a function of the exponent, one for each base and each base type that is
not part of a generic unit: `2 ** Size` is the same value wherever `Size`
is, and nothing else is known of it, not even that it is positive.
`T'Pos (X)` is `X`, and `T'Val (N)` is
`N`: an integer is its own position, and the term of an enumeration value is
its position. `T'Min (L, R)` and `T'Max (L, R)` of an integer or an
enumeration subtype are the lesser and the greater of `L` and `R`. Integer `/`, `mod`, and `rem` are translated only when the divisor
is provably nonzero and their Ada sign semantics are encoded: a nonzero
literal, a name whose interval excludes zero or whose value is known and
not zero (a named number, a constant), or an attribute or an
arithmetic expression whose value or interval does -- `Byte'Size`, or
`2 * Width + 1` with `Width` in `0 .. 10`.

### Conditional and case expressions

A conditional expression is the value of the dependent expression its
conditions select, and `True` where it is a Boolean one without an `else`
part and none of its conditions holds. A case expression is the value of
the alternative that what selects is in; a choice is a value, a range, or
a subtype without a predicate. Where what selects is known when the
expression is translated -- a parameter of an expression function that the
call bound to a literal, most of all -- the alternative is chosen then and
the others are not translated at all. Where it is not known and no
alternative is `others`, the value when no choice is met is one of which
nothing is known: the choices cover the subtype of the selecting
expression, to which the term that stands for it may not be confined.
Each dependent expression is translated with what is known where the
whole expression stands, not with what its condition adds, so that one
which needs its condition to be translated at all -- the division in
`(if N /= 0 then Total / N > 1)` -- is not, and the expression with it.

### Access values

An access value is compared with `null` by `=` and `/=`. It is the token
that the value of an object that is not a scalar has (see "Calls as
terms"), and `null` is one token wherever it is written. What is known
lasts as long as that token does: an assignment to the object ends it, and
so does a call. A write to elements of an array does not, unless the
access value is in one of those elements: that write changes what an
access value may designate, never the access value. The token of a record
or an array, which such a write may change, is renewed there. What the token
of an access value says is said of the access value alone, not of what it
designates: a function given one is no function of its arguments (see
"Calls as terms").

An assignment of an access value to an object or to a component of one
gives it the token of the value, read before the write: `Moved :=
Ctx.Buffer; Ctx.Buffer := null` leaves `Moved` with the token `Ctx.Buffer`
had and `Ctx.Buffer` null, and what is known of every other object stays.
A value that has no token -- an allocator, the result of a call -- gives a
token of its own, of which nothing is known but that an allocator's is not
null.

In SPARK code an owning value (see "Resource leaks") is moved out of the
object a value names when that value is assigned or given as an initial
value, alone, as a component of an aggregate, or as the prefix of
`'Update` or of a delta aggregate (but for the components it replaces):
the object's owning parts are null in the state from there on, but for
what the target of the assignment now holds. A local declared without an
initial value has its owning parts null, those its type gives a default
other than `null` aside, unless it is a constant or has `Import` or an
address clause; so has an `out` parameter on entry. After a call of an
instance of `Ada.Unchecked_Deallocation` its actual is null (RM
13.11.2(10)). An expression function that is inlined takes an access formal for
the object, or the part of one, its actual names, as it takes a record
formal, and for the token of the actual's value otherwise.

### Operators that a declaration defines

An operator is the operation its symbol stands for only where it denotes
that operation. Where a declaration defines a function for it -- for a type
of the program, in the place of a predefined operator of `Integer` or
`Boolean`, inherited by a derived type, or as a renaming of another
function -- the operation is a call of that function: the interval
analysis knows no value of it, a condition written with it says nothing of
its operands, and it has no division or overflow check of its own, its
precondition being the obligation, read with the operands for its formals.
In the scalar VC language the call is
read through the expression of the function where it is an expression
function, as any call is (the operands are its arguments, in order), and is
otherwise unknown. What it returns is within the subtype of its result.
The short-circuit forms, ranges and membership tests are always what they
read as, no declaration being able to define them.

Libadalang takes an operator for an abstract function where one hides the
predefined operator of a type even when another function of the symbol
takes the operands -- RecordFlux declares `"-"` of its `Index` type
abstract and gives `Index - Index` a function that returns a `Length`. An
abstract subprogram is never what a call calls (RM 3.9.3(7)): the function
called is then the one function of the symbol in scope whose formals take
the types of the operands -- a literal or a named number taking any integer
type, an operand that is such an operator having the result type of the
function it calls -- that is neither abstract nor hidden by an abstract one.
Where two remain, the one whose result has the type of the other operand of
the enclosing operation is taken (`Last - First <= Index'Last - 1`). Where
none or more than one remains, the operator has no value, as an operator
that does not resolve has none, and keeps the checks of the predefined
operation. A bound of a range takes the type of the other bound (`for I in
L + 1 .. R - 1`).

Where the function is found, its precondition is checked at the operator,
its formals taking the operands by position, and the checks of the
predefined operation stay as well: GNAT resolves such an operation again in
each instance of a generic unit, where the predefined operator of the actual
may be the one called. It is, as GNAT's `-gnatG` shows, for the operand of
a type conversion whose two operands are of one generic formal type
(`Natural (I - L)`), which then has no precondition. A precondition refuted
there is `Unproved`, never a definite error.

### Names and named numbers

A name written with its package in front of it -- an expanded name -- is
the entity it names: an object, an enumeration literal or a named number.
A named number is its value, where its declaration is written with integer
literals, other named numbers, constants, `T'First` and `T'Last`, qualified
expressions and the arithmetic operators; each operator is taken in the
type its operands give it, so that one of a modular type wraps. A real
named number, and one declared with any other attribute, a conversion, a
call or a conditional expression, has no value the analysis knows. A
constant of an integer type declared outside the subprogram, whose
initializer is written the same way, is that value too, taken in the
constant's own type (`Bits : constant Positive := 2**Log` is 64 where
`Log` is a constant 6); not a constant whose value can change behind its
name -- a volatile object, one with an address clause or an import -- nor
one initialized from a variable or a call. A name seen through an instance
of a generic package (`P1.Bits`, or `Bits` under `use P1`) is the value it
has in that instance: a formal object of mode `in` so reached is its
actual. In the interval analysis a name whose value is known is that value
as an operand too: the product of a named number and a sum has the range
that follows.

### `T'Size`

`T'Size` is a number where `T` is a static integer or enumeration subtype
named outright. It is the `Size` the first subtype is given by an aspect or
an attribute definition clause, for that subtype and for a subtype or a
derived type that adds no constraint to it; otherwise it is the number of
bits the values of the subtype take, with a sign bit only if one of them is
negative and no bit at all for a range without a value, as RM 13.3(55)
recommends and GNAT does: 8 for `mod 2 ** 8`, 7 for `range 0 .. 100`, 31
for `Natural`, 2 for a constrained subtype `range 0 .. 3` of a type given
`Size => 16`. For the predefined integer types the ranges are those the
analysis takes them to have throughout. `T'Size` stays unknown for a
generic formal type, a private type, a character type, an enumeration type
with a representation clause, a range of an enumeration type, bounds that
are not static, `T'Base` and `T'Class`, a type that is not discrete, and
for an object: the size of an object is the target's affair.

### Scalar sorts

Symbolic assignments resolve their scalar sort from Ada semantic type
identity: signed integers use mathematical-integer terms, `Standard.Boolean`
uses SMT Boolean terms, and enumeration values use their declaration-order
positions; an object of an enumeration subtype declared with a range of two
literals is within the positions of those. Unsupported scalar types and inconsistent bindings stop translation
with explicit `sort-mismatch` provenance rather than being inferred from the
absence of interval facts.

### Bounds and lengths

Whatever the state, `X'Length` is from zero to the number of values of the
index subtype of that dimension, where that subtype is an integer one with
static bounds: the bounds of an array that is not empty are within it. An
array over `Positive` has no more than `Integer'Last` components, one over
`Natural` may have one more than that, and the difference decides whether
the conversion of its length to `Integer` is proved.

`X'First`, `X'Last`, and `X'Length` (of the first dimension, or of the one
an integer literal names, as in `X'Last (2)`) translate to a literal constant
when a declaration fixes `X`'s bounds. Otherwise, when `X` names an array object -- a declared object
or a parameter, directly or by an expanded name -- each of the three is a
symbol of its own, one set per dimension: the bounds of such an object never
change while its name is visible. The three are tied by what the language guarantees, `'Length`
being `'Last - 'First + 1` when that is positive and `0` for an empty array,
and `X in A'Range` is `A'First <= X and X <= A'Last`, likewise for
`A'Range (2)`. Whatever its bounds are, each is a value of the type of the
index, where that type is a predefined integer type, one derived from it,
or a modular type, and both belong to the index subtype unless the array
is null in that dimension: of an array over `Natural` that is not null,
`'First` is not negative and `'Last` is at most `Integer'Last`. The bounds
of a null array are values of the type and no more: `(0 .. -1)` and
`(5 .. 2)` are both arrays over `Natural`.

Where `X` is an access value that designates a one-dimensional array --
`Buffer'First`, `Ctx.Buffer'Length` -- each of the three is a function of
the token of the value (see "Access values"), one function for each
attribute and access type, tied to the others as for an array object, and
both bounds belong to the index subtype unless the array is null, as for
an array object: of `Bytes_Ptr`, an access to an array over `Natural`,
`P'First` is a `Natural` where `P'Length > 0`. The bounds of the object an
access value designates are fixed when the object is made: two access values with the same token designate the same object
and give the same bounds, and nothing is known of the bounds behind a
token nothing is known of. That the access value is not null is a check of
its own (see "Dereferences").

In the precondition of a call, a formal of an unconstrained array type has
the first bounds of its actual: those a declaration fixes for an object, or
the symbols of an object whose bounds nothing fixes; for a string literal
the first value of the index subtype and the length of the literal; and
those of the subtype for the result of a function, a conversion or a
qualified expression of a constrained array subtype. `Text'First = 1` is
proved of a string literal, of a constant of `String (1 .. 80)`, and of a
call of a function that returns such a subtype. A slice written with two
bounds has those, and the length they give: `Log (S (2 .. 5))` proves
`Text'First = 2` and `Text'Length = 4`, and a precondition that says
otherwise is a definite error. A catenation whose first operand is a
string literal that is not null has the lower bound of that literal (RM
4.5.3(6)), the first value of the index subtype, and an upper bound where
every operand is a literal: `Log ("Write error - " & Name)` proves
`Text'First = 1`. A component of a record has the bounds of its own
subtype where that is constrained by a subtype name or by two integer
literals, the same in every object of the type (`Msg.Data`, declared
`String (MessageIndexT)`). Nothing is known of the bounds of a slice
given by a subtype name or a `'Range`, an aggregate, a catenation that
starts with an object, or a component whose subtype a discriminant may
constrain. A formal of a constrained subtype has the bounds of
that subtype, whatever the actual. Where a formal stands for an object, in a postcondition taken
after a call, it has the bounds a declaration fixes for that object. Facts that mention
only such symbols are kept at the entry of a loop body, where every fact
about a variable is dropped, and so are those that mention, besides them,
only objects that hold a value nothing changes (see "Objects that always
hold a value") and that are declared outside the loop: a precondition
`Len <= Data'Length` on an `in` parameter `Len` holds all through the loop.
A constant the loop declares, which it declares again each time round,
the parameter of the loop or of an enclosing one, and a parameter of mode
`in out` are not such objects. The parameter of a `for` loop over `A'Range`,
or over bounds that cannot change during the loop, is known to lie within
them. A component, a dereference or a call as the prefix, a dimension that
is not written as an integer literal, and a dimension other than the first
on a subtype mark, remain unsupported.

A bound written in a subtype, array type or object declaration is
resolved to the value it had when that declaration was elaborated. It is
used only when every name in it denotes something that cannot have changed
since -- a constant, a named number, an `in` parameter, a loop parameter, an
enumeration literal or another subtype -- so `subtype Window is Integer
range 1 .. Size` has no known upper bound when `Size` is a variable, whatever
`Size` holds at the point of use. A range or index check is decided only
against a target with both bounds known; one known bound alone proves
nothing.

### Membership tests

`X in S` and `X not in S`, where `S` is a subtype mark, are range tests only
when neither `S` nor any subtype or type it is declared from carries a
`Predicate`, `Static_Predicate` or `Dynamic_Predicate`. For a predicated
subtype the scalar VC translation is unsupported, and interval narrowing
uses only the one-way fact that a member lies within the subtype's range.

Where `X` is a record or an array object and `S` its own type, or a
subtype declared from it through subtypes that add no constraint (no
derivation), `X in S` is the conjunction of the predicates of `S` and of
the subtypes it is declared from, each read of `X` as a predicate check
reads it (see "Predicates"): `R in Normal_GF32`, `D in Mul_Product`. With
one subtype mark only, and only where the name settles which object `X`
is; otherwise the translation is unsupported, as for any membership whose
subject is not a scalar.

A membership test on an identifier narrows that identifier's interval the
way a comparison does. When the test holds, the interval is intersected with
the hull of the alternatives (static values, `..` ranges, and integer
subtype marks). When it does not hold, an alternative is removed only where
it covers an end of the interval already known -- `X not in 0 .. 3` turns
`0 .. 10` into `4 .. 10`, but tells an interval nothing about `X not in 3 ..
5` -- and never when it is a predicated subtype.

### Character and modular types

Values of `Character`, `Wide_Character` and `Wide_Wide_Character` are not
given a position range, so nothing is proved about them from their type
alone.

Modular `+`, `-`, `*`, `**` and unary `-` are reduced by the modulus on both
proof paths. When the modulus is not known (a `mod 2 ** 64` type, a formal or
private type, a type that does not resolve), the result is unknown, but for
the powers above. In the
scalar VC language a modular sum, difference or product by a constant is the
term reduced with `mod`; the product of two unknown modular values is only
known to be some value of the type, the same one for the same two operands.
A power of two operands whose values are known is its value, reduced. `X and
M`, `M` a mask of the low bits (`16#FF#`, `7`), is `X mod (M + 1)`, a value
of a modular type being never negative; any other `and`, `or` and `xor` is
outside the language. `Interfaces.Shift_Right (X, N)`, `N` known, is
`X / 2 ** N`, and `Interfaces.Shift_Left (X, N)` is `X * 2 ** N` reduced by
the modulus where it is known.

### Solvers and the names of symbols

An external result is accepted only when both configured CVC5 and Z3 runs
agree by returning `unsat` for the negated goal. Solver absence or disagreement
cannot produce `Proved_Safe` or `Definite_Error`.

The symbols of a query are named after the declarations they stand for:
the file, the line and the column. The file is a number, and a query has
numbers of its own, given in the order it names its files. A solver's
answer to a formula at the edge of what it decides can change with the
names in it; with numbers taken from the whole run, the verdict on a
subprogram could depend on which other files were analyzed with it.

## Parts of an object

A scalar component or discriminant of a record, and a scalar element of an
array, has a symbol of its own where its name settles which object is
meant and which part of it: the object named directly or by an expanded
name, then inwards through components of records and through elements at
an index whose value is known where the name stands. `Deep.Left.Count`,
`Row (1)` and `Ctx.Cursors (F_Version).Last` are such names. The value of
the index is that of a literal, a named number or a constant; the
position of an enumeration literal; what the state holds of a variable; or
what a call bound a parameter of an inlined expression function to. Two
elements of one array are two symbols; each is also the element at its
index of the contents of the array (see "Elements at an index that is not
known"), and what is known of one element is known of the other only
through those. A discriminant is read as a component is, the partial
view's of a private type as the full view's: a contract on the partial view
and the body that sees the full view read one value. A discriminant without
a default keeps its symbol when the object is written, whatever writes it:
every object of its type is constrained (RM 3.7(28)). Not one of a generic
formal type, whose actual may have defaults. An element at a
known index is linked to the contents wherever it is read: in the body of
an expression function that is inlined, in that of a quantified
expression, and through a formal of an inlined function that stands for the
element (`C.State` of `Valid (Cursors (F_Ver))`).

There is no symbol for a part that the name does not settle: one behind
an access value, in the result of a call or of a conversion, or in an
element at an index that is not known. `Row (I).Count` while `I` is not
known is not taken for `Row (1).Count` (FP-119). A scalar element itself at
such an index has a term, below, and so has a scalar component of such an
element of an array of records.

An assignment to a component of a record whose name settles which part is
written -- `Ctx.P.Next := 1`, `Row (1).Count := 0` -- gives that part a new
value, and so every part that shares storage with it: what it is a part of,
and its own parts. A scalar component holds the value assigned, within the
subtype of the component in SPARK code (the assignment checked it). What is
known of the other parts of the object stands: after `Ctx.P.Next := 1`,
what was known of `Ctx.P.Slots` still is. An assignment to a component that
the name does not settle -- behind an access value, at an index that is not
known -- drops the symbolic state. An
assignment to an element of an array, or to a slice, leaves what is known
of scalar objects, of the components of records that are in no array, of
array bounds and of whether an object is constrained; every symbol read
in an element, of whatever array, gets a value of which nothing is known,
as does the value of every object that is not a scalar. Which array was
written, and what it is a part of, is not worked out -- except in SPARK
code that takes no `'Access` or `'Address` of anything and declares no
task or protected object, where no other object shares the storage of an
object or a parameter (SPARK RM 6.4.2). There, where the array is a part
of an object its name settles (`Ctx.Cursors`), or the element is at an
index whose value is known (`Row (2)`), only what shares storage with the
element written -- the element itself where its index is known, the whole
array otherwise -- is renewed, with what it is a part of and every object
that renames another: what is known of the other elements, of the other
parts of the object and of other objects stands. Where the array is an
object or a parameter named directly, and not a renaming, an element at an
index that is not known renews the elements and the value of that array,
and of every object that renames another. What a predicate or a
precondition says of the elements of another array then stands. A call renews them
as it renews the components of records (see "Objects and effects the
analysis does not follow"). What the array written holds after the write is
said of the contents of its new value (see "Elements at an index that is not
known").

### Elements at an index that is not known

A scalar element of a one-dimensional array with an integer index, or an
enumeration one (by position), read at an index whose value is not known
-- `X (K)`, `XL (I - 16)`, `Ctx.Data (J)` -- is the element at that index of
the contents of the array's value: an SMT array from indexes to elements, a
function of the value of the array and of its first bound. The array is an object, or a
part of one that its name settles, or `X'Old` of one, and it is initialized
where it is read; in SPARK code the element is within the subtype of the
components. What a precondition, an assertion, the postcondition of a
callee or a predicate says of the contents is then known of every element
read there: `Pre => (for all J in Index => X (J) in 0 .. 100)` proves
`Small (X (K))`, and `Pre => X (K) > 0` proves `X (K) > 0` further on while
neither `X` nor `K` has changed. An element at a known index is the element
of the contents at that index, so what is said of the one is said of the
other.

Every write that may change an element renews the value of the array, as it
renews the symbols of its elements: what was known of the contents is of
the value before the write. Where the write says what the new contents are,
that is known of the new value:

- an assignment to a scalar element, `X (I) := V`, at an index known or not:
  the contents of before with `V` at `I`, `V` being a value of which nothing
  is known where it has no term -- the other elements are those of before;
- an assignment to the whole array, or the initial value of its declaration:
  an aggregate with `others` (each element the value of `others` but for
  the choices given), of positions from the first bound on, or of named
  choices that cover the bounds of the array, a range choice of at most 64
  values; a copy of another array whose first bound is the same term;
  `Y'Update (I => V)`.

An aggregate of named choices without `others` has the bounds of its
choices and slides to those of the array: where they are not the array's,
nothing is said. Any other write -- to a slice, through an access value, by
a call -- leaves only the renewal. An array read with two first bounds -- an
actual that slides to the bounds of a formal -- has two contents that
nothing links. An array
with volatile or atomic components, one reached through an access value
and one of more than one dimension have no such term.

The elements of an array of records -- one not tagged, with no
discriminant and no variant part -- have contents of each scalar component
apart, functions of the value of the array: `Ctx.Cursors (F).State` at any
`F` is the element at `F` of the contents of `State`, and the component
`State` of an element at a known index is the element of those contents
there, as above. Two records of such a type are equal where each
component of the one is equal to that of the other, so `Ctx.Cursors (F) =
Ctx.Cursors'Old (F)` says that the four components are. An assignment of a
record to an element, `Ctx.Cursors (F) := (State => S_Valid, First => L,
others => <>)`, at an index known or not, gives the contents of each
component of the new value those of before with the component of the value
at that index: that of a name of a record, or of an aggregate, a component
it gives the default value (`<>`) having the value of its default
expression where that is a static value, and otherwise a value of which
nothing is known. A component of such an element written on its own, at an
index that is not known, drops the symbolic state.

What a callee's postcondition says of the elements of an array of
`F'Old` -- `(for all G in Field => (if G < F then Ctx.Cursors (G) =
Ctx.Cursors'Old (G)))` -- reaches what was known of the elements at known
indexes before the call: those are elements of the contents of the value
`F'Old` reads (see "The postcondition of a callee").

In that same code, a write through an access value reaches no named part of
any object: what an access value designates is not one. After
`Ctx.Buffer.all (1 .. N) := Data`, `P (I) := X`, or a call given
`Ctx.Buffer.all` to write, what is known of `Ctx.Cursors (F).State` stands,
in an element as anywhere else. The value of every object that is not a
scalar is renewed: a function given `Ctx` may read through the access value
it holds.

A record that is given the value of a record such a name locates is equal to
it, component by component: after `Tmp : Context := Ctx.P.Request` and after
`Ctx.P.Request := Tmp`, what was known of the parts of the one is known of
the parts of the other, the value of the record among them, until either is
written. An array is not followed so: it slides, and what is known of its
elements is not known of those with the same indexes in the other. `X'Update`
of a record that such a name locates, each choice a component of it --
`Ctx := Ctx'Update (Verified_Last => L, Written_Last => L)` -- leaves what was
known of the components it does not name, and gives each scalar component
it names the term of its value; every value is read before any component is
given one. A delta aggregate gives the object a value of which nothing is
known, and `X'Update` of anything else drops the symbolic state.

A record or array parameter of an expression function that is inlined
stands for the part of the caller's object that is its actual, where the
actual is such a name: in `Well_Formed (Cursors (F_Version))`, the
function's `Cursor.State` is the component `State` of that element. An array
formal does so where it has the bounds of its actual: its subtype is
unconstrained, or it is the very subtype of the actual. A formal of any other
constrained subtype slides the actual to its own bounds, so that `X (1)` of
a formal over `1 .. 3` is `A (0)` of an actual over `0 .. 2`: it stands for
no part of the object, in the body of the function as in a contract, and what
is known of one says nothing of the other (FP-135). A part
that is not a scalar -- a record, an access value -- is read the same way:
in `Free (Ctx.P.Slots)`, the function's `S.S1 = null` is `Ctx.P.Slots.S1 =
null`, one fact whichever of the two names states it. A
private type is seen through to its full declaration for this, and for
the names above: the body of an expression function in the private part
of a package is read as it is written. Any other actual -- a call, an
aggregate, an element at an index that is not known -- leaves the function
to be a term (see "Calls as terms").

`X'Constrained` (RM 3.7.2) is `True` of a constant -- a formal object of
mode `in` among them, which has no reserved word `constant` (RM 12.4(9)) --
of a parameter of mode `in`, and of a component of any of them. Of a parameter of mode `in out` or `out` it is what it is of
the actual (RM 6.4.1): where the precondition of a call asks
`not Ctx'Constrained` and the caller's own precondition says it of the
parameter it passes on, the two meet. Nothing a subprogram does to an
object changes whether it is constrained, and what is known of it is kept
when the object is written, across a call and at the entry of a loop
body. Of a variable it is `True` where the declaration gives a
discriminant constraint (RM 3.7.2(3)), and `False` where it gives the name
of a type, or of a subtype that adds no constraint, every discriminant of
which has a default, the type being neither tagged nor limited; and so is
a component of a variable whose declaration does so, through subtypes that
add no constraint and no dereference (`Ctx.P.Response_Ctx`). Any other
variable or component -- declared with a subtype that has a constraint, a
renaming, an aliased object or component, one reached through an access
value -- is left unknown, and an actual that is an element or a
conversion says nothing of the formal.

## Objects that always hold a value

Four kinds of object hold a value wherever a subprogram reads them, and no
statement changes it:

- a constant of a scalar type that is declared with its value, in the
  subprogram under analysis or outside it;
- a generic formal object of mode `in` of a scalar type, which is such a
  constant in each instance;
- a formal parameter of mode `in` of a scalar type;
- the parameter of a `for ... in` loop or of a quantified expression.

A read of one of them is `Proved_Safe` for initialization whatever the
state, and its value is within the subtype it is declared with: both
bounds where they are static, one side where only that one is. For the
parameter of a loop the subtype is the range of the loop, as far as it is
fixed whatever the state; the state the loop is entered in may say more,
and is used first. Nothing else is known of such an object from here. A
constant declared `Positive` is not zero; what it is equal to is known
only where the subprogram itself declares it or tests it, and a constant
of a block is declared again each time round a loop.

This rests on what has happened before the subprogram can read the object.
The declaration of a constant has been elaborated, and its value converted
to its subtype with the check a conversion has; so has the actual of a
formal object, when the unit was instantiated; so has the actual of a
parameter, at the call. That check is the elaboration's or the caller's,
as it has always been for a parameter. A verdict that uses the subtype of
such an object holds for the executions in which that check did not fail
and the value given was a valid one.

A call whose effects are not known drops every fact about a variable. It
drops none of these: no callee can change them.

A constant of a record or an array type declared with its value also has
one wherever it is read, whole: SPARK leaves no part of a constant without
a value unless the object or its type has relaxed initialization, and such
a constant is left out. Nothing is known of its value from here.

A constituent of a state abstraction has a value where the state has one,
when the subprogram under analysis is outside the package that declares
the state and outside that package's child units: there the constituent is
hidden, read only through the package's expression functions and written
only by calls of its subprograms, whose `Global` names the state whole.
Inside the package the refined contracts name the constituents one by one,
and one that a subprogram writes before reading it may have no value when
the state, as a whole, has one; nothing is taken there. A body is entered
with the inputs both its `Refined_Global` and its `Global` give: the
constituents the first lists, and the states the second names, which its
precondition reads by name.

## What a store leaves known

After an assignment to an object of an integer subtype, and after the
declaration of one with an initial value, the range kept for the object is
the range of the value stored, narrowed to the object's subtype: the
constraint its declaration gives it and the range of its subtype mark, as
far as each bound is known, resolved as of the subtype's elaboration. A
bound that reads a variable is not known, and that side is not narrowed.
What is stored through a renaming is narrowed to the subtype of the object
renamed, which is the one Ada checks it against; the subtype mark of the
renaming does not constrain it. Where no value of the range is in the
subtype, the store always fails, and nothing is narrowed.

This rests on the range check of the store, which raises for a value
outside the subtype. That check is an obligation of its own, decided where
the store is; a verdict that uses the narrowed range holds for the
executions in which that check did not fail, as GNATprove's do. A handler
that the failing check reaches is given the range the object had before
the store too, joined with the narrowed one.
Where `pragma Suppress` or `-gnatp` removes the check, the obligation stays,
and a value outside the subtype makes the execution erroneous: the verdict
holds where the program keeps the value in the subtype.

What is not one of them:

- a variable declared outside the subprogram, whatever its subtype and
  whatever it was declared with: nothing here says it still holds that
  value, or any;
- a generic formal object of mode `in out`, which names a variable;
- a constant that can change without being named or that another name may
  denote -- aliased, volatile, imported, or with an address (see below);
- a deferred constant read where only its first declaration, which has no
  value, is in view;
- a constant of a type that is not scalar: its components each have a
  state of their own;
- the parameter of `for E of A`, which names a component.

## What a call leaves known of its actuals

An actual of a parameter the callee can write loses its value at the call:
every object named in it does. Whether it is still known to be initialized
goes by the mode of the parameter.

- An `in out` actual that was initialized before the call is initialized
  after it. The parameter comes back as it went in or as the callee
  assigned it, and an assignment initializes. One that was not known to be
  initialized is not known to be afterwards.
- An `out` actual is initialized after the call where the callee writes
  the parameter on every path that returns. That is read from the
  statements of the callee's body when the body is one of the units of the
  run: an assignment to the whole parameter, or a call that passes it on
  to such a callee, on every branch of the `if` and `case` statements and
  of the blocks without handlers that lead to each return. A write inside
  a loop, or inside a block that has handlers, is not counted; a `return`
  or a `goto` inside one, before the parameter is written, means the body
  does not show it. This holds whatever else the body does.
- An `out` actual is also initialized after the call of a callee that is
  *SPARK code* (below), unless its body is in sight and never writes the
  parameter. SPARK requires an `out` parameter to be initialized when the
  subprogram returns. That is the callee's own obligation: `--verify`
  raises it at the parameter when it verifies the callee's body, and
  GNATprove reports it there.
- An `out` actual of a callee whose body is in sight and never writes the
  parameter comes back as the parameter was when the callee was entered:
  without a value, when it is of a scalar type. What it held before the
  call is gone.
- A dispatching call may run a body other than the one it names: nothing
  is taken from the body it names.

After the call of a callee that is SPARK code, a scalar object that is the
actual of an `out` or `in out` parameter, and is initialized, is within the
subtype of that parameter, as far as its bounds are static. The value is
the one the parameter had when the callee returned: one the call gave it,
converted to the subtype of the parameter with the check a conversion has,
or one the callee assigned to it, checked against that subtype where it was
assigned. Both are the callee's obligations and the caller's. Nothing more
is known of the value from here; the postcondition of the callee says more
where it has one (see "The postcondition of a callee").

### SPARK code

A declaration is SPARK code when it is under an explicit `SPARK_Mode` that
is not `Off` -- its own, that of a unit that encloses it, a pragma before
the compilation unit, or the configuration pragmas of its project. A child
unit does not have the mode of its parent.

A generic unit that sets no `SPARK_Mode` has that of each place it is
instantiated in, which is how GNATprove analyzes it. `--verify` analyzes
the generic unit itself, once: its declarations are SPARK code when the
units of the run instantiate it at least once, and every instantiation is
under an explicit `SPARK_Mode` or is part of a generic unit of which the
same holds. The actual of a formal package is not an instantiation. An
instantiation in a unit that is not part of the run is not seen.

### Components of a record in SPARK code

In a subprogram that is SPARK code, a scalar component of a record object
that is initialized is within the subtype the component is declared with,
as far as its bounds are static. So is a discriminant, and a scalar
element of an array object is within the subtype of the array's
components, at whatever index it is read: the interval analysis gives
`X (K)` that range where `K` is not known. SPARK requires an object that is
read to
be initialized in all its parts, and no value in SPARK code is an invalid
one; every assignment to the component was checked against that subtype.
Outside SPARK code nothing is taken of a component beyond what the
symbolic state holds of it: a record there may have been given a value by
an unchecked conversion, by code in another language, or by an aggregate
that leaves a component to a default it does not have.

A verdict that uses the subtype of an actual or of a component holds for
the executions in which those earlier checks did not fail and the callee,
or the code that built the record, kept the rules of SPARK. `--verify`
does not check those rules where the body is not part of the run; a
project that gives SPARK_Mode to code that does not keep them has to
discount what is proved from them.

### Predicates of subtypes in SPARK code

A predicate -- `Dynamic_Predicate`, `Static_Predicate`, GNAT's `Predicate`
-- is part of the subtype it is given for, and of every subtype of that
one and every type derived from it. It is taken as holding of a record or
an array object at four places:

- of a parameter of mode `in` or `in out` where a subprogram that is SPARK
  code is entered, and there of each component of such a parameter whose
  subtype has a predicate, and of the components of those in turn: through
  the full view of a private type and an untagged derivation, not into a
  variant part, where the component may not exist, nor into an array or
  what an access value designates (`Ctx.P.Request_Ctx`, the message context
  of a RecordFlux session context, has the predicate of the context type);
- of an object, or of a part of one that its name settles, that was the
  actual of an `in out` or `out` parameter, where a call of a callee that
  is SPARK code returns. The predicate is that of the subtype of the
  parameter. A dispatching call says nothing;
- at the head of a loop, of a parameter of the subprogram being verified
  and of an object its declarative part declares, that the loop writes and
  that has a value there, with the predicates of the subtypes of its
  components as on entry: what else was known of such an object is given
  up at the head (see "Loop invariants and loop variants"), and the join
  of the ways into the head keeps no relation between values they
  disagree on. GNATprove assumes the predicate of what a loop writes at
  the head of the loop in the same way. Not an aliased object, nor a
  renaming, nor a predicate that has a quantified expression, in itself or
  in the body of an expression function it calls (three bodies deep):
  the head is visited again at each pass of the fixed point, and taking
  such a predicate each time costs far more than it gives (the context
  predicate of a RecordFlux message).
- where the ways of a statement meet that is not the head of a loop (after
  an `if` or a `case` statement, for one), of a parameter of the
  subprogram being verified and of an object its declarative part
  declares, that has a value there: the join keeps no relation between
  values its ways disagree on, and a call in one branch that changes a
  part of the object would otherwise leave what the predicate fixes
  unknown after the statement. The predicate of its own subtype only, with
  the same exclusions as at the head of a loop.

SPARK keeps the predicate of an object at every assignment to it or to a
part of it, and at every call that passes it: GNATprove raises a predicate
check at each of those places, and so does `--verify` (see "Predicates").
The first is therefore the caller's obligation and the second the
callee's. A verdict that uses a predicate holds for the executions in which
those checks did not fail; where the code that gives the object its value
is not SPARK code, or is not part of the run, nothing checks it, and a
project that gives `SPARK_Mode` to code that does not keep its predicates
has to discount what is proved from them.

The predicate is taken part by part (see "Assertions as assumptions"),
the name of the type standing for the object: of `Dynamic_Predicate =>
Valid_Context (Context.First, Context.Last, Context.Cursors)` each part of
the body of `Valid_Context` that the scalar VC language expresses is known
of the components of the object, and a part that reads what it does not
express -- the designated object of an access value, most often -- is
left out. A component named alone in the predicate of a record type
("Rate > Min_Padding_Bits") is the component of the object, and the name
of an array subtype indexed in its predicate (`Normal_GF64 (I)`) the
element of the object. The predicate of an array subtype that fixes its
bounds is taken only of a whole object whose declaration gives it those
bounds: an actual of other bounds slides to those of the formal, and its
elements are not at the indexes the predicate names (FP-138). What is
known is known of the values the object had at that place. An assignment to a component afterwards, or to an element at an
index that is not known, leaves the predicate saying what it said of the
values that were replaced, which is nothing of the new ones; `--verify`
does not take the predicate to hold again after such an assignment, nor of
an object assigned as a whole, nor of an `out` parameter on entry, nor of
an object declared in the subprogram, nor of an object of a scalar type,
except at the head of a loop and where ways meet, as above.

A predicate is not taken to hold of a parameter of a subprogram that
evaluating the predicate can run: one its expression calls, or one that a
body it calls calls in turn. That subprogram is entered to find out
whether the predicate holds, with a value that may not satisfy it. Where
what the predicate runs cannot be told -- a call that does not resolve, a
body that is not in sight and is given an object that is not a scalar,
more than six bodies one inside the other -- it is taken to hold of no
parameter on entry.

Outside SPARK code no predicate is taken to hold.

## The instances of a generic unit

A generic unit is analyzed as it is written, its formals unknown, where
GNATprove analyzes each instance of it. Once every unit of the run has
been analyzed, `--verify` analyzes each generic unit once more for each
instance of it in the run, a formal object of mode `in` having the value of
its actual there and a formal scalar type being its actual subtype, for its
range, its modulus, its size and its sort -- the values of `type Element is
(<>)` given a modular type are integers:

- The formals of the generic unit a child unit or a nested unit is part of
  have the actuals of the instance its own instance is given through
  (`package Lanes is new KeccakF_1600.Byte_Lanes`).
- A formal package is the instance it is given: the formals seen through
  it have that instance's actuals.
- An actual has a value when it is written as a named number has one (see
  "Names and named numbers"). A formal given two values, or one of a type
  that is not an integer type, has none.
- A formal subprogram is the subprogram it is given, when some instance in
  the run gives it one with an aspect `Pre`: a call of it then has a
  precondition obligation, which the first analysis leaves unproved. Each
  instance decides it with the precondition of its own actual, the formals
  of that actual going by position, as instantiation matches them, not by
  name. An actual without a precondition asks nothing. An actual that does
  not show what it asks leaves the obligation unproved: one with `Pre'Class`
  or `pragma Precondition`, an instance of a generic subprogram, an attribute,
  and a formal for which an instance takes the default. What the actual
  promises is not read: its postcondition is not assumed after the call.

Instances that give the same values and the same subprograms are analyzed
once; `L3.F` and `L9.F` of two instances of one generic unit are two
subprograms. An obligation of
the generic unit that the first analysis left unproved -- outside the
generic units it declares, which have instances of their own -- is proved
when the analysis of every instance proves it or finds it unreachable, and
is reported once, at its place in the generic unit, as GNATprove reports a
check of a generic unit. Only the subprograms with such an obligation in
them or in their declaration are analyzed again, the solvers having half a
second for a query, and the passes for one generic unit stop at the first
that proves none of what is left.

The instances are those in the units of the run: proved means proved for
each of them, not for an instance in a unit the run does not have. A
generic unit that is also instantiated inside a generic unit is left as the
first analysis leaves it, the actuals of that instance depending on the
instance of the unit it is in, and so is one the run does not instantiate.
When the generic unit of an instantiation of the run cannot be found, which
leaves an instance unseen, no generic unit is analyzed again.
These analyses change obligations only: what they find is not reported
again.

A generic unit of an imported project that SPARK code of the run
instantiates -- a SPARKlib container, say --, directly or through another
such unit, is part of the run too, unless it says `SPARK_Mode` is `Off`:
the files of its declaration and body are verified, their obligations
reported at their places in them, as GNATprove reports the checks of an
instance, and its instances are analyzed as above. No finding in those
files is reported: the run does not analyze them. The other sources of an
imported project are only used to resolve names.

## Objects and effects the analysis does not follow

A fact about an object is kept only while nothing but the object's own name
can change it. An expanded name -- `Pkg.Obj`, or a local qualified by its
own subprogram -- is the object's own name: it denotes the same object as
the direct name, for reads and writes alike.

- A renaming, an object with an address clause or aspect, and an imported
  object hold no fact, and a write through one discards every value fact:
  the name may denote storage another name also denotes.
- A volatile, atomic, exported or aliased object holds no fact: it can
  change with no name at all. Nor does an aliased parameter: it is passed
  by reference, and its actual is an aliased object or a part of one, which
  a write through an access value, or a call that writes the object it is
  part of, changes without naming the parameter (FP-121).
- A dereference `P.all` read as a value is a value of the designated
  subtype of which nothing else is known. A write through one -- an
  assignment to `P.all`, or `P.all` as the actual of a parameter the callee
  may write -- may change whatever the access value designates: an object
  that holds no fact anyway (aliased), one in the heap, or one reached by
  its address. It keeps no value fact about the objects declared outside
  the subprogram under analysis, and none at all when that subprogram takes
  an access value to something or the address of something anywhere in it
  (as for a procedure call, below); the symbolic state is dropped. A
  component written through an access value (`P.F`, `P.all (I)`) is no
  object the analysis holds a value for, and only the symbolic state is
  dropped.
- An allocator runs user code: the `Initialize` or `Adjust` of a
  controlled part, the default expressions of the components, the
  activation of a task, the `Allocate` of a storage pool. One that
  allocates a scalar, or an array of scalars, of a subtype with no
  `Dynamic_Predicate`, `Predicate`, `Type_Invariant` nor
  `Default_Initial_Condition`, from an access type with no `Storage_Pool`
  of its own, runs none, and nothing is dropped there. The expression
  that evaluates one is evaluated in a state that keeps no value fact about
  the objects declared outside the subprogram under analysis, and none at
  all when the allocated type is declared in it or that subprogram takes
  an access value to something or the address of something; the symbolic
  state is dropped. The access value it returns is one of which nothing is
  known.
- A call through an access value written with a dereference, `P.all` or
  `P.all (...)`, is the call of a subprogram that is not known.
- An iteration that is not over a discrete range or subtype, nor over an
  array -- that of a `for` loop, of a quantified expression or of an
  aggregate -- runs user code that the source shows no call to: the
  `First`, `Next`, `Has_Element` and `Element` of a type with the
  `Iterable` aspect, the operations of an iterator, the indexing functions
  of a container. The loop or the expression that iterates is evaluated in
  a state that keeps no value fact about the objects declared outside the
  subprogram under analysis, and none at all when the iterated type is
  declared in it, when the iteration names one of its objects, or when
  that subprogram takes an access value to something or the address of
  something; the symbolic state is dropped (FP-124).
- A call to an instance of a generic subprogram other than
  `Unchecked_Conversion` and `Unchecked_Deallocation` is a call whose
  effects are not known: what the instance does is not followed, and it
  may call the subprograms, and write the objects, given for its formals.
  The actuals of an instance are evaluated where it is declared.
- A function called in an expression may write whatever it can see, unless
  it is known not to: its effect summary has no global write, its `Global`
  contract names no output, its unit is declared `Pure`, it is under an
  explicit `SPARK_Mode` -- on the declaration, on an enclosing unit, in a
  pragma before the compilation unit, or in the configuration pragmas of
  the project it belongs to -- it is a predefined operator or attribute, or
  its body is available and only computes. Otherwise the expression is
  evaluated in a state that omits what the call may write: the outputs its
  summary or contract names, or every object declared outside the
  subprogram under analysis, or every object when the callee is nested in
  it. The symbolic state is dropped at such an expression.
- A subprogram that declares or assigns an object whose type may run user
  code implicitly -- anything other than a scalar, an access value, or an
  array or untagged record of those whose component defaults call nothing
  with side effects -- keeps no value fact about objects declared outside
  it, and none at all when that type is declared inside it. This is what
  covers `Initialize`, `Adjust` and `Finalize` of controlled types. Where
  the type is declared outside, in SPARK code that gives no access value
  to, and no address of, anything (see "SPARK code"), what is known of the
  subprogram's own objects and parameters stands, as across a call whose
  effects stay outside them: that code cannot name them, and a parameter
  is no global it writes by another name. A local of a type with an
  `Unbounded_String` component, `GNAT.Sockets.Option_Type` among them, no
  longer drops what is known of the rest.
- A package declared in the subprogram under analysis is elaborated where
  it is declared: the calls in the initial values, bounds and actuals of its
  declarations are calls of that declaration, and the statements of its
  body, like the declarations and statements of an instance of a generic
  package, are code of effects that are not known, which can reach the
  objects of that subprogram (FP-125). An instance whose generic declares
  an object of a type that may run code where it is finalized is taken as
  such an object is, above.

- A condition that evaluates a function call which may change state --
  the same test as above -- establishes nothing about what the call may
  write, even about what it tested first: the call may come after the
  test. In `Count > 0 and then Reset and then Total / Count > 1`, where
  `Reset` may write `Count`, the division is not checked with a positive
  divisor. What such a call may write is every object when the callee is
  declared inside the subprogram under analysis or writes an actual, and
  otherwise every object declared outside that subprogram. The symbolic
  state is dropped as well. A call that evaluates a default expression
  which changes state is such a call.
- A procedure call drops every fact when what the callee does is not
  known -- no effect summary of its body, no `Global` aspect, a dispatching
  call -- and the callee can reach the objects of the subprogram under
  analysis: it is declared inside that subprogram, or by an instance of a
  generic that subprogram declares; or that subprogram declares code of
  its own, which the callee could be handed and run -- a package, a task,
  a protected object, an instance of a generic package, and, outside SPARK
  code or where that subprogram declares a tagged type, a nested
  subprogram or an instance of a generic subprogram; or that subprogram
  takes an access value to something or the address of something,
  anywhere in it (`'Access`, `'Unchecked_Access`, `'Unrestricted_Access`,
  `'Address`), which a callee that is given it, then or earlier, writes
  through without naming the object. In SPARK code a subprogram or an
  instance of a generic subprogram declared there can be named by that
  subprogram's own statements only, and handed to a callee only by
  `'Access` or as a primitive operation of a tagged type it declares: the
  invariant function and the instances that the RecordFlux state machines
  declare in each state are no way in. A callee declared outside a
  subprogram that does none of this cannot name what is declared in it:
  the objects of that subprogram stand, value and initialization, except
  those the call is given as actuals (see "What a call leaves known of its
  actuals") and those that can change without being named (aliased,
  volatile, with an address); every object declared elsewhere loses what
  was known of it. What always holds of an object is no such fact, and
  stands (see "Objects that always hold a value").
  When it is known -- or, in SPARK code, where the callee cannot reach the
  objects of the subprogram under analysis as above, whatever else it
  does -- the *call frame* stands: what the symbolic state says
  of a scalar object declared in the subprogram under analysis that the
  call does not have as an `out` or `in out` actual still holds after the
  call. Everything else gets a value of which nothing is known: each
  object declared outside the subprogram, but a constant and a generic
  formal object of mode `in`, which keep the value they were given when
  they were elaborated; each actual the call may write (every name in it);
  every record component and every array element of whatever object, an
  element keeping the subtype of the array's components in SPARK code;
  and the value of every object that is not a scalar.
  In SPARK code that takes no access value to anything and no address of
  anything, and declares no task or protected object, what is known of
  every part of an object declared in the subprogram under analysis, or of
  one of its parameters, stands as well -- components, elements, values that
  are not scalars. No access value can designate such an object or a part
  of one, and SPARK forbids a parameter to be an object the callee writes
  by another name. An actual the call may write that is made of selections
  only (`Ctx.P.Request`) gives that part, and what shares storage with it,
  a value of which nothing is known, and leaves the other parts of the
  object as they were; so does an element or a slice of an array that is
  such a part (`Ctx.Data (1 .. N)`), for the whole array, what its index
  or its bounds read keeping its value; any other such actual, every name
  in it.
  In that code, an object declared outside the subprogram under analysis
  keeps what is known of it, and of its parts, across the call of a
  subprogram that cannot write it: SPARK code whose effect summary writes
  no part of it, or else, without a summary, whose `Global` aspect names
  neither the object nor a state abstraction it is a constituent of (by
  `Part_Of` or a `Refined_State`, up the chain), nor a state abstraction
  of the package that declares it or of a parent unit of that package. A
  `Global` of `null`, or one that names inputs only, writes nothing; an
  item without a mode, or of a mode other than `Input`, `Proof_In`,
  `Output` and `In_Out`, counts as written. `Mode = Mode'Old` holds after
  `Log.Note (1)` where `Note` has `Global => (In_Out => Log.State)`, and so
  does `Mode = Other + 1` after `Mode := Other + 1`. Nothing is kept across
  a call in prefixed notation (`X.Op`), the call of a protected or task
  operation or of a generic formal subprogram, a call one of whose
  writable actuals names an object renaming or whose `Global` names one,
  or a call of code outside SPARK; nor, of an object declared in a
  generic unit, across a call that writes any object declared outside
  the callee.

Tasking is outside this model: an object shared between tasks is expected
to be volatile, atomic or protected.

## Calls as terms

A call that the scalar VC language cannot look into -- the callee is not an
expression function, or an argument is not a scalar -- is still a term when
the callee is a *function of its arguments*: two calls with the same
arguments have the same result. That is all the term says. `Has_Buffer
(Ctx)` in the precondition of the subprogram under analysis proves the
`Has_Buffer (Ctx)` that a callee's precondition asks, as long as `Ctx` has
not changed in between; inside a precondition, `Valid (Ctx) and then Size
(Ctx) > 0` proves the precondition `Valid (Ctx)` of `Size`. Beyond that, what
is known of the result is what the callee's postcondition says of it (see
below), not its subtype.

A function of its arguments is one that

- is SPARK code (see "SPARK code"): under an explicit `SPARK_Mode`, on
  the declaration, an enclosing unit or the project, or part of a generic
  unit that is SPARK code wherever it is instantiated; and has neither the
  `Side_Effects` nor the `Volatile_Function` aspect;
- has no `out` or `in out` parameter;
- is given no access value, which says nothing of what it designates: that
  can change while the value stands, a write through it leaving the value as
  it is (FP-136); and
- is known to read and write no object declared outside it: its `Global`
  aspect is `null`, or it has none and its body, with everything it calls,
  was followed to the end and touches none. A constant whose value depends
  on no variable is not such an object. A library subprogram without a
  `Global` aspect, an imported one that is not intrinsic, a generic formal
  subprogram, a dispatching call and a call through an access value are
  never such functions.

A function of a generic unit is a different function in each instance.
A call that leaves a formal to its default is a different term from one
that gives it.

An argument that is not a scalar is the value of a whole object (a
variable, a constant or a parameter that is not volatile, not a task and not
a protected object), of a record component of one reached without a
dereference, or the result of another such call whose type is not an access
type. A component that its name settles is the value of that part of the
object (see "Parts of an object"); one of the result of a call is a function
of that result. The value of an object is a symbol of its own, apart from the symbols
of its components whatever their names: for an object `X` of a record type
with a component `X`, `X` and `X.X` are two values, and two such records that
agree in `X` are not one value (FP-120). An object keeps its value until
something may have changed it, and then no fact about the old value says
anything of the new one:

- an assignment to the object, or through a dereference, drops the
  symbolic state; one to a component that its name settles gives that part,
  and what shares storage with it, a new value (see "Parts of an object");
- an assignment to an element or a slice of *any* array, and a call in an
  expression to a function that is not a literal, a predefined operation or
  SPARK code, give every object that is not a scalar a
  new value (the array may be known to be one object, or what an access value
  designates: see "Parts of an object"). Which objects an element belongs to, or is reached from
  through an access value, is not worked out, and two parameters passed by
  reference may be one object. The assignment leaves an access value as it
  was, unless the access value is in an element of an array (see "Access
  values"); the call does not;
- a procedure call does the same where it does not drop everything (see the
  call frame above);
- a loop, a join of paths that disagree and an exception handler keep what
  they keep of any other symbolic fact.

A call that is translated through the body of an expression function and
is also a function of its arguments is said to be both: the function term
has, for those arguments, the value the body has. What a contract says of
the call where the body could not be used -- a record that was not known to
be initialized there -- then holds of it where the body is used, and the
other way round.

The expression of an expression function that completes an earlier
declaration names the formals of the completion, and a call written before
the completion names those of the declaration: each actual is bound to the
formal the expression names. A call that leaves a formal to its default is
not translated through the body.

A function that is not a function of its arguments is no term: the check
that depends on it is `Unproved`, with the reason the callee could not be
inlined.

What the postcondition of a function of its arguments says is assumed of
the term of a call where the function's precondition holds: each conjunct
`C` of the postcondition, written with `and` or `and then`, is assumed as
`Pre => C`, each formal standing for its actual and `F'Result` for the
term. A call that is not made, or made where the precondition fails, gives
nothing: in `X >= 0 and then F (X) = X` the postcondition of `F` says
nothing where `X` is negative. RecordFlux's `Mask_Upper`, whose
postcondition is `Fits_Into (Mask_Upper'Result, Mask)`, gives the call it
is an actual of the `Fits_Into` that call's precondition asks; a
postcondition `F'Result in 1 .. 100` gives the range check of the
`Positive` object the call initializes. Nothing is assumed where a formal is
left to its default; where the actual of a formal that is not a scalar is
not an object, a component of one, or is not known to be initialized, or
may slide; where the precondition has no term or is given by `Pre'Class` or
a pragma; for an instance of a generic subprogram, a dispatching call, a
callee under `SPARK_Mode => Off` or one declared inside the subprogram under
analysis; nor where the precondition or the postcondition calls a function
that may change state or is not taken to leave everything as it is, or
names a formal of a generic unit, which would stand for the actual of every
instance at once. A conjunct that has no term, or names `X'Old` or
`X'Loop_Entry`, is left out. Whether the postcondition holds is the
obligation of the callee's own verification, as for a procedure (see "The
postcondition of a callee"). A call that is read through the body of an
expression function needs none of this: the body says what the result is.

When the callee of a call under proof has a formal that is not a scalar,
the formal stands for the actual's value. On a recursive call, where the
caller's state already speaks of that very formal, the symbolic state is
dropped instead.

## The postcondition of a callee

After a procedure call returns, what the callee's postcondition says is
assumed, as an assertion is: whether it holds is the obligation of the
callee's own verification. It is assumed operand by operand, of the caller's
own objects, each formal standing for what the caller sees after the call:

- a formal the call writes stands for the object that is its actual, when
  that is a whole object declared in the subprogram under analysis, or a
  component of such an object that is a record, and so on inwards;
- any other formal stands for its actual as it is after the call, when the
  call cannot have changed what the actual reads: a literal, a constant, a
  loop parameter, an object of the subprogram under analysis that the call
  does not write, and predefined operations on those.

An operand that names a formal with neither is not assumed -- one left to
its default, one whose actual is a call, one whose actual is declared
outside the subprogram under analysis, one the call writes whose actual
is an element of an array. The element of an array a call was
given to write was picked by its index as it was when the call was made,
and the postcondition is assumed in the state the call left: `Fill (Row
(K), K)` says nothing of `Row (K)` afterwards. The first of
two calls on an object thus gives the second its precondition where the
postcondition states it outright, not where it states that something is
unchanged.

Nothing is assumed where a fact could be about another value than the one
the caller sees: the callee is declared inside the subprogram under
analysis, which lets it name the caller's objects; an actual the call
writes is declared outside it, where the callee can name it too; two
actuals may be one object, or parts of one that share storage, and one of
them is written; an actual takes an
access or an address; the call dispatches; the callee is under `SPARK_Mode
=> Off`; or the postcondition calls a function that may change state or is
not taken to leave everything as it is. The postcondition is the one on
the declaration the call resolves to or, for a body, on the declaration it
completes when that is resolved exactly; for an instance of a generic
subprogram, the one on the generic declaration, its formals standing for
the actuals of the call as above -- not one that names a formal of the
generic or an actual of the instance, whose value is that of its
expression where the generic was instantiated. Two components of one record
(`Ctx.Inner` and `Ctx.Data (1 .. N)`) share no storage, nor does a formal
of mode `in` of a scalar type, which is given a copy, share any with what
the call writes; and the objects an index or the bounds of a slice name
in an actual are read when the call is made, not written by it. So it is
of any call in SPARK code under `--verify`: where the actual of an `out` or
`in out` parameter is an element or a slice of a name made of selections
only -- `Fill (Digest (Digest'First + Offset .. Digest'First + Offset +
(Ctx.Rate - 1)))` -- the call writes the array that name denotes, and
`Offset` and `Ctx` keep what is known of them, unless an index or a bound
names a renaming, an aliased object or one that is not tracked, or the
array is reached through an access value.

`F'Old` is the value the actual of `F` had when the call was made, for a
formal of mode `in` or `in out`: after `Step (Ctx.Inner)`, whose
postcondition is `Rate_Of (Ctx) = Rate_Of (Ctx'Old)`, the rate of
`Ctx.Inner` is known to be what it was. Each part of the actual that an
`F'Old` reads is given a symbol before the call, which the call's write
then renews. A formal of mode `out` has no value on entry, and an operand
with its `'Old` is not assumed; nor is an operand with `'Old` where
nothing is known after the call.

What a callee of unknown effects leaves is nothing but this: its
postcondition is assumed in a state that knows nothing else.

## Assertions as assumptions

An `Assert`, `Assert_And_Cut` or `Check` is an obligation at its own position
and an assumption for what follows it, whether or not the obligation was
proved, as in deductive verification generally. A `Proved_Safe` result after
an `Unproved` assertion therefore holds on the condition that the assertion
does; with assertion checks disabled at run time, nothing enforces that
condition. A leading loop invariant is carried past the loop only when it is
proved both initially and at the end of an arbitrary iteration, the last one
included. That of a loop over a range is proved where an iteration starts,
and is known there only, at the pragma: it is not carried past the loop,
which is left before any iteration when the range is empty, and after the
last one. A loop whose leading invariants are proved is followed with the
same effects as any other -- a call in its body changes what it may change
-- and they are a fact of every iteration on top of that (FP-129).

The path context may contain entry preconditions, branch predicates,
straight-line scalar substitutions, sound relational postcondition transfer,
and identical symbolic facts preserved at every incoming join. At a join
that is not the head of a loop, a fact each incoming path states alike of
the values it gives an object or a part they disagree on -- the value
being one symbol on each, a fresh one or the one it had -- is preserved
too, of the joined value: `Ctx` given a new value by a call on one path
and not on the other, `Initialized (Ctx)` known on both, is known after
them. Conflicting join values, exceptional flow, and calls without sound
relational summaries drop facts rather than assuming them.

A condition that holds is taken operand by operand: each operand of `and`
and `and then` where it is true, of `or` and `or else` where it is false,
through `not` and parentheses. An operand the scalar VC language cannot
express contributes nothing and does not cost the others: of `Ready (Ctx)
and then Count > 0` with `Ready` outside the language, `Count > 0` is still
known.

Three forms that hold are taken part by part in the same way, a part
being anything the rules of this section take in its turn.

- A conditional expression `(if C then A else B)` with no `elsif`: the
  parts of `A` under `C`, and those of `B` under `not C`, where `C` has a
  term. `A` is read with what is known where the expression stands, not
  with what `C` adds: a part that needs `C` to be translated at all is
  not taken.
- A quantified expression `(for all P in D => E)` where `D` is a subtype
  or a range of at most 64 values that a declaration fixes -- an
  enumeration type, a subtype of one written with two literals, an integer
  range with static bounds: the parts of `E` for each value of `P`. A
  subtype that has a predicate is no such domain, the expression ranging
  over the values that satisfy it and not over all its range. Where `E`
  reads an element of an array at `P`, the expression is one term instead,
  which speaks of the element at any index: one at a known index is the
  element of the array's contents there. One such expression inside two
  others, and any other domain, is one term or none.
- A call of an expression function that returned `True`: the parts of its
  body, each parameter standing for its actual -- a scalar for the term of
  the actual, a record or an array for the object or the part of one that
  the actual names. This is done where the body cannot be put in the
  place of the call down to the last call in it; where it can, the term
  for the call is all of it. A parameter whose actual has neither a term
  nor a place stands for nothing, and nothing is taken from a part that
  reads it: of `Fine (T (I), Kept)` with `I` not known, what the body says
  of `Kept` alone is known, and what it says of its first parameter is
  known of no element of `T`. The call is not looked into where it
  dispatches, where the function writes a parameter, where a parameter is
  left to its default, or eight bodies deep.

Nothing of this is done for a form that does not hold: a conditional
expression, a quantified expression or a call that is `False` says
nothing of any one of its parts.

A condition the translation takes nothing from -- that of an assertion, or
of an `if` on either of its branches -- adds nothing and costs nothing:
what was known before it still is, unless it evaluates a call that may
change state (see "Objects and effects the analysis does not follow").
What the interval domain learns from it of the range of a scalar object is
said of the value of that object.

## Supported control flow

The verification CFG covers sequential statements and declaration
elaboration; `if`/`elsif`/`else`; `case`; `while`, `for`, and unconditional
loops, with or without a name; exits, including one that names the loop it
leaves; a `goto` to a label further down; returns; raises; nested blocks,
with or without a name; and conservative exception-handler dispatch. An
exit that names a loop goes to the end of the innermost enclosing loop of
that name. A `goto` to a label further down is one more way into that
label, so what holds there is what holds on every way in; a `goto` back up
to a label makes a cycle that no loop statement heads, and puts the
subprogram outside the subset, as SPARK itself excludes it. A loop
invariant is not proved preserved by a body that has a `goto` on the way to
its end. Fixed-point iteration widens growing loop ranges: a bound that a
loop keeps moving is given up, after it has first been taken to the bound
of the subtype the object is declared with, where that is static and the
bound has not passed it. The iteration goes on from there, so the wider
range stands only if the body of the loop keeps to it. Only what the back
edge of the loop brings is widened: what the way into the loop brings is
joined as it is, so the bounds of an object the loop does not write are
kept, however late the code ahead of the loop settles. The second pass of
the run (the one that gives each loop with proved invariants its summary)
starts each loop head from what the first pass brought it before
widening, which takes back a bound that widening gave up and that no
iteration reaches.
A subprogram with an incomplete or malformed CFG cannot yield a proof based on
that boundary. If the fixed-point run itself fails (for example on a
Libadalang property error), every obligation of that subprogram is
`Unsupported`: a node the run did not reach is not thereby `Unreachable`.

### Evaluation within an expression

Within an expression, an operand that is evaluated only under a condition
is checked in the state that condition leaves: the right operand of
`and then` where the left one is true and of `or else` where it is false,
each dependent expression of an `if` expression where the conditions before
it came out as they must to reach it, and each dependent expression of a
`case` expression with what selects among its choices, where those are
values or ranges: a choice that is a subtype, or anything else, adds nothing
to the alternative it is in. In `Divisor > 0 and then Total /
Divisor > 1` the division is checked with a positive divisor. Where the
state says the operand is never evaluated its obligations are `Unreachable`;
so are those of a dependent expression of a `case` expression that no value
the selector may have selects, and of the predicate of a quantified
expression over a range known to be empty. The same holds for statements:
the body of a `for` loop over a range known to be empty and a `case`
alternative that the selector does not select are not reached, and the
statements of an alternative of a `case` statement are checked with the
selector one of its choices, as in a `case` expression; in the alternative
`others`, with the selector none of the choices of the rest. Past the end
of the `case` statement nothing is known of the choice, and a statement in
the alternative that changes what the selector reads changes what is known
of it as any write does.

### Definite errors

A `Definite_Error` is reported on the showing of a converged state only.
While a loop is iterated to its fixed point a state is one that some path
reaches, not yet the join of all of them, and what fails in it need not
fail in the end.

`Definite_Error` is a statement about the operation when it executes. Under
a condition the analysis cannot evaluate, such as a call, the state does not
say whether the operation ever executes; a definite error reported there
holds if it does.

### Expression functions and nested subprograms

An expression function is verified as a subprogram, wherever it is
declared: its graph is the one evaluation of its expression, entered with
the subtypes of its parameters and what its precondition says. A nested
subprogram body or expression function is verified on its own, from its own
entry state, and what it reads of the enclosing subprogram's objects is
unknown to it.

### `'Old` and `'Loop_Entry`

The prefix of `'Old` and that of `'Loop_Entry` are evaluated earlier than
where the attribute is written, and their checks are decided in the state
of that earlier place. For an `'Old` of the postcondition it is the state
on entry, once the precondition holds. For a `'Loop_Entry` that names no
loop it is the state in which the innermost loop is entered: what each way
into its head brings, all of them joined, with its first iteration begun --
the range of a `for` loop not empty, the condition of a `while` loop
holding. The checks of any
other such prefix -- a `'Loop_Entry` that names a loop, an `'Old` in a
`Contract_Cases` -- are decided with no state at all. The
prefix is evaluated whether or not the place where the attribute is
written is reached, so none of its obligations is `Unreachable` because
that place is.

The value of `X'Old` in the postcondition is that of `X` in the state on
entry: each part of an object that an `X'Old` reads is given a symbol
there, which a write later on renews, and what the entry state knows of
those symbols is known at the exit. Where a path from the entry to the
exit has lost what the names of the entry state stand for -- a call or
other code whose effects are not known, an exception handler, and most
loops, whose bodies are entered knowing nothing but the bounds of arrays,
a loop the second pass summarizes by its proved invariants among them --
`X'Old` is not translated and the postcondition is `Unproved`. So proving
the invariants of a loop can leave a postcondition after it that reads
`X'Old` unproved, where the loop not summarized kept the names (libkeccak's
KangarooTwelve `Update`). `'Old`
in the postcondition of a callee is described in "The
postcondition of a callee"; `'Old` anywhere else is not translated.

The value of `X'Loop_Entry` that names no loop is that of `X` where the
innermost loop is entered: on each way into the loop it is a symbol of its
own, equal to the term of `X` there, which no write in the loop renews and
which the head of that loop, and of any loop inside it, keeps. What is
known there of the value of `X`, where that is one symbol, is known of it,
and what is known there of the elements of an array `X` at known indexes,
or of their components, is known of those of the contents of
`X'Loop_Entry`: the precondition `Valid_Next (Ctx, Fld)` reaches the head of
a loop that writes `Ctx.Cursors`, and with the invariant `Ctx.Cursors (F) =
Ctx.Cursors'Loop_Entry (F)` it holds there. An element of `X'Loop_Entry` is
read in its contents at any index (see "Elements at an index that is not
known"). A `'Loop_Entry` whose prefix
names an object declared in the loop, or that names a loop, is not
translated.

### Quantified expressions and loop parameters

A quantified expression is decided where it is evaluated as a condition:
in a `Pre` or a `Post`, and in an `Assert`, an `Assert_And_Cut` or a
`Loop_Invariant`. One that is used as a value anywhere else in a body --
the condition of an `if`, the right side of an assignment, the initial
value of an object -- is part of the verified subset as well: over `L .. H`,
over `X'Range` of a one-dimensional array with an integer index, and over a
subtype whose bounds a declaration fixes and that has no predicate, its
value is the quantified formula -- over `T range L .. H` too, `T` an
integer subtype without a predicate, whatever the bounds -- and over any
other domain a value of which nothing is known. The checks inside its predicate are decided as for
a loop body, below, and a call in it is evaluated where the expression is.

Where the predicate has no term while its parameter is free -- `(for all
F in Field => (if Well_Formed (Cursors (F)) then ...))`, the element at
`F` given to a record formal -- and the domain is a subtype of at most 64
values that a declaration fixes, as for an assumption (see "Assertions as
assumptions"), the expression is the predicate of each value in turn, the
parameter that value: all of them for `for all`, one of them for `for
some`. That is the same expression over a finite domain. One such
expression inside two others is not taken that way; any expression that
has a term with its parameter free keeps it.
An iteration that is not over a discrete range or an array runs user code
(see "Objects and effects the analysis does not follow").

The parameter of a `for` loop and that of a quantified expression have the
same range, and the checks inside the body or the predicate are decided
with it. Over `L .. H` the parameter is never below the least value `L`
can have where the loop is entered, nor above the greatest `H` can; a
bound of which the state says nothing is the one a declaration would take
from it, so `Index'Last` and a constant are their values. Over `T range
L .. H` it is within that and within `T` as well: a range that is not null
has both its bounds in the subtype it constrains, which the range check of
the constraint asks (see [Range](#range)). So `X (K)` under `for all
K in Index range 0 .. Last` is an index within an array over `Index`,
whatever `Last` is, and `X (K + 1)` is not. In the verification condition
of a check inside the predicate of a quantified expression over `L .. H`,
the parameter is between the values `L` and `H` have where the expression
is evaluated: under `for all K in 1 .. I`, `K <= I`.

### Code that is evaluated later

Other code that is declared inside the subprogram and evaluated later is
not checked in the state at its declaration: the default expression of a
record component or of a nested subprogram's parameter, a task or entry
body. What an enclosing object holds where such code is declared says
nothing about what it holds where the code runs, so its obligations are
decided with no state at all.

## Outside the subset

General alias/points-to reasoning (what an access value designates is
never worked out), tasking,
protected operations, dispatching/class-wide calls, floating-point proof,
unchecked conversion, target-dependent representation other than the
`Size` of a static discrete subtype, and unmodeled exception semantics are
outside the supported subset. Other unsupported
scalar forms must retain a stable provenance reason rather than silently
becoming proof evidence.

## Evidence and change control

The executable evidence consists of:

- `tests/run_verification.sh` for obligation outcomes and provenance;
- `tests/run_verification_mutations.sh` for seeded false-safe detection;
- `tests/run_seeded_defects.sh` for the seeded-defect probe programs;
- `tests/run_proof_path_evidence.sh` for complete `Proved_Safe` producer
  coverage, method-route coverage, and operator / type / join / exception
  sub-boundary routes;
- `tests/run_gnatprove_differential.sh` for clean and deliberately broken
  oracle comparison; and
- `tests/run_all.sh` for the complete repository gate.

Any change that expands a `Proved_Safe` path must update this document, add a
positive case, add a boundary or seeded-defect case, register the producer in
`quality/proof_path_evidence.tsv`, and pass the complete gate. Confirmed
false-safe results follow the [False-Safe Response and Release
Policy](false-safe-response.md).
