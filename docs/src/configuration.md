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
--automotive     Enable the strict automotive Ada preset
--do178c=<level> Enable DO-178C verification support for level A, B, C, or D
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
`--automotive` or `--do178c`) replaces the checks selected before it rather
than adding to them. A preset given after `--verify` also turns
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
