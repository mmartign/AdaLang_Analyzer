# Configuration and usage reference

Enable every check for one or more Ada source files:

```sh
./bin/adalang_analyzer -checks='*' src/main.adb
```

Select individual checks or disable checks from a broader selection:

```sh
./bin/adalang_analyzer \
  -checks='*, -No_Pragma, -Null_Statement' src/*.adb
```

Checks can also be toggled with `+R<check>` and `-R<check>` switches:

```sh
./bin/adalang_analyzer \
  +RNo_Goto +RDivision_By_Zero src/main.adb
```

Analyze the sources declared by a GNAT project file instead of listing
files individually:

```sh
alr exec -- ./bin/adalang_analyzer -checks='*' -P adalang_analyzer.gpr
```

`-P<project>.gpr` and `-P <project>.gpr` are both accepted, and any file
names given on the command line are analyzed together with the project's
sources. Project files are evaluated with GPR2, including scenario variables,
`case` statements, naming rules, source exclusions, recursive source
directories, and project extension. The visible Ada sources of the root
project are analyzed. The sources of the projects it imports are not
analyzed, but they are used to resolve the names that refer to them. So
are the sources of a run-time library the project names with a `Runtime`
attribute, in place of the toolchain's default run-time. With
`--verify`, the generic units of imported projects that SPARK code of the
root project instantiates are verified as well, as GNATprove does: their
proof obligations are reported, no finding in them is. The
preprocessing a project asks for with `-gnateD` and `-gnatep` compiler
switches is applied before a source is parsed, to directives and to the
`$symbol` references alike; a source with preprocessor directives given
without a project does not parse and is not analyzed. As
with `gprbuild`, imported project files and the Ada
toolchain must be discoverable through the GPR environment. For an Alire
workspace, run the analyzer through `alr exec --` as above; otherwise configure
`GPR_PROJECT_PATH` and the GPR2 knowledge base for the target toolchain.

Set a scenario variable with `-X<name>=<value>` or `-X <name>=<value>`,
repeatable for more than one variable, the same as `gprbuild`. Without an
explicit `-X`, a scenario variable still falls back to its project-file
default or an OS environment variable of the same name; `-X` is how to
override either of those for one invocation, e.g. in a CI matrix that
analyzes the same project under more than one scenario:

```sh
alr exec -- ./bin/adalang_analyzer -checks='*' -X BUILD_MODE=release -P adalang_analyzer.gpr
```

### ObjectAda project files

`-P` also accepts the project file (`.prj`) that the ObjectAda IDE for
Windows writes, Aonix's and the Atego and PTC releases that followed it.
Project files of Aonix ObjectAda 7.2, ObjectAda 9.1 and PTC ObjectAda64 10
have been checked; what the analyzer reads is laid out the same in all of them.

```sh
./bin/adalang_analyzer --recommended -P legacy/app/legacy.prj
```

The sources the project lists are analyzed. ObjectAda names sources freely
(`Sensors.SPC`, `control.ada`) and lets one file hold several compilation
units; the analyzer finds every unit wherever it is, and reports each in
the file that holds it.

The project file records each source by its absolute path on the machine
where the project was last saved, and by its path relative to the
project's library directory (`<project>-Win32(Intel)-Debug`, below the
project file). The relative path comes first, so a project copied to
another machine or checked out on Linux still finds its sources; the
absolute path is used when the relative one leads nowhere. Windows does not
tell names apart by case, and a project often names a file in another case
than the disk does: on a host that does, a name that differs only in case
is taken for the file, and the file is reported as the disk names it.

The libraries on the project's search path are read for name resolution,
as the projects a GNAT project imports are: their sources are not
analyzed, but the names that denote their entities resolve. A library is
the library directory of another ObjectAda project; its project file is
looked for in the directory above it, and its sources taken from there. A
search-path entry on the Windows machine where the project was saved is
looked for where the project now is: `C:\Work\common\common-Win32(Intel)-Debug`
of a project saved in `C:\Work\app` is looked for in `../common` of the
project's directory. The ObjectAda run-time (`...\lib\rts`) is not read:
the analyzer resolves `Standard`, `Ada` and `System` with the GNAT
run-time. A listed source that is not found, and a library none of whose
sources is, are reported as warnings, and the rest is analyzed; a file
that is not an ObjectAda project file, or that is cut short, is an error.

Under `--verify`, an integer type declared `range L .. H` is not taken to
have the base range GNAT would choose when the run reads an ObjectAda
project: an overflow check is proved from the part of the base range the
language guarantees (see "Integer overflow" in the supported verification
subset).

The command-line library files of ObjectAda (`ADA.LIB`, `UNIT.MAP`,
written by `adareg` and `adaopts`) are not read. To analyze sources
registered only there, name them on the command line.

The compiler checks (`Compiler_Warning`, `Compiler_Style_Check`,
`Compiler_Restriction`) compile each source of an ObjectAda project with
GNAT on its own, as files named on the command line are. GNAT is told the
file of each unit whose file is not named as GNAT names it (`Sensors.SPC`),
so a source finds the units it depends on. GNAT does not compile a file
of several units, nor a source that depends on one of its units: the
analyzer warns that it could not compile them, and those checks report
nothing on them.

### Rational Apex and ApexAda sources

Rational Apex, and ApexAda, keep sources in the views of subsystems
(`util.ss/main.wrk`, for example) and name them after their unit: a
specification `counters.1.ada`, a body `counters.2.ada`, a child unit or a
subunit with the dots of its name (`counters.limits.1.ada`,
`counters.reset.2.ada`). Name the view to analyze with `--apex-view`, and
each view it imports with `--apex-import`:

