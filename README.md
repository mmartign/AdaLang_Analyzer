# AdaLang Analyzer

<div align="center">

### Ship safer Ada. Reach stronger verification sooner.

**A transparent, CI-ready static analyzer for ordinary Ada and SPARK-bound
codebases. Find defects, enforce engineering policy, and expose proof-readiness
gaps while they are still inexpensive to fix.**

[![CI](https://github.com/mmartign/AdaLang_Analyzer/actions/workflows/ci.yml/badge.svg)](https://github.com/mmartign/AdaLang_Analyzer/actions/workflows/ci.yml)
[![Version](https://img.shields.io/badge/version-1.20.0-5b4ee5.svg)](CHANGELOG.md)
[![Checks](https://img.shields.io/badge/checks-304-0f766e.svg)](https://mmartign.github.io/AdaLang_Analyzer/checks.html)
[![Docs](https://img.shields.io/badge/docs-site-1f6feb.svg)](https://mmartign.github.io/AdaLang_Analyzer/)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg)](CONTRIBUTING.md)

[Quick start](#quick-start) · [Capabilities](#one-analyzer-five-high-value-workflows) ·
[Evidence](#evidence-you-can-inspect) · [Safety profiles](#4-safety-and-certification-support) ·
[Documentation](https://mmartign.github.io/AdaLang_Analyzer/) ·
[Commercial support](#commercial-support-from-spazio-it)

</div>

---

AdaLang Analyzer gives Ada teams a practical analysis layer between a compiler
and full formal verification. It works on ordinary Ada, including scoped or
partially complete source sets, and produces reviewable findings with source
locations, rule guidance, explanations, and evidence. When stronger assurance
is justified, its SPARK-readiness checks help teams spend proof effort on the
code that is ready for it.

Built on [Libadalang](https://github.com/AdaCore/libadalang) and maintained by
[Spazio IT](https://spazioit.com/), the analyzer combines **304
checks**, bounded scalar verification, safety-oriented profiles, stable
baselines, and text/JSON/SARIF reporting in one open implementation.

## The business case

Defects found late in a high-integrity program are rarely local: they ripple
through reviews, traceability, tests, proof, and certification evidence.
AdaLang Analyzer moves useful feedback closer to the developer without asking
every file to be SPARK-ready first.

| Engineering pressure | What AdaLang Analyzer contributes |
| --- | --- |
| Expensive late-cycle rework | Finds known runtime failures, suspicious control/data flow, unsafe constructs, and maintainability risks during local development and CI. |
| Inconsistent coding-policy reviews | Turns selected project rules and thresholds into a repeatable, version-controlled quality gate. |
| Difficult SPARK adoption | Highlights contract, dependency, initialization, aliasing, and bounded-proof issues before a full GNATprove campaign. |
| Audit evidence scattered across tools | Emits JSON, SARIF, configuration manifests, stable baselines, and per-objective compliance-support reports. |
| Proprietary analysis that is hard to inspect | Ships its rules, evidence corpus, assurance boundary, and known limitations as reviewable source and documentation. |

## Quick start

Download the archive for your system from the
[latest release](https://github.com/mmartign/AdaLang_Analyzer/releases/latest)
(Linux on x86-64, macOS on Apple silicon, Windows on x86-64), unpack it,
and analyze a GNAT project with the curated low-noise preset:

```sh
tar -xzf adalang_analyzer-<version>-linux-x86_64.tar.gz
adalang_analyzer-<version>-linux-x86_64/bin/adalang_analyzer --recommended -P my_project.gpr
```

The archive holds the analyzer, which needs nothing installed beside it,
and the CVC5 and Z3 solvers that `--verify` runs. Keep a GNAT toolchain on
`PATH`, or one that Alire installed: the analyzer asks it where the Ada
run-time library's sources are. In an Alire workspace, run the analyzer
through `alr exec --`, so that the projects yours imports are found.

Or build it with [Alire](https://alire.ada.dev/):

```sh
git clone https://github.com/mmartign/AdaLang_Analyzer.git
cd AdaLang_Analyzer
alr build
alr exec -- ./bin/adalang_analyzer --recommended -P my_project.gpr
```

An ObjectAda project, as the Aonix ObjectAda IDE and its successors save
it, is analyzed the same way, even on another machine than the Windows one
it was saved on:

```sh
alr exec -- ./bin/adalang_analyzer --recommended -P legacy/legacy.prj
```

The views of Rational Apex and ApexAda subsystems, whose sources are named
`counters.1.ada` and `counters.2.ada`, are named directly
([how](https://mmartign.github.io/AdaLang_Analyzer/configuration.html#rational-apex-and-apexada-sources)):

```sh
alr exec -- ./bin/adalang_analyzer --recommended \
  --apex-view=app.ss/main.wrk --apex-import=util.ss/main.wrk
```

Create a SARIF quality gate for CI:

```sh
alr exec -- ./bin/adalang_analyzer --recommended -P my_project.gpr \
  --format=sarif --output=adalang.sarif --baseline=adalang.baseline
```

The process exits unsuccessfully for new violations or invalid input. Findings
matched by a reviewed baseline remain visible in structured reports but do not
fail the run, allowing teams to adopt the analyzer incrementally instead of
stopping delivery for existing technical debt.

Analyze a large project in several processes, with the report one process
gives
([how](https://mmartign.github.io/AdaLang_Analyzer/configuration.html#analyzing-in-several-processes)):

```sh
alr exec -- ./bin/adalang_analyzer --verify -P my_project.gpr --jobs=8
```

The [full flag, configuration-file, and output-format reference](https://mmartign.github.io/AdaLang_Analyzer/configuration.html)
lives in the documentation site.

## One analyzer, five high-value workflows

### 1. Daily defect detection

Use `--recommended` for a deliberately low-noise first pass over ordinary Ada.
It covers high-value control-flow, data-flow, exception, duplication,
known-runtime-failure, and unused-data checks without imposing a new style
guide on the team.

### 2. Enforceable engineering policy

Select any combination of 304 checks, tune complexity/nesting/parameter/line
length thresholds, and commit the configuration with the project. Every rule
has a reliability, security, or maintainability classification and a severity
that survives into JSON and SARIF. Browse the full
[checks catalogue](https://mmartign.github.io/AdaLang_Analyzer/checks.html).

175 of them are opt-in coding-standard checks — naming conventions, layout,
restricted constructs, object-oriented design, representation items,
complexity limits, and the compiler's own warnings, style checks and
restrictions — configured with `-rule-param=<check>.<name>=<value>`.
Together with the rest of the catalogue they cover every one of
GNATcheck's 212 general-purpose rules, and answer to GNATcheck's rule names
(`-checks=positional_parameters`) as well as their own; the
[GNATcheck rule comparison](https://mmartign.github.io/AdaLang_Analyzer/gnatcheck-rule-comparison.html)
lists every pairing and how it was checked.

### 3. A bridge into SPARK

Use `--spark` and `--verify` to identify missing or inconsistent `Global` and
`Depends` contracts, uninitialized outputs, aliasing risks, known contract or
runtime-check failures, and bounded scalar obligations. Results distinguish
`Proved_Safe`, `Definite_Error`, `Unproved`, `Unreachable`, and `Unsupported`
instead of turning an analysis boundary into a guess.

### 4. Safety and certification support

Use `--automotive` or `--do178c=<A|B|C|D>` for review profiles aimed at
high-integrity development. Generate Markdown or JSON evidence reports that
connect enabled checks, open/baselined findings, suppressions, and explicit
gaps to review objectives. See the
[DO-178C verification-support profiles](https://mmartign.github.io/AdaLang_Analyzer/do178c-profiles.html)
and [compliance reporting](https://mmartign.github.io/AdaLang_Analyzer/compliance-reporting.html).

These profiles support engineering and verification activities; they do not
certify ISO 26262, MISRA, AUTOSAR, or DO-178C compliance by themselves.

### 5. Legacy code and new code under different rules

Ada 83 code that works is not to be rewritten for style, while new and
changed code is to be clean. `--profile=bug-risk` enables the 67 checks of
defects, risks and portability, `--profile=style` the 46 checks of style and
modernization, and `--profile=bug-risk,style` both. Each source has an
edition of Ada (83, 95, 2005, 2012 or 2022): the one its `pragma Ada_83` ..
`pragma Ada_2022` names, else the one its project's `-gnat83` ..
`-gnat2022` switch names, else `--ada-version`. Advice that needs a later
edition, such as an if expression or an `overriding` indicator, is given
only to sources of that edition. `--changed-since` with `--scope` or
`--style-scope` keeps the findings to what a branch changed, or to the
sources of a recent edition:

```sh
# Defects everywhere; style on the lines this branch changed and in Ada 2012 sources
./bin/adalang_analyzer --profile=bug-risk,style --ada-version=83 \
  --changed-since=origin/main --style-scope=ada2012,changed-lines -P app.gpr
```

For code on its way to a newer compiler, `Obsolescent_Feature` reports what
a later edition made obsolescent (RM Annex J) and `Reserved_Word_Identifier`
the identifiers it made reserved words. See
[Profiles](https://mmartign.github.io/AdaLang_Analyzer/configuration.html#profiles),
[Editions of Ada](https://mmartign.github.io/AdaLang_Analyzer/configuration.html#editions-of-ada)
and [Reporting on what changed](https://mmartign.github.io/AdaLang_Analyzer/configuration.html#reporting-on-what-changed).

## Why teams choose AdaLang Analyzer

- **Useful before full project closure** — analyze ordinary Ada files or a
  scoped project slice when a whole-program proof workflow cannot yet start.
- **Conservative by design** — unsupported proof cases stay unsupported;
  individual safe results never become claims about an entire program.
- **Built for automation** — stable exit behavior, baselines, project scenario
  variables, config files, JSON, and SARIF make rollout practical in CI.
- **Evidence-rich results** — diagnostics can carry `why:` and `evidence:`
  details; structured reports preserve the exact effective configuration.
- **Fits existing quality infrastructure** — consume reports in code-scanning
  systems or publish them to SonarQube through
  [SonarAdaPlugin](https://github.com/mmartign/SonarAdaPlugin).
- **Open and commercially supportable** — inspect the implementation under
  GPL-3.0-or-later, or engage Spazio IT for integration, custom rules,
  qualification assistance, and long-term support.

## Evidence you can inspect

This project treats precision as a release artifact, not a marketing adjective.
Its regression and quality gates include a growing boundary-case corpus,
adversarial verification mutations, proof-path evidence, self-analysis, and
comparisons on independently authored Ada/SPARK projects.

Across **5,685 proof obligations** that AdaLang Analyzer and GNATprove could
both evaluate at the same location in five independently authored,
fully-proved corpora, the recorded comparisons contain:

| Observed result | Count |
| --- | ---: |
| AdaLang called safe where GNATprove did not prove safe | **9** |
| AdaLang called a definite error where GNATprove proved safe | **0** |

The nine checks AdaLang calls safe hold, GNATprove's provers reaching their
time or step limit on each. Two are the preservations of two invariants of
one loop in SPARKNaCl (`sparknacl-sign.adb`, lines 604 and 589): an
iteration of the loop writes none of the elements either invariant speaks
of on the next one but the one it sets to 0. Seven are the precondition of
`Set_Scalar` in the setters of a 16-bit field that RecordFlux generates for
CoAP-SPARK: `Fits_Into (Val, 16)` of a value of a type `range 0 .. 2**16 -
1`.

This is evidence of precision on AdaLang Analyzer's supported subset, not a
claim of GNATprove-equivalent coverage: AdaLang returns `Unproved` or
`Unsupported` substantially more often. Review the methodology, pinned
revisions, per-corpus results, and limitations in the
[benchmark suite](benchmarks/README.md), and the current release evidence in
[quality/](quality/README.md).

## A deliberate place in the toolchain

```text
Compiler feedback
      │
      ▼
AdaLang Analyzer
  coding policy · defect detection · bounded obligations · SPARK readiness
      │
      ├──► JSON / SARIF / SonarQube / CI quality gates
      │
      ▼
Selected critical SPARK components
      │
      ▼
GNATprove and project-specific verification / qualification activities
```

AdaLang Analyzer does not replace GNATprove, exhaustive whole-program defect
analysis, dynamic testing, coverage measurement, or a certification lifecycle.
`Proved_Safe` applies only to the reported obligation under its reported
assumptions. The binding claim vocabulary is in
[Positioning and approved claims](https://mmartign.github.io/AdaLang_Analyzer/positioning.html);
result semantics are in
[the assurance model](https://mmartign.github.io/AdaLang_Analyzer/assurance-model.html);
and the exact verification boundary is in the
[supported verification subset](https://mmartign.github.io/AdaLang_Analyzer/supported-verification-subset.html).

## Documentation

The full reference and assurance documentation is published as a searchable
site: **<https://mmartign.github.io/AdaLang_Analyzer/>**

- [Configuration and usage reference](https://mmartign.github.io/AdaLang_Analyzer/configuration.html)
  — every flag, the project configuration file, and output formats.
- [Checks catalogue](https://mmartign.github.io/AdaLang_Analyzer/checks.html)
  — all 304 checks with category, severity, and purpose.
- [Positioning and approved claims](https://mmartign.github.io/AdaLang_Analyzer/positioning.html),
  [assurance model](https://mmartign.github.io/AdaLang_Analyzer/assurance-model.html),
  [supported verification subset](https://mmartign.github.io/AdaLang_Analyzer/supported-verification-subset.html),
  [false-safe response policy](https://mmartign.github.io/AdaLang_Analyzer/false-safe-response.html).
- Safety & certification support:
  [DO-178C profiles](https://mmartign.github.io/AdaLang_Analyzer/do178c-profiles.html),
  [compliance reporting](https://mmartign.github.io/AdaLang_Analyzer/compliance-reporting.html),
  and the non-normative
  [automotive](https://mmartign.github.io/AdaLang_Analyzer/automotive-compliance-matrix.html),
  [DO-178C](https://mmartign.github.io/AdaLang_Analyzer/do178c-compliance-matrix.html),
  and [EN 50128](https://mmartign.github.io/AdaLang_Analyzer/en50128-rail-compliance-matrix.html)
  compliance matrices.
- [GNATcheck rule comparison](https://mmartign.github.io/AdaLang_Analyzer/gnatcheck-rule-comparison.html)
  and [benchmark & quality evidence](https://mmartign.github.io/AdaLang_Analyzer/evidence.html).

The site is built with [mdBook](https://rust-lang.github.io/mdBook/) from
[`docs/`](docs/); see [`CONTRIBUTING.md`](CONTRIBUTING.md) for how to preview
it locally. Project history is in [`CHANGELOG.md`](CHANGELOG.md).

## Independence and lineage

AdaLang Analyzer is built on AdaCore's open-source Libadalang semantic engine,
which it uses as a library; it contains no code from `libadalang-tools`,
GNATcheck, or GNATprove. It is an independent project maintained solely by
Spazio IT and is not endorsed, sponsored, or officially supported by AdaCore.
“Libadalang” and “AdaCore” are trademarks of AdaCore.

GNATprove is a separate tool of AdaCore. AdaLang Analyzer does not include
it or run it; `--gnatprove-log` reads a log the user produced with their
own copy and reports GNATprove's verdicts as GNATprove's, beside AdaLang's
own.

## Requirements

To run a release archive:

- Linux on x86-64 with the GNU C library 2.35 or later (Ubuntu 22.04,
  Debian 12 and later), macOS 26 or later on Apple silicon, or Windows 10
  or later on x86-64;
- a GNAT toolchain, for the sources of the Ada run-time library.

To build from source:

- [Alire](https://alire.ada.dev/) and a GNAT Ada toolchain;
- optionally, the Alire `gnatprove` package for scalar VC discharge and
  GNATprove differential tests;
- Linux, macOS or Windows; CI builds and tests all three on every change;
- the dependencies declared in `alire.toml`, which Alire resolves during the
  build.

## Build

From the repository root:

```sh
alr build
```

The executable is produced under `bin/`.

On Windows, move Alire's cache to a short path once, before the first
build. Under the default cache, `%LOCALAPPDATA%\alire\cache`, one of the
dependencies does not link: a path the linker is given is longer than the
260 characters Windows allows.

```powershell
alr settings --global --set cache.dir C:\alire-cache
alr build
```

The Windows executable, `bin\adalang_analyzer.exe`, needs no DLL beside it
and runs from any shell. The test suite is a set of POSIX shell scripts;
on Windows, run it from Git Bash.

Run the complete repository gate:

```sh
sh tests/run_all.sh
```

The gate builds the current sources and runs all regression, reporting,
quality, model, performance, and verification suites. Its differential stage
runs 34 clean and 67 deliberately broken units through GNATprove when that tool
is installed, compares more than a dozen further fixtures with it check by
check, and reports an explicit skip otherwise. A separate seeded
mutation campaign guards all 20 enumerated obligation families against
false-safe regressions. A proof-path evidence gate maps 116
abstract-interpretation, flow, static-evaluation, contract-transfer, and
external-prover routes to every one of the 51 current `Proved_Safe`
producer sites, including adversarial and solver-boundary cases.

## Commercial support from Spazio IT

Open source is the starting point; successful adoption is the outcome.
[Spazio IT](https://spazioit.com/) helps high-integrity teams turn AdaLang
Analyzer into a dependable part of their engineering lifecycle.

| Engagement | Typical outcome |
| --- | --- |
| Pilot and rollout | Evaluate the analyzer on representative code, tune a low-noise policy, establish a baseline, and integrate CI reporting. |
| Enterprise support | Obtain a maintained support path, issue triage, upgrade guidance, and continuity for long-lived programs. |
| Custom rule development | Encode company, program, or review-board policies directly in the analyzer and its evidence gates. |
| SPARK adoption | Assess proof readiness, prioritize components, improve contracts, and design the handoff into GNATprove. |
| Qualification assistance | Build project-specific plans and evidence for DO-330, DO-178C, ISO 26262 TCL3, ECSS, and related assurance contexts. |
| Qualification and validation kits | Receive the tool qualification data and a re-runnable validation suite for one frozen release in your configuration, maintained for the program's lifetime ([details](https://mmartign.github.io/AdaLang_Analyzer/commercial-offering.html)). |
| Training | Equip developers and reviewers to use static analysis, Ada/SPARK contracts, and formal methods effectively. |

For organizations that prefer a ready-to-run quality platform, AdaLang
Analyzer and SonarAdaPlugin are also available pre-integrated with SonarQube
in Spazio IT's
[SAFe Toolset](https://spazioit.com/pages_en/sol_inf_en/code_quality_en/safe-toolset-en/),
covering C, C++, and Ada workflows for aerospace, defense, automotive,
railway, and industrial programs.

> **Bring a representative codebase. Leave with a concrete adoption plan.**
>
> [Request a demo, pilot, or technical consultation](mailto:info@spazioit.com?subject=AdaLang%20Analyzer%20inquiry)

## Contributing

Bug reports, precision feedback, and focused pull requests are welcome,
including from outside contributors. See [CONTRIBUTING.md](CONTRIBUTING.md)
for the basic contribution workflow and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
for community expectations. Suspected security vulnerabilities should be
reported per [SECURITY.md](SECURITY.md) rather than as a public issue.

## License

This project is distributed under the
[GNU General Public License, version 3 or later](LICENSE)
(`GPL-3.0-or-later`). Every source file of the analyzer, in `src/`, carries
the same header: the Spazio IT copyright notice and that SPDX license
identifier.

Libadalang is a separate dependency distributed under the Apache License 2.0
with LLVM Exceptions (`Apache-2.0 WITH LLVM-exception`). Its license does not
replace or alter this project's GPL license.
