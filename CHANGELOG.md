# Changelog

All notable changes to AdaLang Analyzer are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and versioning follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.20.3] - 2026-12-26

Corrections only, all from running the analyzer on
[SweetAda](https://github.com/gabriele-galeotti/SweetAda), for six of its
targets: four kinds of false finding, and checks that `--verify` left out
of its report.

What to expect: on the ten corpora, with every preset (run of
2026-12-26), every obligation has the verdict it had with 1.20.2, so the
gap ledger stays at 12,388 of the 15,043 checks GNATprove proves (82.4%).
Two obligations come, both unsupported, in AWS (FP-227). 12 findings go,
all false, and none comes: `Unused_Variable` 9 (AWS 7,
Ada_Drivers_Library 2), `Unused_With_Clause` 2 in AWS and `Dead_Store` 1
in libkeccak. The SPARK testsuite gives the same report. On SweetAda 25
findings go, counted once for the six targets, and two unsupported
obligations come for each. On the other repositories we sweep (24 on
GitHub, coreboot's libgfxinit and libhwbase, Ironclad, adacovex, adi2 and
aclida) no obligation changes and 27 findings go (`Dead_Store` 14,
`Unused_With_Clause` 9, `Uninitialized_Output` 4), all false; none comes.

### Fixed

- `Dead_Store` and `Overwritten_Assignment` follow a renaming of a part of
  an object. A value stored through `Hi : Unsigned_32 renames P (1);` is
  read where `P`, or another renaming of it, is, and what an access value
  designates is read by code elsewhere; both were reported as never read
  (FP-223).
- `Unused_Parameter`, `Unused_Variable`, `Dead_Store` and
  `Overwritten_Assignment` honour GNAT's `Unreferenced` and `Unused`, given
  as an aspect (`X : Integer with Unreferenced`) or by a pragma (FP-224).
- `Uninitialized_Output` takes an out parameter named in an `Asm_Output`
  attribute for written by the machine code insertion (FP-225).
- `Unused_With_Clause` no longer reports a with clause of a body that only
  one of its subunits, at any depth, needs (FP-226).
- `--verify` records the read of `@`, and in SPARK code its dereference, as
  unsupported in an assignment such as `Head := @.all.Next;`, none of whose
  names Libadalang resolves. They were left out, with a "recoverable
  analysis failure" on the standard error (FP-227).

## [1.20.2] - 2026-12-20

Corrections only, most of them from running the analyzer on three
open-source Ada projects, adacovex, adi2 and aclida: kinds of false
finding, three of them false definite errors, two kinds of mistake that
were missed, and a bound on the memory the prover takes.

What to expect: on the ten corpora, with every preset (run of
2026-12-19), no obligation is added or removed and every one has the
verdict it had with 1.20.1, so the gap ledger stays at 12,388 of the
15,043 checks GNATprove proves (82.4%). 26 findings go, all false:
`Missing_Global_Contract` 9 (AWS 4, GNATcoll 3, Ada_Drivers_Library 2),
`Unused_With_Clause` 8 (Tokeneer 6, AWS and GNATcoll 1 each), in GNATcoll
also `Uninitialized_Output` 4, `Unused_Variable` 3 and
`Wrong_Parameter_Mode` 1, and Tokeneer's `Overwritten_Assignment` 1. Four
come, all right: `Unclosed_File_Handle` in project_bias and in AWS, two
each. On the SPARK testsuite every obligation has the verdict it had. On
the other repositories we sweep (24 on GitHub, coreboot's libgfxinit
and libhwbase, Ironclad, adacovex) no obligation changes either; 88
findings go (`Unused_With_Clause` 42, `Uninitialized_Output` 24,
`Unused_Variable` 10, `Missing_Global_Contract` 6, `Unclosed_File_Handle`
5, `Overwritten_Assignment` 1) and 16 `Unclosed_File_Handle` come, 13 of
them right (see FP-210 below).

### Fixed

- `Overwritten_Assignment` no longer reports a value set before
  statements that can raise when an exception handler completes without
  raising again or writing it. The value then outlives the handler: the
  caller reads it when the target is an out parameter or an object
  declared outside the subprogram and the handler is one of the body
  (`OK := False; Open (...); ...; OK := True;` with a handler that only
  closes the files), and the code after the block reads it when the
  handler is one of an inner block (FP-204). On the ten corpora, one
  finding of Tokeneer goes (`File.GetInteger`, `Item := 0;`, in its two
  lanes that run the check), and nothing else changes; on the
  repositories of the sweeps, one goes (adacovex's `Copy_File`).
- `Uninitialized_Output` interprets a block without declarations
  (`begin ... exception ... end;`), which it skipped: an out parameter
  that the statements of the block set, and each of its handlers too, is
  set after it (FP-205). It also looks at the handlers of a block with
  declarations, which it did not: such a block no longer sets an out
  parameter when one of its handlers can complete without setting it,
  and a return in a handler of an inner block before the parameter is
  set is reported (FP-206). On the ten corpora no finding changes; on
  the repositories of the sweeps (24 GitHub repositories, coreboot,
  Ironclad, adacovex) 11 findings go, each in two lanes, and none comes.
- `--verify` no longer reports a definite initialization error for an
  object whose access value was given to a call (`SDL_GetWindowSize
  (Win, W'Access, H'Access)`) when its declaration names several objects
  (`W, H : aliased int;`): it is unproved, as with one name (FP-207).
  All 21 definite errors of the adi2 GUI library were of this kind; on
  the ten corpora and the other repositories of the sweeps no obligation
  changes.
- `Wrong_Parameter_Mode` takes the prefix of a function called in
  prefixed notation as written when the function can write it
  (`return S.Connect (CB);`, `Connect` taking `S : in out Signal`), as it
  did for a procedure call (FP-208). A prefix reached through an access
  value is still only read. One finding of GNATcoll goes
  (`Subparser_Type'Class`'s `Parse`), and two of adi2.
- `Unclosed_File_Handle` looks into a block without declarations, which
  it skipped, and at the handlers of both kinds of block. A file closed
  in such a block and in its handlers is no longer reported (FP-209),
  and one opened there and left open on some path is (FP-210). A raise
  statement covered by a `when others` handler that closes the file is
  no longer taken for a way out with the file open (FP-212). On the ten
  corpora four findings come, all right: a log file left open by two
  early returns of project_bias's `Repetition` (open and create), and
  error paths of AWS's `Get_File_Data` and `Save`. On the repositories
  of the sweeps 16 come, 13 of them handlers of adacovex that complete
  with a file open. The other three are limits the check already had
  outside such a block: a file given to `Set_Input`, a goto inside a
  loop (FP-213, open) and a close made by a nested function called in
  the return statement (FP-214, open).
- `Same_Operand` no longer reports `F /= F` or `F = F` of a
  floating-point `F`, the test for a NaN (FP-211).
- A real literal is zero, or one, by its digits. One closer to zero than
  the precision of `Long_Long_Float` was taken for zero, and one that
  rounds to 1.0 for one: `X / 1.0e-20` was a `Division_By_Zero`, a
  definite error of `--recommended` and `--verify`, `X + 1.0E-161` an
  `Ineffective_Operation` and `X * 1.0e-25` a `Constant_Result_Operation`
  (FP-215).
- `Post => False` of a subprogram with a precondition, a proof by
  contradiction that the precondition cannot hold, is no longer a
  `Known_Postcondition_Failure` nor a definite error: it is proved where
  the facts at the exit contradict each other, and unproved otherwise
  (FP-216). Without a precondition it is still an error.
- `Uninitialized_Read` sees that an actual of a call sets a variable
  before it reads it: `Check (Parse (Text, N) and then N = 1);`, `Parse`
  having `N` as an out parameter (FP-217).
- `Uninitialized_Output` sees an out parameter set by a function called
  in the expression of a return, assignment, `if`, `case` or `exit`
  statement (`return Inner (S, N);`), in the parts of it that are always
  evaluated, and an array set by a `for` loop over its range inside a
  loop that an `exit` statement leaves after it (FP-218).
- `Unclosed_File_Handle` takes a handler of the subprogram for entered
  with the file open only when a statement that can raise runs while it
  is, as for the handlers of a block: not after `Create (F, ...);
  Close (F);` (FP-219).
- `Global_Contract_Mismatch` and `Missing_Global_Contract` do not take a
  constant whose value is a call of a function with `Global => null` for
  a global (FP-220).
- `Unused_Variable` leaves out the names that say an object is not to be
  used, those with `discard`, `dummy`, `ignore`, `junk` or `unused` in
  them, as GNAT does (FP-221).
- `Unused_With_Clause` does not report a clause of a library unit's
  declaration that only its body needs, the body having none of its own
  for that unit (FP-222).
- `--verify` and `--recommended` no longer take gigabytes of memory for
  expression functions that use their formals several times and call each
  other: a formula longer than a million characters is given up, with the
  reason `term-too-large`. On a library of aclida, `--recommended` takes
  4 seconds and 0.3 gigabytes where it took 284 seconds and 11 gigabytes.
  The limit is on the size of a formula and not on the time spent on it:
  `--verify` still does not end in half an hour on that library.

## [1.20.1] - 2026-12-13

More of what is known survives a call under `--verify`: an object
declared outside the subprogram verified keeps what is known of it
across a call that cannot write it, and a summarized loop entered from
more than one place starts from what its entries say alike.

What to expect: on the ten corpora, with every preset (run of
2026-12-13), no finding changes and no obligation is added or removed,
and `--verify` proves 14 checks of Tokeneer that 1.20.0 left unproved
and none fewer, so the gap ledger goes from 12,374 to 12,388 of the
15,043 checks GNATprove proves (82.4%). No obligation becomes a definite
error. On the SPARK testsuite every obligation has the verdict it had.
`--verify` takes as long as with 1.20.0. On Alire, 1.20.1 is the first
release whose `--jobs` workers end when their run does (see 1.20.0
below): the Alire release of 1.20.0 was published before that change.

### Changed

- Under `--verify`, an object declared outside the subprogram verified
  keeps what is known of it, and of its parts, across a call that cannot
  write it; until now each call made every such object unknown again.
  A callee cannot write an object when what AdaLang knows of its effects
  says so or, short of that, when its `Global` aspect gives mode `Output`
  or `In_Out` neither to the object nor to a state abstraction that holds
  it (by `Part_Of`, or as a state of the package that declares it or of a
  parent unit): `Global => null` and inputs only write nothing, and an
  item without a mode counts as written. An object of a generic unit is
  kept only across a callee that writes nothing. As before, every such
  object is renewed where nothing says what the callee writes, and at a
  call of a subprogram outside SPARK code, of a protected or task
  operation, in prefixed notation (`X.Op`), with a renaming as the actual
  of a formal the callee may write, or whose `Global` names what
  Libadalang does not resolve. Tokeneer's `Status = EnclaveQuiescent`
  holds after calls that write the audit log only.
- Under `--verify`, a summarized loop entered from more than one place
  starts from what its entries say alike, each with what it brought the
  last time the analysis went along it, instead of from nothing known:
  after `if Flag then K := 1; end if;`, the index checks of a loop that
  copies `B (B'First + I)` to `A (A'First + I)` while `I < B'Length` are
  proved.
- Gap ledger 12,374 -> 12,388 of 15,043 (82.4%): Tokeneer 14 (9
  postconditions, 3 range checks, the preservation of a loop invariant,
  a precondition), all from the first change. On the ten corpora no
  finding changes and no obligation is added or removed; those 14 checks
  are proved under `--verify` and none fewer. On the SPARK testsuite no
  obligation and no finding changes.

## [1.20.0] - 2026-12-12

The analysis of a run in several processes, `--jobs=<n>`, with the report
of a single process; and the line checks report with the text of their
line, so that a comment can suppress their findings.

What to expect: on the ten corpora, with every preset (run of
2026-12-12), no obligation changes its status and no finding is added or
gone, so the gap ledger stays at 12,374 of the 15,043 checks GNATprove
proves (82.3%). One obligation of AWS words its `imprecisionSource`
without " (memoized)", and the 826 `Long_Line` findings of the GNATcheck
lanes change their fingerprints: a baseline that holds findings of the
line checks must be written again. In one process, `--verify` takes as
long as with 1.19.1 (917 s on the ten corpora on macOS); with
`--jobs=8`, 406 s. Windows was not timed.

### Added

- `--jobs=<n>` (also `-j<n>`, `-j <n>`, `--jobs <n>`; `0` or `auto` for
  one process for each processor) analyzes the sources in `<n>` processes
  (`Adalang_Analyzer.Jobs`, `Adalang_Analyzer.Job_Records`). Each process
  takes sources, the largest first, and writes down what it found; the run
  reports those records in the order of the sources through the code a
  single process uses, then runs the passes over the whole program itself.
  The report is the one of a single process: on the ten corpora, with
  every preset, every report is identical. `--verify` takes 406 s on the
  ten corpora with `--jobs=8` instead of 935 s on macOS (CoAP-SPARK
  509 s -> 124 s, AWS 41 s -> 15 s, GNATcoll 24 s -> 8 s); memory is
  about `<n>` + 1 times that of one process. A run that is killed does
  not leave its workers running: before each source and each solver
  query, a worker checks that its run still runs (`getppid` on macOS and
  Linux, a handle of the process on Windows; `Adalang_Analyzer.Processes`),
  and once it does not, it removes the directory of the records and ends,
  and its solvers end with it; a run also removes the directories that
  runs which no longer run left, as a run interrupted with its workers
  (Ctrl-C) does. See "Analyzing in several processes" in the
  configuration reference.

### Fixed

- A report text that quotes an error of Libadalang no longer ends in
  " (memoized)" when Libadalang raised the error again from its caches:
  the text depended on the sources analyzed before in the same run. On
  the ten corpora, one obligation of AWS changes its `imprecisionSource`.
- The checks that read a source one line at a time (`Long_Line`,
  `Trailing_Whitespace`, `Malformed_Requirement_Trace`,
  `Suppression_Without_Rationale`) report with the text of the line. They
  read the line again while their scan had the file open, which GNAT
  refuses, so each of their findings had no excerpt in the text report,
  the fingerprint of an empty line (two findings of one check and message
  in one file had the same), and could not be suppressed by a comment
  `adalang-analyzer: ignore <check>` on its line. Their fingerprints
  change: a baseline written before matches none of these findings and
  must be written again. On the ten corpora, the 826 `Long_Line` findings
  of the GNATcheck lanes change their fingerprints, and nothing else.

## [1.19.1] - 2026-12-11

A faster `--verify`: the solvers start without forking the analyzer, and
one process of each solver answers the queries of a run one after
another.

What to expect: on the ten corpora, with every preset (run of
2026-12-11), every report is the one 1.19.0 gave: no obligation, no
finding and no number of solver runs changes, so the gap ledger stays at
12,374 of the 15,043 checks GNATprove proves (82.3%). `--verify` takes
933 s on the ten corpora instead of 1,552 s on macOS (AWS 119 s -> 39 s,
libkeccak 490 s -> 200 s, GNATcoll 70 s -> 23 s, Tokeneer 36 s -> 13 s);
CoAP-SPARK, whose time goes mostly to the analysis itself, 632 s -> 516 s.
Windows was not timed.

### Changed

- `--verify` starts its solvers with `posix_spawn` on macOS and Linux
  (`Adalang_Analyzer.Solver_Spawn`). `GNAT.OS_Lib.Spawn` forked the
  analyzer before each solver run, and once a project is parsed that fork
  costs more than many of the runs themselves. On the ten corpora,
  `--verify` takes 1,233 s instead of 1,552 s on macOS (AWS 119 s -> 73 s,
  GNATcoll 70 s -> 45 s, libkeccak 490 s -> 362 s); every report is
  identical. Windows, which has no `posix_spawn` and where
  `GNAT.OS_Lib.Spawn` does not fork, keeps `GNAT.OS_Lib.Spawn`.
- `--verify` keeps a process of each solver running and sends it the
  queries one after another, with a `(reset)` between two of them
  (`Adalang_Analyzer.Solver_Processes`), instead of starting a solver for
  each query. Z3 and CVC5 count the time and step limits of each query
  from that query's start (CVC5 gets `--tlimit-per` instead of
  `--tlimit`), so the answers do not change. A process is started afresh
  after 1,000 answers, or when it gives no answer within three times the
  time limit and 10 s more; a solver whose process stops before its first
  answer runs once per query, as before. On the ten corpora, `--verify`
  takes 971 s, against 1,233 s with `posix_spawn` alone and 1,552 s in
  1.19.0 (AWS 73 s -> 40 s, libkeccak 362 s -> 218 s, GNATcoll 45 s ->
  24 s); every report is identical and the solvers run as many times.
  Windows keeps the processes too; there the change was not measured.

## [1.19.0] - 2026-12-11

Legacy code and new code under different rules: two profiles,
`--profile=bug-risk` for defects, risks and portability and
`--profile=style` for style and modernization; the edition of Ada of each
source, from its pragma, its project's switches or `--ada-version`; and
`--changed-since` with `--scope` and `--style-scope`, which report
findings only on what changed since a git revision or only in sources of
a recent edition. Two checks for code that moves between editions:
`Obsolescent_Feature` and `Reserved_Word_Identifier` (304 checks).

What to expect: on the ten corpora, with every preset (run of
2026-12-11), no `--verify` obligation changes, so the gap ledger stays at
12,374 of the 15,043 checks GNATprove proves (82.3%). Findings change in
four corpora: 17 `No_Compiler_Extensions` findings on pragmas the
language defines go (Ada_Drivers_Library 16, `Elaborate_Body`,
`Attach_Handler` and `Interrupt_Priority`; AWS 1, `Elaborate_All`); 8
`Infinite_Loop` findings on the loop of a task body go (CubedOS 7, the
message loops of its modules; AWS 1, the reader task of the Jabber
client); 8 `Use_If_Expression` findings go in Tokeneer's `spark_io.adb`,
which says `pragma Ada_95`; and 5 `No_Unchecked_Conversion` findings come
in Tokeneer, on instances of `Unchecked_Conversion` by its Ada 83 name.
The other sources of the corpora are of Ada 2012 or 2022, by their
pragma, their project or the default, and lose no advice.

### Added

- `--profile=bug-risk` enables the 67 checks of real defects, run-time
  failures known before run time, uninitialized objects, swallowed or
  misordered exceptions, hazardous constructs and portability problems;
  `--profile=style` the 46 checks of redundant code, complexity, layout,
  naming and modernization; `--profile=bug-risk,style` both. `-list-checks`
  names the profile of each check, and JSON and SARIF reports give it for
  each finding (`"profile"`).
- The edition of Ada of each source: the one its configuration pragma
  names (`pragma Ada_83` .. `pragma Ada_2022`), else the one the compiler
  switches of its GPR project name (`-gnat83` .. `-gnat2022`), else
  `--ada-version=<83|95|2005|2012|2022>`, else Ada 2022. Advice that needs
  a later edition is given only to sources of that edition:
  `Missing_Overriding_Indicator` from Ada 2005, `Use_For_Of_Loop`,
  `Use_If_Expression` and the `or` form of `Use_Membership` from Ada 2012,
  `Membership_For_Validity` from Ada 95. JSON and SARIF reports record the
  edition of each source and where it came from (`sourceEditions`).
- `--changed-since=<rev>` with `--scope=<list>` (every check) or
  `--style-scope=<list>` (the checks of the style profile) reports a
  finding only where an item of the list holds: `changed-lines`,
  `changed-files` (since the commit where `HEAD` left `<rev>`, work tree
  and untracked files included), `ada95` .. `ada2022` (sources of that
  edition or later), `all`. So `--style-scope=ada2012,changed-lines`
  keeps style findings to Ada 2012 sources and to the changed lines of
  older ones. Findings out of scope do not count and do not make the run
  fail; the summary and the reports say how many there were.
- `Obsolescent_Feature` (style profile): what a later edition made
  obsolescent (RM Annex J) or removed, in a source of that edition or a
  later one. From Ada 95, the Ada 83 forms (`Text_IO` and the other
  library units named without `Ada.`, `Numeric_Error`, `ASCII`,
  `for X use at`, `at mod`, delta constraints and the digits constraints
  of floating point subtypes (J.3), `'Constrained` of a subtype (J.4),
  `'Storage_Size` of a task subtype and its clause (J.9), pragma `Shared`,
  the replacement characters `!`, `:` and `%`) and the pragmas Ada 95
  removed (`Interface`, `Memory_Size`, `Storage_Unit`, `System_Name`);
  from Ada 2005, pragma `Interface` (J.12), `Suppress` and `Unsuppress`
  with `On =>` (J.10), `'Class` of an untagged incomplete type (J.11), the
  restriction identifiers `No_Asynchronous_Control`,
  `No_Unchecked_Conversion` and `No_Unchecked_Deallocation` (J.13) and the
  conversion functions of `Ada.Characters.Handling` (J.14); from Ada 2012,
  the pragmas that have an aspect (J.15.1 .. J.15.13: `Inline`, `Pack`,
  `Import`, `Volatile`, `Priority`, ...) and `Controlled`; from Ada 2022,
  the elaboration control and distribution pragmas (J.15.14, J.15.15:
  `Pure`, `Preelaborate`, `Elaborate_Body`, `Remote_Types`, ...). Nothing
  in a source of Ada 83.
- `Reserved_Word_Identifier` (bug-risk profile): identifiers that a later
  edition made reserved words (`abstract`, `aliased`, `protected`,
  `requeue`, `tagged`, `until`, `interface`, `overriding`, `synchronized`,
  `some`, `parallel`), which a compiler of that edition rejects.

### Changed

- The checks know the Ada 83 forms of what they look for:
  `No_Unchecked_Conversion`, `No_Unchecked_Deallocation`, `Use_After_Free`
  and `Double_Free` find `Unchecked_Conversion` and
  `Unchecked_Deallocation` named without `Ada.` and through renamings, and
  the overlay checks (`Constant_Overlay`, `Not_Imported_Overlay`, ...) and
  `Representation_Clause_Policy` find `for X use at`.
- `No_Compiler_Extensions` takes the pragmas of the language by the
  edition that defines them: in a source of an earlier edition, `Volatile`
  (Ada 95), `Assert`, `Unsuppress`, `No_Return` (Ada 2005), `Independent`,
  `CPU` (Ada 2012) or `Conflict_Check_Policy` (Ada 2022) is reported as
  implementation-defined, with the edition that defines it, and so is
  `Interface` in a source of Ada 95, which removed it.
- `Infinite_Loop` no longer reports the loop of a task body, nor a loop
  with a `terminate` alternative: they run as long as the partition does.
  A loop with no way out nested in one is still reported.

### Fixed

- `No_Compiler_Extensions` reported language-defined pragmas whose names
  have more than one word (`Elaborate_Body`, `No_Return`,
  `Atomic_Components`...): their names were compared with hyphens for
  underscores. The pragmas `Interface`, `Linker_Options`,
  `Default_Storage_Pool`, `Dispatching_Domain`, `Admission_Policy`,
  `Conflict_Check_Policy`, `Generate_Deadlines` and
  `Priority_Specific_Dispatching`, which the language defines, and in an
  Ada 83 source the pragmas Ada 83 defined (`Shared`,
  `Memory_Size`, ...) are no longer reported either. The pragmas that name
  the edition (`Ada_83` .. `Ada_2022`) are GNAT's and still are. The
  message names the pragma as it is written (`ada_2022`, not `ada-2022`),
  so a baseline written by 1.18.1 or earlier no longer matches the
  findings on pragmas of several words: write it again.
- `Lowercase_Keyword` reported an identifier of an Ada 83 source, such as
  `Protected` or `Interface`, as a reserved word not in lower case.

## [1.18.1] - 2026-12-10

Array bounds, and solvers that run: under `--verify` the bounds of the
array a function returns, of an array component and of `X'Old` are
known; the Z3 of the Linux archive starts on the C library the archive is
for; and a solver that is not found or does not start is named in a
warning instead of passing for one that does not know.

What to expect: on the ten corpora, with every preset (run of
2026-12-10), no finding changes, and `--verify` proves 67 checks that
1.18.0 left unproved and none fewer, so the gap ledger goes from 12,341
to 12,374 of the 15,043 checks GNATprove proves (82.3%). Of the 67, 29
come from the bounds of an array component (CoAP-SPARK 21, gnatcoll-core
4, AWS 4), 20 from those of `X'Old` (Project_Bias 17, CoAP-SPARK 3) and
18 from those of a function's array result (CoAP-SPARK 11, AWS 6,
SPARKNaCl 1). No obligation is added or removed and none becomes a
definite error. On the SPARK testsuite 23 checks are proved and none
fewer, 18 of them from the bounds of `X'Old` and `X'Loop_Entry`; four are
pairs GNATprove proves too ("Both safe" 332 -> 336), an assertion and an
index check on `Branch.M_Nodes`, a component a discriminant constrains,
in `O130-018__proof` and `O210-007__gnatprove_crash1`.
With the Linux archive on Ubuntu 22.04 or Debian 12, where its Z3 did
not start, `--verify` proves again what needs the solvers. A run makes
two solver calls more than before, at its first query, which the
report does not count.

### Changed

- Under `--verify`, the bounds of an array result and of an array
  component are known. `F'Result'First`, `F'Result'Last` and
  `F'Result'Length` of a function whose result subtype is an unconstrained
  array subtype of one integer index are the bounds of what its return
  statements give: an array object, a slice, a dereference, a string
  literal or a positional aggregate (whose first bound is that of the
  index subtype), a named aggregate of static choices, a conversion or a
  qualified expression of one of those, or a call. A call of such a
  function brings what its postcondition says of those bounds where its
  precondition holds, at `return F (...)` and at the declaration of an
  array it initializes (`X : constant Bytes := Declared (N)` has the
  length `N` where `Declared'Result'Length = Integer (N)`). A component
  declared with an index constraint of static bounds or discriminants of
  its record has the bounds it gives (`T.Data (1)` of
  `Data : String (1 .. Len)` is within bounds where `T.Len > 0`), and
  `X'Old` and `X'Loop_Entry`, `X` an array object or a parameter, have the
  bounds of `X`. Gap ledger 12,341 -> 12,374 of 15,043 (82.3%):
  CoAP-SPARK 32, SPARKNaCl 1. On the ten corpora no finding changes, 67
  more checks are proved under `--verify` (CoAP-SPARK 35, Project_Bias 17,
  AWS 10, gnatcoll 4, SPARKNaCl 1) and none fewer; in the SPARK testsuite
  four checks move from "AdaLang conservative" to "Both safe".

### Fixed

- The Z3 of the Linux release archive, GNATprove's, needs the GNU C
  library 2.38, not the 2.35 the archive is for: on Ubuntu 22.04 and
  Debian 12 it did not start, which the analyzer takes for an unknown
  answer, so that `--verify` proved nothing that needs the solvers, with
  no warning. So in every Linux archive since 1.17.2; setting `ADALANG_Z3`
  to another Z3 works around it. The Linux archive now carries Z3 4.15.4,
  the version GNATprove 16.1.0 ships, as Z3's own release builds it for
  manylinux2014 (C library 2.14). The release script stops if a program
  of the Linux archive needs a newer C library than 2.35, or if a
  packaged solver does not answer a query.
- A solver that is not found or does not start no longer passes, under
  `--verify`, for one that does not know. At its first query a run asks
  each solver what `(assert false)` gives (ten seconds, not counted in the
  report's solver runs); one that does not say `unsat` is named in a
  warning with the first line it printed (`the solver Z3 (...) does not
  answer: ... version 'GLIBC_2.38' not found`), and the checks of the run
  that need the solvers are unproved with "CVC5/Z3 prover portfolio is
  unavailable" as the reason. A missing solver was already taken for no
  solver, but without a warning, and a solver named by `ADALANG_CVC5` or
  `ADALANG_Z3` that does not exist was taken for one that does not know.

## [1.18.0] - 2026-12-07

Rational Apex and ApexAda views: `--apex-view` analyzes the sources of a
view and `--apex-import` reads those of the views it imports, with no GPR
project to write; and the compiler checks now compile sources whose file
names are not GNAT's (`counters.1.ada`, ObjectAda's `Sensors.SPC`).

What to expect: on the ten corpora, with every preset (run of
2026-12-07), no finding changes and every `--verify` obligation has the
verdict it had with 1.17.11, so the gap ledger stays at 12,341 of the
15,043 checks GNATprove proves (82.0%). The SPARK testsuite comparison is
unchanged. For sources named as GNAT names them nothing changes: no
mapping file is written. The Apex options have been tried on views
written for the test (`tests/apex_views`), not yet on a view saved by
Apex.

### Added

- `--apex-view=<dir>` analyzes the sources of a Rational Apex or ApexAda
  view (`util.ss/main.wrk`), and `--apex-import=<dir>` reads those of a
  view it imports for name resolution only: no GPR project needs writing.
  A view's sources are its `*.ada` files, in its subdirectories too,
  `.Rational` and other files and directories whose names begin with a
  dot aside.
  Naming a subsystem (`util.ss`) instead of a view is an error that lists
  its views. Apex's own files (`Policy/Switches`, the imports) are still
  not read: the imported views are named on the command line. Under
  `--verify`, as for an ObjectAda project, an integer type is not taken to
  have the base range GNAT would choose.

### Fixed

- The compiler checks (`Compiler_Warning`, `Compiler_Style_Check`,
  `Compiler_Restriction`) on sources named on the command line, in Apex
  views or in an ObjectAda project, whose files are not named as GNAT
  names them (`counters.1.ada`, `Sensors.SPC`): GNAT looked for
  `counters.ads`, did not find the units a source depends on, and the
  analyzer warned that it could not compile them. GNAT is now given a
  mapping file (`-gnatem`) with the file of each such unit. A file of
  several units is still not compiled by GNAT, nor a source that depends
  on one of them. Sources named as GNAT names them are compiled as
  before. `tests/run_apex_views.sh` checks both on views written for the
  purpose, one with a unit in a subdirectory and a `.Rational` directory;
  no view that Apex saved has been tried.

## [1.17.11] - 2026-12-04

Array bounds: under `--verify` the array an access value designates,
`X.all`, has the bounds of `X`, and a local array of SPARK code has the
bounds its declaration gives.

What to expect: on the ten corpora, with every preset (run of
2026-12-04), no finding changes, and `--verify` proves 180 checks that
1.17.10 left unproved and none fewer, so the gap ledger goes from 12,204
to 12,341 of the 15,043 checks GNATprove proves (82.0%). Of the 180, 121
come from `X.all` (CoAP-SPARK 113, gnatcoll-core 4, AWS 4) and 59 from
the declared bounds (Tokeneer 24, libkeccak 15, CoAP-SPARK 13,
Project_Bias 5, SPARKNaCl 2). No obligation is added or removed and none
becomes a definite error. On the SPARK testsuite ten checks are
proved and none fewer, four of them pairs GNATprove proves too ("Both
safe" 328 -> 332): index checks and assertions on a local array whose
declaration gives its bounds, such as `A_Old : constant Arr := A` in
`L605-013__half` and `Ret : String (Str'First .. Str'Last) := Str` in
`N523-032__hello`.

### Changed

- The array an access value designates, `X.all`, has the bounds and the
  length that `X'First`, `X'Last` and `X'Length` give, as `X` itself has.
  An index or a slice of `Ctx.Buffer.all`, where a precondition or a
  predicate places it between `Ctx.Buffer'First` and `Ctx.Buffer'Last`,
  was left unproved: RecordFlux's generated code reads its buffers this
  way (`Ctx.Buffer.all (Ctx.First .. Ctx.Last)`). Gap ledger 12,204 ->
  12,291: 87 checks of CoAP-SPARK's RecordFlux messages, mostly range and
  index checks. On the ten corpora no finding changes, 121 more checks are
  proved under `--verify` (CoAP-SPARK 113; gnatcoll 4 and AWS 4, the
  length check of `T (X'Range) := X.all`) and none fewer; the SPARK
  testsuite is unchanged.
- In SPARK code, the bounds of a one-dimensional local array are those
  its declaration gives, read where it is elaborated: its index
  constraint (`L .. H` or `X'Range`), or for an object of an unconstrained
  subtype its initial value -- a slice, an array object, what an access
  value designates, 1 as the first bound of an image, and what the
  predicate of the result subtype of a function it is a call of (an
  expression function too) says of the bounds or the length against a
  static value. `--verify` left them unknown, and the checks that need
  them unproved: `Data (L)` after `Data : constant Bytes := Buf (F .. L)`.
  Nothing is said of an array declared in a loop or in a body with a
  `goto`, nor of one with a bound that is a product of two values that
  are not static: in the context of every check that follows, such a fact
  kept a solver from a precondition it proves without it (libkeccak's
  `CV_N : Byte_Array (1 .. CV_Size_Bytes * N)`). Gap ledger 12,291 ->
  12,341: Tokeneer 24 (the texts of `*_Image` expression functions whose
  result subtype starts at 1 and has a greatest last bound), libkeccak 15,
  CoAP-SPARK 9, SPARKNaCl 2. On the ten corpora no finding changes, 59
  more checks are proved under `--verify` (Tokeneer 24, libkeccak 15,
  CoAP-SPARK 13, Project_Bias 5, SPARKNaCl 2) and none fewer; in the
  SPARK testsuite ten checks of four units are proved, four of them pairs
  GNATprove proves too.
- The license headers are normalized: every source file in `src/` (and the
  test and benchmark helper programs) now carries the same five-line header
  with the Spazio IT copyright notice and `SPDX-License-Identifier:
  GPL-3.0-or-later`. The first source file, started in 2026 in a checkout of
  AdaCore's libadalang-tools, was given AdaCore's short copyright template,
  and 36 files split from it kept a `Copyright (C) 2024, AdaCore` line and a
  "derived from libadalang-tools" note. A comparison of the sources against
  the full history of libadalang-tools (18,301 file versions), GNATcheck and
  LKQL, GNATprove (spark2014 and its release), the Ada Language Server,
  GNATdoc, Libadalang, Langkit, GNATCOLL, GPR, XML/Ada, VSS and the GNAT run
  time found no code taken from them: the only shared sequences are the
  subprogram profiles Libadalang's unit-provider interface requires, and
  common Ada idioms. NOTICE and README now say so. They also record that
  several coding-standard checks use the same short messages as the
  corresponding GNATcheck rules, and that `--gnatprove-log` matches
  GNATprove's check names.

## [1.17.10] - 2026-12-03

Case choices and function postconditions: in an alternative of a `case`
statement `--verify` assumes that the selector is one of the alternative's
choices, and at a call of a function of its arguments what the function's
postcondition says of its result.

What to expect: on the ten corpora, with every preset (run of
2026-12-03), no finding changes, and `--verify` proves 85 checks that
1.17.9 left unproved and none fewer, so the gap ledger goes from 12,156
to 12,204 of the 15,043 checks GNATprove proves (81.1%). Of the 85, 15
come from the case choices (CoAP-SPARK 8, Tokeneer 6, AWS 1) and 70 from
the postconditions and the powers that come with them (CoAP-SPARK 40,
Project_Bias 28, gnatcoll-core and AWS 1 each). No obligation is added or
removed and none becomes a definite error. On the SPARK testsuite two
checks are proved: the division by `2**32` in a type declared `mod 2**64`
of `N724-026__discrim`, as GNATprove proves it (one more check both
prove), and in `M613-053__wp` a range check that the postcondition of the
function called gives.

### Changed

- In an alternative of a `case` statement, `--verify` assumes that the
  selector is one of the alternative's choices, and in the alternative
  `others` that it is none of the choices of the rest, as it did in a
  dependent expression of a `case` expression. A choice that is a value
  or a range counts; one that is a subtype adds nothing. A call's
  precondition, or a range check, that the choice gives was left
  unproved: `case Y is when 2 => Need_Two (Y);` with `Pre => X = 2`.
  Gap ledger 12,156 -> 12,166: the preconditions of CoAP-SPARK's `Get_*`
  calls in `CoAP_SPARK.Options.Encoding`, and of Tokeneer's calls chosen
  by the administrator's current operation (`Enclave.AdminOp`) or by the
  status of the enclave or the user entry. On the ten corpora no finding
  changes, 15 more checks are proved under `--verify` (CoAP-SPARK 8,
  Tokeneer 6, AWS 1) and none fewer; the SPARK testsuite is unchanged.
- Under `--verify`, what the postcondition of a function of its arguments
  says of its result is assumed of the call where the function's
  precondition holds: each conjunct, the formals standing for the actuals.
  Nothing was known of such a result but that it is a function of its
  arguments: RecordFlux's `Mask_Upper`, whose postcondition is
  `Fits_Into (Mask_Upper'Result, Mask)`, did not give the call it is an
  actual of the `Fits_Into` that call asks. Nothing is assumed where a
  formal is left to its default, the precondition is `Pre'Class` or a
  pragma, or either contract names a formal of a generic unit; a conjunct
  that names `X'Old` is left out. With it, three pieces of the same
  RecordFlux code: a power `B ** N` in a type declared `mod 2 ** 64`, `N`
  a numeral where an expression function is read, is its value when that
  has at most 18 digits (the modulus is too large to be known); a power
  whose exponent is not static, of a base from 2 to 16, is a function of
  the exponent (`2 ** Size` in a precondition proves the `2 ** Size` of
  another); and in the analysis of an instance a formal type has the sort
  of its actual, so that `Element'Pos (E)` of `type Element is (<>)` given
  `Byte` is a value of `Byte`. Gap ledger 12,166 -> 12,204: 25 of the 30
  call-site preconditions of CoAP-SPARK's
  `RFLX.RFLX_Generic_Types.Generic_Operations` and `Lemma_Size` calls that
  ask a `Fits_Into`, and 13 loop invariants and assertions of the same
  code. On the ten corpora no finding changes, 70 more checks are proved
  under `--verify` (CoAP-SPARK 40, Project_Bias 28, gnatcoll 1, AWS 1) and
  none fewer; in the SPARK testsuite one division by `2**32` in a
  `mod 2**64` type is proved, as GNATprove proves it.

## [1.17.9] - 2026-12-01

Loops that hold loops, and the base range GNAT chooses: `--verify` proves
a loop invariant preserved through an iteration that runs a nested loop,
and an operation of an integer type declared `range L .. H` from the base
range GNAT chooses for the type.

What to expect: on the ten corpora, with every preset (run of
2026-12-01), no finding changes, and `--verify` proves 283 checks that
1.17.8 left unproved and leaves unproved 1 it proved, so the gap ledger
goes from 12,038 to 12,156 of the 15,043 checks GNATprove proves (80.8%).
Of the 283, 98 come from the base range (CoAP-SPARK 71, Saatana 15,
libkeccak and Tokeneer 4 each, gnatcoll-core and AWS 2 each) and 185 from
the nested loops, the loops over modular types and the postconditions of
instances (libkeccak 170, SPARKNaCl 10, CoAP-SPARK 5); the one lost is
the overflow check in the postcondition of KangarooTwelve's `Update`
(below). No obligation is added or removed and none becomes a definite
error. On the SPARK testsuite one more overflow check is proved
(`863__oneliner`) and the comparison with GNATprove does not change. On
Ironclad's x86_64 configuration the 5 overflow checks of `Get_Julian_Day`
that 1.17.8 left unproved are proved again; on coreboot's libgfxinit the
preservation of 7 `pragma Loop_Invariant (True)` in loops over PLL
parameters that hold other loops is proved; of the other repositories we
sweep, 31 overflow checks in ANSITrek, BBS-BBB-Ada, GLOBE_3D,
pascal-to-ada and synth are proved under `--verify`. No finding changes on
any of them.

### Changed

- With GNAT, `--verify` proves that an operation of an integer type
  declared `range L .. H` does not overflow from the base range GNAT
  chooses for the type: the smallest of the 8, 16, 32 and 64-bit ranges
  that holds the declared range and its opposites. It used only that part
  of the base range, which the language guarantees (RM 3.5.4 (9)), and
  only where each operand that is an operation was within it too: `Last +
  1` past the last value of such a type, or Ironclad's `(M - 14) / 12` on
  its run-time's `Integer_64`, were left unproved where GNATprove proves
  them. A result outside that base range is still `Unproved`, never an
  error. The sources of an ObjectAda project keep the guaranteed part, as
  ObjectAda chooses base ranges its own way, and so do Libadalang's
  universal and root types, whose declared range is a placeholder
  (`M'Length * 8`).
- In an instance pass, a generic formal integer type, or a subtype of it
  that adds no constraint, has the base range of its actual's type for
  overflow checks; the range of the actual subtype was taken for it:
  RecordFlux's `Last - First` on `Index`, whose actual is `new Length
  range 1 .. Length'Last`, can be 0 and was not proved within `1 ..
  Length'Last`; it has the base range of `Integer`.
- The walk of one iteration that proves a loop invariant preserved under
  `--verify` steps over a `while` or `for` loop nested in the body: it
  ended there, and the invariant stayed unproved. What the nested loop
  writes has a value of its own after it, everything a call can change
  too where it makes one, and what it does not write keeps what was known
  of it. Where the nested loop's leading invariants are proved, which is
  now done before the loop around it, and no exit statement of its own
  leaves it, its invariants and its condition false hold where a `while`
  loop is left, and the end of its last iteration where a loop over a
  range that is not empty is. gimli's, ascon's and the Keccak-f lanes'
  loops over rows and columns, and the rest of libkeccak's nested loops,
  have their invariants proved, and with them the checks inside.
- A `for` loop over a modular type declared `mod N` goes over `0 .. N - 1`
  in a verification condition: its first iteration starts at 0, where its
  parameter was only known to be in the range (libkeccak's `for Y in
  Y_Coord`, Keccak-f's lane offsets).
- A call to an instance of a generic subprogram assumes the postcondition
  of the generic declaration, as a call to any other subprogram assumes
  its own; nothing was assumed. Not a postcondition that names a formal of
  the generic or an actual of the instance, whose value is that of its
  expression where the generic was instantiated (KangarooTwelve's and
  ParallelHash's `Process_N_Parallel_Blocks`).
- Proving more loop invariants summarizes more loops in the second pass,
  and after such a loop `X'Old` is not read in the postcondition (see
  "The value of `X'Old`" in the supported subset): the overflow check of
  `Num_Bytes_Processed (Ctx'Old) + Byte_Count (Data'Length)` in the
  postcondition of KangarooTwelve's `Update` is no longer proved.

### Fixed

- Under `--verify`, an operation of a type derived from a type declared
  `range L .. H` (`type Level is new Reading`) was checked against the
  declared range of that root as though it were the base range: a result
  past it was a definite `Known_Overflow_Failure` (`L + 20` where `L` is
  at least 990 and `Reading` is `range 0 .. 1000`), and one within it was
  proved from a range narrower than the base. The type has the base range
  the compiler chooses for its root, as the root itself has; the
  predefined types of `Standard` keep theirs (FP-203).
- On Windows, a source named by an absolute path written with forward
  slashes (`C:/work/sensors.adb`, as Git Bash and MSYS pass a path) was
  left out of the lookup of units: a body given that way did not find its
  specification, nor any unit it names among the sources given, and was
  analyzed as though they did not exist (its types unresolved, no check of
  an operation on them). The path is read as Libadalang reads it.

## [1.17.8] - 2026-11-30

More of what the Ironclad kernel showed: a project's own run-time library
is now used to resolve names, so calls of what only that run-time declares
are analyzed, and the false findings that this and the run-time's own
declarations brought out are fixed.

What to expect: on the ten corpora, with every preset (run of
2026-11-30), every obligation has the verdict it had with 1.17.7, so the
gap ledger stays at `--verify` proving 12,038 of the 15,043 checks
GNATprove proves (80.0%). `Wrong_Parameter_Mode` goes from 44 findings to
36 under `--recommended` (6 in gnatcoll-core, one each in
Ada_Drivers_Library and AWS), and no other finding changes. One of the
gnatcoll-core ones was right (an address given to a C function that takes
a const pointer) and is no longer given. The SPARK testsuite, the five
lanes with GNATprove's log and coreboot's libgfxinit and libhwbase give
what 1.17.7 gave; of the other repositories we sweep, 17
`Wrong_Parameter_Mode` findings go (GWindows and GNATCOM 11, GLOBE_3D 3,
Engine_3D 2, LEA 1), all false but one of Engine_3D's (the address of a
designated object). On Ironclad, which names its own
run-time, `--verify` has 294 fewer `Unsupported` obligations on x86_64
and 234 on riscv64 and proves 188 and 163 more; on x86_64, 5 overflow
checks of `Get_Julian_Day` that 1.17.7 proved are left unproved, as their
operands now have the run-time's `Integer_64`, a declared range type whose
base range `--verify` does not use yet. Per configuration, 1 false
`Uninitialized_Output`, 1 `Unused_With_Clause` and 5 `Wrong_Parameter_Mode`
on x86_64 (4 on riscv64) go; both real defects are still reported.

### Fixed

- `Uninitialized_Output` still took an exception handler for one that can
  run before the out parameters were set when the first statements store
  an aggregate holding a constant of a private type or 0 in a
  `Storage_Count`: `Segments := [others => (Start => System.Null_Address,
  Length => 0, ...)]`. A constant declared with the target's own subtype
  mark is stored without a check, and 0 belongs to `Storage_Offset` and
  `Storage_Count` whatever the address size (RM 13.7.1). Pragmas that
  check nothing, `Style_Checks` and `Inspection_Point`, were not
  recognized as statements that cannot raise; they are now (`FP-198`).
- With `-P`, a project that names its own run-time library
  (`for Runtime ("Ada") use ...`) had `System`, `Interfaces` and `Ada`
  units resolved against the toolchain's default run-time. A call of what
  only the project's run-time declares, such as a kernel's
  `System.Atomic_Operations.Atomic_Test_And_Set`, did not resolve, and the
  checks at it were dropped with a "recoverable analysis failure ...
  undetermined CallExpr kind" warning. The project's run-time sources now
  come first in name resolution; they are still not analyzed (`FP-199`).
- A unit that only preprocessing makes legal through `-gnateD` symbols,
  with no `#if` in it (`Name : constant String := $Name;`), was found from
  other units only when the analyzer was started in the unit's own
  directory. It is now found from anywhere, and its constants have their
  substituted values (`FP-200`).
- `Wrong_Parameter_Mode` said "only read; use mode in" for an `in out`
  parameter written only through its address or an access value to it:
  an overlay `with Address => Param'Address` that a call writes, machine
  code storing through `Param'Address`, or
  `Atomic_Clear (Lock.Is_Locked'Address)`. Taking `'Address` or `'Access`
  of the parameter or of a part of it now counts as a write (`FP-201`).
- Under `--verify`, a call of `To_Pointer` or `To_Address` of an instance
  of `System.Address_To_Access_Conversions` discarded what was known of
  every object, in a subprogram that takes an address, when the run-time
  library declares them without a `Global` aspect, as a kernel's own
  run-time may (Ironclad's; GNAT's gives `To_Address` none), and the
  inputs of a SPARK subprogram without a `Global` aspect whose body called
  one were not worked out. They change nothing (RM 13.7.2), and are now
  taken so; a write through the access value `To_Pointer` gives is still a
  write of what it designates (`FP-202`).

## [1.17.7] - 2026-11-28

The fixes of what running 1.17.6 on the Ironclad kernel (a SPARK and Ada
kernel, x86_64 and riscv64) showed. Two of its real defects, both
confirmed by GNATprove, are reported upstream (Ironclad#29, #30).

What to expect: on the ten corpora, with every preset (run of
2026-11-28), every obligation has the verdict it had with 1.17.6, so the
gap ledger stays at `--verify` proving 12,038 of the 15,043 checks
GNATprove proves (80.0%). `Uninitialized_Output` goes from 71 sites to
69 (one in gnatcoll-core, one in AWS), and no other finding changes. The
SPARK testsuite, the five lanes with GNATprove's log and coreboot's
libgfxinit and libhwbase give what 1.17.6 gave; of the other repositories
we sweep, one false `Uninitialized_Output` goes (ravenadm). On Ironclad,
per configuration, 25 false `Uninitialized_Output`, 6 `Overwritten_Assignment`
(5 on riscv64) and 1 `Infinite_Loop` go, and on x86_64 1
`Global_Contract_Mismatch`; both real defects are still reported. Code
that sets its out parameters before anything that can raise, writes them
through an overlay or an element loop, or passes them as a view
conversion gets fewer false `Uninitialized_Output` findings.

### Fixed

- `Overwritten_Assignment` reported a flag set before statements that can
  raise and reset after them, when an exception handler of the
  subprogram reads it: `Locked := True;`, a loop that can raise,
  `Locked := False;`, and `if Locked then Release;` in the handler.
  The value is no longer taken as lost when a statement between the two
  writes can raise and an enclosing handler reads the target
  (`FP-191`).
- `Uninitialized_Output` took an exception handler for one that can run
  before anything else, even where the out parameter is set by the
  first statements, which cannot raise (`Count := 0;` and then a loop
  that can). A handler now starts from what the declarations set and
  what the statements set before the first one that can raise. Only
  statements that provably cannot raise count: null statements, pragmas
  that check nothing, and assignments to a whole variable of a value no
  check can fail for its subtype (`FP-192`).
- `Uninitialized_Output` did not take `for C of Buffer loop C := ...;
  end loop;` for a write of all of `Buffer` (`FP-193`), nor a write of
  an object declared at the parameter's address (`X : T with Import,
  Address => Param'Address;`, or an address clause; `FP-194`), nor an
  out actual given as a view conversion, `Get (Unsigned_32 (Result))`
  (`FP-195`).
- `Global_Contract_Mismatch` reported the read of an `Output` global that
  a called subprogram with no Global aspect gives a value first
  (`Normalize; Seen := Res;`, where `Normalize` sets `Res`). Such a call
  now writes the global first when the callee's body does so on every path
  to its end; a callee that may return before the write, or that has a
  handler, does not. With `--verify`, the data dependencies of such a
  caller are proved, as GNATprove proves them (`FP-196`).
- `Infinite_Loop` reported a plain loop that a `goto` to a label after
  it leaves (`FP-197`).

## [1.17.6] - 2026-11-27

The fixes of what running 1.17.5 on coreboot's libgfxinit and libhwbase
(SPARK code that ships in firmware, in eleven configurations from i945 to
Alder Lake) showed, and of what validating them on our corpora and on
the SPARK testsuite showed. In their firmware configurations neither
library has a defect the analyzer finds; everything it reported wrongly
there is fixed here.

What to expect: on the ten corpora, with every preset (run of
2026-11-27), no proof is lost and no definite error is new or gone.
Tokeneer proves 3 more `Global` aspects, so the gap ledger moves to
`--verify` proving 12,038 of the 15,043 checks GNATprove proves, 80.0%
(12,035 in 1.17.5). An unproved postcondition of Ada_Drivers_Library goes:
it was checked against the other of the two `STM32.I2C` units the corpus
lists. `Global_Contract_Mismatch` goes from 617 sites to none,
`Missing_Global_Contract` from 1,498 to 796, `Wrong_Parameter_Mode` from
79 to 50, `Uninitialized_Output` from 85 to 71 and `Dead_Store` from 182
to 177. On the SPARK testsuite the data dependencies of one subprogram,
which GNATprove proves, are proved (`FP-190`), and 7 false
`Global_Contract_Mismatch` findings go. SPARK code that hides its
state behind state abstractions gets far fewer `Global` findings; a
subprogram that reaches `Ada.Text_IO` or `Interfaces.C.Strings` only
through calls may get a new `Missing_Global_Contract`, as GNATprove would
generate a `Global` for it.

### Fixed

- `Global_Contract_Mismatch` did not know state abstractions. A name in a
  Global aspect counted only when it denoted an object, so
  `Global => (Output => S)` allowed nothing, and every read or write of a
  constituent of `S` was reported, in the smallest package with one
  state. The body's `Refined_Global` was not looked at; a constant whose
  value depends on no variable, which SPARK lists in no Global aspect,
  counted as a global; a renaming was not taken for the object it
  renames. Now a constituent is allowed as the state it is part of allows
  it (by `Part_Of` or a `Refined_State`, through further states), a body
  is held to its `Refined_Global`, and an `Output` global may be read
  once the body has given the whole of it a value, on every path, before
  any read; a read that may come first is still reported. Our own corpora
  carried it, none of it triaged until now: 617 sites, Tokeneer 305,
  libkeccak 243, SPARKNaCl 43, CubeDOS 11, project_bias 7, CoAP-SPARK 5
  and Saatana 3, all false; libgfxinit had 106. With `FP-189` below, none
  remain (`FP-181`).
- `Uninitialized_Output` took a loop for one that may not go round at all
  whenever it could be left early: `for Try in Positive range 1 .. 32
  loop ... exit when Success; end loop` was reported for what its first
  pass sets. A loop that goes round at least once (a plain loop, or a for
  loop over a static non-empty range, subtype or enumeration type) now
  sets what its first pass sets before every exit and, for a for loop, by
  the end of the pass (`FP-183`). An out parameter with relaxed
  initialization is no longer checked (`FP-184`), and a function called
  in a declaration of the subprogram sets the out parameter it is given
  (`FP-185`).
- `Dead_Store` no longer reports the value a call stores at the end of a
  loop pass that the next pass reads (`FP-186`).
- `Wrong_Parameter_Mode` no longer advises mode `out` for an `in out`
  parameter written only on some paths, where `out` would lose the
  caller's value (`FP-187`).
- `Depends_Contract_Mismatch` and the flow-dependencies obligation
  replaced a state that a package names in its own contracts by the
  state it is `Part_Of`, wherever the refinement of that state was not
  visible: libhwbase's `HW.Time.Timer` was told its result depends on
  `HW.Time.State`, not on its own `Abstract_Time`. A state or object the
  body can name is now what it sees, as GNATprove sees it. Validating
  that showed what it had hidden, fixed with it: a call in `pragma Debug`
  counted as a data and a flow dependency, which for GNATprove it is
  not; the states of two instances of a generic were one object; a read
  of an element of an object with `Effective_Reads` did not depend on
  the index; a body with no declaration of its own was held to the
  contracts of another subprogram of its name; and a callee with no
  contract whose formals are all of mode `in` passed none of them on.
  libgfxinit and libhwbase have no `Depends_Contract_Mismatch` left in
  their firmware configurations; three remain in that of the Linux test
  program, whose `MMIO_Range` body (not SPARK) keeps the base address
  with the registers' contents, so the flows those contracts declare are
  not there (`FP-182`, `FP-188`).
- `Global_Contract_Mismatch` reported a read of an `Output` global that
  the body writes first where the analyzer could not see that the write
  comes first: a call it does not follow before the write (a generic
  formal function, in libkeccak, which cannot reach the locals it is
  about; an imported subprogram or one of the predefined units with no
  Global aspect, which GNATprove takes to touch no object of the
  program), a record written a component at a time, a plain loop, and a
  call inside the package body, which is held to the callee's
  `Refined_Global` (`FP-189`).
- `Global_Contract_Mismatch` also reported such a read where the write
  is in a `for` loop, or follows an `exit` that leaves the loop before it:
  the SPARK testsuite's S530-019 writes a constituent with relaxed
  initialization in `for Unused_Loop_Var in 1 .. 1 loop`, after the exit
  taken when a call fails, and reads it after the write. A `for` loop over
  a static range that is not empty now goes round at least once, and a
  path that leaves a loop, or goes through a branch, without touching the
  global does not read it. For `--verify`, every path is still to give
  such a global a value unless it has relaxed initialization; the data
  dependencies of S530-019's `initGlobalsA`, which GNATprove proves, are
  proved (`FP-190`).

### Changed

- `Missing_Global_Contract` goes by the same accesses as
  `Global_Contract_Mismatch`: a constant whose value depends on no
  variable is no global state, and a call to a subprogram whose Global
  aspect names a state abstraction touches that state. A subprogram that
  reads only such constants is no longer reported; one that reaches state
  only through such calls now is, as GNATprove would generate a Global
  for it (`Ada.Text_IO`'s `File_System`, `Interfaces.C.Strings`'
  `C_Memory`). On the ten benchmark corpora the findings go from 1,498
  to 796 sites.

## [1.17.5] - 2026-11-26

The fixes of what running 1.17.4 on thirteen of Gautier de Montmollin's
GitHub repositories (globe-3d, engine-3d, pascal-to-ada, GWindows, LEA,
AZip, TeXCAD, Wasabee and others) showed, among them a false-safe result:
`-1` written for a modular type. On those and on the eleven repositories
of 1.17.4, 20 false findings and 2 false definite errors are gone, 2
initialization checks are proved, and nothing is added.

What to expect: on the ten corpora, with every preset (run of
2026-11-26), nothing changes: no finding is new or gone, no definite
error is new or gone, and no check is proved or unproved that was not
before. The gap ledger does not move, `--verify` proving 12,035 of the
15,043 checks GNATprove proves, 80.0%. On the SPARK testsuite nothing
changes. Code that compares a modular object with `-1` (an imported C
function's error value read into an `Unsigned_32`, say) gets the checks
of that branch back: they were `Unreachable`, and are now proved, unproved
or definite errors as they deserve.

### Fixed

- `--verify` and `Constant_Condition` took `-1` written for a modular type
  for the integer -1, not for the type's last value. With `V` an
  `Unsigned_32`, `if V = -1 then` was always false and the branch it
  guards unreachable, so a division by zero there was `Unreachable` where
  it is a definite error; `pragma Assert (V /= -1)` was proved, and with
  `Last : constant Unsigned_32 := -1`, `10 / Integer (Last + 1)` was
  `Proved_Safe`: false-safe results. Libadalang gives a unary operator
  whose operand is of a universal type (`-1`, `-(1)`, `Unsigned_32'(-1)`)
  the universal type, so the reduction by the modulus of `FP-091` was not
  applied to it; it now has the type the context expects, on both proof
  paths. engine-3d's `if Video_Selector = -1 then`, which tests what an
  imported C function returns, is no longer reported always false
  (`FP-176`).
- `Uninitialized_Read` took an assignment to an object by its expanded
  name for a read of it: `G.X := N;`, with `G` a package declared in the
  subprogram, was reported, and the write missed. ayacc-generated parsers
  (`yy.action`, `yy.index`) and zip-ada's `UnZ_Glob` showed it (`FP-177`).
- The object of `T'Asm_Output` written in parentheses was read, not
  stored into: `Unsigned_8'Asm_Output ("=q", (Result))` gave a definite
  initialization error under `--verify` and an `Uninitialized_Read`
  (engine-3d) (`FP-178`).
- `Uninitialized_Read` took the default expression of a formal for a read
  where the subprogram is declared. GWindows declares an imported
  `CreateWindowEx` with `dwStyle : Interfaces.C.unsigned := Style` before
  `Style` is set, and calls it after. The default is now read at each
  call that leaves the formal out, of a subprogram declared in the one
  looked at (`FP-179`). `--verify` still checks such a default where the
  subprogram is declared: it is unproved there when the object is set
  later, which is sound.
- `Unclosed_File_Handle` did not take `Delete` for closing the file it
  deletes (RM A.8.2): `Open (F, In_File, Script); Delete (F);` was
  reported (GWindows) (`FP-180`).

## [1.17.4] - 2026-11-23

The fixes of what running it on eleven GitHub repositories (Brent
Seidel's projects, ravenadm, Synth, AdaBase) showed. On them, 17 false
findings are gone and none is added.

What to expect: on the ten corpora, with every preset (run of
2026-11-22), no finding is new, no definite error is new or gone, and no
check is proved or unproved that was not before: the gap ledger does not
move, `--verify` proving 12,035 of the 15,043 checks GNATprove proves,
80.0%. On the SPARK testsuite nothing changes. 7 findings are gone,
all false: on AWS, 3 `Overwritten_Assignment` on the flags
`aws-net-log.adb` sets around a call of a callback that can read them,
and 2 `Uninitialized_Read` on objects whose access value a call in an
assignment is given (`Arg'Unchecked_Access`, `Is_Composite'Access`); on
gnatcoll-core, 1 `Overwritten_Assignment` on `Handle_Symbolic_Links`,
saved, set and restored around calls that read it, and 1 such
`Uninitialized_Read` (`Err_Code'Access`). Each document under `benchmarks/`
says what changed on its corpus.

### Fixed

- `Uninitialized_Read` did not take the `out` actual of a call that is an
  actual of another call for a write: after `R := Twice (Run (Command,
  Status));` the read of `Status` was reported. The walk that finds the
  first access stopped at the outer call when its callee told it nothing,
  without looking at the actuals; it goes on into them now. 7 findings on
  ravenadm (`HT.USS (Unix.piped_command (command, status))`) and 5 on
  BBS-BBB-Ada (`uint8_to_status (self.hw.read (addr, reg, err))`) are
  gone, all false (`FP-171`).
- `Uninitialized_Read` took the `out` actual of a call in prefix notation
  that Libadalang does not resolve for a read (Ada-Lisp-Embedded's
  `temp := i2c_ptr.read (addr, BBS.embed.i2c.MCP23017.IOCON, err);`). The
  value of an assignment was judged with the policy of `Dead_Store`, for
  which an actual whose formal is not resolved is read, and the pairing of
  positional actuals with formals used when they do not resolve did not
  count the prefix as the first actual. The value is now walked as any
  expression is, where such a call is an access not known, and the pairing
  counts the prefix, also for the checks of SPARK readiness (`FP-172`).
- `Uninitialized_Read` missed a read as an index or as the operand of a
  conversion outside an assignment: `if A (I) > 0 then` of an `I` with no
  value was not reported (`FP-173`).
- `Constant_Condition`, outside `--verify`, missed what a function called
  with no actual writes, and what the calls in a condition write: on
  ravenadm, `latest_version : constant String := determine_tag;`, whose
  nested function sets `available` and `good_pattern`, left three
  conditions on them always true or false; all three findings, false, are
  gone. A condition, an exit condition and a case selector are judged after
  the calls in them (`FP-174`; `FP-168` had fixed the same for
  `--verify`).
- `Overwritten_Assignment` took no call for a read of an object declared in
  a package: `Full := False; Reader; Full := True;` was reported even where
  `Reader` reads `Full`. A statement between the two assignments that can
  run code of the program (a call of a subprogram other than of the
  predefined library or of a pure unit, a call that dispatches or does not
  resolve, an access value) now reads such an object, unless it belongs to
  a package body where no body reads it. On Synth, `fullpop := False;
  parallel_deep_scan (...); fullpop := True;`, whose scan tasks read
  `fullpop`, is no longer reported (`FP-175`).

## [1.17.3] - 2026-11-22

The fixes of what running it on 57 more crates of the Alire index showed,
and of the definite errors the 1.17.2 sweep still left (14 on OpenGLAda, 3
on HiRTOS). On those 57 crates, 204 false findings and 7 false definite
errors are gone and none is added; the 12 real defects found in six of the
projects were reported upstream.

What to expect: on the ten corpora, with every preset (run of 2026-11-22),
no definite error is new or gone, and the gap ledger moves by one:
`--verify` proves 12,035 of the 15,043 checks GNATprove proves, 80.0% (one
more Tokeneer overflow check). 87 overflow checks that were unproved are
proved, each an operation of a static expression (`FP-169`). On AWS, 5
`Uninitialized_Output` and 2 `Infinite_Loop` findings are gone from every
lane, all false; 13 initialization checks raised where nothing is read are
gone (`FP-164`); and 6 `Exception_Propagation` findings are new, all of
them right: calls that reach an explicit `raise` through a call with no
actual. In the lane compared with GNATcheck, 3 `Constant_Condition`
findings on CubeDOS and 5 on libkeccak are gone, all false (`FP-166`). 8
checks that 1.17.2 proved are no longer proved (gnatcoll-core 6, AWS 2),
each after a call that is now known to reach a subprogram whose effects
are not known. On the SPARK testsuite no finding changes, and three
overflow checks in static expressions are proved. Each document under
`benchmarks/` says what changed on its corpus.

### Fixed

- A call with no actual in an expression (`N : constant Natural :=
  Tokenize;`, `return To_Set;`) was no call for the summaries of what a
  subprogram writes and raises: what the callee wrote and raised was not
  the caller's. It is a call now, and a dispatching one has, as with
  actuals, effects that are not known. `Exception_Propagation` reports the
  calls that reach an explicit `raise` that way, and a check that rested on
  such a call having no effect may no longer be proved (`FP-168`).
- A call through an access-to-subprogram object named with a package
  prefix (`API.Gen_Buffers (1, Id)`) wrote its `out` actuals for
  `--verify` only where the name had none: with one, the actuals and the
  names of the formals were taken for reads. The 14 definite errors that
  1.17.2 still gave on OpenGLAda, where the fix of `FP-151` did not reach,
  are gone (`FP-164`).
- `Constant_Condition` judged the condition of a `while` loop from the
  state before the loop: `Redo := True; while Redo loop ... Redo := False;`
  was "always true", though the condition is tested again after every
  iteration. It is now judged with what the body assigns forgotten
  (`FP-166`).
- `Infinite_Loop` did not take `exit Outer;` from inside a nested loop for
  a way out of `Outer` (`FP-167`).
- An `out` parameter that a nested subprogram writes, as an up-level
  object, was taken as never written: a caller's read of the actual, and
  the read of the parameter after the nested call, were definite
  initialization errors under `--verify`, and `Uninitialized_Output`
  reported the parameter (`FP-168`).
- An operation of a static expression had an overflow check: `-2**63` of an
  `Integer_64` was a definite overflow error, though a static expression is
  evaluated exactly (`FP-169`).
- `Uninitialized_Read` took the names in the `Pre`, `Post` and `Global`
  aspects of a nested subprogram declaration for reads where it is
  declared (`FP-170`).
- A function whose value comes from machine code (`System.Machine_Code.Asm`
  reading a register) is a function of its arguments as SPARK takes it, so
  one value before and after an `Asm` statement that changes it: three
  postconditions of HiRTOS about the CPU mode were definite errors under
  `--verify`. A proof still takes it so, as GNATprove does; a definite
  error no longer rests on it (`FP-165`).

## [1.17.2] - 2026-11-21

The first release with binaries: archives of the analyzer and its solvers
for Linux, macOS and Windows, which need nothing built or installed beside
them but a GNAT toolchain, for the sources of the Ada run-time library.
And the fixes of what running it on 35 of the most used and most starred
crates of the Alire index showed: 121 of the 124 definite errors `--verify`
gave there were false, in eight shapes, now gone; the three that are right
were reported upstream with the other defects found.

What to expect: on the ten corpora, with every preset (run of 2026-11-21),
no finding is new and no definite error is new or gone, and the figures of
the gap ledger stand: `--verify` proves 12,034 of the 15,043 checks
GNATprove proves, 80.0%. 54 findings are gone, all of them false (read in
the sources): 17 `Dead_Store`, 14 `Use_After_Free`, 10
`Uninitialized_Read`, 8 `Double_Free`, 3 `Overwritten_Assignment`, one
`Aliasing_Between_Parameters` (CoAP-SPARK) and one `Repeated_Statement`
(Ada_Drivers_Library, a device register written twice), on gnatcoll-core,
AWS and the three others. 47 obligations that 1.17.1 raised where nothing
is read are gone (46 initialization checks and the range check of a
conversion), none of them paired with a check of GNATprove's; 339
initialization checks are new, at target names (AWS 335, CoAP-SPARK 4);
five that were unproved are proved (Tokeneer 2, AWS 3), and no proof is
lost. On the SPARK testsuite no obligation changes, and one
`Aliasing_Between_Parameters` finding is gone (`FP-159`). Each document
under `benchmarks/` says what changed on its corpus.

### Added

- Release archives. A pushed version tag builds the analyzer on Linux
  (x86-64, on Ubuntu 22.04: GNU C library 2.35 or later), macOS (Apple
  silicon, macOS 26 or later) and Windows (x86-64), and attaches an archive
  for each, with their SHA-256 checksums, to a draft GitHub release that
  the CHANGELOG section introduces (`.github/workflows/release.yml`). An
  archive holds the executable, the CVC5 and Z3 solvers of the GNATprove
  distribution beside it, the README, CHANGELOG, LICENSE and NOTICE, the
  solvers' licenses, and a `THIRD-PARTY.md` listing each library linked in
  and its license as the Alire index gives it.
  `.github/scripts/build-release.sh` builds one: GMP is linked in from its
  static library, the build stops if the executable or a solver depends on
  any library outside the system, and the packaged analyzer is run with no
  toolchain, solver or home directory to find, and must run the solvers
  beside it. Started by hand, the workflow builds any branch or tag as a
  trial, or attaches the archives to an existing tag's release.
- The configuration reference shows how to analyze the sources of Rational
  Apex and ApexAda views (`unit.1.ada`, `unit.2.ada`, child units and
  subunits with the dots of their names): a GPR project a view, with the
  Apex naming scheme and a `with` for each view it imports, or the sources
  named on the command line. Only with a project do the compiler checks
  find the units a source depends on. `tests/run_apex_views.sh` checks
  both ways on two views written for the purpose; no view that Apex saved
  has been tried. Apex's own files (a view's switches and imports) are not
  read.

### Changed

- `cvc5` and `z3` beside the analyzer's executable, where a release archive
  puts them, are used before those on `PATH` (and the GNATprove
  installation of Alire after both); `ADALANG_CVC5` and `ADALANG_Z3` still
  come first. A link to the executable is followed to find them. Before,
  solvers there were run only when `PATH` held none: a dependency appends
  the directory the analyzer was started from to its `PATH`.
  `tests/run_solver_limits.sh` checks the order.

- Use_After_Free reports a dereference of the freed object, and of a
  local copy of its access value made before the Free; Double_Free, a
  Free of such a copy. A second Free of the same object, which the first
  sets to null (RM 13.11.2), is no longer reported, nor is a use the Free
  cannot reach: in the other branch, after a handler that frees and raises
  again, or in an iteration of a loop that declares the object anew
  (FP-156).
- Aliasing_Between_Parameters follows SPARK RM 6.4.2: an object of a
  scalar type given to an in parameter and to an in out or out one is not
  reported (FP-159).

### Fixed

What running AdaLang Analyzer on 35 of the most used and most starred
crates of the Alire index showed (FP-150 to FP-161, in
`quality/known_analysis_issues.tsv`). Of the 124 definite errors
`--verify` gave there, 121 were false, in these shapes:

- The item of `T'Read` and the object of `T'Asm_Output` hold a value
  after the call; neither is read (FP-150: gid, Zip-Ada, wisitoken,
  simple_components, HiRTOS, rp2040_hal).
- The out actuals of a call through an access value are not read
  (FP-151: utilada, OpenGLAda), nor is the object of a view conversion
  given as an out actual (FP-152: sdlada, stephes_ada_library).
- An object that is imported, or whose access value or address is given
  away, is not known to have no value; only a pragma that evaluates an
  expression reads the objects it names (FP-153: clic, simple_components,
  powerjoular, utilada). An imported object is seen outside, as a volatile
  one is: Repeated_Statement, Overwritten_Assignment and Dead_Store do not
  report its writes (a device register written twice, Ada_Drivers_Library).
- The renaming of an object reads no value of it (that of what a function
  call or a dereference gives still reads what the call or the
  dereference reads), and Uninitialized_Output does not report an out
  parameter the body renames (FP-154).
- `pragma Assert (False)` after a call is unproved, not a definite error
  nor a Known_Assertion_Failure (FP-155: HiRTOS).

The three that are right are in simple_components, and were reported
upstream with the other defects found there
(alire-project/dak_simple_components#9). And in the other checks:

- Repeated_Statement does not report an assignment repeated whose value
  reads its target or calls a function that may change state, one whose
  effects are not known or that writes an object outside it (FP-157);
  Duplicate_Condition, a
  condition the same as an earlier one where a call between them changes
  what it reads (FP-158); Overwritten_Assignment and Dead_Store, the
  value, a status, that a call of an imported function or of one that may
  change state returns (FP-160).
- A target name, `@`, reads the target of its assignment.
  Overwritten_Assignment and Dead_Store reported the value it reads
  (`T := X * 3; T := @ + 1;`, AWS), and Repeated_Statement a repeated
  `T := @ + 1;` (FP-162). Uninitialized_Read now finds `T := @ + 1;` of a
  `T` with no value, and `--verify` has an initialization check at `@`,
  where it had none and proved the reads of `T` after it (FP-163).
- The sources of a project compiled with `-gnatW8`, as Alire compiles
  every crate, are read as UTF-8; they were read as ISO-8859-1 and
  identifiers in UTF-8 did not parse. `--verify` stopped with no report on
  a Property_Error raised in the declarations of a block whose handler was
  to take it (FP-161: honki_tonks_zivilisationen).
- The summaries of the subprograms were searched one by one for every
  call: PHCpack (5,508 sources, 1.3 million lines) took more than 15
  minutes under `--recommended`; it takes 7.
- On macOS and Linux the executable loaded the shared GNAT tasking run time
  (`libgnarl`) of the toolchain that built it, beside the static one the
  binder links in, and stopped at start-up on any computer without that
  toolchain at the same place: the project file's `-lgnarl`, among the
  linker switches, found the shared library first. It now comes last
  (`Trailing_Switches`), where it supplies only what is still missing, and
  the shared library is kept only by the test programs whose closure gives
  the binder no tasking to link in. The Windows executable, linked
  statically, did not have the problem.

## [1.17.1] - 2026-11-20

Fixes of what running AdaLang Analyzer on Alire (alire-project/alire, main
of 2026-11-15), which it had not met before, showed: a false definite
error, three kinds of false findings, and a verification run that did not
end. On Alire it now reports no definite error, and `--verify` takes 25 s
of CPU time on the library.

What to expect: on the ten corpora, with every preset (run of
2026-11-20), no definite error is new or gone, and no finding is new. The
obligations of 1.17.0 keep their status but for five data dependencies
`FP-145` leaves unproved, on Tokeneer (4) and SPARKNaCl (1): `--verify`
proves 12,034 of the 15,043 checks GNATprove proves, 80.0% (79.997%), down
from 12,039. On gnatcoll-core 3 unproved initialization checks are gone, of
an object given as the prefix of a call to an `out` formal (the last fix
below), and 16 `Uninitialized_Output` (`FP-149`) and 2
`Uninitialized_Read` (`FP-146`) findings; on AWS 35 `Uninitialized_Output`
findings (`FP-149`). On the SPARK testsuite, against the run of 1.16.0, the
data dependencies of one unit, which GNATprove proves, are unproved
(`S530-019__init_by_proof`, `FP-145`), on no matched pair; nothing else
changes there.

### Fixed

- `FP-147` (`quality/known_analysis_issues.tsv`): under `--verify`, a call
  whose actuals make the precondition false was a definite error (and a
  `Known_Precondition_Failure` finding) where the call is reached only
  through a guard the analysis does not establish. In Alire,
  `if Plat.Current.On_Windows and then ... then
  Windows_Copy_And_Relaunch (...)`, whose precondition is
  `Plat.Current.On_Windows`, the constant `False` on the host analyzed: the
  subprogram declares a tagged object, which may run code unseen, so the
  symbolic state is dropped at every node, and the fact the guard gave with
  it. As an assertion has been since `FP-065`, the precondition is now a
  definite error only where the call is known to be reached, and unproved
  elsewhere. A condition, a selector, the left operand of a short-circuit
  form are reached with what evaluates them; a branch, a dependent
  expression, a loop body, an exception handler are not, unless the state
  proves the guard. One verification mutation goes from definite-error to
  unproved, `loop-entry-prefix-on-entry`, whose call is in a loop that may
  run no iteration.
- `FP-145`: under `--verify`, the data dependencies of a subprogram were
  proved where its body reads the value on entry of a global its `Global`
  (or `Refined_Global`) lists as `Output` only, which GNATprove reports as
  not an input. Where the body reads such a global, they are proved now
  only where every path through it gives the whole global a value before
  anything else touches it: an assignment of a value that does not touch
  it, a call that gives it as the actual of an `out` formal or whose
  callee's `Global` lists it as `Output`, or an `if` or `case` statement or
  a block each path through which does. The effects of a body tell a read
  from a write that replaces the whole object, an `In_Out` global of a
  callee counting as read. On the five fully proved corpora this costs 5
  of the checks GNATprove proves, data dependencies of subprograms that
  give a global its value a component or an element at a time, or in a
  loop (Tokeneer's `KeyStore.Init`, `AuditLog.Init`, its `SetFileDetails`
  and `TISMain`, SPARKNaCl's `Finalize`): 12,034 of 15,043, 79.997%,
  down from 12,039, 80.03%. Nothing else changes there.
- `FP-146`: `Uninitialized_Read` did not count a call of a nested
  procedure as a write of the local it assigns, and read the body of an
  expression function as if it ran where it is declared. A call of a
  subprogram declared in the one that declares the object is now followed
  into its body, and expression functions and task bodies are skipped as
  subprogram bodies are.
- `FP-148`: `Uninitialized_Read` reported a read under a guard in a loop
  that writes the object later in its body, which may be made on an
  iteration after one that wrote it (Alire's toolchain assistant). A read
  every iteration makes before the write is still reported.
- `FP-149`: outside code declared SPARK, `Uninitialized_Output` no longer
  reports an out parameter that Ada gives a value however the subprogram
  returns: one of a tagged, controlled or limited type, passed by
  reference, one of an access type, of a scalar type with a
  `Default_Value`, or of a composite type with discriminants or a part that
  has a default (RM 6.4.1). 13 of the 14 such findings on Alire. In code
  under `SPARK_Mode`, which GNATprove takes as without a value on entry,
  they are still reported.
- `--verify` walked the prefix of a call in prefix notation twice, once as
  the name of the call and once as its first actual, so a chain of such
  calls (`Empty_List.Append (A).Append (B)...`) took a time that doubled
  with each link: Alire's lists of switches, 23 links long, took half an
  hour each, and the library did not finish in an hour. It now takes 25 s
  (`alire.gpr`, 315 files) and 8 s (`alr.gpr`, 80 files) of CPU time. The
  path of each obligation reported no longer asks the system for the
  current directory each time, which took a seventh of the time of a large
  run. `tests/run_performance_smoke.sh` gives a chain of 30 calls 30 s.

## [1.17.0] - 2026-11-19

AdaLang Analyzer reads the project files of the ObjectAda IDE, Aonix's and
its successors', and builds and runs on Windows. A source with CR LF line
ends, as a Windows checkout gives it, is analyzed as the same source with
LF ends, wherever the analysis runs.

What to expect: on the ten corpora, with every preset, the findings and
the status of every obligation are those of 1.16.1 (run of 2026-11-19), so
the figures of the gap ledger and of the benchmark results stand:
`--verify` proves 12,039 of the 15,043 checks GNATprove proves, 80.0%. The
fingerprints of findings change on sources with CR LF line ends analyzed on
Linux or macOS, since they no longer depend on the line ends: a baseline
written for such sources has to be written again. Of the corpora only
SPARKNaCl has such sources, two files, where 193 findings have new
fingerprints. On such sources `Long_Line` no longer counts the CR (a line
of 120 characters was reported at the limit of 120), and
`Trailing_Whitespace` and `Malformed_Requirement_Trace` find what they
missed before it: with every check but the compiler's, on tokeneer,
SPARKNaCl, CubedOS and CoAP-SPARK, the reports are those of 1.16.1 byte
for byte except on SPARKNaCl's two files, where `Trailing_Whitespace` also
finds a trailing space before a CR. A file of several compilation units,
which GNAT does not accept, is now one node per unit of the graph of
`Circular_Package_Dependency`.

### Added

- `-P` accepts an ObjectAda project file (`.prj`), the binary archive the
  ObjectAda IDE for Windows saves a project in. The sources it lists are
  analyzed: found by their path relative to the project's library
  directory, so that a project copied to another machine or checked out
  on Linux still finds them, then by their absolute path; where file names
  depend on case, by a name that differs only in case, as Windows would.
  They are reported as the disk names them. The sources of the libraries
  on the project's search path, the libraries of other ObjectAda projects,
  resolve names without being analyzed; entries saved as absolute Windows
  paths are looked for where the project now is. The ObjectAda run-time is
  not read. A listed source or a library that is not found is a warning;
  a file that is not an ObjectAda project file or is cut short is an
  error. Checked against 19 project files from public repositories, saved
  by Aonix ObjectAda 7.2, ObjectAda 9.1 and PTC ObjectAda64 10 (869
  sources listed), and on four of them, with their sources, against the
  findings of the same files named on the command line: identical.
- A source can hold several compilation units, as ObjectAda allows. Each
  is a node of the graph of `Circular_Package_Dependency`, named by the
  file and the unit (a file of several units was left out of the graph
  before), and `Improperly_Located_Instantiation` looks at the unit of the
  instantiation, not at the file's first.
- Windows. Alire builds the analyzer there as on Linux and macOS, into one
  executable that needs no DLL and runs from any shell, and CI builds and
  tests it on every change. Alire's cache has to be on a short path (see
  the README). `langkit_support` and `libadalang` are built there as
  plain static libraries: the partial link that makes them standalone
  libraries left the executable's function table with overlapping
  entries, and no Ada exception could be unwound through the functions
  they covered. Paths are reported with `/`, as on the other hosts, and
  SARIF gives an absolute one as a `file:///C:/...` URI. The SMT solvers
  are looked for under `%USERPROFILE%\.alire`, and Alire's toolchain
  through its settings in `%LOCALAPPDATA%\alire`.

### Fixed

- A line read from a file written on Windows kept its CR on Linux and
  macOS: in the source line hashed into every fingerprint, in the lines
  `Long_Line`, `Trailing_Whitespace`, `Malformed_Requirement_Trace` and
  `Suppression_Without_Rationale` read, and in a baseline or a
  configuration file, of which no line then matched. Over the 1,036 test
  fixtures with every check, a CR LF copy now reports exactly what the LF
  one does, fingerprints and proof obligations included.

### Known limitations

- `FP-146` (`quality/known_analysis_issues.tsv`): `Uninitialized_Read`
  does not count a call of a nested procedure as a write of the local it
  assigns, so a read after the call is reported
  (`Count : Integer; procedure Set is begin Count := 3; end Set; begin
  Set; Result := Count;`). Found by the self-analysis gate on the
  ObjectAda project reader, which was rewritten not to need it.

## [1.16.1] - 2026-11-17

`--verify` can bound the external solvers by a resource count instead of
the clock (`--solver-steps`). A run then settles the same obligations on
any host with the same solver binaries, which is what a validation kit
re-run on a project's own host needs. Proof obligation ids no longer depend
on where the sources are. A preset that replaces the checks selected before
it on the command line now says so.

What to expect: on the ten corpora, with every preset, the findings and the
status of every obligation are those of 1.16.0 (run of 2026-11-17), so the
figures of the gap ledger and of the benchmark results stand: `--verify`
proves 12,039 of the 15,043 checks GNATprove proves, 80.0%. Every
obligation id is new (`proof/v2`). Without `--solver-steps` the solvers run
exactly as before.

### Added

- `--solver-steps=<n>` gives CVC5 and Z3 a resource limit per query
  instead of the 2,000 ms time limit (Z3 `rlimit`, CVC5 `--rlimit-per`).
  The solvers count resources the same way on every host, so a `--verify`
  run settles the same obligations wherever it runs, given the same solver
  binaries. Under the time limit, a query near the limit could be answered
  on one host and not on a slower one. A step is about one millisecond of
  either solver's CPU time on an Apple M4 Max (7,000 Z3 units, 400 CVC5
  units). `--solver-steps=3000` settles exactly what the time limit settles
  on the five gap-ledger corpora: all 57,647 obligations have the same
  status and method. A safety time stop of 2 ms per step still applies:
  some CVC5 array queries count almost no resources and would otherwise run
  for minutes. On the gap-ledger corpora only SPARKNaCl reaches that stop
  (32 of its 5,576 solver runs), which costs it 253 s of CPU time instead
  of 125 s.
- `--solver-timeout=<ms>` sets the time limit, or the safety stop with
  `--solver-steps`.
- Every JSON and SARIF report states the limit in force
  (`analysisConfiguration.solverLimit`). A `--verify` JSON report counts
  the solver runs and those a time limit stopped (`solverStatistics`): with
  steps and no run stopped by time, the steps decided every answer.
- A preset given on the command line after another preset, or after
  `-checks=`, now warns that it replaced the earlier selection of checks,
  and after `--verify` that it turned verification off. For example,
  `--verify --recommended` runs without verification. `--help` and the
  configuration reference now state the rule: options apply in order, a
  preset replaces the checks before it, `-checks=` after it refines it. A
  preset overriding the configuration file's selection is not warned about.

### Changed

- Proof obligation ids are now `proof/v2/...`, hashed from the source path
  as the reports show it, relative to the current directory. `proof/v1`
  hashed the absolute path, so every id changed with the location of the
  checkout. Each id changes once with this release.

### Fixed

- The seeded mutation campaign named two mutations `record-swapped`; the
  one in `verification_mutation_array_records.adb` is now
  `record-updated-swapped`, and the gate rejects a repeated id.
- A precision-corpus case and the automotive tests read
  `config/adalang_analyzer_config.ads`, which the build generates and git
  does not track. They now read a tracked copy,
  `tests/precision_alire_generated_config.ads`.

## [1.16.0] - 2026-11-15

`--verify` crosses 80% of what GNATprove proves on the gap ledger. It
raises GNATprove's non-aliasing check at calls; it keeps the predicates of
what a loop writes at the loop head and where the ways of a statement
meet, and reads `X in S` of a record or an array as its predicate; it
follows calls that Libadalang resolves to an abstract operator, the refined
contracts of a state abstraction's expression functions and the bounds of
string literals, catenations and components. The documentation describes
the qualification and validation kits Spazio IT supplies.

What to expect: on the five corpora of the gap ledger, `--verify` proves
12,039 of the 15,043 checks GNATprove proves, 80.0% (was 11,789, 78.4%).
251 more are proved and one fewer: 66 termination checks, 61 predicate
checks, 44 non-aliasing checks, 28 preconditions, 16 data dependencies, 15
overflow checks, 10 assertions and 11 others (libkeccak 89, CoAP-SPARK 77,
tokeneer 61, SPARKNaCl 19, Saatana 5). The one lost is the postcondition of
libkeccak's generic `Update_Auth_Data` (`State_Of (Ctx) = Auth_Data`), a
precision cost of the predicates taken at loop heads. On the nine corpora
with a `--verify` lane, 2,699 obligations that were `Unproved` are proved
(AWS 1,242, tokeneer 461, CoAP-SPARK 360, GNATCOLL 291, CubedOS 144,
SPARKNaCl 101, libkeccak 81, Saatana 15, Project Bias 4; most of AWS's and
GNATCOLL's are initialization checks of constants of a record or an array
type), one proved is `Unproved`, 47 are added (46 non-aliasing) and one is
removed. One definite error is new, and true: CubedOS's
`Handle_Add_Request`, whose precondition is `Is_Add_Request (Message)`,
calls `Add_Request_Decode`, whose precondition is `Is_Set_Request
(Message)` (GNATprove: "precondition might fail", with `Message_ID => 3`).
On all ten corpora, every preset, findings are otherwise identical. On the
SPARK testsuite both tools prove 327 of 705 pairs, with no possible
unsoundness and no false positive. CPU time is up on SPARKNaCl (49 s ->
125 s), where the membership tests of its carry chains now reach the
solvers, on libkeccak (200 s -> 250 s) and on CoAP-SPARK (433 s -> 464 s).

A false-safe of the data-dependency check, older than this release, was
found and is recorded as FP-145 (open): a body that reads, before writing
it, a global its `Global` lists as `Output` has its data dependencies
proved; GNATprove reports the read.

### Added

- `--verify` raises the non-aliasing check GNATprove makes at a call in
  SPARK code (SPARK RM 6.4.2): two actuals that name parts of one object,
  the formal of at least one of them written, must not overlap. One
  obligation, of the new kind `non-aliasing`, at the actual of the first
  such formal, for every pair it is the first of. It is proved from the
  names where the parts are apart -- components of different names,
  elements at static indexes that differ, slices with static bounds that do
  not meet -- and is `Unproved` otherwise, never a definite error.
- The documentation has a page on the qualification and validation kits
  Spazio IT supplies for programs that use the analyzer under DO-178C /
  DO-330, ISO 26262 or EN 50128, linked from the introduction, the
  positioning page, the tool-function evidence page and the README.

### Changed

- The Alire manifest declares the crate available on Linux and macOS only,
  the platforms the README names and CI tests; Alire no longer offers to
  build it on Windows, which it is not designed to run on.
- The predicates of what a loop writes are taken to hold at the head of the
  loop: of a parameter of the verified subprogram, or an object its
  declarative part declares, that the loop writes and that has a value
  there, with the predicates of the subtypes of its components, as on
  entry. SPARK checks a predicate at every assignment to an object or to a
  part of one, and GNATprove assumes it there in the same way; until now
  everything known of such an object was given up at the head. A
  predicate with a quantified expression (in itself or in an expression
  function it calls) is not taken there: taking the context predicate of a
  RecordFlux message at every visit of a head cost CoAP-SPARK more than half
  its time again for seven checks.
- So are the predicates of the parameters and of the objects the
  subprogram declares where the ways of a statement meet (after an `if` or
  a `case`): the join keeps no relation between values its ways disagree
  on, and a call in one branch that changed a part of the object left what
  the predicate fixes unknown after the statement.
- `X in S`, where `X` is a record or an array object and `S` its own type
  or a subtype of it that adds a predicate and no constraint, is the
  predicate of `X` (`R in Normal_GF32`, `D in Mul_Product`); it was
  unsupported.
- An operation of a type declared `range L .. H` whose result the solvers
  prove within the part of the base range the language guarantees is
  proved when each operand that is itself an operation is within it too
  as the solvers prove it, not only as the state knows it (tokeneer's
  `MilliSecsT (Hour) * MilliSecsInHr + MilliSecsT (Min) * MilliSecsInMin`,
  `Hour` in 0 .. 23).
- A call that Libadalang resolves to an abstract subprogram that is not a
  dispatching operation -- which no call can denote (RM 6.4(8/2)) -- is
  taken, for termination, for a call of one of the other subprograms of its
  name visible at the call, and returns when every such one does.
  RecordFlux declares `"+" (Index, Index)` abstract so that index
  arithmetic goes through an operator taking a `Length`; every subprogram
  that reached it through `Insert`, `Extract`, `Set_Scalar` and the like
  was not shown to return.
- The data dependencies of a subprogram with a `Refined_Global` that lists
  the constituents of a state abstraction are satisfied by those
  constituents where a callee's `Global` names the abstract state: each
  constituent is listed, with a mode that allows what the call does.
- A call made inside a package to an expression function completed in the
  private part of that package's declaration goes by the function's
  `Refined_Global`, as one completed in the body does (tokeneer's
  `Latch.IsLocked`, `AdminToken.IsGood`).
- A body is entered with what both its `Refined_Global` and its `Global`
  give as inputs: the constituents the first lists, and the abstract states
  the second names, which its precondition, written on the declaration,
  reads by name.
- Outside the package that declares a state abstraction (and its child
  units), a constituent of the state has a value where the state has one:
  code there reads it only through the package's expression functions, and
  writes it only by calling the package's subprograms, whose `Global` names
  the state whole. Inside the package the refined contracts still decide.
- A call of a function with no parameters completed by an expression
  function whose expression is the name of an object stands for that
  object where a record or an array formal needs one (tokeneer's
  `Clock.TheCurrentTime`, `(CurrentTimeVar)`).
- The bounds of a value that is no object are known where the language
  fixes them: a string literal given to a formal of an unconstrained
  `String` subtype, or a catenation whose first operand is a string literal
  that is not null, has the first value of the index subtype for lower
  bound (RM 4.2(11), 4.5.3(6)), and its upper bound where every operand is
  a literal; a component of a record has the bounds of its own constrained
  subtype. The predicate of an unconstrained `String` subtype that speaks
  only of `'First`, `'Last` and `'Length` is decided for a string literal.
- A constant of a record or an array type declared with its value has one
  wherever it is read, as a scalar constant does (CoAP-SPARK's
  `Option_Properties_Table`); not where its object or its type has relaxed
  initialization.
- Where `=` compares two Boolean operands one of which cannot be
  translated, the reason given is that operand's, no longer an integer
  comparison's ("operator outside the scalar subset").

- What a name refers to is asked of Libadalang once per name, for the
  checks that ask it most (`Adalang_Analyzer.Node_Memo`). For a name that
  does not resolve Libadalang raises and handles an exception each time
  it is asked, and unwinding dominates a run when a unit's dependencies
  are missing. The analyzer on its own source, every check, without its
  project: CPU time 101 s -> 87 s on macOS. Findings are identical there
  and on the eleven corpora, every check.

## [1.15.2] - 2026-11-14

`--verify` reads more of what contracts and types say. The precondition of
a generic subprogram holds in its body, as that of any subprogram declared
apart from its body does; the predicate of the subtype of a component of a
parameter holds of that part on entry, as the parameter's own does; a call
of a function renaming is a call of the expression function it renames;
and `2 ** Bits` is a number once `Bits` is bound to one. Two analyzer
faults are fixed: a returned value's range check after an overflow that
always occurs (FP-143) and `Overwritten_Assignment` across a recursive
call (FP-144).

What to expect: on the five corpora of the gap ledger, `--verify` proves
11,789 of the 15,043 checks GNATprove proves, 78.4% (was 11,683, 77.7%).
106 more are proved and none fewer: 93 preconditions, 4 dereference
checks, 3 postconditions, 3 overflow checks and 3 assertions (CoAP-SPARK
101, libkeccak 5). Measured one at a time, the precondition of a generic
subprogram gives 53 of them, the predicates of components 34 and the
renamed expression function with the power 19 (which need both). On the
nine corpora with a `--verify` lane, 470 obligations that were `Unproved`
are proved (CoAP-SPARK 446, libkeccak 22, CubedOS 1, GNATCOLL 1), none
that was proved is `Unproved`, none is added or removed, and no definite
error is new or gone; 4 initialization checks of an `out` parameter of a
generic subprogram are raised at its name in the generic declaration
instead of in the body, with the verdict they had. On all ten corpora,
every preset, findings are identical. On the SPARK testsuite both tools
prove 327 of 704 pairs, with no possible unsoundness and no false
positive; one obligation is gone, the range check of FP-143. Seven more
checks AdaLang proves are ones GNATprove leaves unproved: the precondition
`Fits_Into (Val, Natural (Field_Size (Ctx, Fld)))` of `Set_Scalar` in the
setters of a 16-bit field RecordFlux generates for CoAP-SPARK, which holds
(`Val` is of a type `range 0 .. 2**16 - 1`, the field is 16 bits wide) and
on which GNATprove's provers reach their time and step limit. CPU time is
up by 18% on CoAP-SPARK (367 s -> 433 s), where the predicates of the
message contexts of a session context are now assumed on entry; the other
corpora are within 3%.

### Changed

- The precondition and postcondition of a generic subprogram, written in
  the names of its generic declaration, are carried to the names of its
  body, as those of any subprogram declared apart from its body are, where
  the two conform parameter by parameter. They were assumed of names the
  body never reads (RecordFlux's `Generic_Set_Token`, `Generic_Get_*`).
- On entry to a subprogram of SPARK code, the predicates of the subtypes
  of the components of an `in` or `in out` record parameter, and of their
  components in turn, are taken to hold of those parts, as the
  parameter's own are: SPARK checks a predicate at every assignment to an
  object or to a part of one. Through the full view of a private type and
  an untagged derivation; not into a variant part, an array or what an
  access value designates. RecordFlux's session contexts hold message
  contexts (`Ctx.P.Request_Ctx`) whose type has the predicate
  `Valid_Context (...)`.
- A call of a function renaming (`function Fits_Into (V : U64; Bits :
  Natural) return Boolean renames RFLX_Arithmetic.Fits_Into`) is read as
  a call of the expression function it renames, where the formals of both
  have the same names in the same order.
- A power `B ** N` whose base is known and whose exponent's term is a
  numeral -- a formal of an expression function bound to one, `Bits` in
  `(if Bits < U64'Size then V < 2 ** Bits)` -- is its value, of any size;
  in a modular type only below the modulus.

### Fixed

- FP-143: under `--verify`, the range check of the value a function
  returns was a `Definite_Error` where the expression returned is an
  operation whose overflow check always fails first: `function Bad return
  Integer is (Ident (Integer'Last) + 1)`, whose expression is in
  parentheses, which hid the overflow. No range check is raised behind
  such an overflow, as none is of an initial value (FP-100).
- FP-144: `Overwritten_Assignment` reported "Flag := True; Walk (Depth -
  1); Flag := Saved;" where `Flag` belongs to an enclosing subprogram and
  the recursive `Walk` reads it through a procedure declared there. A
  later statement that can run a body declared in that subprogram which
  reads the object -- a call of a subprogram declared there, one that does
  not resolve or dispatches, an access value taken -- now reads it; a call
  of a subprogram declared outside does not. Whether a body nested in the
  subprogram reads the object, for such an object as for a local one, is
  asked only once a later write is found to overwrite it, with the same
  findings: the question resolves every name of the nested bodies, and
  asked of every assignment it took 30% of the CPU time of the analyzer
  on its own source (147 s -> 104 s on macOS, 15% under 1.15.0's), which
  put the performance smoke test past its limit on the macOS runner.

### Added

- `tests/verification_contract_reach` holds checks the precondition of a
  generic subprogram, the predicate of a component of a parameter (two
  deep, and through a private type's full view), a renamed expression
  function and a power with a formal exponent let `--verify` prove, each
  proved by GNATprove; `tests/verification_mutation_contract_reach` holds
  six that do not hold (a precondition without the parity the body needs,
  a predicate that allows `Low = High`, a component without one, a value
  that needs five bits, a renaming whose formals are named in another
  order, `2 ** 8` in a type of modulus 256), each refused by GNATprove and
  left `Unproved`.
- Three precision cases of `Overwritten_Assignment` for objects of an
  enclosing subprogram (`quality/precision_corpus.tsv`, 625 cases).

## [1.15.1] - 2026-11-14

`--verify` proves more of the checks it raises in and after loops. A loop
changes only what it writes: what is known of an object the loop does not
write holds in the loop and after it, as GNATprove has it; and a bound of
a `for` loop's range that the loop does not write keeps its value on
entry. It also knows the bounds of an array an access value designates are
in its index subtype, translates `T'Min` and `T'Max`, and no longer takes
a call to write what the index or the bounds of a slice actual read. No
obligation is added or removed.

What to expect: on the five corpora of the gap ledger, `--verify` proves
11,683 of the 15,043 checks GNATprove proves, 77.7% (was 11,436, 76.0%).
247 more are proved and none fewer: 106 range checks, 63 overflow checks,
38 preconditions, 15 index checks, 12 loop invariants, 6 assertions, 5
postconditions and 2 initialization checks (CoAP-SPARK 168, libkeccak 51,
Saatana 19, SPARKNaCl 7, Tokeneer 2). Measured one at a time, the frame of
a loop gives 134 of them, the bounds of a `for` loop's range 58, the
bounds of a designated array 46, `T'Min`/`T'Max` 41 and the actuals of
calls 26; some need two at once. On the nine corpora with a `--verify`
lane, 380 obligations that were `Unproved` are proved (CoAP-SPARK 210,
libkeccak 66, GNATCOLL 54, Saatana 19, AWS 11, SPARKNaCl 9, CubedOS 7,
Tokeneer 4), none that was proved is `Unproved`, none is added or removed,
and no definite error is new or gone. On all ten corpora, every preset,
findings are identical. On the SPARK testsuite both tools prove 327 of 704
pairs (was 324), with no possible unsoundness and no false positive. One
more check AdaLang proves is one GNATprove leaves unproved: the
preservation of the loop invariant at `sparknacl-sign.adb:589`, which
holds and on which GNATprove's provers reach their step limit, with
SPARKNaCl's own switches too, as on the one at line 604 of the same loop.
CPU time is up by 10% at most (SPARKNaCl 64 s -> 71 s); the other corpora
are within 3%.

### Changed

- The head of a loop keeps what is known where the loop is entered of a
  local object or a parameter of the subprogram that nothing in the loop
  writes -- by an assignment to it or a part of it, as the actual of an
  `out` or `in out` parameter, or by a write reference -- and so does the
  code after the loop. An object of a type other than a scalar or an
  array of scalars keeps it only where the loop makes no call and writes
  nothing through an access value; nothing is kept where the loop makes a
  dispatching call or a call of an unknown callee, instantiates a
  generic, names a subprogram declared in a body or writes through a
  renaming, nor of a renaming, an aliased parameter, an object that is not
  tracked or one that may share storage with another. Under `--verify`
  only. Until now only constants, `in` parameters and the bounds of arrays
  were known there, and an outer loop's invariant was lost inside an inner
  loop that did not touch its objects.
- A bound of a `for` loop's range built from objects the loop does not
  write is the value it had on entry, which Ada evaluates once: `for I in
  0 .. M - 1`, `M` a variable the loop leaves alone, knows `I < M`.
- The bounds of an array an access value designates (`Buffer'First`,
  `Ctx.Buffer'Length`) belong to its index subtype where the array is not
  null, as those of an array object do.
- `T'Min (L, R)` and `T'Max (L, R)` of an integer or enumeration subtype
  are translated to the solvers: the lesser and the greater operand.
- A call in SPARK code under `--verify` whose `out` or `in out` actual is
  an element or a slice of a name made of selections writes the array that
  name denotes: the objects its index or bounds read keep what is known of
  them (`Offset` and `Ctx` in `Fill (Digest (Digest'First + Offset ..
  Digest'First + Offset + (Ctx.Rate - 1)))`). They were forgotten, both
  in the symbolic state and in the intervals.
- A loop whose invariants are proved, which the second pass summarizes by
  them, starts each iteration from what holds on every iteration (the
  above, taken from the edge into the loop) and the invariants. It started
  from the invariants alone, so that proving a loop's invariants could
  lose what the precondition said of the objects it does not write.

### Added

- `tests/verification_loop_frame` holds checks the frame of a loop, the
  bounds of a loop's range, a designated array's bounds, `T'Min` and the
  actuals of a call let `--verify` prove, each proved by GNATprove;
  `tests/verification_mutation_loop_frame` holds twelve that do not hold
  (an object the loop assigns, passes as an `in out` actual, writes
  through a nested procedure or a renaming, or in a `while` loop; elements
  the loop writes; a bound it writes; a designated array that may be null
  and the second dimension of one; `'Max`; an index variable that is an
  actual of its own; an object a summarized loop writes), each refused by
  GNATprove and left `Unproved`.

## [1.15.0] - 2026-11-12

`--verify` raises and proves more of the runtime checks GNATprove raises:
the range of a returned value, the bounds of the range of a `for` loop or a
quantified expression, a `'Length` the other operand of a comparison
converts, a division by a static value in a contract or a predicate, and
the arithmetic of a loop invariant where another invariant of the loop is
not proved.

It also verifies the generic units of imported projects that SPARK code
instantiates -- SPARKlib's containers, say -- as GNATprove does, and decides
the termination and the data dependencies of a call to a generic formal
subprogram from the subprograms the instantiations give it.

What to expect: on the five corpora of the gap ledger, `--verify` proves
11,436 of the 15,043 checks GNATprove proves, 76.0% (was 11,152, 74.1%).
284 more are proved and none fewer. Of the runtime checks: 65 range checks
on the bounds of a range constraint (SPARKNaCl 46, CoAP-SPARK 7, libkeccak
6, Tokeneer 6), 38 on a returned value (CoAP-SPARK 37, libkeccak 1), 37 on
a `'Length` (libkeccak), 30 division checks (libkeccak 15, CoAP-SPARK 13,
Saatana 2) and 12 overflow checks in loop invariants (libkeccak 11,
SPARKNaCl 1). Of the generic units of imported projects and the calls to
generic formal subprograms: 66 termination checks (SPARKlib 62, CoAP-SPARK
3, libkeccak 1) and, in SPARKlib, 29 data dependencies, 6 preconditions and
1 postcondition. On the nine corpora with a `--verify` lane, 628
range checks are added (397 proved, 218 unproved, 10 unsupported, 3
unreachable), CoAP-SPARK, which instantiates SPARKlib containers, has 2,241
obligations in SPARKlib files (1,155 proved, 500 unproved, 586
unsupported), 108 obligations that were `Unproved` are proved (85
divisions, 14 overflows, 9 termination checks), none that was proved is
`Unproved`, none is removed, and no definite error is new or gone. On all
ten corpora, every preset, findings are identical. On the SPARK testsuite
both tools prove 324 of 704 pairs (was 312 of 692), with no possible
unsoundness and no false positive. The two out-of-range returns of the
seeded-defect programs, which had no check, are definite errors now.
CPU time is up by 4% at most (libkeccak 197 s -> 204 s; CoAP-SPARK and AWS
within 2%); the generic units of imported projects add none that can be
measured.

### Added

- A range check on the value a function returns: the expression of a
  `return` statement, or that of an expression function, against the
  result subtype of a function with an integer result, decided as an
  assignment is. None where the value is a name, a call, a conversion or a
  qualified expression whose own subtype is statically within the result
  subtype: a compiler makes none there.
- A range check on the bounds of `T range L .. H` in a `for` loop or a
  quantified expression, `T` an integer subtype with static bounds: a
  range that is not null has both its bounds in `T`. It is raised at the
  parameter and reported as `K in T range L .. H`, proved when the range is
  always null or when `L >= T'First` and `H <= T'Last` each hold -- from the
  intervals of the bounds, from the subtype of a bound that is a name, a
  call, a conversion or a qualified expression, or by the solvers -- and is
  never a definite error. A loop's range is decided in each state the loop
  is entered with. Until now nothing checked the assumption, which the
  analysis makes, that the parameter is within `T`.
- With `--verify`, the generic units of imported projects that SPARK code
  of the run instantiates, directly or through another of them, are
  verified too, unless they say `SPARK_Mode` is `Off`: their obligations
  are reported at their places in their files, as GNATprove reports the
  checks of an instance, and their instances are analyzed as those of the
  run's own generic units. No finding in those files is reported; the
  other sources of an imported project are still only used to resolve
  names.
- The termination check of a subprogram of a generic package without
  `Always_Terminates` that an instantiation puts in a package with it, as
  GNATprove raises it in the instance; and the termination check, proved,
  of a generic formal procedure with a `null` default that an
  instantiation takes, in a generic package that must terminate.

### Changed

- The range check of `X'Length` takes the type of the other operand where
  Libadalang resolves a comparison or an operation as universal:
  `(Bit_Len + 7) / 8 <= Data'Length` had no check, and has one against
  the type of `Bit_Len` now. Never across `**`, whose right operand is a
  `Natural`.
- A division whose divisor has a static value other than 0 is proved where
  no body the analysis walks has it: in a `Dynamic_Predicate`, a
  `Default_Initial_Condition` or a `Contract_Cases` of a declaration
  (`Bit_Length mod 8`, `First rem Byte'Size`). It was `Unproved` there.
- An overflow check inside a leading loop invariant that the head of the
  loop does not decide -- the head assumes the invariants only when each
  is proved -- is decided in each state the loop is entered with and at the
  start of the next iteration, as the invariant itself is, and proved when
  proved in all of them.
- A call to a generic formal subprogram returns when the subprogram that
  each instantiation of its generic in the run gives it is seen to return,
  following a formal given to a nested generic to the instantiations of
  the enclosing one. It was always `Unproved`. A `null` default returns;
  a `<>` default is taken to be the primitive of the actual type of the
  formal's first parameter that has the formal's name and number of
  parameters, or else the predefined operator: `=` and `/=` of a
  nonlimited type whose equality is that of its scalar and access parts,
  an ordering operator of a scalar type or of an array of discrete
  components -- unless another subprogram of the name, whose first
  parameter may be of that type, is declared around the instantiation or
  in a package a use clause there names, which could be the one taken.
- The data dependencies of a call to a generic formal subprogram take a
  `null` default, which touches nothing, and a `<>` default resolved as
  above, where any default was taken to touch what is not known.

### Known limitations

- `FP-143` (`quality/known_analysis_issues.tsv`): the range check of the
  value a function returns is a `Definite_Error` where the operation
  returned overflows first, and so is never reached
  (`function Bad return Integer is (Ident (Integer'Last) + 1);`). Seen on
  one unit of the SPARK testsuite, on none of the corpora.
- `FP-144`: `Overwritten_Assignment` takes an assignment to an object of an
  enclosing subprogram for overwritten when the call between it and the
  next assignment is recursive and reads the object through a nested
  procedure.

## [1.14.0] - 2026-11-11

A `--verify` release that checks resource leaks: an owning access value
overwritten, given as an `out` actual or going out of scope while it
designates something is checked in SPARK code, as GNATprove checks it; and
range checks that could never fail are no longer raised.

What to expect: on the five corpora of the gap ledger, `--verify` proves
11,152 of the 15,043 checks GNATprove proves (was 10,963). 189 more are
proved and none fewer. 183 are resource leak checks, all in CoAP-SPARK, of
the 211 GNATprove proves there: of the other 28, 8 are in a subprogram
outside the verified subset, 1 (an `out` actual of a generic formal
subprogram) has no obligation, and 19 are `Unproved` -- 8 where a call of a
generic instance declared in the subprogram drops what is known between
the move and the check, 10 in or after loops that write the access value
without an invariant saying it is null, and 1 that needs the postcondition
of a generic formal subprogram. The other 6 -- 3 preconditions, 2
dereference checks and 1 postcondition, all in CoAP-SPARK -- follow from
what allocators of plain data and `Unchecked_Deallocation` now leave
known. 4 range checks GNATprove proves were paired with a range check
raised on a whole record or access value; that check is gone, and they
now have no obligation. On the nine corpora with a `--verify` lane, 216
resource leak checks are added, all in CoAP-SPARK (188 proved, 20
unproved, 8 unsupported), 6 obligations that were `Unproved` are proved,
and none that was proved is `Unproved`; 2,755 range checks are removed,
2,744 of them `Unproved` and 11 "proved" on conversions to access or
tagged types (GNATcoll 4, AWS 7), where no range is checked; no definite
error is new or gone. The other presets lose the same range checks (AWS
1,445, GNATcoll 757, Ada Drivers Library 36). On all ten corpora, every
preset, findings are identical. On the SPARK testsuite 7 resource leak
checks are added (1 proved, 6 unproved) and both tools prove 312 of 692
pairs (was 311 of 688), with no possible unsoundness and no false
positive. CPU time is up by a few percent at most (CoAP-SPARK 349 s ->
364 s).

### Added

- A resource leak check (`resource-leak`), in SPARK code, wherever
  GNATprove raises one: at an assignment to an object with owning parts
  (a named pool-specific access-to-variable type, or a record that has a
  component of one), at an actual of a formal of mode `out`, and at a
  local of such a type wherever its scope ends -- its end, a `goto`, an
  `exit`, a `return` -- reported on its declaration. Each owning part is
  null or moved, decided by the solvers from what is known there; a value
  that moves the target's own parts (`Ctx := Ctx'Update (Last => 0)`,
  `Ctx := (Ctx.Buffer, 0)`) is proved without them. The check is never a
  definite error. `--gnatprove-log` and the gap ledger pair GNATprove's
  "resource or memory leak" with it.

### Changed

- In SPARK code an owning value moved out of an object -- assigned, given
  as an initial value, as a component of an aggregate, or as the prefix of
  `'Update` or a delta aggregate -- leaves the object's owning parts null
  in the state; a local declared without an initial value has its owning
  parts null; so has an `out` parameter on entry; and a call of an
  instance of `Ada.Unchecked_Deallocation` leaves its actual null. The
  first two rest on rules SPARK code obeys and GNATprove checks: a moved
  object is not read before it is assigned again, and an `out` parameter
  is not read before it is written.
- An allocator of a scalar, or an array of scalars, of a subtype with no
  dynamic predicate, type invariant or default initial condition, from an
  access type without a storage pool of its own, runs no user code: what
  is known of the subprogram's objects is no longer dropped there.
- No range check is raised where the target is an access value or a
  record: such a check could never fail, and was always `Unproved`.

## [1.13.5] - 2026-11-10

A `--verify` release that checks discriminants: a component of a variant
part read, written or given as an actual, and the assignment of a record
with discriminants, are checked in SPARK code by the solvers, as GNATprove
checks them.

What to expect: on the five corpora of the gap ledger, `--verify` proves
10,963 of the 15,043 checks GNATprove proves (was 10,745). 218 more are
proved and none fewer. 129 are discriminant checks, all in CoAP-SPARK, of
the 135 GNATprove proves there: of the other 6, 3 are in subprograms
outside the verified subset, 2 are unproved under a precondition
`--verify` does not translate, and 1, at a component of an aggregate, has
no obligation. The other 89 -- 38 preconditions, 9 assertions, 8
dereference checks, 7 loop invariants preserved by an iteration, 6 range
checks, 6 overflow checks, 6 postconditions, 5 predicate checks, 3 loop
invariants on entry and 1 length check; CoAP-SPARK 67, libkeccak 17,
Saatana 5 -- follow from what is now kept: the discriminant of a private
type as one value in both views (RecordFlux's contexts), a discriminant
without a default across writes and calls, and, in SPARK code, what is
known of a subprogram's objects across code that runs implicitly. On the
nine corpora with a `--verify` lane, 135 discriminant checks are added,
all in CoAP-SPARK (130 proved, 2 unproved, 3 unsupported), 105
obligations that were `Unproved` are proved (CoAP-SPARK 79, libkeccak 21,
Saatana 5) and none that was proved is `Unproved`; none is removed, and
no definite error is new or gone. On all ten corpora, every preset,
findings are identical. On the SPARK testsuite 58 discriminant checks are
added and both tools prove 311 of 688 pairs (was 291 of 650), with no
possible unsoundness and no false positive; its replay found a mistake of
the new check, fixed before this release (`FP-142`, below). CPU time is
unchanged.

### Added

- A discriminant check at each component of a variant part read, written
  or given as an actual, in SPARK code: the discriminant of the record is
  one of the choices of the variant, decided from what is known where the
  component is (an `if`, a `case` alternative, `and then`, a precondition,
  a return on the other variant). Only a component of an object declared
  with a static discriminant constraint had a discriminant obligation; no
  other check was raised at all.
- A discriminant check at each assignment of a record with known
  discriminants, in SPARK code: the target is not constrained, or the value
  has its discriminants (an aggregate's, those of a name, of `'Update` or
  of a delta aggregate). It is a definite error only where both the
  target's `'Constrained` and the discriminants of the target and the value
  are known. `FP-142`, found by the SPARK testsuite replay and fixed
  before the release, made it one where only `'Constrained` was known (the
  value of a function; a target that is a global of mode `Output`).

### Changed

- A discriminant of an `out` parameter, and of any object, is read before
  the object is initialized: it always has a value. It made the condition
  unsupported.
- A discriminant without a default keeps what is known of it across every
  write and call: an object of its type is constrained. Not one of a
  generic formal type.
- The discriminant of a private type is one value whether a contract reads
  the partial view's or the body the full view's. They were two unrelated
  symbols: a postcondition such as RecordFlux's `Ctx.Buffer_First =
  Ctx.Buffer_First'Old` did not meet the loop invariants and preconditions
  of the body.
- After the assignment of an aggregate, and after a declaration with a
  discriminant constraint, the object's discriminants are those given.
- `X'Constrained` is `True` of a variable declared with a discriminant
  constraint, and `False` of one declared with a subtype that adds no
  constraint to a type whose discriminants have defaults; it was unknown.
  A call that asks `not X'Constrained` of such a variable is now a definite
  error: the mutation `constrained-declared-constraint`, `Unproved`, is one.
- In SPARK code that gives no access value to, and no address of,
  anything, a subprogram that declares or assigns an object whose type may
  run code implicitly, the type being declared elsewhere, keeps what is
  known of its own objects and parameters, as across a call whose effects
  stay outside them; it dropped everything at each statement. A local of a
  type with an `Unbounded_String` component, `GNAT.Sockets.Option_Type` in
  CoAP-SPARK among them, did that.

## [1.13.4] - 2026-11-09

A `--verify` release that follows access values in the verification
condition: the bounds of the array an access value designates, an access
formal of an inlined expression function, and assignments of access
values, so that the predicate of the contexts RecordFlux generates is
checked at the writes of their parts.

What to expect: on the five corpora of the gap ledger, `--verify` proves
10,745 of the 15,043 checks GNATprove proves (was 10,645). 100 more are
proved and none fewer, all in CoAP-SPARK -- 57 predicate checks
of the contexts RecordFlux generates (`Ctx.Cursors (Fld) := (...)`,
`Ctx.Buffer := null`, `Ctx.Verified_Last := ...`, `Ctx := Ctx'Update
(...)`), 31 range checks, 6 assertions (`Slot_Ptr_1 /= null` after an
allocation), 4 dereference checks, 1 precondition and 1 postcondition. On
the nine corpora with a `--verify` lane, 133 obligations that were
`Unproved` are proved (129 in CoAP-SPARK, 4 slice range checks through an
access value in GNATColl) and none that was proved is `Unproved`; none is
added or removed, and no definite error is new or gone. On all ten
corpora, every preset, findings are identical. On the SPARK testsuite
nothing changes (291 of 650 pairs both tools prove). The `--verify` lane
of CoAP-SPARK takes about 58% more CPU time (220 s to 347 s): checks that
were refused at translation now reach the solvers.

### Changed

- The bounds of the array an access value designates, `Buffer'First`,
  `Buffer'Last` and `Buffer'Length`, are translated: functions of the token
  of the access value, tied as the bounds of an array object are. They were
  unsupported, so was anything that read them.
- An expression function that is inlined takes an access formal for the
  object, or the part of one, its actual names, and for the token of the
  actual's value otherwise. Such a call made the whole condition
  unsupported: the predicate of a RecordFlux context, `Valid_Context (...,
  Context.Buffer, Context.Cursors)`, was never checked.
- An assignment of an access value to an object or to a component keeps
  what the verification condition knows of the rest and gives the target
  the token of the value: 0 for `null`, a token of its own for a value that
  has none, not null for an allocator. It dropped everything known of the
  subprogram's objects (an object) or left the component unknown. A
  dereference of an object just assigned `null`, and a precondition that
  requires it not to be null, are now definite errors: two mutations of
  the campaign that were `Unproved` (`null-assigned`, `dereference-moved`)
  are definite errors.
- A quantified expression of a goal over a subtype of at most 64 values a
  declaration fixes, whose predicate has no term with its parameter free
  -- `Well_Formed (Cursors (F))`, the element at the parameter given to a
  record formal -- is the predicate of each value in turn, as an assumption
  already was. Any quantified expression that has a term keeps it.

## [1.13.3] - 2026-11-08

A `--verify` release that follows, in the verification condition, which
elements of an array with relaxed initialization have a value: an element,
a slice and the whole array of such an object have one where writes, calls
and the conditions that hold say so.

What to expect: on the five corpora of the gap ledger, `--verify` proves
10,645 of the 15,043 checks GNATprove proves (was 10,517). 128 more are
proved and none fewer: 99 in SPARKNaCl, 16 in CoAP-SPARK, 8 in Saatana, 4 in
LibKeccak and 1 in Tokeneer -- 43 assertions (`R (0 .. 5)'Initialized`
after element writes, `Y (0 .. 7)'Initialized` after calls that fill
slices), 32 initialization checks (reads of elements whose precondition,
assertion or loop invariant says they have a value, and of arrays filled
element by element), 21 checks of loop invariants, 17 index checks, 10
overflow checks, 3 range checks and 2 postconditions. On the nine corpora
with a `--verify` lane, 171 obligations that were `Unproved` are proved and
none that was proved is `Unproved`; 18 initialization checks that GNATprove
does not have are gone -- those of an element or a slice of an array with
relaxed initialization passed to an `out` parameter -- none is added, and no
definite error is new or gone. On all ten corpora, every preset, findings
are identical. On the SPARK testsuite the pairs both tools prove go from
275 to 291 of 650.

### Changed

- An array of one dimension with relaxed initialization has, in the
  verification condition, the initialization of its elements beside their
  values. An element given a value of a scalar type has one; so has every
  element of a slice given a value with no part that has none, and of an
  element or a slice passed to an `out` or `in out` parameter that has a
  value in every part on return (one without relaxed initialization, or
  one whose `X'Initialized` is a conjunct of the callee's postcondition).
  `X (I)'Initialized`, `X (L .. H)'Initialized` and `X'Initialized` are
  translated from it, and taken from a precondition, an assertion or a loop
  invariant that says them; the initialization check of a read of an
  element, of a slice or of the whole array the flow state leaves unknown
  is decided from it. Only what gives elements a value is ever said: a
  write of the whole object, or a call that may leave parts without one,
  gives its value a new name of which nothing is known.
- In the verification condition of a check inside the predicate of a
  quantified expression over `L .. H`, the parameter is between `L` and
  `H` as they are where the expression is evaluated; it was within the
  widest range the interval domain gave it, so `K <= I` under `for all K
  in 1 .. I` was not known.
- Where a condition holds -- that of the branch taken, an assertion after
  its check, an assumption, a loop invariant where it is assumed -- the
  verification condition keeps the bounds the interval domain knows of
  scalar objects there, as it already did where the condition does not
  translate: an `'Initialized` that now translates no longer drops them.
- An element or a slice of an object with relaxed initialization passed to
  an `out` parameter is not read: it has no initialization check, as for
  GNATprove.

## [1.13.2] - 2026-11-07

A `--verify` release that follows an object with relaxed initialization as
a whole: it has a value in every part where it is given one that has, and
where a precondition, an assertion or a loop invariant says `X'Initialized`
of it, and nowhere else -- an `in` or `in out` parameter of it no longer
comes with a value it need not have (FP-140). It also fixes a false proof
of 1.13.0 and 1.13.1 after a write of an element of an array that reads
the array (FP-141), and lets the walk of a loop invariant know the proof
pragmas it passes.

What to expect: on the five corpora of the gap ledger, `--verify` proves
10,517 of the 15,043 checks GNATprove proves (was 10,430). 93 more are
proved, 86 of them in SPARKNaCl, 6 in Saatana and 1 in CoAP-SPARK: 26
initialization checks of objects with relaxed initialization, 18 range
checks, 16 assertions, 13 checks of loop invariants, 12 preconditions, 5
postconditions, 2 predicate checks and 1 overflow check. 6 are no longer
proved, initialization checks in `sparknacl-car.adb` of a parameter with
relaxed initialization whose precondition says that each element has a
value, which 1.13.1 proved only by taking the parameter as initialized
whatever it was (FP-140); an element's `X (I)'Initialized` is not decided
yet. It also proves one check that GNATprove leaves unproved, its provers
reaching their step limit: the preservation of `for all K in Index_64 range
I .. 63 => XL (K) = 0` in `sparknacl-sign.adb` (line 604), which holds, the
body writing no element above `I` and setting `XL (I)` to 0. On the nine
corpora with a `--verify` lane, 99 obligations that were `Unproved` are
proved and 8 that were proved are `Unproved` (the 6 above and 2 reads of a
parameter with relaxed initialization in a Saatana test program); 155
initialization checks that GNATprove does not have are gone, none is added,
and no definite error is new or gone. On all ten corpora, every preset,
findings are identical. On the SPARK testsuite the pairs both tools prove
go from 271 to 275 of 650.

### Changed

- The walk that proves a loop invariant over one iteration -- the
  invariants at the head of the loop, an invariant inside the body cut
  where it stands, and what holds where a loop over a range is left -- knows
  the condition of each proof pragma it passes (`Assert`, `Assume`,
  `Assert_And_Cut`, `Check`, and the loop's other invariants), as the rest
  of the analysis does: the pragma is checked where it stands, and
  execution goes on only when it holds. It knew none of them.
- An object with `Relaxed_Initialization` -- by its own aspect, its type's,
  or its subprogram's for a parameter -- is followed as a whole: it has a
  value in every part where it is given, as a whole, a value that has one,
  where a `for` loop gives every element a value of a scalar type, and where
  a condition known to hold says `X'Initialized` of it: a precondition, an
  assertion or an assumption after it, a loop invariant, under `and then`,
  `not` and a false `or else`; a parameter of a scalar type has one on
  entry, its actual being checked at the call, as GNATprove checks it. A
  read of a scalar part of it is proved there, `Unproved` elsewhere, and in
  a verification condition is taken to have a value, its own check being
  decided where it stands, as GNATprove does. `X'Initialized` of a whole
  object is true where it has a value in every part; it was not translated.
  A copy of such an object, or of a part that is not a scalar, into another
  one or as the actual of such a formal reads no value and has no
  obligation, and such an `out` parameter or `Output` has none at the exit:
  GNATprove has none of these. An initialization check left `Unproved` on
  such an object says so.

### Fixed

- FP-140: an `in` or `in out` parameter with relaxed initialization was
  taken as having a value in every part on entry, and an object given such a
  value whole (`A := B`) as having one after: a read of `X (1)` was proved
  where GNATprove says "initialization check might fail", in 1.13.1 and
  every earlier release.
- FP-141: the value written to an element of an array, or to the whole
  array, was translated in the state before the write, where reading an
  element could give it its first symbol, which the state after the write
  then took for the element's value. `L (2) := L (2) + 1` made `L (2)` equal
  to itself plus one, and both `L (2) = 6` and `L (2) = 5` were proved after
  it, in 1.13.0 and 1.13.1; so were a swap written as an aggregate, a write
  to an element of an array component, and `L (I) := L (3) + 1` followed by
  `L (3) = 5`. GNATprove refutes each. An element read so now gets a symbol
  of its own after the write.

## [1.13.1] - 2026-11-05

A `--verify` release that puts arrays of records in the verification
conditions: each scalar component of the elements has contents of its own,
read and written at any index; a write to an element keeps the other
elements and the other parts of the object; two records compare component
by component, through the frame of a callee's postcondition as in a loop
invariant with `X'Loop_Entry`; `X'Update` of a record keeps the components
it does not name; and an index of an enumeration type, of an array or of a
loop, is its position. What is known of the elements where a loop is
entered holds of the contents of `X'Loop_Entry`, and the prefix of an
`X'Loop_Entry` is decided where the loop is entered. An array value is no
longer given the range check of a scalar, which hid proved checks of
slices, and an object declared with a slice or with a concatenation has the
bounds it takes from it.

What to expect: on the five corpora of the gap ledger, `--verify` proves
10,430 of the 15,043 checks GNATprove proves (was 10,196): 86
preconditions, 83 range checks, 27 postconditions, 22 checks of loop
invariants, 8 on entry and 14 preserved by an iteration, 10 length checks,
6 assertions, 2 predicate checks and 2 index checks; 168 in CoAP-SPARK,
most in the RecordFlux code (`Ctx.Cursors (F)`, 42 of them the
preconditions of `Field_First (Ctx, Fld)` and `Field_Size (Ctx, Fld)` in
`Reset_Dependent_Fields`), 31 in SPARKNaCl, 27 in Tokeneer and 12 in
libkeccak. Most of the range checks are checks of a slice that were proved
already, which the gap ledger paired with the range check of the array
value at the same place. Four range checks that were proved now pair with
no obligation, a neighbour on their line taking theirs. It proves none
that GNATprove does not. The checks without an AdaLang obligation go from
1,327 to 1,382: 51 of them are range checks GNATprove makes of the bounds of
a concatenation, of an index constraint written in a declaration or of a
string literal given to a formal, which AdaLang does not make and which only
the range check of the array value stood beside.

On the nine corpora with a `--verify` lane no obligation is added. 1,871 are
removed, all range checks of an array value: 1,853 `Unproved` and 18 proved
by an argument about scalar ranges. 1,264 obligations that were `Unproved`
are proved, 1,108 of them in CoAP-SPARK, 109 in Tokeneer and 45 in AWS; 963
of them are index checks, most of an array indexed by an enumeration, with
an index of that type, which GNATprove does not report. None that was
proved is lost, and no definite error is new or gone. What is `Unproved` or
a definite error goes from 35,988 to 32,871.

On all ten corpora, every preset, findings are identical; the
`--recommended` and `--spark` presets lose the same range checks of array
values. On the SPARK testsuite no obligation is added, 63 range checks of
array values are removed, 15 obligations are proved in 6 units, and the
pairs both tools prove go from 262 to 271 of 650 (651 matched before, one
of them the range check of an array value). CoAP-SPARK's `--verify` lane
takes about 230 s of CPU time (was 154 s); the others about what they took.

### Changed

- The elements of an array of records -- not tagged, with no discriminant
  and no variant part -- have the contents of each scalar component apart,
  functions of the value of the array: `Ctx.Cursors (F).State` at an index
  whose value is not known is the element at `F` of the contents of
  `State`, and the component of an element at a known index is the element
  of those contents there. What is said of the contents of one component is
  said of each component of the elements read.
- Two records of such a type are equal where each component of the one is
  equal to that of the other: `Ctx.Cursors (F) = Ctx.Cursors'Old (F)` is
  four equalities.
- An assignment of a record to an element, at an index known or not, stores
  each component into the contents of the array's new value: the component
  of a name of a record or of an aggregate, the default of a component the
  aggregate gives `<>` where that is a static value, and otherwise a value
  of which nothing is known.
- In SPARK code that takes no `'Access` or `'Address` of anything, an
  assignment to an element renews only what shares storage with it -- the
  element where its index is known, the array otherwise, with what it is a
  part of and every object that renames another -- where the array is a
  part of an object its name settles (`Ctx.Cursors`) or the index is known:
  what is known of the other elements, of the other parts of the object and
  of other objects stands. It relies on what SPARK RM 6.4.2 rules out for
  parameters, as the write to an element of a whole array parameter did.
- `X'Update` of a record that a name locates, each choice a component, keeps
  what was known of the components it does not name and gives each scalar
  component it names the term of its value, every value read before any
  component is given one: `Ctx := Ctx'Update (Verified_Last => L)` keeps
  `Ctx.Cursors`. It dropped the symbolic state.
- What is known before a call of the elements of an array at known indexes
  is known of the contents `X'Old` reads in the callee's postcondition, so
  that a frame such as `(for all G in Field => (if G < F then Ctx.Cursors
  (G) = Ctx.Cursors'Old (G)))` keeps it, for arrays of scalars as of records.
  An element at a known index is linked to the contents of either name of a
  parameter, that of the body and that of the declaration.
- An array whose type is constrained by an enumeration subtype whose bounds
  are literals has the positions of those bounds: its elements are read at
  any index, its index checks are decided against them, and a `for` loop or
  a quantified expression over such a range or subtype has its parameter
  stepped by position.
- An object of an unconstrained array type declared with a slice whose
  bounds a declaration fixes has those bounds, and one declared with a
  concatenation whose left operand is a string literal that is not empty,
  a component or a `'Image` starts where that operand does (RM 4.5.3):
  `LocalUser (1 .. FullString'Last) := FullString` has the length it needs
  where `FullString : String := "Issuer: " & ...`.
- What is known where a loop is entered of the elements of an array at
  known indexes -- of their components, for an array of records -- is said
  of the contents of `X'Loop_Entry`, which the loop head keeps: the
  precondition `Valid_Next (Ctx, Fld)` of RecordFlux's
  `Reset_Dependent_Fields` holds at the head of its loop, with the
  invariant `Ctx.Cursors (F) = Ctx.Cursors'Loop_Entry (F)`, and after it.
- The prefix of an `X'Loop_Entry` is decided where its loop is entered, in
  what each way into the head brings with the first iteration begun; it was
  decided in the state of the head, which holds on every iteration. The
  three checks of `verification_fp112_earlier_prefix` in such prefixes that
  fail whenever their loop is entered are now definite errors.
- An element at a known index is linked to the contents of its array
  wherever it is read: in the body of an inlined expression function or of
  a quantified expression, which kept nothing of what they added, and
  through a formal of an inlined function bound to the element.
- An object of an enumeration subtype declared with a range of two literals
  is within their positions.
- Tests: the fixtures `verification_array_records`,
  `verification_mutation_array_records`, `verification_array_values`,
  `verification_mutation_array_values`, `verification_loop_entry_records`
  and `verification_mutation_loop_entry_records` (26 seeded defects in
  `quality/verification_mutations.tsv`). The seeded defect
  `function-term-other-formal`, a write to one formal taken to change
  another, is now in code outside SPARK, where two formals may be one
  object: in SPARK GNATprove rejects the call that makes them one (SPARK RM
  6.4.2), and proves the precondition.

### Fixed

- An array given to an array subtype -- the operand of a conversion, the
  initial value of an object, an assigned value -- was given a range check
  as a scalar is, besides the checks of its length and of the bounds of a
  slice, and nothing could decide it: `Bytes_16 (N (0 .. 15))` had an
  `Unproved` range check at `N (0 .. 15)` beside the proved check of the
  slice, which it hid in the gap ledger. 780 such obligations on the five
  corpora, 12 of them proved by an argument about scalar ranges that says
  nothing of an array, none on a check GNATprove refutes. They are no
  longer raised.
- The analyzer did not compile with GNAT 15.1 (`expected type access to
  subtype of type derived from "Toperands"` in `adalang_analyzer-vc_prover.adb`):
  that compiler rejects a conditional expression whose branches are
  aggregates of an anonymous array type. The operands of an operator call
  are now chosen one element at a time; every GNAT 15 builds it, and the
  results are unchanged.

## [1.13.0] - 2026-11-03

A `--verify` release that puts the elements of arrays in the verification
conditions: an element read at any index is the element there of the
contents of the array's value, a write stores into them, and loops keep
what holds of arrays, translate `X'Loop_Entry`, and leave a `for` loop with
what holds at the end of its last iteration. It fixes two false-safe
results of 1.12.3 (FP-138, FP-139).

What to expect: on the five corpora of the gap ledger, `--verify` proves
10,196 of the 15,043 checks GNATprove proves (was 10,059): 60 checks of loop
invariants, 43 on entry and 17 preserved by an iteration, 36 predicate
checks, 15 range checks, 13 assertions, 7 preconditions, 3 postconditions,
3 index checks and 1 overflow check, 100 of them in SPARKNaCl. One loop
invariant in SPARKNaCl that 1.12.3 proved preserved is not proved any more:
that proof was FP-139's. It proves none that GNATprove does not, and the
checks without an AdaLang obligation stay at 1,327.

On the nine corpora with a `--verify` lane no obligation is added and none
is removed. 157 obligations that were `Unproved` are proved, 113 of them in
SPARKNaCl, the one above is no longer proved, and no definite error is new
or gone. What is `Unproved` or a definite error goes from 36,144 to 35,988.
The pairs both tools prove on the five corpora go from 3,270 to 3,398 of
5,199, and neither of the two zero columns moves.

On all ten corpora, every preset, findings are identical. On the SPARK
testsuite no obligation is added or gone, 36 are proved in 15 units, and
the pairs both tools prove go from 233 to 262 of 651. The `--verify` lanes
take more CPU time where arrays are: SPARKNaCl's about 44 s (was 26 s),
CoAP-SPARK's about 168 s (was 154 s); the others about what they took.

### Changed

- A scalar element of a one-dimensional array with an integer index, read
  at an index whose value is not known, is the element at that index of the
  contents of the array's value, an SMT array that is a function of the
  value and of the array's first bound: what a precondition, an assertion,
  a postcondition or a predicate says of the contents is known of it, and
  in SPARK code it is within the subtype of the components. Every write
  that may change an element renews the value, as it renews the symbols of
  the elements; a write is not yet a store into the contents. An element at
  a known index is the element of the contents at that index.
- An assignment to a scalar element of such an array, at an index known or
  not, stores the value into the contents: those of the array's new value
  are those of before with the element written, a value of which nothing is
  known where it has no term. An assignment to the whole array, or the
  initial value of its declaration, gives the contents an aggregate says
  (with `others`, of positions, or of named choices covering the bounds),
  those of a copy with the same first bound, or `'Update`'s. CVC5 is given
  `--arrays-exp` for a query with a constant array, which an aggregate with
  `others` of a literal makes; no other query.
- A quantified expression ranges over `X'Range` of a one-dimensional array
  with an integer index and over a subtype whose bounds a declaration fixes,
  as over `L .. H`. One over a few values that reads an element of an array
  at its parameter is assumed whole instead of value by value: an element
  at a known index is linked to the contents, and a link is made only for
  an element something else is known of, which keeps queries with stores
  small.
- The predicate of an array subtype names its elements as the current
  instance indexed (`Normal_GF64 (I)`), which Libadalang takes for a type
  conversion: it is the element of the object the predicate is taken of.
- A quantified expression also ranges over `T range L .. H` whose bounds no
  declaration fixes (`Index_16 range 0 .. I - 1`), T being an integer
  subtype without a predicate.
- What is known of the value of an array object that holds the one it was
  declared with -- a constant, and in SPARK code a formal parameter or a
  generic formal object of mode `in` -- its contents included, holds at the
  head of a loop as what is known of a scalar one does. The proof that a
  loop invariant is preserved, and the proof of one inside the body where
  it stands, start from those facts and from the bounds of arrays: they
  started from nothing.
- `X'Loop_Entry` is the value X has where its loop is entered: a symbol of
  its own, given on each way into the loop, that no write renews and the
  loop head keeps, and of which what is known there of X's value is known.
  An element of it is read in its contents at any index. A loop invariant
  with `X'Loop_Entry` inside the body is proved where it stands.
- Where a `for` loop over a range that is not empty wherever the loop is
  entered (its bounds fixed, the range shown not empty) is left by its
  head, and every invariant leading its body is proved, what holds is what
  holds at the end of its last iteration: one iteration from the head with
  the parameter at the last value, with each invariant proved where it
  stands that only pragmas follow. A postcondition, an assertion or a check
  after such a loop is proved from it; a `while` loop had this from its
  invariants already. An `exit` statement leaves the loop by its own way.
- One iteration walked for those proofs renews, on a write to an element
  of an array, only that array where the analysis of the subprogram does:
  it renewed every array.

### Fixed

- FP-138: the predicate of the array subtype of a formal was taken of the
  actual after the call element by element at the same indexes, although an
  actual of other bounds slides to those of the formal: `X : Arr (1 .. 4);
  Make (X); S := X (1)` was proved from a predicate on the elements 1 .. 3 of
  `subtype A0 is Arr (0 .. 3)`, `X (1)` being the formal's element 0. A
  predicate of a definite array subtype is now taken only of a whole object
  whose declaration gives it the bounds of the subtype.
- FP-139: the preservation of a loop invariant of a `for` loop was checked
  with the loop parameter at the value it had, where the step to the next
  one could not be told: over `T range L .. H`, whose bounds were not read
  (Libadalang gives a discrete subtype indication a kind of its own), and
  over a range with a bound the loop may change. `X = I or else I = 0` was
  proved preserved by `X := I`. The parameter now has a value of its own
  there, related to the one before where the range is known, and the
  bounds of `T range L .. H` are read.

## [1.12.3] - 2026-11-02

A `--verify` release that raises the preconditions of two kinds of call
nothing checked before, takes an element of an array read at any index to
be within the subtype of its components, and proves loop invariants that do
not lead their loop.

What to expect: on the five corpora of the gap ledger, `--verify` proves
10,059 of the 15,043 checks GNATprove proves (was 10,019): 13 preconditions
at RecordFlux operators in CoAP-SPARK, 1 range check, and 26 checks of loop
invariants inside a loop body, 15 on entry and 11 preserved by an iteration.
It proves none that GNATprove does not, and the checks without an AdaLang
obligation go from 1,371 to 1,327.

On the nine corpora with a `--verify` lane, 44 obligations are added, all in
CoAP-SPARK and all preconditions: 35 at operators, 13 proved and 22
`Unproved`, and 9 at calls of a renaming, `Unproved`. 138 obligations that
were `Unproved` are proved, 78 of them in SPARKNaCl; none is removed, none
that was proved is lost, and no definite error is new or gone. What is
`Unproved` or a definite error goes from 36,251 to 36,144. The pairs matched
against GNATprove on the five corpora go from 5,181 to 5,199, and neither of
the two zero columns moves.

On all ten corpora, every preset, findings are identical. On the SPARK
testsuite no obligation is added or gone, 13 loop invariant checks are
proved (6 on entry, 7 preserved), and the pairs both tools prove go from 220
to 233 of 651. The `--verify` lanes take about the CPU time they took.

### Changed

- An operator that Libadalang takes for the abstract function that hides a
  predefined one, as RecordFlux does for `Index`, calls the function of its
  symbol that takes the operands, and `--verify` checks its precondition at
  the operator, the operands standing for the formals by position. The
  checks of the predefined operation stay as well: GNAT resolves such an
  operation again in each instance of a generic unit, where the predefined
  operator of the actual may be the one called -- it is for the operand of a
  type conversion whose two operands are of one generic formal type, which
  then has no precondition. A precondition refuted there is `Unproved`, never
  a definite error. A bound of a range takes the type of the other bound in
  telling which function an operator calls.
- A call of a renaming asks what the subprogram it renames asks, past
  renamings, the renaming's actuals standing for that subprogram's formals by
  position.
- In SPARK code an element of an array read at an index that is not known
  is within the subtype of the array's components, as one read at a known
  index was.
- A loop invariant that does not lead its loop is proved where the state it
  stands in, which every iteration reaches, proves it: it then holds on
  entry and after every iteration. Otherwise, when it is a statement of the
  loop body itself and reads no `'Loop_Entry` nor `'Old`, the loop is cut
  where it stands: its initialization is proved from each state the loop is
  entered with through the body up to it, and its preservation from it
  through the rest of the body, the loop head and the body up to it again.
  A loop inside the body ends the walk and leaves the invariant unproved.
  Treating `Loop_Optimize`, `Warnings` and `Annotate` before an invariant as
  leading was measured and dropped: it lost 3 proofs.

## [1.12.2] - 2026-11-01

A `--verify` release that corrects a false-safe, `FP-137`: **re-check the
`Proved_Safe` verdicts it names.** It also checks a precondition nothing checked
before, that of the subprogram an instance gives a generic formal subprogram;
reaches the generic units declared inside generic units with the actuals of
their instances; and gives a call one precondition obligation where it had two.
The tag `v1.12.2` first stood on `96c17ca`, which carries `FP-137`, and was moved
here on 2026-11-02.

What to expect: on the five corpora of the gap ledger, `--verify` proves 10,019
of the 15,043 checks GNATprove proves (was 9,933): 93 more preconditions in
libkeccak, and 7 fewer that were never its own. Those 7 and 5 unproved ones are
checks AdaLang has no obligation for, which the ledger had paired with the second
obligation of another call on the line. It proves none that GNATprove does not,
and the checks without an AdaLang obligation go from 1,478 to 1,371.

Expect fewer obligations and fewer issues. A call has one precondition
obligation, so 4,499 are gone on the nine corpora with a `--verify` lane, 120,374
to 115,994 with those added; each had its call beside it. 119 are added at the
calls of a generic formal subprogram that some instance gives a precondition, 107
in libkeccak and 12 in CoAP-SPARK, 93 proved and 26 `Unproved`, and 5 of libkeccak
that were `Unproved` are proved as well, 3 range checks and 2 overflow checks.
What is `Unproved` or a definite error goes from 37,826 to 36,251. With one
obligation for a call, a tool that matches by place finds more to compare: the
pairs matched against GNATprove on the five corpora go from 3,625 to 5,181, and
neither of the two zero columns moves.

On all ten corpora, every preset, findings are identical, no obligation that
stays changes its verdict, and no definite error is new or gone. On the SPARK
testsuite 6 obligations are added, all `Unproved`, 64 are gone, no verdict
changes, and the pairs go from 595 to 651. The `--verify` lane of libkeccak takes
about 200 s of user CPU (was 171 s), spent on the generic units inside generic
units; the other lanes take what they took.

### Changed

- `--verify` raises the precondition of a call of a generic formal subprogram,
  when some instance in the run gives the formal a subprogram with an aspect
  `Pre`. Nothing checked such a precondition until now. Each instance decides
  it with the precondition of its own actual, whose formals go by position, and
  the obligation is proved when every instance proves it; an actual without a
  precondition asks nothing. An actual with `Pre'Class` or `pragma
  Precondition`, an instance of a generic subprogram and a formal left to its
  default leave the obligation unproved. Instances that differ only in the
  subprograms they give are analyzed apart.
- The instance passes reach a generic unit declared inside a generic unit. Its
  own passes took the unit around it for one of the units it declares, and
  dropped every obligation of its body with that one's, so none of them was
  ever analyzed with the actuals of an instance, whatever its kind.
- A call with actuals has one precondition obligation, at the call, with the
  actuals in its operation. It had a second at its name, given the same verdict
  but for `FP-137`, so that SonarQube showed most precondition issues twice and
  a comparison by place left the line out. A call with no actual in parentheses
  has its obligation at its name, as it had.
- The CI limit of the performance smoke test goes from 150 s to 180 s. macOS
  runners took 110 to 158 s across the 1.12 releases with the same 94 s
  locally, which left no margin for runner noise.
- The GNATprove differential also compares division, index and range checks in
  the units of its "parts kept" block, which it passed over.

### Fixed

- `FP-137`: the checks of a postcondition were looked at a second time in the
  state of the exit with no symbols, while `X'Old` was being read as it was on
  entry. An object with no symbol was then the object `X'Old` stands for, so a
  `'Old` in a left operand of `and then` brought in what was true on entry: with
  `Pre => X > 0`, `X := X - 1` and `Post => X'Old > 0 and then 10 / X = 1`, the
  division was proved safe and `X` may be 0. GNATprove refuses it. The same held
  of an index check and of a range check. A precondition was left `Proved_Safe`
  at the name of the call and `Unproved` at the call. Present in 1.12.2 and, by
  the history of the code, since 1.10.0, when `'Old` began to be translated;
  releases were not built to confirm it. It concerns a postcondition with `'Old`
  to the left of a check on an object the body writes: re-check a `Proved_Safe`
  division, index or range check there. On the ten corpora no obligation of the
  ledger or of any other report rested on it, but for 19 preconditions at the
  name of a call in CoAP-SPARK, whose calls were `Unproved` and stay so.

## [1.12.1] - 2026-10-31

A `--verify` release that keeps more of what is known across a statement, reads
more of what a call says, and proves 204 more of the checks GNATprove proves. It
corrects two false-safes, `FP-135` and `FP-136`: **re-check the `Proved_Safe`
verdicts they name.** No obligation is added or removed on the ten benchmark
corpora and no finding changes.

What to expect: on the five corpora of the gap ledger, `--verify` proves 9,933
of the 15,043 checks GNATprove proves (was 9,729), 172 of the 204 in CoAP-SPARK,
17 in libkeccak and 15 in SPARKNaCl: 189 preconditions, 7 overflow checks, 6
range checks, a postcondition and a dereference check. It proves none that
GNATprove does not, and the checks without an AdaLang obligation stay at 1,478.
On all ten corpora, every preset, findings are identical, no proof is lost, and
no definite error is new or gone; 8 obligations of AWS are proved as well. A run
takes what it took, within 3% of CPU time.

### Changed

- `--verify` keeps more of what is known across a statement, and reads more of
  what a call says. Most of what it adds are preconditions that RecordFlux
  generates:
  - in SPARK code that takes no `'Access` or `'Address` of anything, a write
    through an access value, or a call given what one designates, reaches no
    named part of any object: `Ctx.Buffer.all (1 .. N) := Data` leaves what is
    known of `Ctx.Cursors (F).State`;
  - an alternative of a `case` expression is checked with what selects among
    its choices, as a branch of an `if` expression is under its condition;
  - the precondition of an operator a declaration defines is read with the
    operands for its formals, which were left free, so that it could not be
    proved;
  - a record given the value of a record a name locates says what that record
    says, in `Tmp : Context := Ctx.P.Request` and back;
  - an array formal of a constrained subtype that is also the subtype of its
    actual reads the actual, as a record formal does;
  - a slice given as an actual has the bounds it is written with. A precondition
    that a slice breaks is now a definite error where it was unproved.
- The GNATprove benchmarks share one matcher, `benchmarks/compare.awk`, in
  place of seven near-identical copies.

### Removed

- The undocumented `ADALANG_VERIFY_SYMBOLIC_DIAGNOSTICS` measurement switch.
- `quality/external_corpus_findings.md`, `quality/check_catalogue_audit.md`,
  `quality/precision_corpus_notes.md`, `quality/recommended_preset_notes.md`
  and the precision regression index of `quality/README.md`, which recorded
  past campaigns only. `quality/known_analysis_issues.tsv` keeps each confirmed
  mistake, this file each release, and the Git history those documents.

### Fixed

- `FP-135`: a formal of a constrained array subtype was read as its actual,
  element by element, although the actual slides to the bounds of the formal.
  With `function First_Of (X : From_One) return Integer is (X (1))` and `A` of
  bounds `0 .. 2`, `if A (1) = 20 then pragma Assert (First_Of (A) = 20)` was
  proved safe and fails at run time, `X (1)` being `A (0)`. GNATprove refuses it.
  The same held of a fact taken from the function, of a callee's precondition and
  of its postcondition. An array formal now stands for its actual only where its
  subtype is unconstrained or is the actual's. Present in 1.12.0 and, by the
  history of the code, since 1.8.6 for expression functions; releases were not
  built to confirm it. It concerns code that passes an array to a formal of
  another constrained subtype with other bounds: re-check a `Proved_Safe`
  obligation that reads such an element across the call. No check of the ledger
  corpora rested on it.

- `FP-136`: a function given an access value was taken for a function of its
  arguments, although it reads what the value designates, and a write through
  the access value leaves the value as it is: `if Head (P) = 0 then P (1) := V;
  pragma Assert (Head (P) = 0)` was proved safe. GNATprove refuses it. Present in
  1.12.0 and, by the history of the code, since 1.11.0, when an access value
  began to outlast a write to elements. No check of the ledger corpora rested on
  it.

- Saatana's GNATprove agreement report was headed "CubedOS".
- Figures in `README.md`, `benchmarks/README.md` and `quality/README.md` that
  had fallen behind the data, and references to files that no longer exist.

## [1.12.0] - 2026-10-30

A `--verify` release that follows initialization through contracts and through
the parts of an object, as GNATprove does, and proves 405 more of the checks
GNATprove proves. It corrects two false-safes, `FP-133` and `FP-134`:
**re-check the `Proved_Safe` verdicts they name.** It also adds an assumption
to a verdict, which "Added" describes. No kind of obligation is added, but a
report has more `initialization-check` obligations, raised at calls.

What to expect: on the five corpora of the gap ledger, `--verify` proves
9,729 of the 15,043 checks GNATprove proves (was 9,229). Of those 500, 95 are a
correction of the ledger's pairing, which gives 9,324 on the results of 1.11.2,
and 405 are the analyzer's: initialization checks for the most part, and with
them 12 preconditions, 12 postconditions, 9 range checks, 8 assertions, 3
predicate checks and 1 overflow check. It proves none that GNATprove does not,
and the checks without an AdaLang obligation are 1,478 (was 1,588).

Four proofs of 1.11.2 are lost, two of them on a ledger row: the initialization
of an object after an `out` parameter with `Relaxed_Initialization`, in
`coap_spark-client_session.adb`, `coap_spark-server_session.adb` and Saatana's
`test_phelix_api.adb`. They rested on `FP-133`; GNATprove reads a `Post` that
says `'Initialized`, which AdaLang does not, and raises no check where such an
object is only passed on.

On the ten corpora 2,208 initialization checks are raised at calls (2,035
`Proved_Safe`, 173 `Unproved`) and 182 are gone, at `X'Constrained` and at the
name of an object whose component is an `out` actual. 1,774 obligations move
from `Unproved` to `Proved_Safe`: 1,658 initialization checks, 36 range checks,
27 overflow checks, 23 preconditions, 12 postconditions, 8 assertions, 7 index
checks and 3 predicate checks. No definite error is new or gone, and every
preset of every corpus reports the findings of 1.11.2. The matched pairs are
3,625 as before, 2,024 of them both safe (was 2,009), with no possible
unsoundness and no false positive anywhere. On the SPARK testsuite 19
initialization checks are raised, 15 of them proved, 51 obligations are proved
that were not, and 4 proofs are lost, all in units on `Relaxed_Initialization`;
both safe is 200 of 595 (was 201), with no possible unsoundness and no false
positive in the 124 units. The `--verify` lane takes more CPU: user and system
time are up 3 to 13% on nine of the ten corpora (most on Tokeneer and GNATcoll).

### Added

- `--verify` follows initialization through contracts. In SPARK code a
  subprogram is entered with the objects it takes from outside initialized:
  the globals its contract lists with a mode other than `Output`, or, with
  no `Global` aspect, what its body is followed to the end and found only to
  read. What it assumes is checked where it is called: one
  `initialization-check` per object at each call, including a function called
  with no actuals and an operator a declaration defines, reported with the
  operation "`P` reads `G`". GNATprove does the same. **This changes what a
  verdict assumes:** a read of an outside object rests on those checks, and
  none is raised for a call made while a package is elaborated, nor are the
  objects a main subprogram reads checked against elaboration. See "What comes
  from outside" in the supported verification subset.
- A call of SPARK code, a formal subprogram or an instance included, leaves a
  global its contract lists as `Output` initialized, state abstractions
  included, and an object that was initialized still initialized.
- The components of a record are followed one by one in SPARK code: an `out`
  parameter or an `Output` global given a value part by part is proved, and a
  read of a component that has one. A `for` loop over the whole of an array
  that assigns `A (I)` on every path through its body gives the array a value.

### Fixed

- `FP-133`: an `out` parameter of a call of SPARK code was taken as
  initialized on return whatever it was. An object that code can leave with
  parts that have no value could then be read after the call and the read
  proved: an actual of a type with `Relaxed_Initialization` on it or on a
  component, or a formal the subprogram's own aspect names. GNATprove refuses
  the read or the call. This concerns every release from 1.8.5 to 1.11.2 and
  code that uses `Relaxed_Initialization`: re-check a `Proved_Safe`
  initialization check on such an object. Those objects are now left out of the
  rule, of the rules added here and of the following of parts.

- `FP-134`: an object declared with another name in one declaration, as in
  `First, Second : Integer`, kept what was known of it across a call that writes
  it, so a check after the call was decided on the value from before:
  `Second := 1; Store_Second (5); R := 10 / (Second - 5);` was proved safe, a
  division by zero at run time. GNATprove refuses it. This concerns every release
  up to 1.11.2 and any code that declares two objects in one declaration and has
  a subprogram write one of them: re-check a `Proved_Safe` obligation that reads
  such an object after a call.

- A subprogram reached as a primitive or through an instance had its own
  parameters counted among the objects it touches outside it, so a generic
  formal given such a subprogram was taken to reach outside, and whether it was
  depended on which call was looked at first. Only proofs were lost: a
  `Depends` of RecordFlux's `Update` was proved by chance in 1.11.2.

### Changed

- `X'Constrained` no longer counts as a read of `X`, in any mode. So an `out`
  parameter named in `Pre => not X'Constrained` has no initialization
  obligation there.
- The gap ledger pairs an `initialization of` check at the name of a global in
  an aspect with the obligation at that place first. It used to give that
  obligation to the object's declaration and report the aspect as having none:
  95 checks of the 1.11.2 results were proved and counted otherwise.

## [1.11.2] - 2026-10-29

A `--verify` release that raises the index checks GNATprove has at the
bounds of a slice that is the target of an assignment, proves the check of
a slice whose bounds are within the array whenever it is not null, and
proves 170 more of the checks GNATprove proves. It corrects a false
positive of `Dead_Store` and `Overwritten_Assignment` (`FP-132`). No kind
of obligation is added, but a report has more `index-check` obligations.

What to expect: on the five corpora of the gap ledger, `--verify` proves
9,229 of the 15,043 checks GNATprove proves (was 9,059): 118 index checks
at the bounds of a target slice and 52 range checks of slices. It proves
none that GNATprove does not, no proof of 1.11.1 is lost, and the checks
without an AdaLang obligation are 1,588 (was 1,782). On the ten corpora
437 index checks are raised at the bounds of target slices (186
`Proved_Safe`, 233 `Unproved`, 18 `Unsupported`), and 176 range checks of
slices move from `Unproved` to `Proved_Safe`, none the other way; no other
obligation is added or gone, and no definite error is new or gone. Every
preset of every corpus reports the findings of 1.11.1. The matched pairs
are 3,625 (was 3,623), 2,009 of them both safe (was 2,003), with no
possible unsoundness and no false positive anywhere; one pair of
project_bias is no longer one to one, AdaLang having three index checks on
its line to GNATprove's one. On the SPARK testsuite 10 index checks are
raised, 6 of them proved, and 3 range checks of slices are proved, 2 of
them pairs GNATprove proves (both safe 201, was 199). On the `--verify`
fixtures of the test suite no proof is lost. The `--verify` lanes take
what they took.

### Added

- `--verify` raises an index check at each bound of a slice that is the
  target of an assignment, `A (L .. H) := ...`, as GNATprove does,
  besides the range check of the slice at `A` it raised already; at the
  range, for a target slice given by a subtype name or a `'Range`. A bound
  is proved when it is within the bounds of `A`, when the slice is known to
  be null or when the solvers show it within them whenever the slice is not
  null; it is never a definite error. A slice that is read, or given to a
  formal, has the check at `A` alone, as in GNATprove. Who it concerns: a
  report has more `index-check` obligations, about two for each slice
  assignment.

### Changed

- The range check of a slice is proved, too, when the solvers show its two
  bounds within the array's whenever the slice is not null: `Tmp (0 .. B - 1)`
  with `B` of zero is a null slice, which Ada does not check. It needed both
  bounds within the array whatever the slice.

### Fixed

- `Dead_Store` and `Overwritten_Assignment` no longer report a store to a
  variable that a body declared in a block statement reads when it is
  called later in the block (`FP-132`): `Seen := True; return Twice;`, with
  `Seen` and `Twice` declared in the same `declare` block. A read by a body
  in the declarative part of the subprogram was already seen (`FP-071`); a
  body of a block that has ended before the store still does not count.
  Found by the self-analysis gate on the new slice code; no benchmark
  corpus showed it.

## [1.11.1] - 2026-10-27

A `--verify` release that reads more of the scalar VC language -- operators
a declaration defines, `T'Pos`, `F'Result`, `'Constrained` of a component,
masks of low bits, powers and shifts -- and proves 109 more of the checks
GNATprove proves. It corrects a false-safe of `--verify` (`FP-131`) that
every release from 1.8.6 carries. No kind of obligation is added: a report
has the members it had.

What to expect: on the five corpora of the gap ledger, `--verify` proves
9,059 of the 15,043 checks GNATprove proves (was 8,950): 34 range checks,
26 preconditions, 24 postconditions, 14 overflow checks, 7 length checks,
3 assertions and 1 index check. It proves none that GNATprove does not, no
proof of 1.11.0 is lost, and the checks without an AdaLang obligation are
1,782, as they were. On the ten corpora 191 obligations move from
`Unproved` to `Proved_Safe` -- 63 range checks, 52 preconditions, 37
overflow checks, 27 postconditions, 7 length checks, 4 assertions and 1
index check, 128 of them in CoAP-SPARK -- and none the other way; no
obligation is added or gone, and no definite error is new or gone. Every
preset of every corpus reports the findings of 1.11.0. The matched pairs
are 3,623, as they were, 2,003 of them both safe (was 1,960), with no
possible unsoundness and no false positive anywhere; on the SPARK
testsuite 7 obligations that read `F'Result` are proved, 3 of them pairs
GNATprove proves (both safe 199, was 196). On the `--verify` fixtures of
the test suite no proof is lost; the claims of the `FP-116` fixture that
do not hold, written with operators whose functions do not compute what
their symbols say, are now definite errors, and those that hold are
proved. The `--verify` lane of CoAP-SPARK takes 157 s of user CPU (was
150 s); the other lanes take what they took.

### Changed

- `--verify` reads more of the scalar VC language, where an obligation was
  `Unproved` because part of it had no term:
  - An operator a declaration defines is a call of that function, read
    through its expression where it is an expression function, its operands
    being the arguments. Where Libadalang takes the operator for an abstract
    function that hides a predefined one -- as RecordFlux's `"-"` of
    `Index` -- the function called is the one in scope that takes the types
    of the operands, settled where two do by the type of the other operand
    of the enclosing operation; with none or several, the operator stays
    without a value.
  - `T'Pos (X)` and `T'Val (N)`.
  - `F'Result` in the postcondition of a function with a scalar result: the
    value each return gives, or the expression of an expression function.
    No postcondition that names `F'Result` was proved before.
  - `X'Constrained` of a component of a variable, `False` where the
    declaration of the component gives the name of a type with a default
    for every discriminant (not tagged, not limited), through subtypes that
    add no constraint, and the component is neither aliased nor reached
    through an access value; and what a call says of a formal's
    `'Constrained` is read before the formal is taken for its actual, so
    that `Set_Ver (Ctx.P.Response_Ctx, ...)` meets RecordFlux's
    `not Ctx'Constrained`.
  - `X and M` of a modular type, `M` a mask of low bits, is `X mod (M + 1)`;
    a power of known operands is its value; `Interfaces.Shift_Right` and
    `Interfaces.Shift_Left` by a known amount.

### Fixed

- `FP-131`: a formal object of mode `in` is a constant (RM 12.4(9)), but
  its declaration has no reserved word `constant`, and `--verify` took it
  for a variable: of one of a type with defaulted discriminants,
  `not X'Constrained` was proved, where `X'Constrained` is `True` and the
  assertion fails at run time (GNAT warns so). Every release from 1.8.6 to
  1.11.0. Who it concerns: a generic unit with a formal object of a
  discriminated type whose contract or assertion reads its `'Constrained`.

## [1.11.0] - 2026-10-26

A `--verify` release that raises a new kind of obligation, the dereference
check of SPARK, and proves 316 more of the checks GNATprove proves. The
JSON and SARIF reports name the new kind `pointer-dereference`.

What to expect: on the five corpora of the gap ledger, `--verify` proves
8,950 of the 15,043 checks GNATprove proves (was 8,634): 302 dereference
checks, 7 preconditions and 7 postconditions, all in CoAP-SPARK. It proves
none that GNATprove does not, no proof of 1.10.4 is lost, and the checks
without an AdaLang obligation are 1,782 (was 2,109). On the ten corpora
402 dereference checks are raised, all in CoAP-SPARK (350 `Proved_Safe`,
50 `Unproved`, 2 `Unsupported`), and 21 obligations move from `Unproved` to
`Proved_Safe` -- 14 preconditions and 7 postconditions -- and none the
other way; no other obligation is added or gone, and no definite error is
new or gone. Every preset of every corpus reports the findings of 1.10.4.
The matched pairs are 3,623 (was 3,339), 1,960 of them both safe (was
1,690), with no possible unsoundness and no false positive anywhere; on
the SPARK testsuite 15 dereference checks are raised in 2 units, none
proved, 6 of them pairs GNATprove proves. No proof is lost on the
`--verify` fixtures of the test suite. The `--verify` lane of CoAP-SPARK
takes 158 s of CPU (was 146 s); the other lanes take what they took.

### Added

- `--verify` raises the dereference check of SPARK (new obligation kind
  `pointer-dereference`) in SPARK code: that the access value read by
  `P.all`, or by an implicit dereference -- `P.C`, `P (I)`, `P (I .. J)`,
  `P'First`, `P'Last`, `P'Length`, `P'Range` with `P` of an access type --
  is not null. It is decided by the solvers from what is known of `P` where
  it is read: a precondition, a guard, a callee's postcondition, an
  expression function such as RecordFlux's `Has_Buffer (Ctx)`. None is
  raised where the subtype of the access value excludes null, as GNATprove
  raises none, nor outside SPARK code. The gap ledger, the per-corpus
  comparisons and `--gnatprove-log` pair GNATprove's pointer dereference
  checks with the new kind. Who it concerns: a report read by a program
  meets a kind it did not know.

### Changed

- An assignment to an element or a slice of an array leaves what is known
  of an access value as it was, unless the access value is in an element of
  an array: it changes what an access value may designate, not the access
  value. `Ctx.Buffer.all (First .. Last) := Data` used to make every fact
  about `Ctx.Buffer` lost, and with it the preconditions and postconditions
  that read `Has_Buffer (Ctx)` after the write.

## [1.10.4] - 2026-10-25

A `--verify` release that proves 198 more of the checks GNATprove proves:
a generic unit is analyzed once more for each of its instances, with the
values of their actuals, and a typed constant of a package has the value of
its static initializer.

What to expect: on the five corpora of the gap ledger, `--verify` proves
8,634 of the 15,043 checks GNATprove proves (was 8,436): 70 range checks,
59 overflow checks, 35 division checks, 12 loop invariants on entry, 10
preconditions, 7 predicate checks, 4 assertions and 1 postcondition -- 146
of them in libkeccak, 50 in CoAP-SPARK and 2 in SPARKNaCl. It proves none
that GNATprove does not, no proof of 1.10.3 is lost, and the checks
without an AdaLang obligation are 2,109, as before. On the ten corpora 562
obligations move from `Unproved` to `Proved_Safe` -- 247 range checks, 213
overflow checks, 37 division checks, 26 preconditions, 15 index checks, 12
loop invariants on entry, 7 predicate checks, 4 assertions and 1
postcondition -- and none the other way; no obligation is added, 2 are gone
in CubedOS (checks a bound now known through an instance shows to hold,
which are not raised, as GNATprove raises none), and no definite error is
new or gone. Every preset of every corpus reports the findings of 1.10.3
but for one `Ineffective_Operation` more in GNATcoll (see below). The
matched pairs are 3,339, 1,690 of them both safe (was 1,659), with no
possible unsoundness and no false positive anywhere; on the SPARK testsuite
4 obligations are proved that were not, none of them a pair. No proof is
lost on the `--verify` fixtures of the test suite. The `--verify` lane of
libkeccak takes 162 s of CPU (was 79 s), in the analyses of its generic
units for each instance; the other lanes take about what they took.

### Added

- `--verify` analyzes each generic unit once more for each instance of it
  in the run, its formal objects of mode `in` having the values of their
  actuals and its formal scalar types being their actual subtypes, those of
  the parent unit of a child included and those seen through a formal
  package; an obligation the first analysis left unproved is proved when it
  is for every instance. GNATprove analyzes generic units so, and reports a
  check of one where it is written: on the five corpora of the gap ledger
  this proves 196 more of the checks GNATprove proves, 146 in libkeccak's
  Keccak generics and 50 in CoAP-SPARK's RecordFlux generics. Instances
  that give the same values are analyzed once, and only the subprograms
  with an obligation still open; a generic unit also instantiated inside a
  generic unit is left as it was, and so is every one when an
  instantiation's generic unit is not found.
- A name seen through an instance of a generic package (`P1.Bits`, or
  `Bits` under `use P1`) has the value it has in that instance: a formal
  object of mode `in` so reached is its actual.

### Changed

- A constant of an integer type declared outside the subprogram under
  analysis has the value of its initializer when that is written with
  literals, named numbers, other such constants and the arithmetic
  operators, taken in the constant's own type, so that a modular one
  wraps: `Bits : constant Positive := 2**Log` is 64 where `Log` is a
  constant 6, as a named number would be. Before, only named numbers and
  the constants of the subprogram itself had a known value, and a typed
  constant of a package, even one initialized with a literal, was any
  value of its subtype. A constant whose value can change behind its name
  (a volatile object, an address clause, an import) has none, nor one
  initialized from a variable. The rules that read a static operand
  (`Ineffective_Operation`, `Constant_Result_Operation`, a static
  `Division_By_Zero`) see such a constant's value as they see a named
  number's: on the ten corpora this adds one `Ineffective_Operation`
  finding, in GNATcoll (`Index_1 - Index_0 - 1` with `Index_0 : constant
  Natural := 0`).

## [1.10.3] - 2026-10-24

A `--verify` release that proves 305 more of the checks GNATprove proves:
what a variable is assigned stays within its subtype, a precondition on
`in` parameters holds through a loop, and an assignment to the elements of
one array no longer makes the analysis forget every other.

What to expect: on the five corpora of the gap ledger, `--verify` proves
8,436 of the 15,043 checks GNATprove proves (was 8,131): 139 overflow
checks, 125 range checks, 18 index checks, 9 preconditions, 6 assertions,
4 division checks and 4 length checks -- 206 of them in libkeccak, 84 in
SPARKNaCl, 10 in CoAP-SPARK, 4 in Tokeneer and 1 in Saatana. It proves
none that GNATprove does not, no proof of 1.10.2 is lost, and the checks
without an AdaLang obligation are 2,109, as before. On the ten corpora
1,083 obligations move from `Unproved` to `Proved_Safe` -- 509 overflow
checks, 445 range checks, 76 index checks, 23 assertions, 18
preconditions, 6 division checks and 6 length checks -- and none the other
way: no obligation is added or gone, and no definite error is new or gone.
Every preset of every corpus reports the findings of 1.10.2. The matched
pairs are 3,339, 1,659 of them both safe (was 1,592), with no possible
unsoundness and no false positive anywhere; on the SPARK testsuite 51
obligations are proved that were not, 15 of them pairs, which makes 196
both safe. No proof is lost on the 210 `--verify` fixtures of the test
suite. The `--verify` lane of SPARKNaCl takes 29 s of CPU (was 18 s) and
that of libkeccak 79 s (was 67 s), mostly in solver queries on goals the
analysis can now state but not decide in the time allowed; the other
lanes take about what they took.

### Changed

- The range kept for an object of an integer subtype after an assignment
  to it, or after its declaration with an initial value, is narrowed to the
  object's subtype: the store's range check raises for any value outside
  it. What is stored through a renaming is narrowed to the subtype of the
  object renamed. Before, the range was that of the value stored, which
  after widening often had a bound given up.
- At the entry of a loop body, and where a loop head is widened, the
  symbolic state keeps what it knows of objects that hold a value nothing
  changes -- constants, formal parameters and generic formal objects of
  mode `in` -- declared outside the loop, besides the bounds of arrays: a
  precondition such as `Len <= Data'Length` holds all through the loop. It
  was dropped with every fact about a variable, and a check in the body
  that rested on it together with the loop invariant was not proved.
- An assignment to elements of an array named directly, in SPARK code
  that takes no `'Access` or `'Address` of anything, renews what the
  symbolic state knows of that array alone, and of objects that rename
  another: what a predicate or precondition says of the elements of
  another array -- an `in` parameter read after an `out` one is written --
  stands. Every array's elements were renewed.
- A division, `mod` or `rem` by a named number or a constant whose value
  is known and not zero (`X / LM`, `LM : constant := 65536`) is translated
  for the solvers; it was left out as a divisor that might be zero, and so
  were the checks that rested on its result.
- The solvers are given each operand of `/`, `mod`, `rem` and `abs` once,
  bound by a `let`: written out each time it is used, a chain of
  divisions such as a carry propagation grew exponentially (22 MB for one
  check of SPARKNaCl).

## [1.10.2] - 2026-10-24

A `--verify` release that gives back the proofs 1.10.1 lost on its test
fixtures, and proves 18 more checks of libkeccak.

What to expect: on the five corpora of the gap ledger, `--verify` proves
8,131 of the 15,043 checks GNATprove proves (was 8,113): 16 overflow
checks, a range check and a postcondition, all in libkeccak. It proves
none that GNATprove does not, no proof of 1.10.1 is lost, and the checks
without an AdaLang obligation are 2,109, as before. On the ten corpora 55
obligations of libkeccak move from `Unproved` to `Proved_Safe` -- 34
overflow checks, 15 range checks, 5 assertions and a postcondition -- and
nothing else moves: no obligation is added or gone, and no definite error
is new or gone. Every preset of every corpus reports the findings of
1.10.1. The matched pairs are 3,339, 1,592 of them both safe, as before,
with no possible unsoundness and no false positive anywhere; on the SPARK
testsuite one more obligation is proved, an overflow check the compiler
leaves out because it cannot fail. Every lane takes about the CPU time it
took.

### Changed

- Widening at the head of a loop is for what its back edge brings, from
  the third time that changes the head. What the edge into the loop
  brings is joined and not widened: where the head was reached before the
  code ahead of the loop had settled, the bounds of objects the loop does
  not write were given up, and those of objects it writes within them. A
  head changed 32 times is widened whatever edge changes it.
- The second pass of the fixed-point run starts each loop head from the
  join of the states the first pass's edges brought it, before widening:
  one step of narrowing.
- The bound of a declared subtype written with `/`, `mod` or `rem` over an
  attribute or a constant (`Positive range 1 .. Positive'Last / 8`) is
  known; it was only where both operands were literals.

### Added

- `tests/verification_loop_entry_widening` and
  `tests/verification_declared_bound_division` hold checks that hold and
  checks that do not; GNATprove agrees with each verdict they check
  (`tests/run_gnatprove_differential.sh`). `tests/run_verification.sh`
  checks the twenty proofs below.

### Fixed

- Twenty checks of the test fixtures that 1.10.0 proved and 1.10.1 did not
  are proved again; no corpus had any. Inside a `while` loop whose
  invariants are proved, an overflow or range check after a join in the
  body (`Y := Y + 1` after an `if`, the invariant saying `Y = X + I`) was
  no longer proved: the loop's summary was made again on each visit of
  its head, the first time from the values the loop is entered with
  (`I = 0`), and the join kept nothing the visits gave differently. The
  summary is made from the same state on every visit now. The others were
  lost to the widening above.
- A seeded defect (`tests/seeded_defects/h08.adb`, `T15`) marked a division
  that cannot divide by zero: `X` leaves the loop at one of 10, 7, 4, 1
  and -2, and `10 / (X + 3)` is proved now. It is marked safe.

## [1.10.1] - 2026-10-23

A `--verify` release that proves more loop invariants and corrects two
false-safes.

What to expect: on the five corpora of the gap ledger, `--verify` proves
8,113 of the 15,043 checks GNATprove proves (was 7,939): 34 preconditions,
28 assertions, 26 range, 25 overflow, 17 index, 15 loop-invariant
preservation, 11 loop-invariant initialization, 8 postconditions, 6
length and 4 predicate checks -- libkeccak 76, CoAP-SPARK 69, SPARKNaCl
21, Tokeneer 8. It proves none that GNATprove does not, no proof of 1.10.0
is lost, and the checks without an AdaLang obligation are 2,109, as
before. On the ten corpora 366 obligations move from `Unproved` to
`Proved_Safe` -- CoAP-SPARK 146, libkeccak 111, project_bias 51,
SPARKNaCl 39, Tokeneer 13, CubedOS, gnatcoll-core and AWS 2 each -- and
nothing else moves: no obligation is added or gone, and no definite error
is new or gone. Every preset of every corpus reports the findings of
1.10.0. The matched pairs are 3,339, 1,592 of them both safe (was 1,507),
with no possible unsoundness and no false positive anywhere; on the SPARK
testsuite 29 obligations are proved in eight units, each a check GNATprove
proves at the same place. CoAP-SPARK's `--verify` lane takes about a
seventh more CPU time and libkeccak's about 6% more; the others about
what they took, or less.

Who `FP-129` concerns: every release with `--verify` from 1.0.0 to
1.10.0. A `Proved_Safe` obligation inside or after a loop whose leading
invariants are proved is not to be relied on where it reads an object the
loop changes only through a call -- the actual of an `in out` or `out`
parameter, an output of the callee's `Global` aspect: the loop was taken
to leave that object as it was.

Who `FP-130` concerns: every release with `--verify` from 1.6.1 to
1.10.0. A `Proved_Safe` precondition of a call statement with no actual
in parentheses -- a procedure without parameters, or a call in prefix
notation with the prefix only -- is not to be relied on inside or after a
loop: it was decided on the first pass of the fixed-point run, not on the
state that run settles on.

### Changed

- The leading invariants of a loop over a range (`for I in ...`) are
  checked where an iteration starts: on the first one the range is not
  empty and the parameter is its first value (its last, with `reverse`);
  on the next one the parameter has the value after the one it had, the
  range being that of the bounds where the loop was entered. An invariant
  that names the parameter (`X = I`) is proved now. Such invariants are
  known where an iteration starts only, at the pragmas, and are not
  carried past the loop, which is left before any iteration when the
  range is empty and after the last one.
- The walk that proves a loop invariant preserved goes past an `exit`,
  `exit when`, `return` or `raise` in the body -- the path that leaves the
  loop asks nothing of the invariant -- and through declarations.
- A record or array value given to an object, by an assignment or a
  declaration, makes the symbolic state forget that object only; it
  forgot every fact it held, those of the precondition among them.
- A range or overflow question that the symbolic facts make too hard for
  the solvers within their time limit is asked again without them.

### Added

- `tests/verification_loop_parameter`,
  `tests/verification_fp129_summarized_loop` and
  `tests/verification_fp130_parameterless_call` hold checks that hold and
  checks that do not; GNATprove agrees with each verdict they check.

### Fixed

- `FP-129` (`quality/known_analysis_issues.tsv`): a loop whose leading
  invariants are proved is followed with the same effects as any other --
  a call in its body changes what it may change -- and its invariants are
  a fact of every iteration on top of that. See above for whom it
  concerns.
- `FP-130` (`quality/known_analysis_issues.tsv`): the precondition of a
  call statement with no actual in parentheses is decided on the state
  the fixed-point run settles on, like that of any other call; one that
  fails where it is decided is a definite error. See above for whom it
  concerns.

## [1.10.0] - 2026-10-22

A `--verify` release that adds an obligation kind, the predicate check of
SPARK, and translates `X'Old` in postconditions, with the precision changes
that `'Old` needed to be of use.

What to expect: on the five corpora of the gap ledger, `--verify` proves
7,939 of the 15,043 checks GNATprove proves (was 7,776): 67 predicate
checks, and 96 checks of other kinds -- 36 preconditions, 25
postconditions, 11 assertions, 8 overflow, 7 loop-invariant preservation,
4 range, 3 loop-invariant initialization and 2 length checks -- libkeccak
116 of the 163, CoAP-SPARK 37, Saatana 8, Tokeneer 2. 374 of GNATprove's
421 predicate checks have an obligation now; it proves none that GNATprove
does not, and no proof of 1.9.1 is lost. The checks without an AdaLang
obligation are 2,109 (was 2,481). On the ten corpora 453 predicate checks
are raised, 68 of them proved, and 230 other obligations move from
`Unproved` to `Proved_Safe`, 80 of them initialization checks of
libkeccak; no other obligation is added or gone, and no definite error is
new or gone. CubedOS, AWS, gnatcoll-core and the Ada Drivers Library see
nothing move. Every preset of every corpus reports the findings of 1.9.1.
The matched pairs are 3,339 (was 3,142), GNATprove's predicate checks now
paired, with no possible unsoundness and no false positive anywhere; on
the SPARK testsuite twelve predicate checks are raised, none proved, and a
postcondition and an overflow check that read `'Old` are proved, each one
GNATprove proves at the same place. libkeccak's `--verify` lane takes
about a fifth more CPU time, the other lanes about what they took.

### Added

- `--verify` raises the predicate check of SPARK: in SPARK code, where a
  value is given to an object whose subtype has a predicate, or to a part
  of one -- an assignment, a call on the way in and on the way out, the
  declaration of an object, a `return`, a conversion, a qualified
  expression -- the new `predicate-check` obligation says that the object
  keeps the predicate. It is decided by the solvers, every part of the
  predicate being expressed or the check left `Unproved`, of the value
  given for a scalar subtype and of the object as the state knows it once
  written for any other; a component not written yet is a value of its
  subtype, as GNATprove takes it. No check is raised for a predicate the
  value already has from its own subtype, nor yet at the default value of
  a type, an allocator or a component of an aggregate. The predicates
  `--verify` has taken to hold of parameters since 1.8.7 are now checked
  where they are established. See "Predicates" in
  `docs/src/supported-verification-subset.md`.
- `X'Old` is translated in postconditions: in the postcondition of the
  subprogram under analysis it is the value `X` had on entry, as long as
  no path to the exit lost what the names of the entry state stand for (a
  call or code of unknown effects, an exception handler, most loops); in
  the postcondition of a callee, assumed after a procedure call, it is the
  value the actual had when the call was made, for a formal of mode `in`
  or `in out`. `Rate_Of (Ctx) = Rate_Of (Ctx'Old)` after `Step
  (Ctx.Inner)` keeps what was known of the rate of `Ctx.Inner`.
- `tests/verification_predicate_checks` and `tests/verification_old` hold
  checks that hold and checks that do not, each kind of the second in the
  mutation manifest; GNATprove proves each check of the two that
  `--verify` proves, at the same line (`tests/run_gnatprove_differential.sh`).
  The gap ledger and the comparisons with GNATprove's output pair
  GNATprove's predicate checks with the new obligation.

### Changed

- A predicate assumed of a parameter reads a component named alone in the
  predicate of a record type (`Rate > Min_Padding_Bits`) as the component
  of the object: such a predicate was taken as holding of nothing.
- A constant, and a generic formal object of mode `in`, keep across a call
  what is known of them; they were given a value of their own at every
  call that could write objects declared outside the subprogram.
- A function of a generic unit that is SPARK code wherever it is
  instantiated is taken to have no side effects, as one under an explicit
  `SPARK_Mode` is: a callee's postcondition that calls it is assumed, and a
  call of it in an expression leaves objects their values.
- The postcondition of a callee is assumed where two of its actuals are
  different components of one record, or where an actual of mode `in` of a
  scalar type names the object another actual writes; what an index or the
  bounds of a slice in a written actual read is not taken as written.
- A call that writes an element or a slice of an array component that its
  name settles (`Ctx.Data (1 .. N)`) gives that array a new value and
  leaves the other parts of the object as they were; it gave every object
  named in the actual a new value. An element of an array that a call
  renews keeps the subtype of the array's components in SPARK code.

## [1.9.1] - 2026-10-20

A `--verify` release that proves `Depends` aspects, which no route proved
before, and corrects the false positives of `Depends_Contract_Mismatch`.

What to expect: on the five corpora of the gap ledger, `--verify` proves
7,776 of the 15,043 checks GNATprove proves (was 7,400): all 332 `Depends`
aspects among them (tokeneer 210, libkeccak 81, coap_spark 26, saatana 14,
sparknacl 1) and 44 more `Global` aspects; it proves none that GNATprove
does not, and on the SPARK testsuite each `Depends` and `Global` aspect it
now proves is one GNATprove proves at the same place. No obligation is
added and none is gone, no verdict of 1.9.0 is withdrawn and no definite
error is new; on CubedOS and project_bias 22 and 16 more obligations are
proved, on AWS, gnatcoll-core and the Ada Drivers Library none moves. The
`--verify` lanes take the CPU time they took. On the ten corpora
`Depends_Contract_Mismatch` reports 241 findings fewer, all false
positives (FP-126 to FP-128): 231 on `Depends` aspects GNATprove proves
(Tokeneer 183, libkeccak 40, Saatana 7, SPARKNaCl 1) and 10 on CubedOS;
and 4 on CubedOS that are new and right: an
output that depends on the length of an `out` string the contract leaves
out, and three procedures whose body, a stub, writes nothing of what the
contract says. Every other preset reports the findings of 1.9.0. The
matched pairs are the 3,142 of 1.9.0 and "both safe" is unchanged, with no
possible unsoundness and no false positive anywhere.

### Added

- `--verify` proves a `Depends` aspect: what each output may depend on is
  worked out from the body, path by path -- assignments, the conditions of
  `if` and `case` statements, those a loop goes round and is left under,
  those under which an earlier `return` was taken, and what each call makes
  of its outputs, from the callee's `Depends` aspect, its body, or its
  `Global` aspect -- with the components of a record object followed one by
  one, and the `flow-dependencies` obligation is proved when that is what
  the aspect lists, no flow missing and none listed that is shown not to
  exist. It was `Unproved` wherever it was raised. On the five corpora of
  the gap ledger it proves all 332 `Depends` aspects GNATprove proves; four
  of CubedOS's are wrong and stay unproved (the length of an `out` string
  left out, three stub bodies that write nothing). The bounds of an array
  are a part of its value, and a call of an operation of a protected object
  is not followed. See "Data and flow dependencies" in
  `docs/src/supported-verification-subset.md`.
- `tests/verification_flow_dependencies` holds 25 `Depends` aspects that
  hold and 21 that do not, each for one reason, the 21 in the mutation
  manifest. GNATprove's flow analysis gives the 43 of its spec it can be
  compared on the verdict `--verify` gives
  (`tests/run_gnatprove_differential.sh`); on the last it reports the fault
  as one of the `Global` aspect.

### Changed

- `Depends_Contract_Mismatch` takes its flow findings from that analysis,
  where it works the dependencies out, and reports none where it does not:
  a flow the contract does not list, a listed flow that does not exist, a
  flow from a `Proof_In` global. The contract-only checks stay. This
  removes the 241 false positives it reported on the ten corpora (FP-126,
  FP-127, FP-128).
- Data dependencies: a generic formal subprogram without a `Global` aspect
  touches nothing when every instantiation of its generic among the sources
  gives it a subprogram that touches nothing, and an instance of a generic
  subprogram touches what the generic's `Global` aspect says. Both left
  the `Global` aspects of their callers `Unproved` (libkeccak's sponges,
  duplexes and lanes).

### Fixed

- A call of an instance of `Unchecked_Conversion` or
  `Unchecked_Deallocation` was never recognized as touching nothing but its
  parameters: the name compared was the instance's own, not the generic's,
  so the `Global` aspect of every caller stayed `Unproved`.
- A deferred constant, and a generic formal object of mode `in` seen from
  an instance, were taken for variables, so a subprogram that reads one
  could not have its `Global` aspect proved.
- `Depends_Contract_Mismatch` false positives: an expanded name or a state
  abstraction in a `Depends` or `Global` aspect resolved to no object, an
  output so named was read as `null`, and each input listed for it was
  reported as "listed after null" (FP-126, 181 findings on Tokeneer); an
  `out` parameter of an unconstrained array type was not counted as an
  input, its bounds being one, so `Data =>+ S` was reported (FP-127, 58
  findings on libkeccak, CubedOS, Saatana and SPARKNaCl); a function's
  value was taken from its parameters only, not from the objects of its
  `Global` aspect (FP-128, 2 findings on Tokeneer). Regression:
  `tests/depends_states_and_bounds_clean.adb`.

## [1.9.0] - 2026-10-19

A `--verify` release that keeps what it knows across a call whose effects
are not known, in SPARK code that keeps its objects to itself, reads
expression functions twice as deep, and keeps at a join what both paths
state alike of a value they disagree on.

What to expect: on the five corpora of the gap ledger, `--verify` proves
7,400 of the 15,043 checks GNATprove proves (was 7,026), almost all of the
gain in coap_spark (3,100 -> 3,429), where the states of the
RecordFlux-generated state machines and the message packages call
procedures whose effects the summaries do not know, and in libkeccak
(1,262 -> 1,307); it proves none that GNATprove does not. The changes act
in SPARK code only: on AWS and gnatcoll-core, which GNATprove does not
analyze, every obligation has the verdict it had. No obligation is added
and none is gone, no verdict of 1.8.11 is withdrawn and no definite error
is new. The `--verify` lanes of coap_spark and libkeccak take about 23% and
11% more CPU time, the others the same. On the ten corpora every preset
reports the findings of 1.8.11. The matched pairs are the 3,142 of 1.8.11;
"both safe" is 696 on coap_spark (was 611) and 162 on the SPARK testsuite,
where no verdict moves, with no possible unsoundness and no false positive
anywhere.

### Added

- Where two paths meet, at a join that is not the head of a loop, a fact
  each path states alike of the value it gives an object or a part they
  disagree on is kept, of the joined value: `Ctx` given a new value by a
  call on one path and not on the other, with `Initialized (Ctx)` known on
  both, is known after them. Only identical facts were kept.

### Changed

- `--verify` reads an expression function eight bodies deep; it read four.
  A fact and a goal about one value reached through generated functions
  (RecordFlux: `Sufficient_Space`, `Available_Space`, `Field_First`,
  `Field_First_Internal`, `Field_First_X`) met only if both were read down
  to it.
- In SPARK code, a subprogram or an instance of a generic subprogram that
  the subprogram under analysis declares no longer counts as code a callee
  could be handed and run -- only that subprogram can name it, and hand it
  out only by `'Access` or as a primitive operation of a tagged type it
  declares, which it then does not keep to itself; the call of an instance
  it declares is a call of its own. A call whose effects are not known
  there keeps what is known of that subprogram's own objects and
  parameters, value and initialization. Every state of the RecordFlux
  state machines declares an invariant function and instances of generic
  procedures: each such call dropped everything (`docs/src/supported-verification-subset.md`,
  "Objects and effects the analysis does not follow").
- In SPARK code that keeps its objects to itself, a call whose effects are
  not known keeps what the symbolic state says of them too, as the call
  frame of a call whose effects are known does; it dropped the symbolic
  state.

## [1.8.11] - 2026-10-18

A `--verify` release that keeps what it knows of the parts of a record
object across a write to another part, across a call that is not given
them, and past a condition it cannot translate, and that reads a function
called without arguments as a call.

What to expect: on the five corpora of the gap ledger, `--verify` proves
7,026 of the 15,043 checks GNATprove proves (was 6,845), most of the gain in
the RecordFlux-generated state machines of coap_spark -- the
`pragma Assert (X_Invariant)` of each state and the preconditions of the
calls between them; it proves none that GNATprove does not. On AWS and
gnatcoll-core, which GNATprove does not analyze, the obligations proved go
from 13,990 to 14,011 and from 9,487 to 9,526: outside SPARK code a write to
a part of a parameter is taken to change the parts of every other object,
two parameters passed by reference being possibly one object. No obligation
is added and none is gone, no verdict of 1.8.10 is withdrawn and no definite
error is new. The `--verify` lanes take up to about 7% more CPU time. On the
ten corpora every preset reports the findings of 1.8.10. The matched pairs
are the 3,142 of 1.8.10; "both safe" is 611 on coap_spark (was 536) and 162
on the SPARK testsuite (was 151), with no possible unsoundness and no false
positive anywhere.

### Added

- `--verify` keeps what it knows of the parts of a record object
  (`docs/src/supported-verification-subset.md`, "Parts of an object" and
  "Objects and effects the analysis does not follow"):
  - an assignment to a component whose name settles which part is written
    (`Ctx.P.Next := 1`) gives that part, and what shares storage with it, a
    new value, and leaves the other parts as they were; it dropped the
    symbolic state;
  - in SPARK code that takes no access value or address of anything and
    declares no task or protected object, a procedure call leaves the parts
    of the subprogram's own objects and parameters that it is not given, and
    an actual made of selections (`Ctx.P.Request`) loses only that part;
    every component was renewed at every call;
  - a part that is not a scalar (a record, an access value) has one value
    whether a dotted name or the parameter of an inlined expression
    function names it: `Free (Ctx.P.Slots)` and `Ctx.P.Slots.S1 = null` now
    speak of the same component.
- A function called without an argument list (`pragma Assert (Inv)`,
  `Pkg.Ready`) is a call: its body is read where it is called, or it is a
  term. It was read as an object, never initialized.

### Changed

- A condition the translation takes nothing from -- of an assertion, or of
  an `if` on either branch -- leaves the symbolic state as it was, with what
  the interval domain learns from it of the ranges of scalar objects. It
  dropped the state.

## [1.8.10] - 2026-10-17

A `--verify` release that takes in subprograms that declare an instance of a
generic subprogram or use a quantified expression as a value, and corrects
two false-safes.

`--verify` takes in subprograms that declare an instance of a generic
subprogram, and subprograms that use a quantified expression as a value (the
condition of an `if`, the right side of an assignment, an initial value). A
call to an instance is the call of a subprogram whose effects are not known;
a quantified expression over a discrete range is its formula.

What to expect: on the five corpora of the gap ledger, `--verify` proves
6,845 of the 15,043 checks GNATprove proves (was 6,690), and 26 of them are
in a subprogram outside the verified subset (was 629); it proves none that
GNATprove does not. On AWS and gnatcoll-core, which GNATprove does not
analyze, the obligations proved go from 13,782 to 13,990 and from 9,322 to
9,487. Obligations are added where code is now analyzed and none is gone; no
verdict of 1.8.9 is withdrawn and no definite error is new. The `--verify`
lane of coap_spark takes about 7% more CPU time, the others what they took.
On the ten corpora every preset reports the findings of 1.8.9.

The benchmark comparisons (`benchmarks/*/compare.awk`) count an `Unreachable`
verdict as a claim that the check never fails, as `Proved_Safe` is: with a
check GNATprove proves it is "both safe", and with one GNATprove does not
prove it would be "possible unsoundness". Before, it fell into "both flag a
problem", where coap_spark's first one appeared in this release's run.

It also corrects two false-safes (`FP-124`, `FP-125`).

Who `FP-124` concerns: every release with `--verify`, 1.0.0 to 1.8.9. A
`Proved_Safe` obligation is not to be relied on after an iteration that is
not over a discrete range or an array -- `for E of Container`, `for C in
Iterator`, in a loop or in a quantified expression -- where the iterator's
operations or the `Iterable` type's `First`, `Next`, `Has_Element` or
`Element` change state: they were taken to run no code.

Who `FP-125` concerns: every release with `--verify`, 1.0.0 to 1.8.9. A
`Proved_Safe` obligation is not to be relied on in a subprogram that
declares a package whose elaboration changes state: an initial value that
calls a function with side effects, a package body with statements, an
instance of a generic package. Its elaboration was not seen.

### Added

- Instances of generic subprograms and quantified expressions used as
  values are inside the verified subset
  (`docs/src/supported-verification-subset.md`, "Objects and effects the
  analysis does not follow" and "Quantified expressions and loop
  parameters"). What an instance does is not followed: it may call the
  subprograms, and write the objects, given for its formals. The checks
  inside a quantified expression are decided with its parameter's range.

### Changed

- `benchmarks/*/compare.awk`: an `Unreachable` verdict counts as
  `proved-safe` does, in bucket 1 ("both safe") with a check GNATprove
  proves and in bucket 3 ("possible unsoundness") with one it does not.

### Fixed

- `FP-124` (`quality/known_analysis_issues.tsv`): an iteration that is not
  over a discrete range or an array is a call of effects that are not
  known, like an allocator.
- `FP-125` (`quality/known_analysis_issues.tsv`): the elaboration of a
  package declared in a subprogram is evaluated where it is declared: the
  calls in its declarations, and the statements of its body or of an
  instance as code of effects that are not known.

## [1.8.9] - 2026-10-16

A `--verify` release that takes in subprograms that use access types, and
corrects a false-safe and two false positives.

`--verify` takes in subprograms that use access types. An explicit
dereference `P.all`, an allocator, an anonymous access type (`X : access
T`, `not null access procedure`) and an access type declared in the
subprogram no longer put a subprogram outside the verified subset. What an
access value designates is still never worked out: a write through one, an
allocator and a call through one are taken to change whatever they may.

What to expect: on the five corpora of the gap ledger, `--verify` proves
6,690 of the 15,043 checks GNATprove proves (was 6,403), and 629 of them
are in a subprogram outside the verified subset (was 1,397); it proves none
that GNATprove does not. On AWS and gnatcoll-core, which GNATprove does not
analyze, the obligations proved go from 10,841 to 13,782 and from 7,371 to
9,322, and those outside the subset fall by half. Obligations are added
where code is now analyzed, and the initialization checks on the item of
`'Read` are gone (`FP-122`); no verdict of 1.8.8 is withdrawn and no
definite error is new. The `--verify` lane of the corpora that gain takes
15 to 20% more CPU time. On the ten corpora every preset reports the findings of 1.8.8.

It also corrects a false-safe (`FP-121`) and two false positives
(`FP-122`, `FP-123`).

Who `FP-121` concerns: every release with `--verify` from 1.6.0 to 1.8.8.
A `Proved_Safe` obligation is not to be relied on where it reads an
explicitly aliased parameter (`V : aliased in out T`) after a write through
an access value, or after a call that may write the object the parameter's
actual is part of: the parameter was taken to change only by its own name.

Who `FP-122` concerns: every release with `--verify`. A definite
initialization error on the second argument of `T'Read (Stream, Item)` is
not one: that argument is written by `'Read`, not read.

Who `FP-123` concerns: 1.8.8, where it was reproduced; earlier releases
were not tested. An `Uninitialized_Output` finding (`--recommended`,
`--spark`) on an `out` parameter given to `T'Read` as its second argument
is not one.

### Added

- Dereferences, allocators, anonymous access types and access types
  declared in the subprogram are inside the verified subset
  (`docs/src/supported-verification-subset.md`, "Objects and effects the
  analysis does not follow"). A write through `P.all`, or `P.all` given for
  a parameter the callee may write, keeps no value fact about the objects
  declared outside the subprogram, and none at all when the subprogram
  takes an access value to something or the address of something. An
  allocator is taken as a call of effects that are not known: it runs the
  `Initialize` or `Adjust` of a controlled part, default expressions, a
  task's activation and a storage pool's `Allocate`. A call through
  `P.all` is the call of a subprogram that is not known.

### Fixed

- `FP-121` (`quality/known_analysis_issues.tsv`): an aliased parameter
  holds no fact, like an aliased object. See above for whom it concerns.
- `FP-122` (`quality/known_analysis_issues.tsv`): the second argument of
  `T'Read` is written by the attribute, not read.
- `FP-123` (`quality/known_analysis_issues.tsv`): `Uninitialized_Output`
  counts `T'Read (Stream, Item)` as a write of `Item`.

## [1.8.8] - 2026-10-15

A `--verify` release that corrects a false-safe. It decides what 1.8.7
decides: on the ten corpora every preset reports the findings and the
obligations of 1.8.7, verdict for verdict, and the gap ledger and the
GNATprove comparisons are those of 1.8.7.

Who `FP-120` concerns: every release with `--verify` from 1.8.2 to 1.8.7.
A `Proved_Safe` assertion, precondition, postcondition, loop invariant or
runtime check is not to be relied on where it is written with a record
object that has the name of one of its own components -- an object `X` of
a type with a component `X` -- given to a function, or, in 1.8.7, with a
part of such an object given for a record parameter of a callee whose
precondition is checked. The value of the record and its component `X` were
one symbol: two records that agree in `X` were one value, and a function
of each gave one result.

### Fixed

- `FP-120` (`quality/known_analysis_issues.tsv`): the value of a whole
  object, or of a part of one, and `X'Constrained` have symbols named apart
  from any component of the object. See above for whom it concerns.

## [1.8.7] - 2026-10-13

A `--verify` release that decides more of what GNATprove proves, with the
obligations 1.8.6 had: no kind of obligation is new, none is added and none
is gone on the ten corpora, and no verdict of 1.8.6 is withdrawn.

What it adds is what a name stands for where a contract is read, and what
a condition that holds says. A record given to a callee is the caller's
object in the callee's precondition, whatever part of an object it is, and
in the callee's postcondition where it is a component of a record. A
condition that holds is taken apart through conditional expressions,
quantified expressions over a few values and the bodies of expression
functions, so that the part the solvers cannot be handed no longer costs
the parts they can. And the predicate of a subtype is known of a record
parameter where SPARK code is entered and of an object a callee that is
SPARK code has written.

That last one changes what a verdict rests on. SPARK keeps the predicate of
an object at every assignment to it or to a part of it and at every call
that passes it, and GNATprove raises a check at each of those places.
`--verify` raises no predicate check. A `Proved_Safe` that uses a predicate
therefore holds for the executions in which those checks did not fail: on
code GNATprove has proved, or under Ada's own predicate checks at the
places Ada has them. A project that gives `SPARK_Mode` to code that does
not keep its predicates has to discount what is proved from them.
`--verify` does not take a predicate to hold after an assignment to a
component or to the object, of an `out` parameter on entry, of an object
declared in the subprogram, of a scalar, outside SPARK code, or of a
parameter of a subprogram that evaluating the predicate can run;
`docs/src/supported-verification-subset.md` ("Predicates of subtypes in
SPARK code") is the statement of it.

Of the 15,043 checks GNATprove proves on the five fully proved corpora,
`--verify` proves 6,403 (6,100 in 1.8.6) and has an obligation for 12,551,
as before, with no check it proves that GNATprove does not and no definite
error on a check GNATprove proves
(`benchmarks/GNATPROVE_GAP_LEDGER.md`): 1,346 of the 2,938
preconditions (1,076), 70 of the 589 assertions (51), 779 of the 2,372
range checks (766). Given GNATprove's logs it accounts for all 15,043: the
6,403 it proves itself, 6,148 that carry GNATprove's verdict on an
obligation AdaLang has and did not decide, and 2,492 that carry it with no
AdaLang obligation. Every preset reports, on each of the ten corpora,
exactly the findings of 1.8.6; in the `--verify` lanes 685 obligations go
from `Unproved` to `Proved_Safe`, none the other way. The SPARK testsuite
corpus was run again for this release, against GNATprove's saved output:
no check it flags in the deliberately broken units is proved, and nothing
1.8.6 proved there is lost.

What to expect of a report: more `Proved_Safe`, fewer `Unproved`, most of
them preconditions of calls on records that carry a predicate. A `--verify`
run of such code takes more processor time, the facts of each predicate
being part of every query about the object: 74 s against 47 s on the
coap_spark corpus, and what it took on the others.

### Added

- `--verify`: in the precondition of a call, a parameter of a record type
  is the object that is its actual -- a whole object, a component of
  another, an element of an array at an index that is known -- so that a
  component the precondition reads is the component of that object,
  whether or not the caller's state already spoke of it. What was known of
  an actual that is a part of an object did not reach the precondition
  before.
- `--verify`: the postcondition of a callee is assumed of a component of a
  record object that was given for a parameter the callee writes, as it
  was of a whole object. An element of an array is left out: the index
  that picked it was read when the call was made.
- `--verify`: a condition that holds is taken part by part through a
  conditional expression (each part of what it selects, under the
  condition that selects it), through a quantified expression over at most
  64 values that a declaration fixes (its predicate of each value), and
  through a call of an expression function whose body cannot be used
  whole (the parts of the body, of the actuals). A part the scalar VC
  language cannot express no longer costs the others.
- `--verify`: the predicate of a subtype is known of a record parameter of
  mode `in` or `in out` where a subprogram that is SPARK code is entered,
  and of an object a callee that is SPARK code was given to write where
  the call returns. SPARK keeps a predicate at every assignment and every
  call, and GNATprove raises the check there; `--verify` raises none, and
  a verdict that uses a predicate holds for the executions in which those
  checks did not fail. `docs/src/supported-verification-subset.md`
  ("Predicates of subtypes in SPARK code") says where a predicate is not
  taken to hold.

### Changed

- `--verify`: an array parameter of an inlined expression function, and
  `X'Constrained` of a parameter bound to an actual, are keyed as the
  caller keys the object when it is a parameter of the caller named by its
  body.

## [1.8.6] - 2026-10-10

A `--verify` release that corrects a false-safe and decides more of what
GNATprove proves, with the obligations 1.8.5 had: no kind of obligation is
new, none is added and none is gone on the ten corpora.

Who `FP-119` concerns: every release with `--verify` up to 1.8.5. A
`Proved_Safe` assertion, precondition, postcondition, loop invariant or
runtime check is not to be relied on where it is written with a component
of an element of an array -- `Row (I).Count`, whatever the index -- or
stands under a condition written with one. The component had one symbol
for every element of the array: two elements were the same value, what a
precondition said of one element was known of all, and of an element that
had been assigned since. A condition on two elements that no array
contradicts was taken for one that cannot hold, and everything it guards
was proved, a division by a component that can be zero among it. Eleven
obligations of the coap_spark corpus were proved that way, on code that is
correct; GNATprove reports no check at those places, so no comparison
showed it.

What the release decides that 1.8.5 did not is mostly a matter of form.
Much of what 1.8.5 left `Unproved` was not hard arithmetic but an
expression it could not hand to the solvers: an `if` or a `case`
expression, a component of a component, a discriminant, the element of an
array, `X'Constrained`. Those are now part of what `--verify` translates,
and the scalar parts of an object have symbols of their own, each keyed by
the object and the way from it to the part.
`docs/src/supported-verification-subset.md` says what each rests on.

Of the 15,043 checks GNATprove proves on the five fully proved corpora,
`--verify` proves 6,100 (5,980 in 1.8.5) and has an obligation for 12,551,
as before, with no check it proves that GNATprove does not and no definite
error on a check GNATprove proves
(`benchmarks/GNATPROVE_GAP_LEDGER.md`). Given GNATprove's logs
it accounts for all 15,043: the 6,100 it proves itself, 6,451 that carry
GNATprove's verdict on an obligation AdaLang has and did not decide, and
2,492 that carry it with no AdaLang obligation. Every preset reports, on
each of the ten corpora, exactly the findings of 1.8.5.

What to expect of a report: more `Proved_Safe`, fewer `Unproved`; an
obligation that was `Proved_Safe` through `FP-119` is `Unproved`; a
`--verify` run takes less processor time.

### Added

- `--verify`: conditional and case expressions are part of the scalar VC
  language, as conditions and as numbers. A case expression whose selecting
  expression is known where it is translated is the alternative chosen.
- `--verify`: the scalar parts of an object that its name settles have
  symbols of their own -- a component of a component, a discriminant, the
  element of an array at an index whose value is known, Boolean ones too --
  and a record or array parameter of an inlined expression function stands
  for the part of the caller's object that is its actual, through a private
  type to its full declaration.
- `--verify`: `X'Constrained`, True of a constant and of an `in`
  parameter, that of the actual for a parameter of another mode, and False
  of a variable declared with the name alone of a type whose discriminants
  all have defaults. It is kept when the object is written.
- `--verify`: an access value compared with `null`.
- `--verify`: a divisor whose value or interval excludes zero is known not
  to be zero whatever its form (`Byte'Size`).

### Changed

- The registry of proof obligations is looked up by identifier and no
  longer searched. With the answers that do not change kept -- the sort of
  a type, the declared range of a component -- the `--verify` lanes of the
  five fully proved corpora take between 2% and 33% less processor time
  than in 1.8.5, with more decided.
- The results documents of the benchmarks are named
  `benchmarks/<corpus>/RESULTS_2026-10-10.md`; they were
  `RESULTS_2026-10-09.md`, which is the name earlier entries of this file
  give them.

### Fixed

- `FP-119` (`quality/known_analysis_issues.tsv`): a component read in an
  element of an array is keyed by the element. See above for whom it
  concerns.

## [1.8.5] - 2026-10-09

A `--verify` release that corrects two false-safes and decides a quarter
more of what GNATprove proves, with the obligations 1.8.4 had: no kind of
obligation is new, none is added and none is gone on the ten corpora.

Who `FP-117` concerns: every release before this one. A `Proved_Safe`
initialization check on an object is not to be relied on where the object
was last given a value as the `out` actual of a call, and the callee has a
`return` inside a loop or a block statement before it writes the parameter,
a `goto` that passes the write, or a block whose handler ends what was
raised before the write. Nor is a result that rests on the value an object
had before it was the `out` actual of a callee that never writes the
parameter: the object has no value after such a call.

Who `FP-118` concerns: 1.8.4, and the releases back to 1.8.2 as far as the
code shows. A `Proved_Safe` precondition, postcondition, assertion or loop
invariant is not to be relied on where it is written with a call of a
function that is declared in one place and completed by an expression
function in another -- the visible and the private part of a package,
typically -- and that takes a record, an array or a private type: what a
contract said of such a function for one object was taken to hold for every
object, and after the object had changed. On the five fully proved corpora
the correction takes no proof away, and gives 15 more, the contracts
meeting where they did not; GNATprove agrees with the corrected verdicts on
the fixture of the fault, check by check.

What the release decides that 1.8.4 did not is mostly what the language
says of an object and 1.8.4 did not use. A constant, an `in` parameter and
a loop parameter hold a value of their subtype wherever they are read. A
call leaves an `in out` actual initialized, and an `out` actual where the
callee writes it on every path or is SPARK code; a callee declared outside
a subprogram leaves alone what that subprogram declares and gives no
access to. The bounds of an array are values of its index type, and a
formal has the bounds of its actual where a precondition speaks of them.
Two things are taken from the rules of SPARK, for code under `SPARK_Mode`
only, and hold if that code keeps them: after a call a scalar actual is
within the subtype of the parameter, and a scalar component of a record is
within the subtype it is declared with. A generic unit that sets no
`SPARK_Mode` counts as SPARK code where every instantiation of it in the
run is. `docs/src/supported-verification-subset.md` says what each rests
on.

Of the 15,043 checks GNATprove proves on the five fully proved corpora,
`--verify` proves 5,980 (4,757 in 1.8.4) and has an obligation for 12,551,
as before, with no check it proves that GNATprove does not and no definite
error on a check GNATprove proves
(`benchmarks/GNATPROVE_GAP_LEDGER.md`). Given GNATprove's logs
it accounts for all 15,043: the 5,980 it proves itself, 6,571 that carry
GNATprove's verdict on an obligation AdaLang has and did not decide, and
2,492 that carry it with no AdaLang obligation. Every preset reports, on
each of the ten corpora, exactly the findings of 1.8.4.

What to expect of a report: more `Proved_Safe`, fewer `Unproved`; an
`initialization-check` that was `Proved_Safe` through `FP-117` is
`Unproved`, or a `Definite_Error` where the callee is known never to write
the parameter; some obligations change their `method` from
`external-prover` to `abstract-interpretation`.

### Added

- Objects that always hold a value (`--verify`). A constant of a scalar
  type declared with its value, a generic formal object of mode `in`, a
  formal parameter of mode `in` and the parameter of a `for ... in` loop
  or of a quantified expression hold a value wherever a subprogram reads
  them, and no statement changes it. A read of one is `Proved_Safe` for
  initialization whatever the state, and its value is within the subtype
  it is declared with. Until now an object declared outside the subprogram
  under analysis had no state at all: `Value / Bits` was `Unproved` for a
  package constant `Bits : constant Positive`, for want of knowing that
  `Bits` was initialized, and every obligation written with such a name
  was `Unproved` with it. What is known is the subtype and no more: a
  constant of subtype `Natural` may be zero, and a constant of a block in
  a loop is declared again each time round. A variable declared outside
  the subprogram is not one of these objects, nor is a formal object of
  mode `in out`, a constant that is aliased, volatile, imported or has an
  address, a deferred constant read where its value is not in view, or a
  constant that is not scalar. A call whose effects are not known drops
  what is known of every variable, and nothing of these. The check that
  puts such an object within its subtype is the elaboration's, or the
  caller's for a parameter, as it has always been for a parameter. See
  "Objects that always hold a value" in
  `docs/src/supported-verification-subset.md`.
- The parameter of a quantified expression has a range where the predicate
  is evaluated, the one a loop over the same range gives its parameter:
  the checks inside `(for all K in Index range 0 .. Last => X (K) = 0)` are
  decided with `K` in it. They were `Unproved`, `K` being unknown there.
- The parameter of a loop over `T range L .. H`, and of a quantified
  expression over it, is within `T` as well as within what `L` and `H` can
  be: a range that is not null has both its bounds in the subtype it
  constrains. A bound of which the state says nothing is the one a
  declaration would take from it, so that a loop to `Index'Last` ends
  there. `for I in Index range 0 .. Last` gave `I` no upper bound when
  `Last` was not a known value.
- A name whose value is known has that value as a range too: the product
  of a named number and a sum is decided by the interval analysis, without
  a solver.
- What a call leaves known of its actuals (`--verify`). An `in out` actual
  that was initialized before a call is initialized after it: until now
  every actual of a parameter the callee can write lost its
  initialization with its value, and every check written with it
  afterwards was `Unproved`. An `out` actual is initialized after the call
  where the callee writes the parameter on every path that returns, which
  is read from the statements of its body whatever else that body does --
  it used to be taken only from a body all of whose effects were known --
  or where the callee is SPARK code, which is required to. After the call
  of SPARK code a scalar actual that is initialized is within the subtype
  of the parameter. These are the callee's obligations: `--verify` raises
  them where it verifies the callee's body, and a verdict that uses them
  holds if the callee keeps them. See "What a call leaves known of its
  actuals" in `docs/src/supported-verification-subset.md`.
- A scalar component of a record that is read in SPARK code is within the
  subtype the component is declared with (`--verify`): `T (C.Count)` is
  within an array indexed by the subtype of `Count`. Outside SPARK code a
  component has only what the symbolic state holds of it, as before.
- A generic unit that sets no `SPARK_Mode` is SPARK code where the units
  of the run instantiate it and every instantiation is SPARK code, which
  is how GNATprove analyzes it; a function, a callee or a record of such a
  unit is treated accordingly by the two entries above. The other uses of
  `SPARK_Mode` are unchanged.
- A callee declared outside a subprogram cannot name what is declared in
  it. A call whose effects are not known no longer drops what is known of
  the objects of the subprogram under analysis, when that subprogram
  declares no code of its own that the callee could be handed and run --
  no nested subprogram, instance, package, task or protected object -- and
  takes no access value to, and no address of, anything. It drops what is
  known of every object declared elsewhere, of an object that can change
  without being named, and of its actuals as above. Until now such a call
  dropped everything, and a local variable was not even known to be
  initialized after it.
- A call translated through the body of an expression function is also
  said to be the function term it would otherwise be, where it can be
  both. A contract translated where the body could not be used then meets
  a check translated where it is.
- A loop bound that keeps moving is taken to the bound of the subtype the
  object is declared with before it is given up, and the iteration goes on
  from there: an object of subtype `Small` that a loop counts up stays
  within `Small` where the body of the loop keeps it so.
- What is known of the bounds of an array whatever they are (`--verify`).
  `A'First` and `A'Last` of an object whose bounds no declaration fixes
  were symbols of which nothing was known. Each is now a value of the type
  of the index, where that is a predefined integer type or a modular type,
  and both belong to the index subtype unless the array is null: for an
  array over `Natural` that is not null, `A'Last - A'First` does not
  overflow.
- In the precondition of a call, a formal of an unconstrained array type
  has the bounds of its actual: those a declaration fixes for an object,
  the first value of the index subtype and the length for a string
  literal, those of the subtype for the result of a function, a conversion
  or a qualified expression of a constrained array subtype. A precondition
  `Text'First = 1` is proved for a string literal or a constant of
  `String (1 .. 80)`, and is a `Definite_Error` for an object declared
  from 5. Until now nothing related the bounds of the formal to those of
  its actual.
- An operation of a type declared `range L .. H` is known not to overflow
  when its result is within the part of the base range that the language
  guarantees, whatever base range the compiler chose, and each operand
  that is itself an operation is within it too. Until now such a type had
  no known base range and every operation of it was `Unproved`. A result
  outside the guaranteed part is `Unproved`, not an error.

### Fixed

- `FP-117`, a false-safe of `--verify`, in 1.8.4 and before. An `out`
  actual was taken to be initialized after a call whose callee has a path
  that returns without writing the parameter: a `return` inside a loop or
  a block statement, a `goto` past the write, or a block whose handler
  ends what was raised before the write. A read of the actual after the
  call was `Proved_Safe` for initialization. And an `out` actual of a
  callee that never writes the parameter kept what the caller knew of it:
  after `A := 5; Never (A);`, `pragma Assert (A = 5)` was proved, where `A`
  has no value. The callee's own obligation was `Unproved` in each case;
  the caller's was wrong. Such a read is now `Unproved`, or a
  `Definite_Error` where the callee is known never to write the parameter.
- `FP-118`, a false-safe of `--verify`, in 1.8.4. A function declared in
  the visible part of a package and completed by an expression function
  was translated with the formals of the declaration bound to the actuals,
  while its expression names the formals of the completion: a formal read
  there as an object nothing is known of, the same one at every call. With
  `function Good (C : Context) return Boolean` completed by `is (Checked
  (C))`, the precondition `Good (A)` of a subprogram proved the
  precondition `Good (B)` of a callee, for another object `B`. Each actual
  is now bound to the formal the expression names, and a call that leaves
  a formal to its default is not translated through the body. On the five
  fully proved corpora the correction takes no proof away.
- An object first named as the actual of an inlined expression function
  was not declared in the query sent to the solvers, which rejected the
  query; the obligation was `Unproved`. Never a wrong verdict: a rejected
  query proves nothing. On coap_spark 332 of the 4,052 queries of 1.8.4
  were rejected for it. The symbols of the actuals are now kept with those
  of the body.
- The verdict on a subprogram no longer depends on which other files are
  analyzed with it. The symbols of a query carry the number of the file
  they are declared in, and files were numbered as the run met them; a
  solver's answer to a formula at the edge of what it decides can change
  with the names in it. Z3 answered `unsat` or `unknown` to one and the
  same lemma about `mod`, in libkeccak, according to that number alone. A
  query now has numbers of its own.

### Changed

- Some obligations that the solvers proved are now proved by the interval
  analysis, and their `method` says so: `abstract-interpretation` where it
  said `external-prover`.
- A read of an object that always holds a value is reported with the
  method `static-evaluation` and the explanation "object holds a value
  wherever it is read", where the state does not already say it is
  initialized.
- A check that could not be decided may now be decided against the code.
  `Needs_Pos (N - N)`, for a precondition `X > 0` and a parameter `N`,
  is a `Definite_Error` where it was `Unproved` after a call had dropped
  what was known of `N`. Two lines of the seeded defects change so; no
  obligation of the ten corpora does.

Of the 15,043 checks GNATprove proves on the five fully proved corpora,
`--verify` now proves 5,980 (4,757 in 1.8.4): 1,139 of the 1,703
initializations (754), 1,013 of the 2,938 preconditions (687), 733 of the
2,372 range checks (602), 699 of the 809 division checks (643), 312 of the
1,062 overflow checks (122), 157 of the 311 length checks (129) and 151 of
the 522 index checks (82). No check is proved that GNATprove does not
prove, and none it proves is a definite error. On the ten corpora every
preset reports exactly the findings of 1.8.4; in the nine `--verify` lanes
13,709 obligations go from `Unproved` to `Proved_Safe`, none the other
way, and no obligation is added, removed or made a definite error.

## [1.8.4] - 2026-10-09

A `--verify` release that corrects a false-safe and brings in checks
GNATprove has and AdaLang did not. The fault is `FP-116`: an operator that a
declaration defines was read as the operation its symbol stands for. The
checks are the length check of an array given to a target, a new kind of
obligation; the range check on the length of an array where it is
converted to an integer type; and the precondition of an operator that a
declaration defines.

Who `FP-116` concerns: every release before this one. A `Proved_Safe` or
`Definite_Error` result of 1.8.3 or earlier is not to be relied on where
it depends on the value of an operation whose operator a declaration
defines -- on a type of the program, in the place of a predefined operator
of `Integer` or `Boolean`, inherited by a derived type, or as a renaming --
unless that function computes what the predefined operator of its symbol
would. The obligations concerned are the assertions, preconditions,
postconditions, loop invariants and the range, index, overflow and division
checks written with such an operation, or with an object, a bound or a
subtype whose value comes from one; a `Division_By_Zero` or
`Known_Negative_Exponent_Failure` finding on such an operation is a false
positive. No corpus of the benchmarks shows a wrong verdict: their operators
compute what their symbol says.

Of the 15,043 checks GNATprove proves on the five fully proved corpora,
`--verify` proves 4,757 (4,299 in 1.8.3) and has an obligation for 12,551
(11,922), 308 of GNATprove's 311 length checks among them, with no check
it proves that GNATprove does not and no definite error on a check
GNATprove proves (`benchmarks/GNATPROVE_GAP_LEDGER.md`). Given
GNATprove's logs it accounts for all 15,043 as before: the 4,757 it proves
itself, 7,794 that carry GNATprove's verdict on an obligation AdaLang has
and did not decide, and 2,492 that carry it with no AdaLang obligation.
Every preset reports, on each of the ten corpora, exactly the findings of
1.8.3.

What to expect when upgrading:

- A report has obligations of a new kind, `length-check`. A consumer that
  lists the kinds it knows meets one it does not.
- There are more range checks, at the lengths of arrays, most of them
  `Proved_Safe`, and preconditions at operators that a declaration defines.
- Results that depended on `FP-116` change: `Proved_Safe` becomes
  `Unproved`, and the `Definite_Error` results and the findings on a
  declared `"/"`, `"mod"`, `"rem"` or `"**"` are gone, with the overflow and
  division obligations that stood on calls of declared operators.
- An array that is assigned, declared with an initial value or converted
  has no range check on its value any more; where a compiler keeps a
  check it has a length check.

### Added

- The length check of an array, a new kind of obligation, `length-check`
  (`--verify`). An array given to a target must have the target's length
  in each dimension, and the obligation is raised where a compiler keeps
  that check, which is where GNATprove reports one. In an assignment the
  value is converted to the subtype of the target when the target has a
  constrained one -- a slice, a component, an object or a formal declared
  with one -- and that is checked at the value; where the bounds of the
  target are not static the assignment has a check of its own, reported
  at the `:=`. So `A (1 .. N) := B (1 .. N)` has two, `Fixed := B` one at
  `B`, `Whole := B` one at the `:=`, and `Fixed := (others => 0)` none.
  The same for the initial value of an object declared with a constrained
  subtype, the value a function returns, an actual parameter, the operand
  of a conversion, a component named in a record aggregate, and for the
  operands of `and`, `or` and `xor` on arrays, at the operator. There is
  none where both lengths are static and the same or the two are of one
  constrained subtype. It is `Proved_Safe` for an aggregate with an
  `others` choice, which has the bounds of what it is given to, and where
  a scalar VC shows the lengths equal -- by a precondition such as
  `Left'Length = Right'Length`, by the bounds of two slices, by the
  subtype of a function's result -- and is never a `Definite_Error`. On
  `tests/verification_length_check.adb` GNATprove (FSF 16.1.0) has its 28
  length checks at the 28 places AdaLang has its obligations, line and
  column, and proves the 12 that AdaLang proves.
  With `--gnatprove-log`, GNATprove's length checks are paired with these
  obligations. See "Enumerated obligations" in
  `docs/src/supported-verification-subset.md`.
- `T'First`, `T'Last` and `T'Length` of a constrained array subtype `T`
  are numbers in the scalar VC language, as those of an array object are.
- The length of an array has its range check where it is converted
  (`--verify`). `X'Length` is a universal integer: where the context
  expects a value of an integer type it is converted to that type, and
  the conversion is checked. There is now an obligation for it, at the
  attribute, which is where GNATprove reports the check: against the base
  range of the type where the length is an operand of one of the type's
  own operators (`Count < Data'Length`, `Offset + Data'Length`, `1 ..
  Data'Length`), against the subtype anywhere else (`Natural'(Data'Length)`,
  and the operand of an operator that a declaration defines, whose formal
  gives the subtype). There is none where nothing is converted -- both
  operands universal, as in `Data'Length > 0`, or a length that is a
  static value -- and none beside the check that was already there: the
  assignment's, the actual parameter's, the conversion's. See "Enumerated
  obligations" in `docs/src/supported-verification-subset.md`.
- An array has no more components than its index subtype has values, and
  the analysis knows it: `X'Length` is from zero to that number wherever
  the index subtype is an integer one with static bounds. It proves the
  check above where the type has room for them all -- 1001 components in
  the base range of `Integer`, not the 2 ** 31 an array over `Natural` may
  have -- and the checks of arithmetic written with a length.
- The base range of an integer type declared with a range of its own is
  the implementation's to choose, but it has every value of that range and
  their opposites (RM 3.5.4 (9)): a length known to be within them is
  `Proved_Safe` as an operand of the type's operators, and any other stays
  `Unproved`.
- The precondition of an operator that a declaration defines is an
  obligation, at the operator, as that of any call is: `Proved_Safe` or a
  `Definite_Error` where the precondition says so by itself, `Unproved`
  where it speaks of the operands.

### Fixed

- An operation is what its operator denotes, not what its symbol reads as
  (`FP-116`, a false-safe and a false positive). Where a declaration
  defines a function for an operator -- on a type of the program, in the
  place of a predefined operator of `Integer` or `Boolean`, inherited by a
  derived type, or as a renaming -- the operation is a call of that
  function. It was folded as the arithmetic, the comparison or the logic
  of its symbol, in the abstract interpretation and in the scalar VC
  translation, and a condition written with it narrowed its operands as
  the predefined comparison would. With a `"+"` that returns the distance
  between its operands, `pragma Assert (Integer (Two + Three) = 5)` was
  `Proved_Safe` where the value is 1; an array declared `Table (1 .. Two +
  Three)` had 5 for its last index and an index of 4 was in bounds; `Two <
  Three` was proved for a `"<"` that reverses the order; `Two = Two` for
  an `"="` that is never true, and `"/="`, its complement, with it. The
  other way, a right operand of zero was a division by zero -- a
  `Definite_Error` and a `Division_By_Zero` finding -- for a function
  `"/"` that divides nothing, and a negative exponent a
  `Known_Negative_Exponent_Failure` for a function `"**"`. Such a call
  also carried the overflow and division checks of the predefined
  operation, which it does not have. It now has no value the analysis
  knows and says nothing of its operands; what it returns is within the
  subtype of its result. On the ten corpora no finding changes, and no
  verdict on an obligation that remains: what goes is the 94 overflow
  obligations and the one division obligation that stood on such calls,
  ten of which had been proved.

### Changed

- An array that is assigned, declared with an initial value or converted
  no longer carries a range check on its value. An array has a length to
  check, not a range: the obligation was `Unsupported` or `Unproved`
  wherever it was raised, and GNATprove has none there.
- The mutation manifest has 200 seeded defects (152 in 1.8.3), and the
  proof-path evidence 79 routes over 28 producers (74 over 24). There are
  16 kinds of obligation (15).
- `tests/gnatprove_import/` and `tests/gap_ledger/`: the length check of
  the sample is now one AdaLang proves too, and the example of a check
  without a kind is a predicate check.
- `tests/run_gnatprove_differential.sh` sets GNATprove's verdicts beside
  AdaLang's on the fixtures of `FP-116` and of the length check, one check
  at a time: nothing GNATprove refuses is proved, and the length checks are
  at the same places. Its broken corpus has 24 units (22).
- The per-corpus comparisons (`benchmarks/*/compare.awk`) pair GNATprove's
  length checks with the new obligations.
- The results documents of the benchmarks are named
  `benchmarks/<corpus>/RESULTS_2026-10-09.md`; they were
  `RESULTS_2026-10-02.md`, which is the name earlier entries of this file
  give them.
- `tests/verification_pp_length_attr.adb` indexes its array by an
  enumeration type: the lower bound of the length of an array indexed by
  an integer subtype no longer needs the scalar VC translation that the
  fixture is evidence for.

## [1.8.3] - 2026-10-08

A `--verify` release in two parts. It proves more of what GNATprove proves,
with the obligations of 1.8.2: more is taken from what an expression says,
and fewer subprograms are left outside the subset. And it reads the log of
a GNATprove run on the same sources, so that one report says of every check
GNATprove proved who proved it. Four faults in the checks that were already
there are fixed (`FP-112` to `FP-115`), three of them false-safes.

Of the 15,043 checks GNATprove proves on the five fully proved corpora,
`--verify` proves 4,299 (3,536 in 1.8.2), 687 of the 2,938 preconditions
among them (479 in 1.8.2), and leaves 1,306 unsupported (2,324 in 1.8.2),
with no check it proves that GNATprove does not and no definite error on a
check GNATprove proves (`benchmarks/GNATPROVE_GAP_LEDGER.md`).
Given GNATprove's logs, it accounts for all 15,043: the 4,299 it proves
itself, 7,623 that carry GNATprove's verdict on an obligation AdaLang has
and did not decide, and 3,121 that carry it with no AdaLang obligation.
Those two figures are GNATprove's proofs, reported as GNATprove's; they are
not AdaLang's. Every preset reports, on each of the ten corpora, exactly
the findings of 1.8.2.

What to expect when upgrading:

- More obligations are `Proved_Safe`, and many that were `Unsupported` are
  now decided one way or the other: in subprograms with a named loop, a
  `goto` to a label further down or a quantified loop invariant; where a
  name is written with its package in front of it; where a named number or
  `T'Size` is used.
- Some results that 1.8.2 reported `Proved_Safe` are `Unproved`, and some
  `Definite_Error` results are gone: those that depended on `FP-112` to
  `FP-115`.
- Nothing changes in a report unless `--gnatprove-log` is given. With it,
  the JSON report has a `gnatprove` member on obligations and two new
  top-level members; a consumer that reads the members it knows is not
  affected.

### Added

- `--gnatprove-log=<file>`, with `--verify`: what GNATprove said of each
  check is set beside the AdaLang obligation that stands for it, read from
  the log of a `gnatprove --report=all --output=oneline` run on the same
  sources. GNATprove is a separate tool of AdaCore, which AdaLang Analyzer
  neither contains nor runs. The verdict is reported as GNATprove's -- a
  `gnatprove` member on the obligation, `gnatproveImport` for the counts and
  `gnatproveChecks` for every check of the log, in JSON; the counts in text
  and SARIF -- and changes nothing AdaLang reports of its own: an obligation
  left `Unproved` stays `Unproved`. Every check GNATprove proved is one of
  four things, which add up: proved by AdaLang too, an obligation AdaLang
  did not decide, no AdaLang obligation, or an obligation AdaLang calls a
  definite error. See "GNATprove's verdicts beside AdaLang's" in
  `docs/src/configuration.md`, where what the user answers for is set out:
  that the log is of the sources analyzed, most of all.
- A name written with its package in front of it is the entity it names,
  an enumeration literal or a named number as much as an object:
  `Pkg.Literal`, `Pkg.Number`. What a precondition says of
  `RFLX.CoAP.CoAP_Message.F_Ver` is said of the literal, however the next
  operand or the callee names it. Such names were outside the scalar VC
  language, which left unproved most preconditions of code that qualifies
  every name, as generated code does.
- `T'Size` is a number where `T` is a static integer or enumeration
  subtype: the `Size` its first subtype is given, or the number of bits its
  values take (RM 13.3(55), which GNAT follows). A division by
  `Byte'Size` is `Proved_Safe`, and the arithmetic written with it is
  exact. The values agree with GNAT's on 56 shapes of type; four kinds
  are left unknown, an enumeration type with a representation clause and
  the size of an object among them. See "Scalar VC language" in
  `docs/src/supported-verification-subset.md`.
- A loop or a block with a name, and an exit that names the loop it
  leaves, no longer put the subprogram outside the verification subset.
  `exit Outer when Found` inside an inner loop goes to the end of `Outer`,
  past what the body of `Outer` does after the inner loop.
- A `goto` to a label further down no longer puts the subprogram outside
  the verification subset. It is one more way into the label: what holds
  there is what holds on every way in, and what follows the `goto` is
  reached only another way. A `goto` back up to a label stays outside the
  subset, as it is outside SPARK. A loop invariant is not proved preserved
  by a body with a `goto` on the way to its end.
- A named number is its value, in the scalar VC language and in the
  abstract interpretation alike: `Value < Limit` bounds `Value` where
  `Limit : constant := 10`. The value is computed for an expression of
  integer literals, other named numbers, constants, `T'First` and
  `T'Last`, qualified expressions and the arithmetic operators; a real
  number, and a number declared with anything else, stays unknown.
  The rule checks that look for a condition which is constant as it is
  written -- `Constant_Condition`, `Unreachable_Branch` and the others of
  that kind -- do not count a test of a named number: `if Buffer_Limit = 0
  then` is how code is selected for one configuration, and is reported no
  more than it was.

### Fixed

- The checks inside the prefix of `'Old` and of `'Loop_Entry` are decided
  in the state the prefix is evaluated in (`FP-112`, a false-safe and a
  false positive). They were decided where the attribute is written: with
  `Post => Integer'(10 / Divisor)'Old <= 10 or else Divisor = 1` on a
  procedure that ends with `Divisor := 1`, the division was `Proved_Safe`
  although nothing says what `Divisor` holds on entry; with `Pre =>
  Required > 0` and a body that ends with `Required := 0`, a call
  `Positive_Only (Required)'Old` was a `Definite_Error`. The prefix of an
  `'Old` of the postcondition is now checked in the state on entry, once
  the precondition holds; that of a `'Loop_Entry` which names no loop, in
  the state of the header of the innermost loop; any other, with no state
  at all. See "Supported control flow" in
  `docs/src/supported-verification-subset.md`.
- A subtype or array bound written with the arithmetic of a modular type
  wraps as that arithmetic does (`FP-113`, a false-safe and a false
  positive). With `type Byte is mod 256` and constants of 200 and 100,
  the high bound of `Byte range 0 .. Two_Hundred + One_Hundred` was taken
  for 300 where it is 44, and any `Byte` up to 100 was `Proved_Safe` in
  range; `range 0 .. -One_Hundred` was taken for empty, and every
  assignment to it was a `Definite_Error` and a
  `Known_Range_Check_Failure` finding. Bounds written with literals alone,
  and bounds of signed types, were right. A named number declared with
  such arithmetic had the same fault -- `Sum : constant := Two_Hundred +
  One_Hundred` is 44, and `Byte'Last + 1` is 0 -- because Libadalang gives
  every operator of a number declaration as `universal_integer`; each
  operator is now taken in the type its operands give it.
- An obligation is a definite error only on the showing of a converged
  state (`FP-114`, a false positive). While a loop is iterated to its fixed
  point a state has not settled, and a definite error recorded from one
  was overwritten in the end, unless a proof of the same obligation from
  another such state was met first: the two were taken for a
  contradiction, the subprogram was given up with every obligation
  `Unsupported`, and the definite errors recorded until then stood. After
  a `for` loop with the invariant `Count = Round - 1`, `pragma Assert
  (Count >= 1)` was a `Definite_Error` though it holds whenever the loop
  runs, and the division `10 / Count` after it a definite division by
  zero.
- `True` and `False` are the literals only where the name denotes them
  (`FP-115`, a false-safe). They were recognized by their spelling, and
  neither is a reserved word: with `procedure P (False : Boolean)`,
  `pragma Assert (not False)` was `Proved_Safe` and the branch of `if False
  then` `Unreachable`, a division by zero in it included.
- A quantified expression in a `Loop_Invariant` or an `Assert_And_Cut` no
  longer puts the whole subprogram outside the verification subset. It was
  meant to be decided there as it is in an `Assert`, a `Pre` or a `Post`;
  the two pragma names were compared in a spelling they never have, and
  every obligation of such a subprogram was `Unsupported`.

### Changed

- The mutation manifest has 152 seeded defects (102 in 1.8.2).
- The project file takes the host OS from the configuration project Alire
  generates (`Alire_Host_OS`). `alire.toml` no longer declares or sets the
  `ADALANG_ANALYZER_OS` external, which said the same; a build that passed
  `-XADALANG_ANALYZER_OS=...` no longer needs to.
- `benchmarks/gnatprove_gap_ledger.py` names a check by what its message
  says before the remarks in brackets and outside the names in quotes. A
  division check that "might fail [possible fix: add precondition ...]" was
  taken for a precondition. Only checks GNATprove did not prove carry such
  remarks: no figure of the ledger changes.
- `tests/verification_unsupported.adb` and
  `tests/control_flow_graph_unsupported.adb`, the examples of control flow
  outside the subset, are a `goto` back up to a label.
- Three recorded outcomes of the seeded-defect campaign changed: two
  divisions of `tests/seeded_defects/h02.adb`, after an exit naming an
  outer loop and after a named block, from `Unsupported` to `Unproved`;
  and an assertion of `h04.adb`, from the `Definite_Error` of `FP-114` to
  `Unproved`.

## [1.8.2] - 2026-10-06

A `--verify` release that proves more of what GNATprove proves, with the
obligations of 1.8.1: what is known now carries across calls. Three
false-safes in the checks that were already there are fixed (`FP-109`,
`FP-110`, `FP-111`).

Of the 15,043 checks GNATprove proves on the five fully proved corpora,
`--verify` proves 3,536 (3,018 in 1.8.1), 479 of the 2,938 preconditions
among them (24 in 1.8.1), with no check it proves that GNATprove does not
and no definite error on a check GNATprove proves
(`benchmarks/GNATPROVE_GAP_LEDGER.md`). No finding changed in
any of the ten corpora re-run.

What to expect when upgrading:

- More preconditions are `Proved_Safe`, most of them in code whose
  contracts call functions on a record or a private object (`Has_Buffer
  (Ctx)`).
- Some results that 1.8.1 reported `Proved_Safe` are `Unproved`: the
  division, index and range checks that depended on a test which a function
  call in the same condition can undo (`FP-109`), and the preservation of a
  loop invariant about an object that a call in the loop body may write
  (`FP-111`).

### Added

- A call the scalar VC language cannot look into is a term when the callee
  is a function of its arguments: under an explicit `SPARK_Mode`, without
  `Side_Effects` or `Volatile_Function`, with no `out` or `in out`
  parameter, and known to touch no object declared outside it. What is
  known of `Has_Buffer (Ctx)` then holds wherever it is asked of the same,
  unchanged `Ctx`: the precondition of the subprogram under analysis proves
  the precondition of what it calls, and inside a precondition the operand
  before a call proves the call's own. An argument that is not a scalar is
  the value of a whole object, of a component of one, or the result of
  another such call; a function of a generic unit is a different function
  in each instance. See "Calls as terms" in
  `docs/src/supported-verification-subset.md` for when an object's value
  is taken to have changed.
- A procedure call whose effects are known, from the summary of the
  callee's body or from its `Global` aspect, no longer drops every symbolic
  fact. What is known of a scalar declared in the subprogram under analysis
  that the call does not write still holds after it: `Offset + Remaining =
  Length` survives a call that names neither, in straight-line code and as
  a loop invariant.
- A condition that holds is assumed operand by operand. One operand the
  scalar VC language cannot express no longer costs the others.
- The postcondition of a callee is assumed after a procedure call, of the
  object the call wrote and of the scalars it was given that it cannot have
  changed: `Reset (Ctx)` with `Post => Has_Buffer (Ctx)` gives the next call
  its precondition, and a loop invariant is preserved by the call that
  re-establishes it. See "The postcondition of a callee" in
  `docs/src/supported-verification-subset.md` for the formals it is assumed
  of and for the calls after which nothing is assumed.

### Fixed

- What a condition establishes about an object no longer survives a
  function call in the same condition that may change the object
  (`FP-109`, a false-safe). In `Divisor > 0 and then Reset and then 10 /
  Divisor > 1`, where `Reset` sets `Divisor` to zero, the division was
  `Proved_Safe`; so was a division in the branch that such a condition
  guards, after an assertion of it, and in the body of a loop it controls.
- The symbols given to the solvers are named after the file of the object
  they stand for as well as its line and column (`FP-110`, a false-safe).
  An object of a body declared at the position where the specification
  declares another was the same symbol, and what a precondition says of
  one parameter was taken for the other.
- The proof that a loop invariant is preserved, and that a loop variant
  progresses, takes into account what the calls in the loop body change
  (`FP-111`, a false-safe). After `pragma Loop_Invariant (Kept > 0)`, a call
  `Lower (Kept)` in the body left the invariant `Proved_Safe`.

### Changed

- `tests/run_verification_mutations.sh` analyzes a package-body fixture
  together with its sibling specification, as
  `tests/run_proof_path_evidence.sh` does. The mutation manifest has 102
  seeded defects (61 in 1.8.1).

### Known limitations

- One loop invariant of the Tokeneer corpus that GNATprove proves and 1.8.1
  reported preserved is `Unproved`: the loop calls a procedure nested in the
  same subprogram, after which nothing is kept.
- Nothing is known of the result of a function term, not even its subtype,
  nor of how it is defined: a call is not related to the expression function
  body it stands for, and the predicate of an object's type is not assumed.
  Most of the preconditions still `Unproved` in the RecordFlux code of the
  CoAP-SPARK corpus need both.
- An operand of a postcondition with `'Old` is not assumed after a call.

## [1.8.1] - 2026-10-05

A `--verify` release that narrows the distance to GNATprove, measured check
by check. Three obligation kinds are new: termination, and the data and
flow dependencies of `Global` and `Depends` aspects. Expression functions
are verified as subprograms, and the checks inside preconditions and
postconditions, the range check on an actual parameter, the bounds of a
slice and the initialization of `out` parameters and `Output` globals are
obligations where GNATprove has a check. Three faults are fixed in the
checks that were already there; two of them, `FP-107` and `FP-108`, are
false-safes.

Of the 15,043 checks GNATprove proves on the five fully proved corpora,
`--verify` proves 3,018 (467 in 1.8.0) and has an obligation for 11,922
(6,903 in 1.8.0), with no check it proves that GNATprove does not and no
definite error on a check GNATprove proves
(`benchmarks/GNATPROVE_GAP_LEDGER.md`). No finding changed in
any of the ten corpora re-run.

What to expect when upgrading:

- `--verify` reports more obligations in every code base, most of them
  `Unproved` or `Unsupported` where 1.8.0 raised nothing: its totals are not
  comparable with those of 1.8.0. The `kind` of an obligation in the JSON
  and SARIF reports has three new values, `termination`,
  `data-dependencies` and `flow-dependencies`.
- The termination obligation is raised for every function that is not
  under `SPARK_Mode => Off`, in SPARK code or not.
- A `flow-dependencies` obligation is always `Unproved`: no route proves a
  `Depends` aspect yet.
- Some range checks that 1.8.0 proved are `Unproved` (`FP-107`), and
  `Known_Range_Check_Failure` reports a value stored out of the range its
  target is declared with.

### Added

- `--verify` raises an initialization obligation for each `out` parameter
  at its subprogram's normal exit: proved when every path that returns has
  assigned the whole parameter or passed it to a callee that always writes
  it, `Unproved` otherwise. It is located at the parameter in the
  declaration the caller sees. GNATprove agrees on every parameter of the
  two fixtures added to the differential test for it.
- An initialization obligation carries a `subject` in JSON: the declaration
  of the object it is about.
- `--verify` raises a range-check obligation for the bounds of a slice
  `A (L .. H)`, located at `A` as GNATprove's is: proved when both bounds
  are within the bounds of `A`, by the same routes as an index check, or
  when the slice is known to be null; `Unproved` otherwise, and when the
  slice is given by a subtype name or a `'Range`. GNATprove agrees on every
  slice of the two fixtures added to the differential test for it.
- `--verify` raises a range-check obligation for an actual parameter,
  located at the actual as GNATprove's is: its value must fit the subtype
  of an integer formal on the way in, and what an `out` or `in out` formal
  gives back must fit the subtype of the actual. It is raised only where
  the check is needed: not when the receiving subtype has every value of
  its type (a modular type, a predefined integer type), nor when the form
  of the actual alone says it fits, as a compiler works it out. The way in
  is proved, refuted or left `Unproved` as an assignment is; the way back
  is `Unproved`. GNATprove agrees on every actual of the two fixtures added
  to the differential test for it; six mutations, and the three seeded
  parameter-passing defects that raised no obligation now raise one.
- `--verify` has a `termination` obligation: that a subprogram returns. It
  is raised where SPARK requires it, for each function and for each
  procedure that has the aspect `Always_Terminates` or is declared in a
  package that has it, at the name in its first declaration, which is where
  GNATprove reports its check. It is proved when the body is seen to return:
  no loop but a `for` loop over a range or an array, no recursion, direct or
  through what it calls, and nothing called but subprograms seen to return
  in the same way from their own bodies. Everything else is `Unproved`; the
  analysis never says a subprogram does not terminate. It is stricter than
  GNATprove in one respect: a caller of a subprogram that is not shown to
  return is not proved, where GNATprove assumes the callee returns.
  GNATprove agrees on every subprogram of the two fixtures added to the
  differential test for it; six mutations.
- `--verify` has a `data-dependencies` obligation for a `Global` aspect:
  that the subprogram reads and writes no object declared outside it that
  the aspect does not allow. It is raised at the aspect, where GNATprove
  reports its check, and it is the same check: what is read must be listed,
  with a mode other than `Proof_In` unless it is read in assertions only;
  what may be written must be listed as `Output` or `In_Out`; an entry the
  body does not use does not fail it. It is proved from an
  over-approximation of what the body touches, including the effects of
  what it calls, by their own aspect or, when they have none, by their
  body, and is `Unproved` as soon as the effects of a callee are not known.
  A constituent is accepted under the state abstraction it belongs to.
- A global of mode `Output` has an initialization obligation at its name in
  the `Global` or `Refined_Global` aspect, decided as that of an `out`
  parameter is.
- `--verify` has a `flow-dependencies` obligation for a `Depends` aspect,
  at the aspect. No route proves it yet: it is `Unproved` wherever it is
  raised, and `Depends_Contract_Mismatch` reports a wrong one as before.
- GNATprove agrees on every aspect of the two flow-contract fixtures added
  to the differential test, which now also runs GNATprove's flow analysis
  on them; seven mutations.
- `--verify` verifies an expression function as a subprogram, wherever it
  is declared: its expression is checked from the subtypes of its
  parameters and what its precondition says, and its postcondition at the
  exit. Until now only a subprogram body was verified; an expression
  function at package level raised no obligation at all, and one nested in
  a subprogram was checked with no state.
- The checks inside a precondition and a postcondition are obligations of
  their own, with a final verdict: the precondition is evaluated on entry,
  before anything is known beyond the subtypes of the parameters, the
  postcondition at the normal exit. A call there has its precondition
  checked, under the guard that stands before it. Where the subprogram is
  outside the verified subset these obligations are `Unsupported`, as those
  of its body are, and no longer missing.
- GNATprove agrees on every check of the two fixtures added to the
  differential test for both; four mutations.
- The gap ledger (`benchmarks/gnatprove_gap_ledger.py`) pairs GNATprove's
  one "initialization of X" check per object with AdaLang's obligations
  about that object. Of the 15,043 checks GNATprove proves on the five fully
  proved corpora AdaLang now proves 3,018 (467 before) and has an obligation
  for 11,922 (6,903 before), still with no disagreement in either direction.

### Fixed

- A check on an operation that is never evaluated is no longer made as if
  it were (`FP-106`). With `Count` known to be zero, `Count > 0 and then
  Total / Count > 1` was reported as a division by zero, by
  `Division_By_Zero` and as a definite error under `--verify`; so were an
  indexing or a conversion behind such a guard (`Known_Index_Check_Failure`,
  `Known_Range_Check_Failure`). The right operand of `and then` and of
  `or else` and the dependent expressions of an `if` expression are now
  checked in the state their condition leaves, and not at all where that
  state says they are never evaluated; the same goes for a dependent
  expression of a `case` expression and a `case` statement alternative that
  the selector does not select, and for the predicate of a quantified
  expression and the body of a `for` loop over a range known to be empty.
  `=` and `/=` are decided between two objects known to have one and the
  same value. Under `--verify` such operations are `Unreachable`, and a
  check that a guard protects is now proved: the division in `Divisor > 0
  and then Total / Divisor > 1`, the indexing in `(if Position in 1 .. 4
  then Table (Position) else 0)`. Found by probing the existing checks
  before adding a new one; GNATprove proves every check of the fixture that
  the analyzer called a certain failure.
- A range check is made against the constraint the declaration of the
  target adds to its type (`FP-107`, a false-safe). After `Held : Integer
  range 1 .. 5`, the assignment `Held := Wide` of any `Integer` was proved
  under `--verify` and `Held := 9` was not reported by
  `Known_Range_Check_Failure`: the check looked at `Integer` alone. The same
  held for a record component and for the components of an array declared
  with a range, for `Kept : Small range 2 .. 3` (where `Kept := Small
  (Cast)` was proved), and for an assignment through a renaming, checked
  against the subtype mark of the renaming instead of the subtype of the
  renamed object. The check now uses the range the declaration gives and is
  `Unproved` when its two bounds are not both known. Expect checks that
  were proved to become `Unproved`, and new `Known_Range_Check_Failure`
  findings where a value known to be out of that range is stored.
- Under `--verify`, a nested expression function, the default expression of
  a record component or of a nested subprogram's parameter and a task or
  entry body are no longer checked in the state at their declaration
  (`FP-108`, a false-safe and a false positive). A division by an enclosing
  object was proved when the object was non-zero where the function is
  declared and zero where it is called, and reported as a certain failure
  the other way round. Such code is evaluated later, in a state the pass
  over the enclosing subprogram does not know; its checks are now decided
  with no state, as GNATprove decides them.

## [1.8.0] - 2026-10-05

A coding-standard release: 175 opt-in checks take the catalogue from 127
to 302 and give every one of GNATcheck's 212 general-purpose rules a
counterpart, checks can take parameters, names of imported projects
resolve, and a project's preprocessing switches are applied. The checks
answer to GNATcheck's rule names as well as their own. The presets enable
the checks they did; on code split across projects the existing checks and
`--verify` see more than before (`FP-102`), and an empty `when others`
handler is reported once where two checks used to report it. All GNATcheck
corpus comparisons were re-run, and the analyzer side of the GNATprove
comparisons: zero possible
unsoundness and zero false positives wherever GNATprove is an oracle.

### Added

- 175 opt-in coding-standard checks, taking the catalogue from 127 to 302:
  naming conventions (`Identifier_Casing`, `Identifier_Prefixes`,
  `Identifier_Suffixes`), layout and comments, restricted constructs,
  positional associations, object-oriented design, representation items
  and address overlays, complexity and size limits, and "this can be
  written more directly" suggestions. No preset enables them, so
  `--recommended`, `--spark`, `--verify`, `--automotive` and `--do178c`
  report exactly what they did; a project selects the ones its coding
  standard requires with `-checks=`.
- `-rule-param=<check>.<name>=<value>` sets a named parameter of one check:
  a limit (`Maximum_Subprogram_Lines.n`), a scheme
  (`Identifier_Casing.type`), or a comma-separated list
  (`Forbidden_Attribute.forbidden`). Checks that state a project convention
  report nothing until their parameters are set.
- Each new check is paired with a GNATcheck rule and follows its behaviour.
  With them, every one of GNATcheck's 212 general-purpose rules has an
  AdaLang counterpart (its 123 `kp_*` compiler known-problem detectors are
  out of scope). Every pairing was compared with GNATcheck by file and
  line on the check's fixtures, on this repository's other test fixtures
  and on the analyzer's own sources. `docs/src/gnatcheck-rule-comparison.md`
  lists them, including the one deliberate difference
  (`Declaration_In_Block` follows GNATcheck's manual where GNATcheck's
  implementation does not).
- Four of the new checks look beyond the unit being walked.
  `Unavailable_Body_Call` reports calls to a subprogram whose body is not
  among the sources, and `Deeply_Nested_Inlining` chains of inlined calls
  deeper than `n`. `Integer_Type_As_Enumeration` and `Same_Instantiation`
  compare every analyzed source with every other, in a pass after the
  per-file walk, and take uses in the sources of imported projects into
  account.
- Three of the new checks report what GNAT detects: `Compiler_Warning`,
  `Compiler_Style_Check` and `Compiler_Restriction`, selected by the
  `options` (`-gnatw` or `-gnaty` letters) and `restrictions` parameters.
  The sources are compiled for semantic checks only, in a temporary
  directory; these checks need GNAT on the path, and gprbuild when a
  project file is given.
- A check can be named by the GNATcheck rule it is paired with, wherever a
  check name is accepted and without regard to case:
  `-checks=positional_parameters`, `+RPositional_Parameters`,
  `-rule-param=maximum_parameters.n=6`. All 212 general-purpose GNATcheck
  rule names are known; a rule that is several checks here
  (`null_paths`) selects them all. `-list-checks` shows the rule names each
  check answers to. Findings keep the check's own name.
- `benchmarks/gnatprove_gap_ledger.py` accounts for every check GNATprove
  proves on a corpus and what `--verify` does at that place; the first
  ledger is `benchmarks/GNATPROVE_GAP_LEDGER.md`. On the five
  fully proved corpora GNATprove proves 15,043 checks: AdaLang proves 467
  of them, has an undecided obligation for 6,436 and none for 8,140.

### Changed

- The precision corpus grows from 345 to 609 cases: a finding and a clean
  fixture for every new check that runs without parameters, and one
  regression case from the corpus runs.
- An empty `when others` handler is reported once when both
  `Empty_Exception_Handler` and `Exception_Swallowed` are enabled, by
  `Exception_Swallowed`. Both used to report it, with `--recommended` among
  others. `Empty_Exception_Handler` alone still reports every empty handler.

### Fixed

- With a project file (`-P`), names that denote entities of an imported
  project now resolve (`FP-102`). The analyzer looked up units only among
  the root project's own sources, so on a code base split across projects
  every check that needs a type or a declaration went quiet, and
  `skippedChecks` grew large (10,823 on gnatcoll-core, now 55). The sources
  of imported projects are added to the name lookup; they are still not
  analyzed. Found by running the coding-standard checks against GNATcheck
  on the benchmark corpora, where gnatcoll-core went from 13,007 to 19,903
  of GNATcheck's 19,916 findings.

  This changes results on multi-project code for the existing checks too:
  more calls resolve, so `Dead_Store`, `Exception_Propagation`,
  `Missing_Global_Contract` and others report findings they could not see
  before. `--verify` results on such code change for the same reason:
  re-running the analyzer side of the GNATprove comparisons in
  `benchmarks/` keeps zero possible unsoundness and zero false positives,
  with nine more matched pairs on coap_spark and one more on CubedOS,
  where the `Unsupported` obligations drop from 667 to 32.

- With a project file, sources that use the GNAT preprocessor are now
  analyzed (`FP-103`). The preprocessing the project asks for with
  `-gnateD` and `-gnatep` switches is applied when the sources are read;
  before, such a file failed to parse and no check ran on it. Lines that
  preprocessing leaves out are blanked, so findings keep their positions.
  On Tokeneer this adds 294 findings that GNATcheck reports too. The units
  of such files are also found from other units: Libadalang's provider
  over a list of files leaves out the files that do not parse as they
  stand.
- `Constant_Condition` no longer reports a condition on an object that a
  call in the initial value of a later declaration writes through an `out`
  or `in out` parameter (`FP-105`).
- A proof obligation or finding is reported in the file its node is written
  in (`FP-104`). An obligation of a contract, which is written in the
  specification and evaluated while the body is verified, used to carry the
  body's file name with the specification's line. The stable identifiers of
  those obligations change. With the fix 949 more obligations pair with a
  GNATprove check on the benchmark corpora, and the matched pairs go from
  2,392 to 2,871, still with no possible unsoundness and no false positive.

### Known limitations

- On the ten external benchmark corpora, GNATcheck confirms 99.7% of the
  new checks' 93,771 findings in the files both tools analysed, and the new
  checks report 99.8% of GNATcheck's 93,631 (`benchmarks/README.md`).
- A source with preprocessor directives that is given without a project
  file does not parse and is not analyzed.
- GNATcheck also reports inside the instances of generic units; the new
  checks do not follow instantiations.
- `Integer_Type_As_Enumeration` and GNATcheck's rule both depend on which
  sources are loaded, and GNATcheck loads more: 15 findings on three
  corpora have no GNATcheck counterpart for that reason.
- `Missing_Header` and `Actual_Parameter` were not compared with GNATcheck:
  the local GNATcheck build did not accept their parameters on the command
  line.
- `quality/corpus_exercise_coverage.tsv` covers the preset runs only, so it
  lists the new checks as not exercised although the GNATcheck lane ran
  them.

## [1.7.0] - 2026-10-03

A `--verify` precision release: one false `Definite_Error` fixed and two
additions to what array bounds are known. All eleven benchmark corpora were
re-run: zero possible unsoundness and zero false positives wherever
GNATprove is an oracle, and nothing that was `Proved_Safe` stopped being so
(`quality/external_corpus_findings.md`).

### Fixed

- `--verify` no longer loses what it knows about related objects after an
  `if` whose branch holds two or more statements (`FP-101`). The fixed
  point visited the statements after such an `if` before its branches had
  been joined, and the second visit joined its state with the first instead
  of replacing it, which gave every object the two disagreed on a value of
  its own. After `Y := X + 1; X := X + 1;` the condition `Y = X` was then
  not known to hold: its `else` branch looked reachable and a division by
  `N - N` there was a `Definite_Error`, although it can never run. A node
  that only one edge leads to now takes exactly the state that edge
  carries. Found by the seeded-defect probe `h07`; five of its marked safe
  divisions that were `Unproved` are now `Proved_Safe`.

### Added

- Symbolic array bounds for every dimension. `A'First (2)`, `A'Last (2)`,
  `A'Length (2)` and `A'Range (2)` of an object whose bounds no declaration
  fixes are symbols of their own, so an index into the second dimension of
  an unconstrained formal proves from a precondition, a guard or a loop
  over that dimension, as one into the first already did. The dimension
  must be written as an integer literal.
- An object of an unconstrained array subtype has the bounds of its initial
  value when that is a string literal or another array object whose bounds
  are known: `Word : constant String := "abcd";` is `1 .. 4`, and an index
  outside it is a `Definite_Error`.

### Changed

- `tests/run_performance_smoke.sh` takes its default limit from the size of
  the analyzer's own source, which is its workload: 0.55 ms for each line,
  and at least 15 s. `ADALANG_MAX_SMOKE_SECONDS` still overrides it.
- The proof-path evidence has 63 routes over 20 producers.

## [1.6.2] - 2026-10-02

Corrective release for 1.6.1. Running 1.6.1 on all eleven benchmark corpora
found a severe `--verify` slowdown on large projects and two false
`Definite_Error` results, all introduced by 1.6.1. No false-safe result is
involved: every `Proved_Safe` result of 1.6.1 stands.

### Fixed

- `--verify` run time on large projects, which 1.6.1 made much worse. To
  decide whether a function called in an expression may change state
  (`FP-093`), 1.6.1 reads the callee's body and the bodies it calls, four
  levels deep, and did so again at every call site. The work grew with the
  fourth power of the number of calls in a body: the AWS verify lane (348
  files) took 159 s with 1.6.0 and 39 minutes with 1.6.1; it now takes
  69 s. The answer is worked out once for each callee and depth in a unit,
  and the walk of a callee body stops at the first such call.
- `--verify` starts far fewer solver processes. A query whose text was
  already answered in the same run is not sent again (the fixed point
  evaluates a node several times, and 65% of libkeccak's solver runs
  repeated an earlier one), and Z3 no longer runs when CVC5 has already
  given an answer other than UNSAT, since only an UNSAT answer from both is
  ever used. libkeccak: 18,670 solver processes with 1.6.1, 3,418 now.

  Neither change alters a result: the reports for AWS, libkeccak and
  gnatcoll-core are byte-identical to 1.6.1's.
- The actual of a function's `out` parameter is no longer reported as
  read uninitialized after the call (`FP-099`, a false positive introduced
  in 1.6.1). In `if Decode (Input, C) then Result := C;` the read of `C`
  was a `Definite_Error`: the call's effect on the actual's value was
  modelled, but not that the call may initialize it. The read is now
  `Unproved`. Found by the corpus refresh, on AWS.
- An initial value whose computation always overflows no longer gets a
  second `Definite_Error` for the range check that would follow
  (`FP-100`, also introduced in 1.6.1): the check is never reached.
  `X : constant Natural := Ident (Integer'Last) + 1;` reports the overflow
  only. Found by the corpus refresh, on the SPARK testsuite.

### Added

- `tests/run_seeded_defects.sh`, part of `tests/run_all.sh`: the fifteen
  seeded-defect probe programs that found the 1.6.1 false-safes, now under
  `tests/seeded_defects/`. A marked defect reported `Proved_Safe` or
  `Unreachable` fails the gate, and `quality/seeded_defect_outcomes.tsv`
  pins the outcome of all 406 marked lines.

### Changed

- Re-ran all eleven benchmark corpora, including both lanes of the seven
  GNATprove-oracle SPARK corpora; results are in each
  `benchmarks/<corpus>/RESULTS_2026-10-02.md`. Zero possible unsoundness
  and zero false positives on every corpus with an oracle. The five
  fully-proved corpora now give 2,366 matched obligations (2,277 before):
  coap_spark gains 89 pairs from the precondition obligations `FP-096`
  added.

## [1.6.1] - 2026-10-02

Corrective release. Eleven false-safe results in `--verify` are fixed. Each
reported an obligation `Proved_Safe` that a legal execution can violate.

**Affected versions.** Every release up to and including 1.6.0 that offers
`--verify`. In those versions a `Proved_Safe` result is not trustworthy for
the obligations listed under Fixed below: index and range checks on arrays
or subtypes whose bounds are not statically known, any obligation in a
subprogram that contains a loop (in particular one over an empty range) or
modular arithmetic, and any obligation that depends on an object that is
renamed, overlaid, volatile, atomic, aliased, written through an expanded
name, or changed by a function, a controlled operation or a default
initializer. Re-run `--verify` with 1.6.1 before relying on such results.
Rule findings without `--verify` are not affected.

The defects were found by seeded-defect probing: small programs in which a
marked check really fails. Proved-safe counts change as a result:
index checks on unconstrained array parameters, range checks against a
subtype with a bound that is not known, and facts about globals across calls
to functions with side effects no longer prove unless one of the sound paths
below applies.

### Fixed

- `X not in S`, where `S` is a subtype with a `Static_Predicate`,
  `Dynamic_Predicate` or `Predicate`, is no longer treated as "outside the
  range of `S`" (`FP-086`). A value inside the range but excluded by the
  predicate was assumed impossible.
- A subtype or array bound that reads a variable keeps its elaboration-time
  meaning (`FP-087`). Previously the bound was re-evaluated with the
  variable's current value, so assigning the variable later widened the
  subtype.
- Index and range checks are decided only against bounds that a declaration
  fixes (`FP-088`). Previously an array with no statically known bounds --
  a `String` parameter, an `array (1 .. N)`, even an object declared
  `String (1 .. 10)` -- was checked against its index subtype, a target
  range with one unknown bound was proved from the other bound alone, and
  `X'First` of an unconstrained array was taken to be its index subtype's
  first value.
- Two `Character` values are no longer provably equal (`FP-089`).
- A variable changed on some iterations of a loop is no longer confined to
  its pre-loop value after the loop (`FP-090`). The solver path kept the
  bounds of the first visit of a merge point.
- Modular arithmetic wraps (`FP-091`). `N + 1` for a `mod 256` value was
  taken to be nonzero; it is zero for `N = 255`.
- No fact is kept about an object that can change without being named:
  one written or read through a renaming or an address overlay, or one that
  is volatile, atomic, imported, exported or aliased (`FP-092`).
- A function called inside an expression is no longer assumed to change
  nothing (`FP-093`). Unless it is known to be free of side effects, what
  it may write is forgotten before the expression is evaluated.
- Controlled types and record defaults that call functions are accounted
  for (`FP-094`): a subprogram that declares or assigns such an object
  keeps no fact about objects declared outside it.

- An expanded name (`Pkg.Obj`, `Subp.Local`) is the object it denotes
  (`FP-097`). A write through one no longer leaves the fact held under the
  direct name in place.
- A loop over an empty range, or any other path the interval analysis
  finds infeasible, no longer makes every later obligation provable
  (`FP-098`).
- Under `--verify`, rule findings are reported only from converged states
  (`FP-095`). A division after a loop was reported as a division by a known
  zero, and `while` conditions as constant, from the values before the
  loop.
- Calls to a subprogram completed by a null procedure or an expression
  function are checked against the precondition on its declaration
  (`FP-096`); they had no precondition obligation.

### Added

- `--verify` proves an index check when the index is the parameter of a
  `for` loop over the indexed object's own range (`for I in A'Range`,
  `A'Range (N)` or `A'First .. A'Last`), whatever the object's bounds are
  (new `index-own-range` proof path).
- `--verify` proves an index into an array whose bounds no declaration
  fixes when the index is shown to lie between the object's own `'First`
  and `'Last` (new `index-symbolic-bounds` proof path): from a precondition
  such as `I in A'Range`, a guard, `A'Length`, or a loop over
  `A'First .. A'Last - 1`. `A'First`, `A'Last` and `A'Length` of such an
  object are now terms the provers can reason about.
- Package-qualified globals are tracked like directly visible ones.
- A precondition is evaluated in the caller's state, so one that reads a
  global can be decided.
- The symbolic state survives an assignment whose value cannot be
  translated (only the destination becomes unknown), a write to an array
  element, and calls to predefined attribute functions such as `T'Pos`;
  each of these used to discard everything known.
- Membership tests narrow intervals: `Pre => X in 1 .. 5`, `if X in Small`,
  and `if X not in 0 .. 3` now give `X` a range on the abstract path, as
  comparisons already did. Obligations that needed the external provers for
  this now prove without them.
- Range and index targets resolve `T'First`/`T'Last`, named numbers,
  constants declared outside the subprogram, modular types, 64-bit integer
  types, and index constraints on objects and array subtypes. `for` loop
  parameters over a subtype, `T'Range` or `A'Range` of an object with
  declared bounds get that range.

- A function's `SPARK_Mode` is also taken from a `pragma SPARK_Mode` written
  before its compilation unit, and from the configuration pragmas of the
  project it belongs to (`Compiler'Local_Configuration_Pragmas`,
  `Builder'Global_Configuration_Pragmas`). A function in SPARK, or in a
  unit declared `Pure`, is treated as free of side effects, so a call to it
  no longer discards what is known about other objects.

### Changed

- An index outside an object's own static index constraint (`Buffer (20)`
  for `Buffer : String (1 .. 10)`) is now a `Definite_Error`, and reported
  by `Known_Index_Check_Failure`; it was previously `Proved_Safe`.
- The proof-path evidence has 62 routes over 20 producers.
- SPARKNaCl and libkeccak were re-run with this release: zero possible
  unsoundness and zero false positives against the GNATprove oracle. The
  `benchmarks/<corpus>/RESULTS_2026-09-30.md` files still describe 1.6.0;
  the other nine corpora have not been re-run yet.

## [1.6.0] - 2026-09-30

Minor release. `--verify` now applies contracts written on a separate spec
to the subprogram body, and proves discriminant checks; the proof-path
evidence gains a second tranche covering the remaining discriminant, join,
exception, composite/access and spec-contract sub-boundaries (48 routes
over 18 producers in `quality/proof_path_evidence.tsv`). Obligations of a
subprogram whose analysis fails partway are now `Unsupported` rather than
`Unreachable`.

### Added

- `--verify` proves a discriminant check when the prefix object's own
  static discriminant constraint selects the variant that declares the
  component (new `discriminant-static-constraint` proof path). Without
  `--verify` such accesses stay `Unproved`.
- Loop-invariant preservation and loop-variant obligations that exceed the
  branch budget (a third independent conditional on one path) now carry
  `branch-budget-exceeded` provenance naming the blocking condition.

### Fixed

- `Known_Discriminant_Check_Failure` no longer reports a valid component
  access when the discriminant constraint is a named constant or a variant
  choice is a subtype name (`FP-083`).
- `--verify` no longer reports obligations as `Unreachable` when a
  subprogram's fixed-point run fails partway; they are `Unsupported`
  (`FP-084`).
- `--verify` now applies preconditions and postconditions written on a
  separate spec to the subprogram body. Previously they never narrowed the
  body's parameters, leaving provable checks in every package-level
  subprogram `Unproved` (`FP-085`). A contract is carried across only when
  the spec conforms to the body parameter by parameter, so a same-name
  overload's contract is never applied.

### Changed

- Re-ran all eleven benchmark corpora from fresh checkouts, including both
  lanes of the seven GNATprove-oracle SPARK corpora; results are in each
  `benchmarks/<corpus>/RESULTS_2026-09-30.md`. Zero possible unsoundness
  and zero false positives on every corpus with an oracle.

## [1.5.3] - 2026-09-24

Patch release. Sixteen precision and robustness fixes, found by extending
the GNATcheck oracle comparison to GNAT's own compiler warnings and style
checks (`benchmarks/README.md`, "Compiler-warning and style-check pairs")
and by correcting two comparison-harness defects that had hidden results.

### Fixed

- `Unused_With_Clause` no longer flags withs of package renamings (such as
  `GNAT.OS_Lib`) or generic instances used through a `use` clause, nor ones
  whose use-visible names Libadalang cannot resolve (`FP-069`); and enabling
  it no longer abandons a whole file on a Libadalang property error, which
  silently dropped every other check's findings there (`FP-078`).
- `Dead_Store` no longer treats a write through an access-typed local as a
  write to the local (`FP-070`), flags calls whose callee applies
  `pragma Inspection_Point` (key-wiping `Sanitize` calls, `FP-072`), or
  ignores a later read through a variable index after a slice write
  (`FP-073`).
- `Dead_Store` and `Overwritten_Assignment` now see reads by nested
  subprograms (`FP-071`) and skip deliberately named sinks such as `Dummy`,
  `Ignored` or `Unused`, following GNAT's convention (`FP-075`).
  `Overwritten_Assignment` no longer counts an unreachable later write, or
  one past an early `return` through which an `out` value reaches the
  caller, as an overwrite (`FP-067`).
- `Unreachable_Code` is no longer reported when disabled but
  `Overwritten_Assignment` or `Repeated_Statement` is enabled (`FP-068`).
- `Missing_Overriding_Indicator` no longer flags a body whose separate
  declaration already carries `overriding` (`FP-074`).
- `Wrong_Parameter_Mode` now sees writes through a `for ... of` loop element
  (`FP-076`) and no longer advises changing modes fixed by overriding or by
  an `'Access` or generic-actual binding (`FP-077`).
- `Identical_Case_Alternative` now also checks case expressions, not only
  case statements, matching `Identical_Branches`' coverage of if-expressions
  (`FP-079`).
- A Libadalang resolution failure in a helper's declarations escaped its
  exception handler: with `Non_Short_Circuit_Condition` enabled, an
  unresolvable operand type in an `if` condition dropped every other check
  on that `if` statement (`Identical_Branches`, `Duplicate_Condition`,
  `Empty_If_Body`, `Unreachable_Branch`). Twelve helpers with the same
  shape are fixed (`FP-080`).
- Any call with a positional argument made `Non_Short_Circuit_Condition`
  and `No_Dispatching_Call` raise internally, silently skipping every later
  check on the enclosing `if`/`elsif`/`while` statement or call
  (`FP-081`).
- A resolution failure in one check no longer skips the other checks on
  the same node: each check now has its own handler. With all checks
  enabled this recovers 114 findings on gnatcoll-core alone (`FP-082`).

### Changed

- The GNATcheck oracle comparison pairs fourteen more checks, twelve of them
  through GNATcheck's `Warnings` and `Style_Checks` rules; 56 checks now
  carry an independent-tool cross-check (was 44).
  `tests/run_tool_function_evidence.sh` now also requires every claimed
  GNATcheck pairing to be in `benchmarks/gnatcheck_rule_map.tsv`.
- GNATcheck oracle comparison harness: the Ada_Drivers_Library runner split
  each extra GNATcheck pass at spaces (an indented `IFS` value), so none of
  the fourteen new pairs was ever checked there; GNATcheck's
  `Duplicate_Branches` now runs with `min_stmt=1,min_size=1` (its defaults
  hid every pair on all ten corpora), and it and `Same_Tests` are matched on
  the line they name as the duplicate, the one AdaLang reports.

## [1.5.2] - 2026-09-22

Patch release. `Null_Statement` flagged every `null;` statement
unconditionally, including the sole-statement idiom Ada requires for a
deliberate no-op (`exception when X => null;`, a single-choice
`when K => null;` case branch, an empty `if`/loop body) and a labeled null
used as a `goto` target -- both cases GNATcheck's own
`Redundant_Null_Statements` rule explicitly exempts. Found while triaging
the AWS corpus's GNATcheck oracle comparison (`benchmarks/README.md`):
despite being a "Direct" rule pair, the two tools' findings never landed on
the same line, and every sampled AdaLang-only finding was exactly that
idiom -- already judged, on its own more specific terms, by
`Empty_Exception_Handler`, `Null_Case_Alternative`, and `Empty_Then_Body`.

### Fixed

- `Null_Statement` no longer flags a `null;` that is the sole statement in
  its enclosing sequence, or immediately preceded by a label; a `null;`
  sitting alongside other, real statements is still flagged as genuine
  redundant padding (`FP-066`).

## [1.5.1] - 2026-09-21

Patch release. The 1.5.0 release as indexed by Alire (commit `f3fb5da`)
still had `Analyzer_Version` hardcoded to `1.0.0`, so `--version`, the JSON
`toolVersion` and the SARIF `tool.driver.version` under-reported the
release. 1.5.1 is the first indexed release that reports its own version.

### Fixed

- `Analyzer_Version` now matches `alire.toml`, so `--version`, JSON
  `toolVersion` and SARIF `tool.driver.version` report the real release.

### Added

- SARIF results carry `properties.severity` and `properties.quality`,
  mirroring the JSON report, so consumers can tell a Blocker from a High
  finding (SARIF `level` only has error/warning/note).

## [1.5.0] - 2026-09-10

Tool-qualification-support evidence. Three new machine-checked bodies of
validation evidence -- a per-check tool-function and tool-error register, a
corpus exercise-coverage table, and operator/type/join/exception
sub-boundary routes for the `--verify` proof engine -- plus a stale-path fix
in the two profile evidence gates. No analyzer behaviour change; the bump is
for the new user-facing evidence artifacts and documentation.

### Added

- Tool-function validation evidence: `quality/tool_function_evidence.tsv`
  maps every one of the 127 `Rule_Kind` checks to its documented function,
  an assurance `class` (which fixes the effect direction of a tool
  malfunction), an `independent oracle` value (`gnatcheck-comparison`,
  `gnatprove-differential`, or `none`), and a positive + negative
  validation invocation. `tests/run_tool_function_evidence.sh` keeps the
  manifest exactly aligned with the catalogue, re-runs every invocation one
  check at a time, and regenerates the new
  [tool-function validation evidence](https://mmartign.github.io/AdaLang_Analyzer/tool-qualification-support.html)
  page from it. This is validation evidence and the per-class tool-error
  analysis a project would build a qualification argument on; it is not a
  qualification argument and supports no EN 50128 §6.7 tool-classification
  claim.
- `--verify` proof-path sub-boundary evidence: 14 new routes in
  `quality/proof_path_evidence.tsv` (23 -> 37), each with new
  `tests/verification_pp_*.adb` fixtures verified against real analyzer
  output, covering the scalar VC sub-boundaries within the existing
  producers -- individual operators (`*`, unary/Boolean connectives,
  relational comparison, non-zero `/`/`mod`/`rem`, unsupported `**`), scalar
  types (bounded subtype, enumeration, modular, `'Length` fallback with its
  unsupported `'First`/`'Last` edge), branch and case joins (fact survival
  vs. dropped conflicting binding), and the exception-handler edge (before a
  `raise`, and on the non-exceptional path through a handler-bearing block).
  No analyzer source change: every route cites a producer tag that already
  exists in `flow_interp.adb`. Partly discharges assurance-model
  remaining-work item 1.
- Corpus exercise coverage: `quality/corpus_exercise_coverage.tsv`, derived
  from `benchmark-results/*/adalang-*.json` by
  `tests/gen_corpus_exercise_coverage.py`, records per check whether a
  benchmark preset run enabled it over one of the 10 external corpora, how
  many corpora did, and how many findings across how many files it produced
  there. 99 of 127 checks are exercised against independently-authored code
  this way; 78 produce at least one finding. `benchmark-results/` is
  gitignored, so the file is a release snapshot refreshed with the benchmark
  run; `run_corpus_exercise_coverage.sh` always checks its structure and
  regenerates-and-diffs it only when the benchmark JSON is present locally.
  The summary feeds the tool-function evidence page.

### Fixed

- `tests/run_automotive_evidence.sh` and `tests/run_do178c_evidence.sh`
  pointed at the compliance-matrix files at their old repository-root paths;
  updated to `docs/src/automotive-compliance-matrix.md` and
  `docs/src/do178c-compliance-matrix.md` after the mdBook move, so
  `tests/run_all.sh` passes those gates again.

## [1.4.1] - 2026-09-06

### Fixed

- `--verify` no longer proves an index into an array *slice*
  (`A (Lo .. Hi) (I)`) safe against the array type's declared index
  subtype. A slice's own bounds `Lo .. Hi` may be empty (e.g. `A (1 .. 0)`)
  or narrower than the type's, so the index check is now reported
  conservatively as `unproved` rather than `proved-safe` (`FP-064`, a
  possible unsoundness).
- `--verify` no longer reports `pragma Assert (False)` (and other
  statically-false assertions) as a `Known_Assertion_Failure` definite
  error when the pragma sits inside a conditional whose guard could not be
  evaluated and is in fact unreachable. The definite-error verdict is now
  kept only where every enclosing branch guard is provably taken
  (`FP-065`); straight-line assertions are unaffected.

Both were found by a new benchmark corpus, `benchmarks/spark_testsuite/`,
comparing `--verify` against GNATprove over 124 curated units of the
AdaCore SPARK testsuite.

## [1.4.0] - 2026-09-04

### Added

- `--compliance-report=en50128`, a third verification-support standard
  alongside `do178c` and `iso26262`, reporting the CENELEC EN 50128:2011
  (rail signaling) angle on the existing `--automotive` preset. It rides
  the same `--automotive` flag `iso26262` already uses -- ISO 26262 and
  EN 50128 converge on the same restricted, strongly-typed Ada subset and
  the same static-analysis techniques, so no new preset flag or rule
  selection was needed, only a new, EN-50128-flavored ten-category
  objective labeling (`EN_50128_Objectives` in
  `adalang_analyzer-compliance_mapping.adb`) reusing the identical
  `Rule_List` partitions already declared for `iso26262`. See the new
  [EN 50128 Rail Compliance Matrix](https://mmartign.github.io/AdaLang_Analyzer/en50128-rail-compliance-matrix.html)
  for the non-normative rule-by-rule mapping, mirroring the
  Automotive Ada compliance matrix's structure. Like the other two
  standards, this report cites no EN 50128 clause, table, or technique
  number and is verification-support evidence, not a compliance
  determination.
- `Double_Free`, a new `--recommended` check and `Use_After_Free`'s direct
  sibling: reports a local access object passed to
  `Ada.Unchecked_Deallocation` a second time, with no intervening
  assignment. Reuses `Analyze_Deallocation_Call`'s existing
  `Data_Flow.First_Access` walk rather than a second traversal; since
  `Ada.Unchecked_Deallocation`'s formal is `in out`, a second free is
  found as a read of the object, the same `Access_Kind` an ordinary
  use-after-free produces, so the two are told apart by whether the read
  site is itself a recognized deallocation call.

## [1.3.0] - 2026-08-29

### Added

- `Unclosed_File_Handle` now also recognizes a `File_Type` object of a
  package instantiated from `Ada.Direct_IO`/`Ada.Sequential_IO` (generic,
  and instantiated per element type), the follow-up `quality/README.md`
  had documented as out of this check's v1 scope. Since Libadalang
  resolves an instantiated package's own nested entities (`Open`/
  `Create`/`Close`/`Is_Open`) against the instantiation's own name rather
  than the generic template, recognizing them required walking the
  callee's own `P_Generic_Instantiations` chain and reading the
  designated generic's `P_Defining_Name` source text directly (its own
  `P_Canonical_Fully_Qualified_Name` is itself instantiation-relative and
  unusable for this, confirmed empirically). A generic package
  instantiated via a bare name reached only through a `use` clause on
  the generic unit itself (rather than the fully qualified name) is also
  recognized, closing `FP-062` in `quality/known_analysis_issues.tsv`:
  this shape hits two independent Libadalang `Property_Error`s, not
  one -- resolving the call itself fails, and separately, resolving just
  the instantiation object's own name and asking its designated generic
  decl for its own defining name also raises "dereferencing a null
  access". Worked around by resolving the call's dotted prefix instead
  of the whole name when the first resolution fails, and by falling
  back to the generic name's own syntactic spelling at the instantiation
  site (accepting either the qualified or bare form) when even that
  fails -- an accepted precision tradeoff in that last fallback
  specifically, with no semantic confirmation possible there against an
  unrelated, identically-named generic also in scope. Adds five
  precision-corpus fixtures: the qualified-name Direct_IO/Sequential_IO
  cases, a fully qualified instantiation alongside an unrelated `use`
  clause, and the bare-generic-name shape itself (found and clean).
- `Unclosed_File_Handle` now reasons about loops instead of bailing out
  around them: an `Open`/`Create` call lexically inside a loop is no
  longer skipped entirely, and a loop appearing *after* the open is no
  longer credited with an unconditional pass merely because a matching
  `Close` appears somewhere in its text. `Interpret_Closure`'s loop case
  now interprets the body through the same structural interpreter used
  for straight-line code and `if`/`case`, then re-interprets it a second
  time starting from the first pass's own exit state to find a genuine
  two-state fixed point -- sound here because nothing besides the single
  "currently open" flag threads between statements, and the tracked
  `Open_At` call (the only thing that can force it back to unsafe) is
  reached the same way regardless of the incoming flag. That
  one-or-more-iterations outcome is merged with the unchanged
  zero-iterations outcome for `while`/`for` loops; a bare, unconditional
  `loop` has no such outcome to merge, since without an internal `exit`
  its own body completing normally just repeats it forever, making the
  code after it unreachable. An `exit` statement anywhere in the loop
  body still falls back to the older, purely textual heuristic rather
  than reasoning about where control actually goes. A numeric for-loop
  whose `Low .. High` range is statically known non-empty (via
  `Flow_Eval.Choice_Interval`, the same static-bounds proof
  `Spark_Readiness`'s own `Uninitialized_Output` for-loop coverage check
  already uses) is treated the same as a bare, unconditional loop,
  closing `FP-063`: a range bounded by a variable or an untracked
  subtype's own declared lower bound is not proven non-empty and still
  conservatively fires, matching `Choice_Interval`'s own established
  scope elsewhere in this codebase. Adds nine precision-corpus fixtures
  covering loop-scoped opens (found and clean), open-before-loop (found,
  clean via the exit fallback, the zero-iteration boundary, and a
  statically non-empty range), nested loops, and a bare loop with a
  conditional early return.
- `--verify`'s loop-invariant-preservation VC now supports one additional
  independent `if`/`elsif`/`else` chain or `case` statement per loop
  body, reached either by nesting inside an arm of the first one or
  sequentially after it rejoins -- both draw on the same per-path
  `Branch_Budget` (flow_interp.adb's `Advance`), replacing the previous
  hard `Allow_Branch` cutoff after exactly one conditional construct. The
  budget starts at 2 (`Max_Branch_Depth`), spent once per independent
  chain or case statement entered (never for a chain's own `elsif`/
  `else` continuations or a case's own sibling alternatives, which stay
  free as before), so a third independent conditional along any single
  path still conservatively bails to `Unproved`. Since `Join_On_Selector`
  already reconciled arms generically by `Symbol_Key`, with no special
  casing tied to nesting depth, composing the existing one-level
  fork-and-join recursively required no change there -- only the
  `Branch_Budget` threading through `Advance`'s recursive calls. Closes
  two of the three existing `..._nested_if_unsupported.adb` regression
  fixtures onto genuine proofs (renamed to `..._clean.adb`: their nested
  condition turned out to be dead code given the enclosing arm's own
  established fact, e.g. an `elsif X = 1` arm's nested `if X = 2`), while
  the third (an outer `Flag` condition uncorrelated with the inner
  `X = 0`) correctly remains `Unproved` on genuine disagreement, not
  syntax rejection. New fixtures cover the previously-unexercised
  sequential shape both safe and adversarial
  (`verification_loop_branch_sequential_clean/_vc_broken.adb`) and the
  budget boundary itself
  (`verification_loop_branch_third_conditional_unsupported.adb`).

## [1.2.0] - 2026-08-25

### Added

- `Use_After_Free` check: flags a local access object read or dereferenced
  after it was passed to an instantiation of `Ada.Unchecked_Deallocation`,
  with no intervening assignment.
- `Unclosed_File_Handle` check: flags a local `Ada.Text_IO`/
  `Ada.Streams.Stream_IO` `File_Type` object opened with `Open`/`Create`
  that is not demonstrably closed on every normal-return or
  exception-handler path out of the enclosing subprogram.
- `Unused_With_Clause` check: flags a with clause naming a unit never
  referenced elsewhere in the compilation unit.
- `Empty_Then_Body` check: flags an if statement's then branch whose body
  has no effect (only `null;` and/or non-`Assert` pragmas), even when a
  later `elsif` or `else` does real work. Unlike `Empty_If_Body`, not
  scoped to a bare `if` with no `elsif`/`else`, closing another
  `null_paths`/`Empty_If_Body` scope gap.
- `Empty_Else_Body` check: flags an `else` part whose body has no effect
  (only `null;` and/or non-`Assert` pragmas). The else-branch counterpart
  of `Empty_If_Body`/`Empty_Elsif_Body`, closing the last open
  `null_paths`/`Empty_If_Body` scope gap.
- `--verify`'s loop-invariant-preservation VC now folds `elsif`/`else`
  continuations of the same `if` statement into the existing branch-merge
  machinery (previously a full `elsif` chain forced the invariant to
  `Unproved`, even where a plain `if`/`else` of the same shape would have
  discharged). Each additional arm is merged via its own
  `(ite <selector> ...)` SMT term, built from one `Join_On_Condition` call
  per chain link and right-folded to match Ada's own `elsif` desugaring, so
  soundness and precision match the existing two-arm case exactly. A
  lexically nested `if`/`case` inside any arm -- as opposed to that arm's
  own `elsif`/`else` continuation of the same statement -- remains outside
  the supported subset, distinguished by walking the branch condition's AST
  ancestry back to its owning `If_Stmt`.
- `--verify`'s loop-invariant-preservation VC now also folds a `case`
  statement into the branch-merge machinery, for the subset where every
  alternative but a trailing, explicit `others` has exactly one
  statically-known choice (a single value or a single `..` range -- never a
  `|`-separated or discontiguous set, which would unsoundly widen the
  alternative's own `ite` selector to cover values that belong to a
  different, or no, alternative). Each alternative is merged via a new
  `VC.Join_On_Range` entry point, using a range-membership predicate over
  the case selector's own translated term as the `ite` selector instead of
  a boolean condition, right-folded to mirror Ada's own alternative
  precedence. `Join_On_Condition`'s own branch-merge logic (roots/bindings
  reconciliation, the `ite`-building, the fresh-symbol fallback) was
  extracted into a shared `Join_On_Selector` helper so `Join_On_Range`
  reuses it verbatim rather than duplicating it. A multi-choice or
  discontiguous alternative, a missing or non-final `others`, or a
  lexically nested `if`/`case` inside any one alternative's own body all
  remain outside the supported subset and conservatively bail to
  `Unproved`, same as before.

### Fixed

- `Unclosed_File_Handle` (new this release) initially false-positived on
  the idiomatic "close a file that might already be closed" pattern --
  `if Ada.Text_IO.Is_Open (File) then Ada.Text_IO.Close (File); end if;`,
  and the more general "opened and closed behind the identical boolean
  guard" idiom -- both found via this project's own `--recommended`
  self-analysis gate before release. Both idioms are now recognized as
  safe (`FP-060`).
- `Duplicate_Subprogram`'s finding message embedded the earlier
  occurrence's file:line as literal text, so a finding's `--baseline`
  fingerprint (which hashes the message) could shift whenever unrelated
  code was inserted anywhere above that occurrence in its own file, even
  though the duplication itself hadn't changed — narrowly contradicting
  this project's own documented fingerprint-stability guarantee for this
  one check. The file:line now lives in the finding's `Evidence` field
  instead, which is displayed the same way but deliberately excluded from
  the fingerprint (`FP-058`).
- `Empty_If_Body`, `Empty_Elsif_Body`, `Empty_Then_Body`, `Empty_Else_Body`,
  and `Null_Case_Alternative` treated a branch or alternative containing
  only `pragma Assert (False);` as having no effect, the same as a bare
  `null;` — but a solitary `pragma Assert` is a deliberate "this must
  never happen" guard, not filler. Found via this analyzer's own GNATcheck
  oracle comparison against `AdaCore/Ada_Drivers_Library`. `pragma Assert`
  now counts as substantive; every other pragma is unaffected (`FP-059`).

## [1.1.0] - 2026-08-19

### Added

- `Known_Enum_Val_Failure` check: flags `'Val` attribute calls whose
  statically known argument is outside the enumeration type's literal
  positions (always raises `Constraint_Error`).
- `Known_Value_Conversion_Failure` check: flags `'Value` attribute calls
  whose static string literal argument can never denote a value of the
  prefix integer or enumeration type (always raises `Constraint_Error`).
- `Known_Negative_Shift_Amount_Failure` check: flags `Interfaces`
  shift/rotate calls whose statically known amount is negative (always
  raises `Constraint_Error`, since every such function's `Amount`
  parameter is subtype `Natural`).
- `Known_Negative_Exponent_Failure` check: flags `**` exponentiations on
  an integer base whose statically known exponent is negative (always
  raises `Constraint_Error`, since the predefined integer `**` operator's
  exponent is subtype `Natural`).
- `Redundant_Abs` check: flags `abs` applied to an operand that is itself
  an `abs` expression.
- `Redundant_Unary_Minus` check: flags unary negation applied to an
  operand that is itself a unary negation.
- `Contradictory_Range_Condition` check: flags `and`/`and then`
  conditions combining two relational comparisons on the same expression
  whose statically known bounds cannot both hold (e.g. `X > 10 and then
  X < 5`).
- `Null_Case_Alternative` check: flags a case alternative naming a
  specific choice whose body has no effect (only `null;` and/or pragmas).
  The case-statement counterpart of `Empty_If_Body`, which is deliberately
  scoped to plain `if` statements and does not see case alternatives. Does
  not flag a catch-all `when others => null;`, a common, deliberate Ada
  idiom.
- `Empty_Elsif_Body` check: flags an `elsif` branch whose body has no
  effect (only `null;` and/or pragmas). The elsif-branch counterpart of
  `Empty_If_Body`, closing another `null_paths`/`Empty_If_Body` scope gap.

### Fixed

- `Has_Exception_Boundary` (`Exception_Propagation`'s boundary check)
  did not stop at a task body the same way it already stopped at a
  subprogram body, so a task body declared inside a nested `declare`
  block could incorrectly inherit an enclosing scope's exception
  handler as its own boundary, even though a task runs on its own
  thread of control (`FP-053`).
- `Address_Clause` missed the aspect-syntax form of an address
  specification (`with Address => ...;`), reporting only the legacy
  `for X'Address use ...;` clause form (`FP-054`).
- `Address_Clause` missed the obsolescent `for X use at ADDR;` clause
  form (`FP-055`).

## [1.0.0] - 2026-08-18

Initial public release.

### Added

- 112 checks spanning five groups: defect detection (control-flow,
  data-flow, expression, case/conditional, exception-handling,
  arithmetic, assignment, and complexity), SPARK readiness
  (`Global`/`Depends` contracts and known precondition/postcondition/
  assertion/range/index/overflow/discriminant failures), safety profiles
  (`--automotive` and `--do178c=<level>`), and style/maintainability
  checks. See the [Checks catalogue](https://mmartign.github.io/AdaLang_Analyzer/checks.html)
  for the full list.
- `--verify`, a bounded mode that classifies individual scalar proof
  obligations as proved safe, definite error, unproved, unreachable, or
  unsupported.
- `--automotive` and `--do178c=<level>` verification-support profiles.
- Text, JSON, and SARIF output for CI integration.
- `--recommended` profile selecting a curated default check set.
- Cross-file duplicate-subprogram (clone) detection.
- Alire packaging (`alire.toml`); submitted to the community index as
  `adalang_analyzer`.

[1.1.0]: https://github.com/mmartign/AdaLang_Analyzer/releases/tag/v1.1.0
[1.0.0]: https://github.com/mmartign/AdaLang_Analyzer/releases/tag/v1.0.0