```sh
./bin/adalang_analyzer --recommended \
  --apex-view=app.ss/main.wrk --apex-import=util.ss/main.wrk
```

The sources of a view are the files named `*.ada` in its directory and
its subdirectories, `.Rational`, where Apex keeps what it compiles, and
any other file or directory whose name begins with a dot aside. Those of
`--apex-view` are analyzed; those of `--apex-import` resolve the names
that refer to them and are not analyzed. Both options can be repeated,
and an option's value can also follow it as the next argument
(`--apex-view app.ss/main.wrk`). Name one view of each subsystem, as Apex
imports one: naming a subsystem (`util.ss`) is an error, which lists its
views. Each unit is found in the file that holds it, whatever the file's
name.

The analyzer does not read the files in which Apex records a view's
switches and imports (`Policy/Switches`, and those `apex show_imports`
reads): name the imported views yourself, the ones `apex show_imports`
prints. Under `--verify`, when a view is named with `--apex-view` or
`--apex-import`, an integer type declared `range L .. H` is not taken to
have the base range GNAT would choose, as for an ObjectAda project.

The compiler checks (`Compiler_Warning`, `Compiler_Style_Check`,
`Compiler_Restriction`) compile the analyzed sources with GNAT's `gcc`, one
by one. GNAT would look for `counters.ads`; it is told the file of each
unit instead, so a source finds the units it depends on, in its own view
and in those it imports. The same holds for sources named on the command
line:

```sh
./bin/adalang_analyzer --recommended $(find app.ss/main.wrk util.ss/main.wrk -name '*.ada' -not -path '*/.*')
```

A GPR project can stand for each view instead, for example to use
`gprbuild` for the compiler checks. One abstract project holds the Apex
naming scheme:

```ada
abstract project Apex_Naming is
   package Naming is
      for Casing use "lowercase";
      for Dot_Replacement use ".";
      for Spec_Suffix ("Ada") use ".1.ada";
      for Body_Suffix ("Ada") use ".2.ada";
   end Naming;
end Apex_Naming;
```

and the project of a view names the view's directory and imports the
projects of the views it imports:

```ada
with "apex_naming.gpr";
with "util.gpr";

project App is
   for Source_Dirs use ("../app.ss/main.wrk/**");
   for Ignore_Source_Sub_Dirs use (".*");
   package Naming renames Apex_Naming.Naming;
end App;
```

```sh
./bin/adalang_analyzer --recommended -P projects/app.gpr
```

The project files need not be in the views: source directories are
relative to the project file that names them. A project finds a unit only
in the file its naming scheme gives, and a file found in two source
directories of one project is taken from the first, the other left out
without a warning.

As for ObjectAda, `Standard`, `Ada` and `System` resolve with the GNAT
run-time, not with the predefined units of the Apex installation, and the
pragmas and attributes that only Apex defines are not interpreted. The
names a view takes from Apex's own subsystems resolve only if those
subsystems' views are named too. All of this has been checked on the
views of `tests/apex_views`, written for the purpose, following the Apex
documentation; no view that Apex saved has been tried.

Some checks take named parameters: a limit, a naming scheme, or a list of
forbidden names. Set one with `-rule-param=<check>.<name>=<value>`,
repeated for each parameter. Lists are comma-separated, and a later value
for the same check and name replaces the earlier one:

```sh
./bin/adalang_analyzer \
  -checks='-*,Identifier_Casing,Maximum_Subprogram_Lines,Forbidden_Attribute' \
  -rule-param=Identifier_Casing.type=mixed \
  -rule-param=Identifier_Casing.constant=upper \
  -rule-param=Maximum_Subprogram_Lines.n=200 \
  -rule-param=Forbidden_Attribute.forbidden=Address,Unchecked_Access \
  src/*.adb
```

A check can also be named by the GNATcheck rule it is paired with, in any
place a check name is accepted and without regard to case, so a GNATcheck
rule list carries over:

```sh
./bin/adalang_analyzer -checks='-*,goto_statements,positional_parameters' src/*.adb
./bin/adalang_analyzer +RGoto_Statements +RPositional_Parameters src/*.adb
./bin/adalang_analyzer -checks='-*,maximum_parameters' \
  -rule-param=maximum_parameters.n=6 src/*.adb
```

A GNATcheck rule that is several checks here selects all of them:
`null_paths` stands for `Empty_If_Body`, `Empty_Elsif_Body`,
`Empty_Then_Body`, `Empty_Else_Body` and `Null_Case_Alternative`. Findings
are always reported under the check's own name. A parameter keeps the name
it has here, which is not always GNATcheck's; `-list-checks` shows, for each
check, the GNATcheck rule names it answers to.

`-list-checks` names the parameters of each check and their defaults. A
check whose parameters state a project convention (for example
`Identifier_Casing` or `Forbidden_Attribute`) reports nothing until they
are set.

Three checks report what the GNAT compiler itself detects, selected the way
the compiler's switches select it:

```sh
./bin/adalang_analyzer -P my_project.gpr \
  -checks='-*,Compiler_Warning,Compiler_Style_Check,Compiler_Restriction' \
  -rule-param=Compiler_Warning.options=a \
  -rule-param=Compiler_Style_Check.options=y \
  '-rule-param=Compiler_Restriction.restrictions=No_Allocators, No_Dependence => Ada.Text_IO'
```

