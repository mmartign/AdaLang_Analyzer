--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Exceptions;

with Adalang_Analyzer.Rules;

--  Runtime configuration shared across the whole run: which checks are
--  enabled, the configurable thresholds, and the verbosity flags. Kept
--  separate from Adalang_Analyzer.Rules (the static check registry) so
--  that registry stays a pure, stateless constant table.
package Adalang_Analyzer.Config is

   Analyzer_Version : constant String := "1.19.1";

   type Rule_State is (Disabled, Enabled);
   type Preset_Kind is
     (No_Preset, Recommended_Preset, SPARK_Preset, Verification_Preset,
      Automotive_Preset, DO_178C_Preset, Profile_Preset);
   type Assurance_Profile is
     (No_Assurance_Profile, DO_178C_Level_A, DO_178C_Level_B,
      DO_178C_Level_C, DO_178C_Level_D);

   Rule_States : array (Rules.Rule_Kind) of Rule_State :=
     (others => Disabled);

   Active_Preset : Preset_Kind := No_Preset;
   Selected_Profiles : array (Rules.Selectable_Profile) of Boolean :=
     (others => False);
   --  The profiles --profile selected, when Active_Preset is
   --  Profile_Preset.
   Active_Assurance_Profile : Assurance_Profile := No_Assurance_Profile;
   Verification_Mode : Boolean := False;
   --  Enables the bounded CFG/fixed-point verifier. This is intentionally
   --  separate from --spark, which remains a readiness/finding preset.

   GNAT_Compiled : Boolean := True;
   --  The sources are compiled by GNAT: those of GNAT projects (*.gpr) and
   --  files named on the command line. False when the run reads an
   --  ObjectAda project (*.prj). With GNAT, verification takes the base
   --  range of an integer type declared "range L .. H" to be the one GNAT
   --  chooses, to prove that a result does not overflow; never to find
   --  that one does.

   Verbose_Mode : Boolean := False;
   Quiet_Mode   : Boolean := False;
   Default_Complexity_Threshold  : constant Positive := 10;
   Default_Nesting_Threshold     : constant Positive := 4;
   Default_Parameter_Threshold   : constant Positive := 6;
   Default_Line_Length_Threshold : constant Positive := 120;
   Default_Generic_Threshold     : constant Positive := 10;
   Default_Dependency_Threshold  : constant Positive := 20;

   Complexity_Threshold  : Positive := Default_Complexity_Threshold;
   Nesting_Threshold     : Positive := Default_Nesting_Threshold;
   Parameter_Threshold   : Positive := Default_Parameter_Threshold;
   Line_Length_Threshold : Positive := Default_Line_Length_Threshold;
   Generic_Threshold     : Positive := Default_Generic_Threshold;
   Dependency_Threshold  : Positive := Default_Dependency_Threshold;

   procedure Set_Rule_Parameter
     (Rule : Rules.Rule_Kind; Name : String; Value : String);
   --  Records a named parameter of one check, as given by
   --  "-rule-param=<check>.<name>=<value>". Name is case-insensitive; a
   --  later value for the same check and name replaces the earlier one.

   function Rule_Parameter
     (Rule : Rules.Rule_Kind; Name : String; Default : String) return String;
   function Rule_Parameter
     (Rule : Rules.Rule_Kind; Name : String; Default : Natural) return Natural;
   --  The parameter's recorded value, or Default when none was given (or,
   --  for the numeric form, when the recorded text is not a number).

   function Without_Memo_Marks (Text : String) return String;
   --  Text without the " (memoized)" that Libadalang adds to the message of
   --  an error it raises again from its caches. Whether a property's error
   --  is raised afresh or from a cache depends on the sources analyzed
   --  before in the same process: a report text that quotes the message
   --  says the same without it, whatever came before (and with --jobs).

   procedure Log_Verbose (Message : String);
   --  Prints a diagnostic line when Verbose_Mode is set and Quiet_Mode isn't.

   procedure Log_Verbose_Once (Message : String);
   --  Prints one occurrence of a recoverable semantic diagnostic. Libadalang
   --  can propagate the same memoized resolution failure through many
   --  dependent property queries; those repetitions add no new information.

   procedure Report_Recoverable_Failure_Once
     (Rule       : String;
      Operation  : String;
      Source     : String;
      Occurrence : Ada.Exceptions.Exception_Occurrence);
   --  Emits an always-visible warning for an internal analysis failure that
   --  was handled with a conservative fallback. Identical warnings are
   --  collapsed so one failing semantic property cannot flood stderr.

   procedure Replay_Once (Canonical : String; Warning : Boolean);
   --  Log_Verbose_Once (Warning False) or Report_Recoverable_Failure_Once
   --  (Warning True) given the message as they make it canonical: how the
   --  run gives one a worker of --jobs recorded.

   function Assurance_Profile_Name return String;
   --  Stable human-readable name included in structured evidence.

   function Preset_Name return String;
   --  Stable command-line preset identifier included in structured evidence.

   function Structural_Coverage_Objective return String;
   --  Coverage objective associated with the selected DO-178C level. This is
   --  metadata only: AdaLang Analyzer does not itself measure test coverage.

end Adalang_Analyzer.Config;