`options` takes the letters that follow `-gnatw` or `-gnaty`. The sources
are compiled for semantic checks only, in a temporary directory, and the
project's own warning and style switches are cancelled first, so the
result depends on the parameters alone. These checks need GNAT on the
path, and gprbuild when a project file is given; without them a warning is
printed and they report nothing.

Useful options include:

```text
-h, --help       Show command help
-version         Show the version
-P<project>.gpr  Analyze the sources of a GNAT project file
-X<name>=<value> Set a project scenario variable (repeatable)
--apex-view=<dir>
                 Analyze the sources of a Rational Apex or ApexAda view
                 (repeatable)
--apex-import=<dir>
                 Resolve names with the sources of a view the analyzed
                 ones import, without analyzing them (repeatable)
-list-checks     List all available checks
--recommended    Enable low-noise defect checks for routine local and CI use
--spark          Enable a proof-focused preset (later check switches refine it)
--verify         Classify bounded scalar proof obligations
--gnatprove-log=<file>
                 With --verify: set beside each obligation what GNATprove
                 said of the same check, read from a log of it (repeatable)
--solver-steps=<n>
                 With --verify: give each external solver <n> steps per
                 query instead of a time limit, so that the results do not
                 depend on the speed of the host (see "Solver limits")
--solver-timeout=<ms>
                 With --verify: the time each external solver is given per
                 query (default: 2000; with --solver-steps, 2 per step)
--jobs=<n>, -j<n>, -j <n>
                 Analyze the sources in <n> processes (0 or auto: one for
                 each processor); the report is the one of a single process
                 (see "Analyzing in several processes")
--automotive     Enable the strict automotive Ada preset
--do178c=<level> Enable DO-178C verification support for level A, B, C, or D
--profile=<list> Enable the checks of the bug-risk profile, of the style
                 profile, or of both (see "Profiles")
--ada-version=<v>
                 Edition of the sources that do not state theirs: 83, 95,
                 2005, 2012 or 2022 (default: 2022; see "Editions of Ada")
--changed-since=<rev>
                 Git revision the changes of --scope and --style-scope are
                 measured from
--scope=<list>   Report findings only on changed lines, in changed files or
                 in sources of a recent edition (see "Reporting on what
                 changed")
--style-scope=<list>
                 The same, for the checks of the style profile only
-checks=<list>   Enable or disable a comma-separated set of checks
--format=<name>  Select text, JSON, or SARIF output (default: text)
--output=<file>  Write a JSON or SARIF report to a file
--baseline=<file>
                 Treat matching stable finding fingerprints as existing
--write-baseline=<file>
                 Write this run's finding fingerprints for later comparison
--compliance-report=<standard>
                 Write a per-objective evidence report ('do178c' or 'iso26262')
--compliance-report-output=<file>
                 Destination for --compliance-report (default: stdout)
--compliance-report-format=<markdown|json>
                 Representation for --compliance-report (default: markdown)
-complexity-threshold=<n>
                 Set the Cyclomatic_Complexity limit (default: 10)
-nesting-threshold=<n>
                 Set the Deep_Nesting limit (default: 4)
-parameter-threshold=<n>
                 Set the Too_Many_Parameters limit (default: 6)
-line-length-threshold=<n>
                 Set the Long_Line limit (default: 120)
-generic-threshold=<n>
                 Set the Generic_Instantiation_Limit (default: 10)
-dependency-threshold=<n>
                 Set the Dependency_Limit (default: 20)
-v, -verbose     Print files as they are parsed; required in text format to
                 list per-proof-obligation detail lines
-q, -quiet       Suppress the final summary
--config=<file>  Use this config file instead of auto-discovery
--no-config      Disable auto-discovery of adalang_analyzer.cfg
--               Treat all remaining arguments as file names
```

Options apply from left to right, starting with the configuration file's
options (see below). A preset (`--recommended`, `--spark`, `--verify`,
`--automotive`, `--do178c` or `--profile`) replaces the checks selected
before it rather than adding to them. A preset given after `--verify` also turns
verification off:

- `--verify --recommended` runs the recommended checks, without
  verification.
- `--recommended --verify` runs verification with the `--verify` checks
  (the `--spark` set), not the recommended ones.
- `-checks=` given after a preset refines it: `--verify -checks=*`
  verifies with every check enabled, and `--spark -checks=+Magic_Number`
  adds one check to the SPARK set.

When the real command line gives a preset after another preset, or after
`-checks=`, the analyzer warns that the earlier selection was replaced. A
preset on the command line that replaces the configuration file's selection
is the documented override and is not warned about.

The command exits unsuccessfully when it finds a violation or cannot process
the requested input, which makes it suitable for scripts and CI checks. A
finding that matches `--baseline` remains visible in JSON or SARIF output as an
existing result, but it does not contribute to the exit status. Fingerprints
exclude line and column numbers, so inserting unrelated lines does not turn an
existing finding into a new one.

## Profiles

Two profiles divide the checks by what a finding means, so that legacy code
can be held to one standard and new code to another:

- `--profile=bug-risk` selects 67 checks of things that can make the
  program misbehave, meant for all the code, legacy code included:
  - run-time failures known before run time: `Division_By_Zero`,
    `Excessive_Shift_Amount`, `Known_Negative_Shift_Amount_Failure`,
    `Known_Negative_Exponent_Failure`, `Succ_Pred_Boundary_Overflow`,
    `Reversed_Range` and the nine `Known_*_Failure` checks;
  - logic defects: `Floating_Equality`, `Dead_Store`,
    `Overwritten_Assignment`, `Shadowed_Declaration`,
    `Unreachable_Case_Alternative`, `Overlapping_Case_Ranges`,
    `Infinite_Loop`, `Duplicate_Boolean_Operand`, `Constant_Condition`,
    `Unreachable_Code`, `Integer_Division_Before_Multiplication`,
    `Self_Assignment`, `Same_Operand`, `Duplicate_Condition`,
    `Duplicate_Exception_Choice`, `Unreachable_Branch`,
    `Contradictory_Condition`, `Contradictory_Range_Condition`,
    `Identical_Branches`, `Identical_Case_Alternative`,
    `Repeated_Statement`, `Constant_Result_Operation`, `Empty_Loop`,
    `Same_Logic`, `Suspicious_Equality`, `Membership_For_Validity`,
    `Function_Side_Effect`, `Aliasing_Between_Parameters`,
    `Assertion_Side_Effect`, `Entry_Barrier_Side_Effect`;
  - uninitialized objects: `Uninitialized_Read`, `Uninitialized_Output`,
    `Out_Parameter_Read_In_Exception_Handler`;
  - exceptions swallowed or misordered: `Exception_Swallowed`,
    `Empty_Exception_Handler`, `Handler_Order`,
    `Reraise_Discards_Occurrence`, `Non_Visible_Exception`;
  - hazardous constructs: `Use_After_Free`, `Double_Free`,
    `Unclosed_File_Handle`, `Constant_Overlay`, `Non_Constant_Overlay`,
    `Not_Imported_Overlay`, `Unchecked_Address_Conversion`,
    `Potentially_Blocking_Operation`, `Non_Component_In_Barrier`;
  - portability: `Reserved_Word_Identifier`, `No_Compiler_Extensions`,
    `Bit_Record_Without_Layout`, `Size_Attribute_For_Type`,
    `Implicit_Small`.
- `--profile=style` selects 46 checks of what makes the code harder to read
  or less current without changing what it does, meant for new and changed
  code:
  - redundant, unused and empty code: `Unused_Variable`,
    `Unused_Parameter`, `Unused_With_Clause`, `Duplicate_With_Clause`,
    `Wrong_Parameter_Mode`, `Swappable_Parameters`, `Duplicate_Subprogram`,
    `Redundant_Abs`, `Redundant_Unary_Minus`, `Redundant_Final_Return`,
    `Redundant_If_Boolean_Return`, `Redundant_Boolean_Comparison`,
    `Redundant_Type_Conversion`, `Ineffective_Operation`,
    `Unnecessary_Else_After_Return`, `Empty_If_Body`, `Empty_Elsif_Body`,
    `Empty_Then_Body`, `Empty_Else_Body`, `Null_Case_Alternative`,
    `Nested_Path`;
  - complexity: `Cyclomatic_Complexity`, `Deep_Nesting`,
    `Too_Many_Parameters`;
  - layout and naming: `Long_Line`, `Trailing_Whitespace`,
    `Lowercase_Keyword`, `Numeric_Format`, `No_Closing_Name`,
    `Profile_Discrepancy`, `Identifier_Casing`, `Identifier_Prefixes`,
    `Identifier_Suffixes`, `Missing_Header`;
  - modernization: `Obsolescent_Feature`, `Missing_Overriding_Indicator`,
    `Use_Simple_Loop`, `Use_While_Loop`, `Use_For_Loop`, `Use_Range`,
    `Use_Membership`, `Use_If_Expression`, `Use_Case_Statement`,
    `Use_Record_Aggregate`, `Use_For_Of_Loop`, `Use_Array_Slice`.
- `--profile=bug-risk,style` selects both.

A check is in at most one profile. The restriction policies, the metrics
whose limits are a project's own and the assurance checks (SPARK contracts,
DO-178C traces) are in neither; `--spark`, `--automotive`, `--do178c` and
`-checks=` select them. `--profile` is a preset, and `-checks=` after it
refines it. `-list-checks` prints `Profile: bug-risk` or `Profile: style`
under each check that is in one. In JSON reports each finding carries a
`"profile"` field, and in SARIF reports a `profile` property; it is empty
for a check in neither profile.

## Editions of Ada

The analyzer reads every edition of Ada, from Ada 83 to Ada 2022, with one
grammar. The edition of a source decides which advice it is given and which
of its constructs are obsolescent. It is, in this order:

1. the edition its configuration pragma names: `pragma Ada_83`,
   `Ada_95`, `Ada_05` or `Ada_2005`, `Ada_12` or `Ada_2012`, `Ada_22` or
   `Ada_2022`, before its first unit;
2. for a source of a GPR project, the edition its compiler switches name
   (`-gnat83`, `-gnat95`, `-gnat05` or `-gnat2005`, `-gnat12` or
   `-gnat2012`, `-gnat22` or `-gnat2022`), from the project's
   `Builder'Global_Compilation_Switches`, then `Compiler'Switches` for the
   source, or `Compiler'Default_Switches ("Ada")` when the source has no
   switches of its own; the last of them wins;
3. the edition `--ada-version` gives: `83`, `95`, `2005`, `2012` or
   `2022` (also `1983`, `05`, `12`, `22`, `ada83`, `Ada_2012`, ...);
4. Ada 2022.

The JSON and SARIF reports record it: `analysisConfiguration.adaVersion`
holds the edition of `--ada-version` and where it came from, and
`sourceEditions` the edition of each source and whether it came from a
`pragma`, the `project`, the `option` or the `default`.

Advice that needs a later edition is given only to sources of that
edition: `Missing_Overriding_Indicator` from Ada 2005, `Use_For_Of_Loop`,
`Use_If_Expression` and the `or` form of `Use_Membership` from Ada 2012,
`Membership_For_Validity` (`'Valid`) from Ada 95. `Obsolescent_Feature`
reports nothing in a source of Ada 83, where the forms it looks for are the
language, and `No_Compiler_Extensions` takes the pragmas Ada 83 defined
(`Shared`, `Memory_Size`, `Storage_Unit`, `System_Name`), and
`Controlled` before Ada 2012, for what they were, and reports a pragma a
later edition defines as implementation-defined in a source of an earlier
one, naming the edition that defines it: `Volatile` or `Elaborate_Body` in
a source of Ada 83, `Assert`, `Unsuppress` or `No_Return` in one of
Ada 95, `Independent` or `CPU` in one of Ada 2005, `Conflict_Check_Policy`
in one of Ada 2012 (a compiler of the source's edition need not know it;
GNAT takes it as its own), and `Interface` in one of Ada 95, which removed
it before Ada 2005 took it back into Annex J. The pragmas that name the edition are GNAT's,
not the language's: `No_Compiler_Extensions` reports them, as GNAT's
`No_Implementation_Pragmas` restriction rejects them; the project switch,
or `--ada-version`, states the edition without one.

Two checks look at what changed between editions:

- `Obsolescent_Feature` (style profile) reports what a later edition
  made obsolescent (RM Annex J) or removed, in a source of the edition
  that did or a later one:
  - Ada 95: the Ada 83 forms: the library units named without `Ada.`
    (`Text_IO`, `Unchecked_Conversion`, ...), `Numeric_Error`, package
    `ASCII`, `for X use at`, `at mod`, delta constraints and the digits
    constraints of floating point subtypes (J.3; not those of decimal
    fixed point subtypes), `S'Constrained` of a subtype (J.4; not of an
    object), `T'Storage_Size` of a task subtype and
    `for T'Storage_Size use` (J.9; not of a task object, nor of an access
    type), pragma `Shared`, the replacement characters `!`, `:` and `%`,
    and the pragmas Ada 95 removed (`Interface`, `Memory_Size`,
    `Storage_Unit`, `System_Name`);
  - Ada 2005: pragma `Interface`, which Ada 2005 took back into Annex J
    (J.12); `Suppress (Check, On => X)` and `Unsuppress` with `On`
    (J.10), which Ada 95 defines; `T'Class` of an incomplete type that is
    not tagged (`type T;`) where its full view is not seen, for
    `type T is tagged;` (J.11); the restriction identifiers
    `No_Asynchronous_Control`, `No_Unchecked_Conversion` and
    `No_Unchecked_Deallocation`, for `No_Dependence` (J.13); the
    functions `Is_Character`, `Is_String`, `To_Character`, `To_String`,
    `To_Wide_Character` and `To_Wide_String` of
    `Ada.Characters.Handling`, for those of `Ada.Characters.Conversions`
    (J.14; a call is reported only when it resolves to
    `Ada.Characters.Handling`);
  - Ada 2012: the pragmas that have an aspect of the same name (J.15.1 ..
    J.15.13: `Inline`, `No_Return`, `Pack`, `Storage_Size`, `Import`,
    `Export`, `Convention`, `Unchecked_Union`, `Interrupt_Handler`,
    `Attach_Handler`, `Atomic`, `Volatile`, `Independent` and their
    `_Components` forms, `CPU`, `Dispatching_Domain`, `Priority`,
    `Interrupt_Priority`, `Relative_Deadline`, `Asynchronous`), and
    `pragma Controlled`, which Ada 2012 removed;
  - Ada 2022: the elaboration control pragmas `Preelaborate`,
    `Preelaborable_Initialization`, `Pure` and `Elaborate_Body` (J.15.14)
    and the distribution pragmas `Shared_Passive`, `Remote_Types`,
    `Remote_Call_Interface` and `All_Calls_Remote` (J.15.15).

  In a source of Ada 2012 or 2022 the pragmas of J.15 are usually many:
  the check is in the style profile, and `--style-scope` keeps its
  findings to changed lines or to the sources of an edition.
- `Reserved_Word_Identifier` (bug-risk profile) reports, in a source of any
  edition, identifiers that a later edition made reserved words: `abstract`,
  `aliased`, `protected`, `requeue`, `tagged` and `until` (Ada 95),
  `interface`, `overriding` and `synchronized` (Ada 2005), `some` (Ada 2012)
  and `parallel` (Ada 2022). The source is legal in its edition, and a
  compiler of a later one rejects it. `pragma Interface` is not one of them.

The checks that look for a construct find its Ada 83 spelling too:
`No_Unchecked_Conversion`, `No_Unchecked_Deallocation`, `Use_After_Free`
and `Double_Free` know `Unchecked_Conversion` and `Unchecked_Deallocation`
without `Ada.`, and through renamings; the overlay checks
(`Constant_Overlay`, `Not_Imported_Overlay`, ...) and
`Representation_Clause_Policy` know `for X use at`. `Lowercase_Keyword`
does not take an Ada 83 identifier such as `Protected` for a reserved word
written in capitals, and `Infinite_Loop` leaves alone the loop of a task
body and a loop with a `terminate` alternative, which run as long as the
partition does.

Libadalang parses an identifier that a later edition reserved wherever the
word cannot be the reserved word, which is almost everywhere. It reads the
word as reserved, and the source does not parse, in three places:

- `Abstract` as the first declaration of a subprogram body, or as the first
  word of a statement there (`procedure P is Abstract : Integer;` reads as
  `is abstract`);
- `Aliased` as a subtype mark: the type of an object, a parameter, a
  generic formal object or the components of an array
  (`X : Aliased;`, `array (...) of Aliased`);
- `Until` or `Abstract` as the operand of a delay statement
  (`delay Until;`).

Such a source is reported with Libadalang's diagnostics and is not
analyzed; renaming the entity, as the compiler of a later edition requires
anyway, makes it parse.

## Reporting on what changed

Old code that works is often not to be touched for style, while new and
changed code is to be clean. `--scope` keeps the findings of every check,
and `--style-scope` those of the checks of the style profile, to where one
of the items of a comma-separated list holds:

| Item | A finding is kept when it is |
| --- | --- |
| `all` | anywhere (the default) |
| `changed-lines` | on a line added or changed since `--changed-since` |
| `changed-files` | in a file added or changed since `--changed-since` |
| `ada95`, `ada2005`, `ada2012`, `ada2022` | in a source of that edition or a later one |

The changes are those of the work tree, uncommitted changes and files git
does not track yet included, against the commit where the history of
`HEAD` and of the `--changed-since` revision meet (`git merge-base`): on a
branch, what the branch changed since it left the revision, whatever the
revision did after. git runs in the current directory. A scope about
changes needs `--changed-since`, and the run fails if git cannot give the
changes.

```sh
# Defects everywhere, style only on what this branch changed
./bin/adalang_analyzer --profile=bug-risk,style \
  --changed-since=origin/main --style-scope=changed-lines -P app.gpr

# Style only in sources of Ada 2012 and later, and on the changed lines of
# the older ones
./bin/adalang_analyzer --profile=bug-risk,style --ada-version=83 \
  --changed-since=origin/main --style-scope=ada2012,changed-lines -P app.gpr
```

A finding out of scope is not reported, does not count, does not make the
run fail and is not written to `--write-baseline`. The text summary says
how many there were (`Out of scope  : N`), and the JSON and SARIF reports
record `changedSince`, the base commit (`changedBase`), `scope`,
`styleScope` and `outOfScopeFindings`. `--baseline` still applies to the
findings in scope, so the two combine: a baseline for what was accepted,
a scope for what was not touched.

## Solver limits and reproducible results

With `--verify`, a proof or a definite error that needs the external
solvers is accepted only when CVC5 and Z3 both answer. Each solver gets a
limit for each query, and that limit decides which obligations a run can
settle.

By default the limit is time: 2,000 ms of wall-clock time per query, and
500 ms in the passes over the instances of a generic unit. A query close to
the limit can be answered on one host and not on a slower or busier one. So
two hosts can differ on a few obligations: one proves what the other leaves
`Unproved`, or reports a definite error the other leaves `Unproved`. Neither
host claims more than it established. What differs is how much each one
settles.

`--solver-steps=<n>` gives each solver a resource limit instead. The solver
counts resources itself, and counts them the same way on every host. With
the same solver binaries, sources and options, a run settles the same
obligations wherever it runs. Use it when results have to be reproduced
elsewhere, for example when a validation kit is re-run on the project's
host.

- A step is about one millisecond of a solver's CPU time on an Apple M4 Max:
  7,000 units of Z3's `rlimit`, or 400 of CVC5's resource units. It is a
  unit of work, not of time, and a single query can count faster or slower.
- `--solver-steps=3000` settles exactly what the default time limit settles
  on the five corpora of the gap ledger. Every one of their 57,647
  obligations has the same status and method (release 1.16.1, Z3 4.15.4,
  CVC5 1.3.2).
- The passes over the instances of a generic unit get a quarter of the
  steps.
- The most a run accepts is 613,566 steps. Z3 takes its `rlimit` modulo
  2^32, so a larger value would silently become a smaller limit.

A time limit still applies as a safety stop: 2 ms per step, unless
`--solver-timeout` sets another. Some queries keep a solver busy while it
counts almost no resources. On some array queries CVC5 counts 10 to 70
units a millisecond; without the stop these would run for minutes and still
end without an answer. The JSON report counts the runs the stop ended:

```json
"solverStatistics": {"runs": 5576, "stoppedByTime": 32}
```

With `stoppedByTime` at 0, the steps decided every answer. Above 0, those
runs are the only ones where the host can still matter. On the gap-ledger
corpora only SPARKNaCl has such runs, 32 of its 5,576. With a stop five
times longer, the run settles exactly the same obligations. The cost is
the time those queries now take: SPARKNaCl uses 253 s of CPU time instead
of 125 s, and the other four corpora take what they take under the time
limit.

`analysisConfiguration.solverLimit` in every JSON and SARIF report states
the limit in force, for example `"time 2000 ms"` or
`"steps 3000, time 6000 ms"`.

## Analyzing in several processes

`--jobs=<n>` analyzes the sources of a run in `<n>` processes, and
`--jobs=0` or `--jobs=auto` in one for each processor. `-j<n>`, `-j <n>`
and `--jobs <n>` are the same option. The report is the one a single
process gives: the same findings in the same order, the same proof
obligations with the same statuses, the same lines on standard error, the
same exit status, and the same baseline fingerprints, in every format.

How it works: the analyzer starts `<n>` copies of itself. Each one finds
the same sources and builds the same summaries, then takes the sources one
at a time, the largest first. For each source it writes down what the
analysis found instead of reporting it. The run then goes through those
records in the order of the sources, through the code that a single
process uses to report. The passes over the whole program still run once,
in the run itself, after the sources: the instances of generic units, the
cycles between units, and the duplicate subprograms. If a copy ends before
it has written the record of a source, the run analyzes that source
itself.

The copies are processes, not threads: each has its own Libadalang
context, its own caches and its own solver processes, and nothing is
shared between them but the list of sources and the records. None of them
writes to the terminal: their output goes into the records, and only the
run reports. The records are kept in a directory of the directory of
temporary files (`TMPDIR`, `TMP` or `TEMP`, else `/tmp`), which the run
removes at the end. With `--verify`, each process asks one solver at a
time, so no more than `<n>` solver queries run at once.

A run that is killed does not leave its copies running: each one checks,
before each source and before each solver query, that the run that
started it still runs, and when it does not, the copy removes the
directory of the records and ends, and its solvers end with it. A run
interrupted together with its copies (Ctrl-C in a terminal) leaves the
directory behind; the next run with `--jobs` removes the directories of
runs that no longer run.

`--verify` on the benchmark corpora, on macOS with 14 processors (run of
2026-12-12; every report identical):

| Corpus | One process | `--jobs=8` |
|---|---:|---:|
| CoAP-SPARK | 509 s | 124 s |
| libkeccak | 207 s | 147 s |
| SPARKNaCl | 123 s | 93 s |
| AWS | 41 s | 15 s |
| GNATcoll | 24 s | 8 s |
| Tokeneer | 13 s | 4 s |
| The ten corpora | 935 s | 406 s |

SPARKNaCl spends 90 s on one source, `sparknacl.adb`, and libkeccak about
120 s on the instances of its generic units, which run in one process.
A small run can take longer with several processes than with one, since
each of them parses the project first: Project Bias, 8.2 s in one process,
takes 8.6 s with `--jobs=8`.

What limits the gain:

- A single source is not split: a run takes at least as long as its
  longest source takes alone.
- Each process parses the project and builds the summaries of its
  subprograms before it takes a source, and that part takes as long with
  more processes.
- The passes over generic instances run in one process.
- Each process holds its own copy of the parsed project, so memory is
  about `<n>` + 1 times that of a single process: on macOS, AWS takes
  0.5 GB in one process and 4.3 GB with `--jobs=8`, and the sources of
  AWS and of the Ada Drivers Library together (566,000 lines) 1.5 GB in
  one process and about 10 GB with `--jobs=8`. With `--jobs=0` on a host
  of many processors, choose `<n>` by the memory of the host too.
- With the default time limit, each solver query has 2,000 ms of
  wall-clock time. More processes load the host more, so a query close to
  the limit can go either way, as it can on a busier host (see "Solver
  limits and reproducible results"). `--solver-steps` removes that
  dependence.

## GNATprove's verdicts beside AdaLang's

Where a project is also proved with GNATprove, the log of that run can be
given to a `--verify` run:

```sh
gnatprove -P project.gpr --mode=all --report=all --output=oneline \
  > gnatprove.log
adalang_analyzer --verify --gnatprove-log=gnatprove.log \
  --format=json --output=adalang.json -P project.gpr
```

GNATprove is a separate tool, of AdaCore. AdaLang Analyzer does not contain
it and does not run it: it reads the text GNATprove wrote. Each check
message of the log is paired with the AdaLang obligation at the same place
and of the corresponding kind, and what GNATprove said of it -- `proved`,
`justified`, `not-proved` -- is reported with that obligation.

The verdict is GNATprove's and is reported as GNATprove's. It never changes
what AdaLang says: the `status` of every obligation, the `proofSummary` and
the findings are exactly what they are without the log, and an obligation
AdaLang left `Unproved` stays `Unproved`, with `"gnatprove": "proved"` next
to it. Nothing here makes a check proved by AdaLang.

The JSON report gains three things when a log is given:

- a `gnatprove` member on each obligation a check of the log is paired
  with;
- `gnatproveImport`, the counts: the checks of the log by verdict, and the
  checks GNATprove proved by what AdaLang has for them -- proved by AdaLang
  too (`provedByBoth`), an obligation AdaLang did not decide
  (`provedByGnatproveOnObligation`), no obligation
  (`provedByGnatproveWithoutObligation`), or an obligation AdaLang calls a
  definite error (`definiteErrorWhereGnatproveProved`). The four add up to
  the checks GNATprove proved: none is left out;
- `gnatproveChecks`, every check of the log with the obligation it is paired
  with or the reason it has none: AdaLang raises no obligation of that kind,
  has none at that place, has none in a file of that name, or two analyzed
  files have that name.

The text report prints the counts after those of the obligations, and `-v`
adds the verdict to each obligation's lines. SARIF carries the counts and
the verdict of each obligation in the run's properties.

Two counts are there to be looked at before anything else.
`definiteErrorWhereGnatproveProved` is a check GNATprove proved that AdaLang
calls a definite error: one of the two is wrong, or the log is of other
sources. `provedSafeWhereGnatproveNotProved` is an obligation AdaLang proved
whose check GNATprove did not prove; GNATprove gives up where its provers
run out of time, so this need not be a fault of either tool.

What the user answers for:

- **The log is that of the sources analyzed.** A log names a file without
  its directory and says nothing of the state of the sources it was written
  for. A log of an earlier state pairs badly, which shows as checks without
  an obligation; AdaLang cannot tell it from a check it has no obligation
  for.
- **What GNATprove's verdicts are worth.** They hold under GNATprove's own
  assumptions, switches and justifications, for which see its
  documentation. A `justified` check is one a reviewer accepted, not one a
  prover discharged.
- **The terms under which GNATprove is used.** AdaLang reads a file the
  user produced with their own copy of GNATprove.

A check of a generic unit, which GNATprove repeats for every instance, is
one check, as good as the worst of its instances. GNATprove reports the
initialization of an object once, at its declaration, where AdaLang checks
each read: the obligations about one object take the verdict together.

For routine analysis, start with the recommended preset:

```sh
alr exec -- ./bin/adalang_analyzer --recommended -P my_project.gpr
```

It enables defect-oriented control-flow, data-flow, handler, duplication,
known run-time failure, and unused-data checks. It intentionally excludes
coding-style rules, restricted-construct policies, mandatory SPARK contracts,
and DO-178C traceability rules. Select `--spark`, `--automotive`, or
`--do178c=<level>` when those stronger project policies actually apply.

### Project configuration file

Rather than reconstructing the same multi-flag invocation by hand on every
run, a team can check a config file into version control and let it be
picked up automatically. If a file named `adalang_analyzer.cfg` exists in
the current working directory, it is read before the real command line is
parsed. Its content is exactly the long-form flags described above, one or
more per line:

```text
# adalang_analyzer.cfg
--do178c=B
-checks=+Magic_Number,-No_Goto
-complexity-threshold=15
-P my_project.gpr
```

Blank lines and lines whose first non-blank character is `#` are comments,
the same convention used by `--baseline` files. There is no separate
key/value grammar: ordinary analyzer flags and positional arguments use the
same syntax as the command line. Tokens are separated by spaces or tabs;
shell-style quoting and escaping are not supported. The options that select
configuration behavior, `--config` and `--no-config`, must be given on the
real command line because they are processed before the configuration file
is loaded.

The config file's flags are treated as if they were typed first on the
command line, and the real command-line flags are processed afterward. A
real flag therefore overrides whatever the config file set, exactly as two
occurrences of the same flag override each other in sequence today; it does
not merge with a preset. For example, a config file selecting individual
checks combined with `--spark` on the real command line does not run both
sets together, the same way giving `-checks=...` followed by `--spark` on
the command line alone would not.

Use `--config=<file>` to load a specific file instead of relying on
auto-discovery (an explicit path that does not exist is a hard error), or
`--no-config` to skip auto-discovery entirely and fall back to whatever the
real command line alone specifies.

### Output formats

`--format=<name>` selects `text` (default, human-readable), `json`, or
`sarif`. JSON and SARIF carry the same underlying data — ordinary findings,
`--verify` proof obligations and their summary, and an
`analysisConfiguration` manifest recording exactly what ran (version,
preset, enabled rules, thresholds, analyzed files) — while SARIF additionally
follows the schema CI code-scanning integrations expect. Only JSON/SARIF, or
plain text run with `-v`, include full per-obligation proof detail; plain
text without `-v` prints only the aggregate summary.

For CI systems that consume SARIF:

```sh
./bin/adalang_analyzer -checks='*' --format=sarif \
  --output=adalang.sarif --baseline=adalang.baseline src/*.adb
```

SonarQube users can consume these results directly through
[SonarAdaPlugin](https://github.com/mmartign/SonarAdaPlugin), a SonarQube
Server extension for Ada that runs AdaLang Analyzer (or imports its JSON
report) and publishes findings as SonarQube issues alongside AdaControl and
GNATtest results.

JSON and SARIF reports include an `analysisConfiguration` manifest containing
the analyzer version, selected preset, exact enabled-rule set, configurable
thresholds, project and scenario inputs, config and baseline paths, analyzed
files, and the number of skipped checks. This records the effective
configuration after all config-file and command-line refinements; the preset
name alone is not treated as sufficient evidence.

Create or deliberately refresh the baseline after reviewing the complete
finding set:

```sh
./bin/adalang_analyzer -checks='*' \
  --write-baseline=adalang.baseline src/*.adb
```

Run the structured-output regression alongside the bug-finding suite:

```sh
sh tests/run_recommended.sh
sh tests/run_recommended_gate.sh
sh tests/run_quality_metrics.sh
sh tests/run_reporting.sh
sh tests/run_control_flow_graph_model.sh
sh tests/run_automotive.sh
sh tests/run_automotive_evidence.sh
sh tests/run_do178c.sh
sh tests/run_cli_robustness.sh
sh tests/run_config_file.sh
sh tests/run_circular_dependencies.sh
sh tests/run_verification.sh
sh tests/run_verification_mutations.sh
sh tests/run_seeded_defects.sh
sh tests/run_proof_path_evidence.sh
sh tests/run_gnatprove_differential.sh
sh tests/run_performance_smoke.sh
```

The performance smoke test scans the analyzer's own sources with every check
and uses a deliberately generous default ceiling to catch accidental
algorithmic regressions rather than normal machine-to-machine variation: 0.55
milliseconds for each line of those sources, and at least 15 seconds.
Override it with `ADALANG_MAX_SMOKE_SECONDS` on controlled benchmark workers.

JSON reports include proof-obligation details alongside ordinary findings.
These are separate evidence channels: finding baselines affect violations but
do not suppress or alter proof obligations.
