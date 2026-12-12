--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Characters.Latin_1;
with Ada.Characters.Handling;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Exceptions;
with Ada.Strings;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with System.Multiprocessors;

with GNAT.OS_Lib; use type GNAT.OS_Lib.String_Access;

with GNATCOLL.VFS;

with Libadalang.Analysis;
with Libadalang.Auto_Provider;
with Libadalang.Unit_Files;

with Adalang_Analyzer.Apex_Views;
with Adalang_Analyzer.Change_Scope;
with Adalang_Analyzer.Checks;
with Adalang_Analyzer.Circular_Dependencies;
with Adalang_Analyzer.Compiler_Checks;
with Adalang_Analyzer.GNATcheck_Names;
with Adalang_Analyzer.Gnatprove_Import;
with Adalang_Analyzer.Clone_Detection;
with Adalang_Analyzer.Compliance_Mapping;
with Adalang_Analyzer.Config;        use Adalang_Analyzer.Config;
with Adalang_Analyzer.Config_File;   use Adalang_Analyzer.Config_File;
with Adalang_Analyzer.Flow_Contracts;
with Adalang_Analyzer.Flow_Interp;
with Adalang_Analyzer.Job_Records;
with Adalang_Analyzer.Jobs;
with Adalang_Analyzer.Language_Versions;
with Adalang_Analyzer.Proof_Obligations;
with Adalang_Analyzer.Project_Files; use Adalang_Analyzer.Project_Files;
with Adalang_Analyzer.Report;        use Adalang_Analyzer.Report;
with Adalang_Analyzer.Rules;         use Adalang_Analyzer.Rules;
with Adalang_Analyzer.Subprogram_Summaries;
with Adalang_Analyzer.Termination;
with Adalang_Analyzer.Text_Utils;    use Adalang_Analyzer.Text_Utils;
with Adalang_Analyzer.Unit_Provider;
with Adalang_Analyzer.VC_Prover;

package body Adalang_Analyzer.CLI is

   use type Ada.Directories.File_Kind;

   --  The options that take a value after "=" or as the next argument,
   --  for the profiles, the editions and the scopes.
   Valued_Options : constant array (1 .. 5) of GNAT.OS_Lib.String_Access :=
     (new String'("--profile"), new String'("--ada-version"),
      new String'("--changed-since"), new String'("--scope"),
      new String'("--style-scope"));

   Show_Help_Flag   : Boolean := False;
   Show_Version     : Boolean := False;
   List_Checks_Only : Boolean := False;
   Invalid_Options  : Boolean := False;
   Baseline_File    : Unbounded_String;
   Baseline_Output  : Unbounded_String;
   Gnatprove_Log_Option : constant String := "--gnatprove-log=";
   Apex_View_Option      : constant String := "--apex-view=";
   Apex_Import_Option    : constant String := "--apex-import=";
   Solver_Steps_Option   : constant String := "--solver-steps=";
   Solver_Timeout_Option : constant String := "--solver-timeout=";
   Jobs_Option           : constant String := "--jobs=";
   Jobs_Count       : Positive := 1;
   --  --jobs: the processes that analyze the sources.
   Worker_Directory : Unbounded_String;
   --  Set in a worker of --jobs (Adalang_Analyzer.Jobs).
   Gnatprove_Logs   : File_Name_Vectors.Vector;
   --  The GNATprove logs whose verdicts are set beside the obligations.
   Report_Filename  : Unbounded_String;
   Report_Format    : Output_Format := Text_Output;
   Compliance_Report_Standard : Unbounded_String;
   Compliance_Report_Output  : Unbounded_String;
   Compliance_Report_Format  : Output_Format := Text_Output;
   Compliance_Report_Format_Set : Boolean := False;
   --  Whether --compliance-report-format was actually given, since its
   --  value alone can't distinguish "explicitly markdown" from "never
   --  touched" (both are Text_Output). Needed to catch
   --  --compliance-report-format/--compliance-report-output given without
   --  the --compliance-report=<standard> that makes them meaningful.

   function Normalized_File_Name (Name : String) return String is
   begin
      return Ada.Directories.Full_Name (Name);
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         --  Preserve invalid or inaccessible inputs so Process_File can emit
         --  its normal diagnostic. Exact repetitions are still collapsed.
         return Name;
   end Normalized_File_Name;

   --  Name as GNATCOLL.VFS is to be given it. On Windows GNATCOLL takes
   --  "C:/dir/unit.ads", the form Git Bash and MSYS hand a program, for a
   --  name relative to the current directory, and the file it makes of it
   --  does not exist; the slashes become backslashes there, as Libadalang
   --  makes them when it opens a file. Elsewhere Name is unchanged.
   function Host_File_Name (Name : String) return String is
      Result : String := Name;
   begin
      if GNAT.OS_Lib.Directory_Separator = '\' then
         for C of Result loop
            if C = '/' then
               C := '\';
            end if;
         end loop;
      end if;
      return Result;
   end Host_File_Name;

   --  What GNATprove said, in the logs given, of the checks it has and of
   --  the obligations that stand for them. The verdicts are GNATprove's:
   --  the counts of the obligations above are AdaLang's own and are as
   --  they would be without the logs.
   procedure Put_Gnatprove_Summary is
      package Import renames Adalang_Analyzer.Gnatprove_Import;
      Sum : constant Import.Summary := Import.Totals;
   begin
      Ada.Text_IO.Put_Line ("");
      Ada.Text_IO.Put_Line
        ("GNATprove verdicts (read from " &
         To_Decimal (Import.Log_Count) &
         (if Import.Log_Count = 1 then " log" else " logs") &
         "; not AdaLang's own results):");
      Ada.Text_IO.Put_Line
        ("  Checks in the log : " & To_Decimal (Sum.Checks) & " (" &
         To_Decimal (Sum.Proved) & " proved, " &
         To_Decimal (Sum.Justified) & " justified, " &
         To_Decimal (Sum.Not_Proved) & " not proved)");
      Ada.Text_IO.Put_Line
        ("  Of the checks GNATprove proved:");
      Ada.Text_IO.Put_Line
        ("    proved by AdaLang too : " & To_Decimal (Sum.Proved_By_Both));
      Ada.Text_IO.Put_Line
        ("    GNATprove's verdict alone, on an AdaLang obligation : " &
         To_Decimal (Sum.On_Obligation));
      Ada.Text_IO.Put_Line
        ("    GNATprove's verdict alone, no AdaLang obligation : " &
         To_Decimal (Sum.Without_Obligation));
      Ada.Text_IO.Put_Line
        ("    a definite error for AdaLang : " &
         To_Decimal (Sum.Error_Where_Proved));
      Ada.Text_IO.Put_Line
        ("  Proved by AdaLang where GNATprove did not prove : " &
         To_Decimal (Sum.Proved_Where_Not_Proved));
      Ada.Text_IO.Put_Line
        ("  Obligations with a GNATprove verdict : " &
         To_Decimal (Sum.Obligations_With_Verdict) & " of " &
         To_Decimal (Adalang_Analyzer.Proof_Obligations.Count));
   end Put_Gnatprove_Summary;

   procedure Deduplicate_Files (Files : in out File_Name_Vectors.Vector) is
      Unique_Files : File_Name_Vectors.Vector;
      Identities   : File_Name_Vectors.Vector;
   begin
      for Filename of Files loop
         declare
            Identity : constant String := Normalized_File_Name (Filename);
            Seen     : Boolean := False;
         begin
            for Existing of Identities loop
               if Existing = Identity then
                  Seen := True;
                  exit;  --  adalang-analyzer: ignore No_Exit
               end if;
            end loop;

            if not Seen then
               File_Name_Vectors.Append (Unique_Files, Filename);
               File_Name_Vectors.Append (Identities, Identity);
            end if;
         end;
      end loop;

      Files := Unique_Files;
   end Deduplicate_Files;

   --  Prints command-line usage for -h/--help and after an option error.
   procedure Show_Help is
   begin
      Ada.Text_IO.Put_Line ("Usage: adalang-analyzer [options] <source_files>");
      Ada.Text_IO.Put_Line ("");
      Ada.Text_IO.Put_Line
        ("Static analysis and bounded verification for Ada, based on Libadalang.");
      Ada.Text_IO.Put_Line ("");
      Ada.Text_IO.Put_Line ("Options:");
      Ada.Text_IO.Put_Line ("  -h, --help            Show this help and exit");
      Ada.Text_IO.Put_Line
        ("  -version, --version   Show version and exit");
      Ada.Text_IO.Put_Line ("  -P<project>.gpr       Analyze the sources of a GNAT project file");
      Ada.Text_IO.Put_Line ("  -P<project>.prj       Analyze the sources of an ObjectAda project file");
      Ada.Text_IO.Put_Line ("  -X<name>=<value>      Set a project scenario variable (repeatable)");
      Ada.Text_IO.Put_Line
        ("  --apex-view=<dir>     Analyze the sources of a Rational Apex " &
         "or ApexAda view,");
      Ada.Text_IO.Put_Line
        ("                        such as util.ss/main.wrk (repeatable)");
      Ada.Text_IO.Put_Line
        ("  --apex-import=<dir>   Resolve names with the sources of an " &
         "Apex view the");
      Ada.Text_IO.Put_Line
        ("                        analyzed ones import, without analyzing " &
         "them (repeatable)");
      Ada.Text_IO.Put_Line ("  -checks=<list>        Enable/disable checks");
      Ada.Text_IO.Put_Line ("  -list-checks          List available checks");
      Ada.Text_IO.Put_Line
        ("  --recommended         Enable low-noise defect checks");
      Ada.Text_IO.Put_Line
        ("  --spark               Enable proof-focused SPARK checks");
      Ada.Text_IO.Put_Line
        ("  --verify              Run bounded scalar verification");
      Ada.Text_IO.Put_Line
        ("  --gnatprove-log=<file>  With --verify: set beside each " &
         "obligation what");
      Ada.Text_IO.Put_Line
        ("                        GNATprove said of the same check, read " &
         "from the log");
      Ada.Text_IO.Put_Line
        ("                        of 'gnatprove --output=oneline " &
         "--report=all' (repeatable)");
      Ada.Text_IO.Put_Line
        ("  --solver-steps=<n>    With --verify: give each external solver " &
         "<n> steps per");
      Ada.Text_IO.Put_Line
        ("                        query instead of a time limit, so that " &
         "the results do");
      Ada.Text_IO.Put_Line
        ("                        not depend on the speed of the host");
      Ada.Text_IO.Put_Line
        ("  --solver-timeout=<ms> With --verify: the time each external " &
         "solver is given");
      Ada.Text_IO.Put_Line
        ("                        per query (default: 2000; with " &
         "--solver-steps, 2 per step)");
      Ada.Text_IO.Put_Line
        ("  --jobs=<n>, -j<n>     Analyze the sources in <n> processes " &
         "(0 or auto: one for");
      Ada.Text_IO.Put_Line
        ("                        each processor); the report is the one " &
         "of a single process");
      Ada.Text_IO.Put_Line
        ("  --automotive          Enable automotive Ada restrictions");
      Ada.Text_IO.Put_Line
        ("  --do178c=<A|B|C|D>    Enable a DO-178C verification-support profile");
      Ada.Text_IO.Put_Line
        ("  --profile=<list>      Enable the bug-risk profile (defects, " &
         "risks, portability),");
      Ada.Text_IO.Put_Line
        ("                        the style profile (style, " &
         "modernization), or both:");
      Ada.Text_IO.Put_Line
        ("                        --profile=bug-risk,style");
      Ada.Text_IO.Put_Line
        ("  --ada-version=<v>     Edition of the sources whose pragma " &
         "Ada_83 .. Ada_2022 or");
      Ada.Text_IO.Put_Line
        ("                        project switch -gnat83 .. -gnat2022 " &
         "gives none: 83, 95,");
      Ada.Text_IO.Put_Line
        ("                        2005, 2012 or 2022 (default: 2022)");
      Ada.Text_IO.Put_Line
        ("  --changed-since=<rev> Git revision the changes of --scope and " &
         "--style-scope");
      Ada.Text_IO.Put_Line
        ("                        are measured from (from where HEAD " &
         "left it)");
      Ada.Text_IO.Put_Line
        ("  --scope=<list>        Report findings only where an item " &
         "holds: all,");
      Ada.Text_IO.Put_Line
        ("                        changed-lines, changed-files, ada95, " &
         "ada2005, ada2012,");
      Ada.Text_IO.Put_Line
        ("                        ada2022 (sources of that edition or " &
         "later)");
      Ada.Text_IO.Put_Line
        ("  --style-scope=<list>  The same, for the checks of the style " &
         "profile only");
      Ada.Text_IO.Put_Line
        ("  --format=<text|json|sarif> Select report format (default: text)");
      Ada.Text_IO.Put_Line
        ("  --output=<file>       Write the report to a file");
      Ada.Text_IO.Put_Line
        ("  --baseline=<file>     Exclude matching fingerprinted findings");
      Ada.Text_IO.Put_Line
        ("  --write-baseline=<file> Write this run's finding fingerprints");
      Ada.Text_IO.Put_Line
        ("  --compliance-report=<standard>  Write a per-objective evidence " &
         "report ('do178c', 'iso26262', or 'en50128')");
      Ada.Text_IO.Put_Line
        ("  --compliance-report-output=<file>  Destination for " &
         "--compliance-report (default: stdout)");
      Ada.Text_IO.Put_Line
        ("  --compliance-report-format=<markdown|json>  Representation " &
         "for --compliance-report (default: markdown)");
      Ada.Text_IO.Put_Line
        ("  -complexity-threshold=<n>  Set complexity limit (default: 10)");
      Ada.Text_IO.Put_Line
        ("  -nesting-threshold=<n>     Set nesting depth limit (default: 4)");
      Ada.Text_IO.Put_Line
        ("  -parameter-threshold=<n>   Set parameter count limit (default: 6)");
      Ada.Text_IO.Put_Line
        ("  -line-length-threshold=<n> Set line length limit (default: 120)");
      Ada.Text_IO.Put_Line
        ("  -rule-param=<check>.<name>=<value>");
      Ada.Text_IO.Put_Line
        ("                           Set a named parameter of one check");
      Ada.Text_IO.Put_Line
        ("  -generic-threshold=<n> Set generic-instantiation limit (default: 10)");
      Ada.Text_IO.Put_Line
        ("  -dependency-threshold=<n> Set with-clause limit (default: 20)");
      Ada.Text_IO.Put_Line
        ("  -v, -verbose          Enable verbose output (required in text" &
         " format to list per-proof-obligation detail lines)");
      Ada.Text_IO.Put_Line ("  -q, -quiet            Suppress summary output");
      Ada.Text_IO.Put_Line
        ("  --config=<file>       Use this config file instead of " &
         Default_Config_File_Name);
      Ada.Text_IO.Put_Line
        ("  --no-config           Disable auto-discovery of " &
         Default_Config_File_Name);
      Ada.Text_IO.Put_Line ("  --                    Treat items as files");
      Ada.Text_IO.New_Line;
      Ada.Text_IO.Put_Line
        ("Options apply in order. A preset (--recommended, --spark, " &
         "--verify, --automotive,");
      Ada.Text_IO.Put_Line
        ("--do178c, --profile) replaces the checks selected before it, " &
         "and a preset after --verify");
      Ada.Text_IO.Put_Line
        ("turns verification off; -checks= after a preset refines it.");
   end Show_Help;

   --  Prints the tool's version for -version.
   procedure Print_Version is
   begin
      Ada.Text_IO.Put_Line ("adalang-analyzer version " & Analyzer_Version);
   end Print_Version;

   --  Prints every registered check with its description and remediation
   --  guidance, for -list-checks.
   procedure Print_Check_List is
   begin
      Ada.Text_IO.Put_Line ("Available checks:");
      for Rule in Rule_Kind loop
         Ada.Text_IO.Put_Line ("  " & To_String (Rule_Infos (Rule).Name) &
                               " [" & Quality_Name (Rule_Infos (Rule).Quality) & "/" &
                               Severity_Name (Rule_Infos (Rule).Severity) & "] - " &
                               To_String (Rule_Infos (Rule).Description));
         Ada.Text_IO.Put_Line ("    " &
                               To_String (Rule_Infos (Rule).Guidance));
         declare
            Names : constant String := GNATcheck_Names.Names_Of (Rule);
         begin
            if Names /= "" then
               Ada.Text_IO.Put_Line ("    GNATcheck: " & Names);
            end if;
         end;
         if Profile_Of (Rule) /= No_Profile then
            Ada.Text_IO.Put_Line
              ("    Profile: " & Profile_Name (Profile_Of (Rule)));
         end if;
      end loop;
   end Print_Check_List;

   --  Sets the checks Name stands for to Mode: the check of that name, or
   --  the checks paired with the GNATcheck rule of that name. False when
   --  Name is neither.
   function Set_Named_Checks (Name : String; Mode : Rule_State) return Boolean
   is
      Found : Boolean := False;
      Kind  : constant Rule_Kind := Lookup_Rule_Kind (Name, Found);
   begin
      if Found then
         Rule_States (Kind) := Mode;
         return True;
      end if;
      declare
         Paired : constant Rule_List := GNATcheck_Names.Checks_For (Name);
      begin
         for Rule of Paired loop
            Rule_States (Rule) := Mode;
         end loop;
         return Paired'Length > 0;
      end;
   end Set_Named_Checks;

   procedure Set_Report_Format (Name : String) is
      Value : constant String :=
        Ada.Characters.Handling.To_Lower
          (Ada.Strings.Fixed.Trim (Name, Ada.Strings.Both));
   begin
      if Value = "text" then
         Report_Format := Text_Output;
      elsif Value = "json" then
         Report_Format := JSON_Output;
      elsif Value = "sarif" then
         Report_Format := SARIF_Output;
      else
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid report format '" & Name & "'");
         Invalid_Options := True;
      end if;
   end Set_Report_Format;

   --  Validates a --compliance-report value before recording it, so an
   --  unsupported standard fails the invocation instead of silently
   --  producing no report.
   procedure Set_Compliance_Report_Standard (Name : String) is
      Found : Boolean;
      Ignored_Kind : constant Adalang_Analyzer.Compliance_Mapping.Standard_Kind
        := Adalang_Analyzer.Compliance_Mapping.Lookup_Standard (Name, Found);
      pragma Unreferenced (Ignored_Kind);
   begin
      if Found then
         Compliance_Report_Standard := To_Unbounded_String (Name);
      else
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: unsupported compliance standard '" & Name &
            "' (supported: 'do178c', 'iso26262', 'en50128')");
         Invalid_Options := True;
      end if;
   end Set_Compliance_Report_Standard;

   --  Validates a --compliance-report-format value. SARIF is deliberately
   --  not offered here: SARIF's result-oriented schema has no natural slot
   --  for the objective/evidence structure this report is built around --
   --  use --format=sarif for a SARIF rendering of the underlying findings
   --  instead.
   procedure Set_Compliance_Report_Format (Name : String) is
      Value : constant String :=
        Ada.Characters.Handling.To_Lower
          (Ada.Strings.Fixed.Trim (Name, Ada.Strings.Both));
   begin
      Compliance_Report_Format_Set := True;
      if Value = "markdown" then
         Compliance_Report_Format := Text_Output;
      elsif Value = "json" then
         Compliance_Report_Format := JSON_Output;
      else
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid compliance report format '" & Name &
            "' (expected 'markdown' or 'json')");
         Invalid_Options := True;
      end if;
   end Set_Compliance_Report_Format;

   --  Applies a GCC-style "+R<check>" / "-R<check>" switch, enabling or
   --  disabling exactly the named check.
   procedure Process_Command_Switch (Switch : String) is
      procedure Apply (Name : String; Mode : Rule_State) is
      begin
         if not Set_Named_Checks (Name, Mode) then
            Ada.Text_IO.Put_Line ("adalang-analyzer: unknown check '" & Name & "'");
            Invalid_Options := True;
         end if;
      end Apply;
   begin
      if Switch'Length < 3 then  --  adalang-analyzer: ignore Magic_Number
         return;
      end if;

      if Switch (Switch'First) = '-' and then Switch (Switch'First + 1) = 'R' then
         Apply (Switch (Switch'First + 2 .. Switch'Last), Disabled);  --  adalang-analyzer: ignore Magic_Number
      elsif Switch (Switch'First) = '+' and then Switch (Switch'First + 1) = 'R' then
         Apply (Switch (Switch'First + 2 .. Switch'Last), Enabled);  --  adalang-analyzer: ignore Magic_Number
      end if;
   end Process_Command_Switch;

   --  Applies a "-checks=<list>" option: a comma-separated list of check
   --  names, each optionally prefixed with '+' (enable, the default) or
   --  '-' (disable), plus the special items "*" (enable all) and "-*"
   --  (disable all).
   procedure Parse_Checks_Option (Option : String) is
      List_Text : constant String := Option (Option'First + 8 .. Option'Last);

      --  Applies one comma-separated item from the -checks= list.
      procedure Apply_Check_Item (Item_Untrimmed : String) is
         Item   : constant String :=
           Ada.Strings.Fixed.Trim (Item_Untrimmed, Ada.Strings.Both);
         Action : Rule_State := Enabled;
         First  : Positive := Item'First;
      begin
         if Item = "" then  --  adalang-analyzer: ignore Empty_Then_Body
            null;  --  adalang-analyzer: ignore Null_Statement
         elsif Item = "*" then
            for R in Rule_Kind loop
               Rule_States (R) := Enabled;
            end loop;
         elsif Item = "-*" then
            for R in Rule_Kind loop
               Rule_States (R) := Disabled;
            end loop;
         else
            Action := Enabled;

            if Item (First) = '+' then
               First := First + 1;
            elsif Item (First) = '-' then
               Action := Disabled;
               First := First + 1;
            end if;

            if First > Item'Last then
               Ada.Text_IO.Put_Line ("adalang-analyzer: empty check name");
               Invalid_Options := True;
            else
               declare
                  Name : constant String := Item (First .. Item'Last);
               begin
                  if not Set_Named_Checks (Name, Action) then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: unknown check '" & Name & "'");
                     Invalid_Options := True;
                  end if;
               end;
            end if;
         end if;
      end Apply_Check_Item;

      Start : Positive := List_Text'First;
   begin
      for Index in List_Text'Range loop
         if List_Text (Index) = ',' then
            Apply_Check_Item (List_Text (Start .. Index - 1));
            Start := Index + 1;
         end if;
      end loop;

      if Start <= List_Text'Last then
         Apply_Check_Item (List_Text (Start .. List_Text'Last));
      end if;
   end Parse_Checks_Option;

   --  Selects defect-oriented checks suitable for routine local and CI use.
   --  Deliberately excludes certification traceability, coding-style,
   --  restricted-construct, and mandatory-contract policy checks: those are
   --  valuable only when their corresponding project profile applies.
   procedure Enable_Recommended_Preset is
      Recommended_Rules : constant array (Positive range <>) of Rule_Kind :=
        (Unused_Parameter, Wrong_Parameter_Mode, Dead_Store,
         Overwritten_Assignment, Unreachable_Case_Alternative,
         Overlapping_Case_Ranges, Infinite_Loop, Duplicate_Boolean_Operand,
         Exception_Swallowed, Constant_Condition, Unreachable_Code,
         Division_By_Zero, Reversed_Range, Self_Assignment, Same_Operand,
         Duplicate_Condition, Empty_Exception_Handler, Unreachable_Branch,
         Contradictory_Condition, Identical_Branches, Repeated_Statement,
         Ineffective_Operation, Constant_Result_Operation, Empty_Loop,
         Unused_Variable, Empty_If_Body, Empty_Elsif_Body,
         Empty_Then_Body, Empty_Else_Body,
         Null_Case_Alternative, Function_Side_Effect,
         Redundant_Boolean_Comparison, Uninitialized_Output,
         Uninitialized_Read, Known_Precondition_Failure,
         Known_Postcondition_Failure, Known_Assertion_Failure,
         Known_Range_Check_Failure, Known_Index_Check_Failure,
         Known_Overflow_Failure, Identical_Case_Alternative,
         Redundant_Type_Conversion, Handler_Order,
         Aliasing_Between_Parameters, Known_Discriminant_Check_Failure,
         Swappable_Parameters, Duplicate_Subprogram,
         Use_After_Free, Double_Free, Unclosed_File_Handle,
         Unused_With_Clause);
   begin
      Active_Preset := Recommended_Preset;
      Active_Assurance_Profile := No_Assurance_Profile;
      Verification_Mode := False;
      for Rule in Rule_Kind loop
         Rule_States (Rule) := Disabled;
      end loop;

      for Rule of Recommended_Rules loop
         Rule_States (Rule) := Enabled;
      end loop;
   end Enable_Recommended_Preset;

   --  Selects a compact set of checks that tend to block proof, obscure
   --  data dependencies, or leave the SPARK subset. Later command-line
   --  check switches can still refine this preset.
   procedure Enable_SPARK_Preset is
      SPARK_Rules : constant array (Positive range <>) of Rule_Kind :=
        (No_Goto, No_Abort, No_Raise, No_Access_To_Subp_Def,
         No_Unchecked_Conversion, No_Unchecked_Access,
         Floating_Equality, Dead_Store,
         Overwritten_Assignment, Infinite_Loop, Constant_Condition,
         Unreachable_Code, Division_By_Zero, Reversed_Range,
         Self_Assignment, Contradictory_Condition, No_Recursion,
         Non_Short_Circuit_Condition, Address_Clause,
         Function_Side_Effect, SPARK_Mode,
         Missing_Global_Contract, Global_Contract_Mismatch,
         Missing_Depends_Contract, Incomplete_Depends_Contract,
         Depends_Contract_Mismatch, Uninitialized_Output,
         Known_Precondition_Failure, Known_Postcondition_Failure,
         Known_Assertion_Failure, Known_Range_Check_Failure,
         Known_Index_Check_Failure, Known_Overflow_Failure,
         Aliasing_Between_Parameters, Missing_Loop_Variant,
         Known_Discriminant_Check_Failure, Potentially_Blocking_Operation);
   begin
      Active_Preset := SPARK_Preset;
      Active_Assurance_Profile := No_Assurance_Profile;
      Verification_Mode := False;
      for Rule in Rule_Kind loop
         Rule_States (Rule) := Disabled;
      end loop;

      for Rule of SPARK_Rules loop
         Rule_States (Rule) := Enabled;
      end loop;
   end Enable_SPARK_Preset;

   procedure Enable_Verification_Preset is
   begin
      Enable_SPARK_Preset;
      Active_Preset := Verification_Preset;
      Verification_Mode := True;
   end Enable_Verification_Preset;

   procedure Enable_Automotive_Preset is
      Automotive_Rules : Rule_List renames Rules.Automotive_Rules;
   begin
      Active_Preset := Automotive_Preset;
      Active_Assurance_Profile := No_Assurance_Profile;
      Verification_Mode := False;
      for Rule in Rule_Kind loop
         Rule_States (Rule) := Disabled;
      end loop;
      for Rule of Automotive_Rules loop
         Rule_States (Rule) := Enabled;
      end loop;
   end Enable_Automotive_Preset;

   procedure Enable_DO_178C_Preset (Level_Text : String) is
      Core_Rules     : Rule_List renames DO_178C_Core_Rules;
      Level_C_Rules  : Rule_List renames DO_178C_Level_C_Rules;
      Level_AB_Rules : Rule_List renames DO_178C_Level_AB_Rules;
      Level : constant String :=
        Ada.Characters.Handling.To_Upper
          (Ada.Strings.Fixed.Trim (Level_Text, Ada.Strings.Both));

      procedure Enable (Rules : Rule_List) is
      begin
         for Rule of Rules loop
            Rule_States (Rule) := Enabled;
         end loop;
      end Enable;
   begin
      Verification_Mode := False;
      for Rule in Rule_Kind loop
         Rule_States (Rule) := Disabled;
      end loop;

      if Level = "A" then
         Active_Assurance_Profile := DO_178C_Level_A;
      elsif Level = "B" then
         Active_Assurance_Profile := DO_178C_Level_B;
      elsif Level = "C" then
         Active_Assurance_Profile := DO_178C_Level_C;
      elsif Level = "D" then
         Active_Assurance_Profile := DO_178C_Level_D;
      else
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid DO-178C level '" & Level_Text &
            "' (expected A, B, C, or D)");
         Invalid_Options := True;
         return;
      end if;

      Active_Preset := DO_178C_Preset;
      Enable (Core_Rules);
      if Active_Assurance_Profile in
        DO_178C_Level_A | DO_178C_Level_B | DO_178C_Level_C
      then
         Enable (Level_C_Rules);
      end if;
      if Active_Assurance_Profile in DO_178C_Level_A | DO_178C_Level_B then
         Enable (Level_AB_Rules);
      end if;
   end Enable_DO_178C_Preset;

   --  Selects the checks of the profiles List names, comma-separated:
   --  bug-risk (Rules.Bug_Risk_Rules) and style (Rules.Style_Rules).
   procedure Enable_Profile_Preset (List : String) is
      Start  : Positive := List'First;
      Chosen : array (Selectable_Profile) of Boolean := (others => False);

      procedure Add (Raw : String) is
         Name : constant String := Ada.Characters.Handling.To_Lower
           (Ada.Strings.Fixed.Trim (Raw, Ada.Strings.Both));
      begin
         if Name in "bug-risk" | "bug_risk" | "bugrisk" then
            Chosen (Bug_Risk_Profile) := True;
         elsif Name = "style" then
            Chosen (Style_Profile) := True;
         else
            Ada.Text_IO.Put_Line
              ("adalang-analyzer: unknown profile '" & Raw &
               "' (expected bug-risk, style or bug-risk,style)");
            Invalid_Options := True;
         end if;
      end Add;
   begin
      for Index in List'Range loop
         if List (Index) = ',' then
            Add (List (Start .. Index - 1));
            Start := Index + 1;
         end if;
      end loop;
      Add (List (Start .. List'Last));
      if Invalid_Options then
         return;
      end if;

      Active_Preset := Profile_Preset;
      Active_Assurance_Profile := No_Assurance_Profile;
      Verification_Mode := False;
      Selected_Profiles := (others => False);
      for Rule in Rule_Kind loop
         Rule_States (Rule) := Disabled;
      end loop;
      if Chosen (Bug_Risk_Profile) then
         Selected_Profiles (Bug_Risk_Profile) := True;
         for Rule of Bug_Risk_Rules loop
            Rule_States (Rule) := Enabled;
         end loop;
      end if;
      if Chosen (Style_Profile) then
         Selected_Profiles (Style_Profile) := True;
         for Rule of Style_Rules loop
            Rule_States (Rule) := Enabled;
         end loop;
      end if;
   end Enable_Profile_Preset;

   --  Parses the -complexity-threshold value; records an invalid-option
   --  error instead of raising when Text isn't a positive integer.
   procedure Set_Complexity_Threshold (Text : String) is
   begin
      Complexity_Threshold := Positive'Value
        (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));
   exception
      when others =>
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid complexity threshold '" & Text & "'");
         Invalid_Options := True;
   end Set_Complexity_Threshold;

   --  Parses the -nesting-threshold value; records an invalid-option error
   --  instead of raising when Text isn't a positive integer.
   procedure Set_Nesting_Threshold (Text : String) is
   begin
      Nesting_Threshold := Positive'Value
        (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));
   exception
      when others =>
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid nesting threshold '" & Text & "'");
         Invalid_Options := True;
   end Set_Nesting_Threshold;

   --  Parses the -parameter-threshold value; records an invalid-option
   --  error instead of raising when Text isn't a positive integer.
   procedure Set_Parameter_Threshold (Text : String) is
   begin
      Parameter_Threshold := Positive'Value
        (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));
   exception
      when others =>
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid parameter threshold '" & Text & "'");
         Invalid_Options := True;
   end Set_Parameter_Threshold;

   --  Applies a "-rule-param=<check>.<name>=<value>" option.
   procedure Parse_Rule_Parameter (Text : String) is
      Dot    : constant Natural := Ada.Strings.Fixed.Index (Text, ".");
      Equals : constant Natural := Ada.Strings.Fixed.Index (Text, "=");
      Kind   : Rule_Kind;
      Found  : Boolean := False;
   begin
      if Dot > Text'First and then Equals > Dot + 1 then
         Kind := Lookup_Rule_Kind (Text (Text'First .. Dot - 1), Found);
         if not Found then
            --  A GNATcheck rule name stands for the check when it is
            --  paired with exactly one.
            declare
               Paired : constant Rule_List :=
                 GNATcheck_Names.Checks_For (Text (Text'First .. Dot - 1));
            begin
               if Paired'Length = 1 then
                  Kind := Paired (Paired'First);
                  Found := True;
               end if;
            end;
         end if;
      end if;

      if Found then
         Set_Rule_Parameter
           (Kind, Text (Dot + 1 .. Equals - 1), Text (Equals + 1 .. Text'Last));
      else
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: expected -rule-param=<check>.<name>=<value>, " &
            "got '" & Text & "'");
         Invalid_Options := True;
      end if;
   end Parse_Rule_Parameter;

   --  Parses the -line-length-threshold value; records an invalid-option
   --  error instead of raising when Text isn't a positive integer.
   procedure Set_Line_Length_Threshold (Text : String) is
   begin
      Line_Length_Threshold := Positive'Value
        (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));
   exception
      when others =>
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid line length threshold '" & Text & "'");
         Invalid_Options := True;
   end Set_Line_Length_Threshold;

   procedure Set_Generic_Threshold (Text : String) is
   begin
      Generic_Threshold := Positive'Value
        (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));
   exception
      when others =>
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid generic threshold '" & Text & "'");
         Invalid_Options := True;
   end Set_Generic_Threshold;

   --  Parses the --jobs value: a number of processes, or 0 or auto for one
   --  for each processor; records an invalid-option error instead of
   --  raising.
   procedure Set_Jobs (Text : String) is
      Value : constant String := Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both);
      Count : Natural;
   begin
      Count := (if Value = "auto" then 0 else Natural'Value (Value));
      Jobs_Count :=
        (if Count = 0
         then Positive (System.Multiprocessors.Number_Of_CPUs)
         else Count);
   exception
      when others =>
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid number of jobs '" & Text &
            "' (expected 0 or more, or auto)");
         Invalid_Options := True;
   end Set_Jobs;

   --  Parses the --solver-steps value; records an invalid-option error
   --  instead of raising when Text isn't a positive integer, or is more
   --  steps than Z3's resource limit can hold.
   procedure Set_Solver_Steps (Text : String) is
      Steps : Long_Long_Integer;
   begin
      Steps := Long_Long_Integer'Value
        (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));
      if Steps < 1 or else Steps > VC_Prover.Max_Solver_Steps then
         raise Constraint_Error;
      end if;
      VC_Prover.Set_Solver_Steps (Positive (Steps));
   exception
      when others =>
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid solver steps '" & Text &
            "' (expected 1 to" &
            Long_Long_Integer'Image (VC_Prover.Max_Solver_Steps) & ")");
         Invalid_Options := True;
   end Set_Solver_Steps;

   --  Parses the --solver-timeout value; records an invalid-option error
   --  instead of raising when Text isn't a positive integer.
   procedure Set_Solver_Timeout (Text : String) is
   begin
      VC_Prover.Set_Solver_Time_Limit
        (Positive'Value (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both)));
   exception
      when others =>
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid solver timeout '" & Text & "'");
         Invalid_Options := True;
   end Set_Solver_Timeout;

   procedure Set_Dependency_Threshold (Text : String) is
   begin
      Dependency_Threshold := Positive'Value
        (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));
   exception
      when others =>
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: invalid dependency threshold '" & Text & "'");
         Invalid_Options := True;
   end Set_Dependency_Threshold;

   --  Runs the checks that scan Filename's raw source text one line at a
   --  time rather than the parsed AST.
   --  Running independently of Evaluate_Node lets these still report on a
   --  file that fails to parse. Any I/O failure is swallowed, same as
   --  Source_Line, since these checks are best-effort and must not abort
   --  analysis of the rest of the file.
   procedure Check_Line_Based_Rules (Filename : String) is
      File        : Ada.Text_IO.File_Type;
      Line_Number : Natural := 0;
   begin
      if Rule_States (Long_Line) /= Enabled
        and then Rule_States (Trailing_Whitespace) /= Enabled
        and then Rule_States (Malformed_Requirement_Trace) /= Enabled
        and then Rule_States (Suppression_Without_Rationale) /= Enabled
      then
         return;
      end if;

      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Filename);

      while not Ada.Text_IO.End_Of_File (File) loop
         declare
            --  A line of a file written on Windows is the same line.
            Line       : constant String :=
              Adalang_Analyzer.Text_Utils.Without_CR
                (Ada.Text_IO.Get_Line (File));
            Lower_Line : constant String :=
              Ada.Characters.Handling.To_Lower (Line);
            Comment_Position : constant Natural :=
              Ada.Strings.Fixed.Index (Lower_Line, "--");
            Requirement_Position : constant Natural :=
              Ada.Strings.Fixed.Index (Lower_Line, "do-178c: req");
            Suppression_Position : constant Natural :=
              Ada.Strings.Fixed.Index
                (Lower_Line, "adalang-analyzer: ignore");
         begin
            Line_Number := Line_Number + 1;

            if Rule_States (Long_Line) = Enabled
              and then Line'Length > Line_Length_Threshold
            then
               Report_Scanned_Line
                 ((Filename    => To_Unbounded_String (Filename),
                   Line_Number => Line_Number,
                   Line        => To_Unbounded_String (Line),
                   Column      => Line_Length_Threshold + 1,
                   Caret_Width => Line'Length - Line_Length_Threshold,
                   Rule        => Long_Line,
                   Message     => To_Unbounded_String
                     ("line length " & To_Decimal (Line'Length) &
                      " exceeds threshold " &
                      To_Decimal (Line_Length_Threshold))));
            end if;

            if Rule_States (Trailing_Whitespace) = Enabled
              and then Line'Length > 0
              and then (Line (Line'Last) = ' '
                        or else Line (Line'Last) = Ada.Characters.Latin_1.HT)
            then
               declare
                  Trimmed_Length : constant Natural :=
                    Ada.Strings.Fixed.Trim (Line, Ada.Strings.Right)'Length;
               begin
                  Report_Scanned_Line
                    ((Filename    => To_Unbounded_String (Filename),
                      Line_Number => Line_Number,
                      Line        => To_Unbounded_String (Line),
                      Column      => Trimmed_Length + 1,
                      Caret_Width => Line'Length - Trimmed_Length,
                      Rule        => Trailing_Whitespace,
                      Message     =>
                        To_Unbounded_String ("line has trailing whitespace")));
               end;
            end if;

            if Rule_States (Malformed_Requirement_Trace) = Enabled
              and then Comment_Position > 0
              and then Requirement_Position > Comment_Position
            then
               declare
                  First : constant Natural :=
                    Requirement_Position + String'("do-178c: req")'Length;
               begin
                  if First > Lower_Line'Last
                    or else Ada.Strings.Fixed.Trim
                      (Lower_Line (First .. Lower_Line'Last),
                       Ada.Strings.Both) = ""
                  then
                     Report_Scanned_Line
                       ((Filename    => To_Unbounded_String (Filename),
                         Line_Number => Line_Number,
                         Line        => To_Unbounded_String (Line),
                         Column      => Requirement_Position,
                         Caret_Width => String'("do-178c: req")'Length,
                         Rule        => Malformed_Requirement_Trace,
                         Message     => To_Unbounded_String
                           ("DO-178C requirement trace has no identifier")));
                  end if;
               end;
            end if;

            if Rule_States (Suppression_Without_Rationale) = Enabled
              and then Comment_Position > 0
              and then Suppression_Position > Comment_Position
              and then Ada.Strings.Fixed.Index
                (Lower_Line, "rationale:") = 0
            then
               Report_Scanned_Line
                 ((Filename    => To_Unbounded_String (Filename),
                   Line_Number => Line_Number,
                   Line        => To_Unbounded_String (Line),
                   Column      => Suppression_Position,
                   Caret_Width =>
                     String'("adalang-analyzer: ignore")'Length,
                   Rule        => Suppression_Without_Rationale,
                   Message     =>
                     To_Unbounded_String ("rule suppression has no rationale")));
            end if;
         end;
      end loop;

      Ada.Text_IO.Close (File);
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
   end Check_Line_Based_Rules;

   --  Parses one file with Libadalang and, if it parsed cleanly, walks it
   --  with Evaluate_Node. Parse diagnostics are printed but do not stop
   --  the run; any other failure while processing this file is caught so
   --  one bad file can't abort analysis of the rest.
   --  What the analysis of a source writes to standard error, and its
   --  exit status: in a worker of --jobs, recorded (Job_Records).
   procedure Put_Error (Text : String) is
      Line : constant String := Config.Without_Memo_Marks (Text);
   begin
      if Job_Records.Recording then
         Job_Records.Add
           (Job_Records.Error_Line,
            Texts => (Job_Records."+" (Line), others => <>));
      else
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Line);
      end if;
   end Put_Error;

   procedure Set_Failure is
   begin
      if Job_Records.Recording then
         Job_Records.Add (Job_Records.Failure);
      else
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end Set_Failure;

   procedure Process_File
     (Filename : String; Ctx : Libadalang.Analysis.Analysis_Context)
   is
      Unit : Libadalang.Analysis.Analysis_Unit;
   begin
      if not Ada.Directories.Exists (Filename) then
         Put_Error ("adalang-analyzer: File not found: " & Filename);
         Set_Failure;
         return;
      elsif Ada.Directories.Kind (Filename) /=
        Ada.Directories.Ordinary_File
      then
         Put_Error
           ("adalang-analyzer: not a regular source file: " & Filename);
         Set_Failure;
         return;
      end if;

      if Job_Records.Recording then
         Job_Records.Add
           (Job_Records.Counted,
            Texts => (Job_Records."+" (Filename), others => <>));
      else
         Source_File_Count := Source_File_Count + 1;
         Record_Analyzed_File (Filename);
      end if;
      Log_Verbose ("Parsing: " & Filename);

      Check_Line_Based_Rules (Filename);

      Unit := Ctx.Get_From_File (Filename);

      if Unit.Has_Diagnostics then
         for Diagnostic of Libadalang.Analysis.Diagnostics (Unit) loop
            Put_Error
              (Libadalang.Analysis.Format_GNU_Diagnostic (Unit, Diagnostic));
         end loop;
         --  A file that did not parse was not analyzed. Treating that as a
         --  successful, violation-free run would let malformed input pass a
         --  CI quality gate even though none of the AST checks ran.
         Set_Failure;
      else
         Checks.Evaluate_Node (Unit, Unit.Root);
         if Verification_Mode then
            Adalang_Analyzer.Flow_Interp.Verify_Unit (Unit);
            Adalang_Analyzer.Termination.Verify_Unit (Unit);
            Adalang_Analyzer.Flow_Contracts.Verify_Unit (Unit);
         end if;
      end if;

   exception
      when Exc : others =>
         Put_Error
           ("Error processing " & Filename & ": " &
            Ada.Exceptions.Exception_Message (Exc));
         Set_Failure;
   end Process_File;

   --  The proof obligations of a source of an imported project that holds
   --  a generic unit the run instantiates (Flow_Interp.Imported_Generics).
   --  Nothing in it is reported: the file is not one the run analyzes.
   procedure Verify_Imported_File
     (Filename : String; Ctx : Libadalang.Analysis.Analysis_Context)
   is
      Unit : constant Libadalang.Analysis.Analysis_Unit :=
        Ctx.Get_From_File (Filename);
   begin
      if Unit.Has_Diagnostics then
         return;
      end if;
      Report.Set_Muted (True);
      Adalang_Analyzer.Flow_Interp.Verify_Unit (Unit);
      Adalang_Analyzer.Termination.Verify_Unit (Unit);
      Adalang_Analyzer.Flow_Contracts.Verify_Unit (Unit);
      Report.Set_Muted (False);
   exception
      when others =>
         Report.Set_Muted (False);
   end Verify_Imported_File;

   --  A TOML string value without its quotes: as it is between single
   --  quotes, with its escapes undone between double quotes (a Windows path
   --  written by Alire is "C:\\temp\\ac"), and as it is otherwise.
   function Unquoted (Raw : String) return String is
      Value : Ada.Strings.Unbounded.Unbounded_String;
      Index : Natural;
   begin
      if Raw'Length >= 2
        and then Raw (Raw'First) = '''
        and then Raw (Raw'Last) = '''
      then
         return Raw (Raw'First + 1 .. Raw'Last - 1);
      elsif Raw'Length >= 2
        and then Raw (Raw'First) = '"'
        and then Raw (Raw'Last) = '"'
      then
         Index := Raw'First + 1;
         while Index < Raw'Last loop
            if Raw (Index) = '\' and then Index + 1 < Raw'Last then
               Index := Index + 1;
            end if;
            Ada.Strings.Unbounded.Append (Value, Raw (Index));
            Index := Index + 1;
         end loop;
         return Ada.Strings.Unbounded.To_String (Value);
      end if;
      return Raw;
   end Unquoted;

   --  Best-effort fallback for the "gnatls" lookup below: when it is not on
   --  PATH, an Alire-managed toolchain may still be present locally (e.g.
   --  the binary was built with "alr build" but is now being run directly
   --  instead of via "alr exec --"). Reads Alire's own global settings to
   --  find the selected gnat toolchain and locates its bin/ directory under
   --  Alire's toolchain cache, without requiring "alr exec" to be used for
   --  every invocation. Returns "" if nothing can be found; the caller then
   --  falls back to the pre-existing warning, so a wrong guess here never
   --  regresses behavior.
   function Locate_Alire_Gnatls_Dir return String is
      function Env (Name : String) return String is
        (Ada.Environment_Variables.Value (Name, ""));

      --  Alire keeps its global settings under the XDG configuration
      --  directory (also on macOS: confirmed against a live "alr"
      --  install), and on Windows in %LOCALAPPDATA%\alire\settings (Alire
      --  2's Alire.Platforms.Folders for Windows).
      function Settings_Path return String is
         Xdg   : constant String := Env ("XDG_CONFIG_HOME");
         Home  : constant String := Env ("HOME");
         Local : constant String := Env ("LOCALAPPDATA");
      begin
         if Xdg /= ""
           and then Ada.Directories.Exists (Xdg & "/alire/settings.toml")
         then
            return Xdg & "/alire/settings.toml";
         elsif Home /= ""
           and then Ada.Directories.Exists
                      (Home & "/.config/alire/settings.toml")
         then
            return Home & "/.config/alire/settings.toml";
         elsif Local /= ""
           and then Ada.Directories.Exists
                      (Local & "\alire\settings\settings.toml")
         then
            return Local & "\alire\settings\settings.toml";
         else
            return "";
         end if;
      end Settings_Path;

      --  The value of the Alire setting Name, as "alr settings" names it
      --  ("cache.dir": key "dir" of the TOML table [cache]), without its
      --  quotes, or "". A string between double quotes may hold escaped
      --  backslashes, as a Windows path does.
      function Setting (Name : String) return String is
         Dot     : constant Natural :=
           Ada.Strings.Fixed.Index (Name, ".", Ada.Strings.Backward);
         Section : constant String := Name (Name'First .. Dot - 1);
         Key     : constant String := Name (Dot + 1 .. Name'Last);
         Path    : constant String := Settings_Path;
         File    : Ada.Text_IO.File_Type;
         Current : Ada.Strings.Unbounded.Unbounded_String;
      begin
         if Path = "" then
            return "";
         end if;

         Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Path);
         while not Ada.Text_IO.End_Of_File (File) loop
            declare
               Line : constant String :=
                 Ada.Strings.Fixed.Trim
                   (Ada.Text_IO.Get_Line (File), Ada.Strings.Both);
               Eq   : constant Natural := Ada.Strings.Fixed.Index (Line, "=");
            begin
               if Line'Length >= 2
                 and then Line (Line'First) = '['
                 and then Line (Line'Last) = ']'
               then
                  Current :=
                    Ada.Strings.Unbounded.To_Unbounded_String
                      (Line (Line'First + 1 .. Line'Last - 1));
               elsif Eq > 0
                 and then Ada.Strings.Unbounded.To_String (Current) = Section
                 and then Ada.Strings.Fixed.Trim
                            (Line (Line'First .. Eq - 1), Ada.Strings.Both) =
                          Key
               then
                  Ada.Text_IO.Close (File);
                  return Unquoted
                    (Ada.Strings.Fixed.Trim
                       (Line (Eq + 1 .. Line'Last), Ada.Strings.Both));
               end if;
            end;
         end loop;
         Ada.Text_IO.Close (File);
         return "";
      end Setting;

      --  Alire's toolchain directory: the one its settings name, or the
      --  "toolchains" directory of its cache, which is ~/.local/share/alire
      --  on Linux and macOS and %LOCALAPPDATA%\alire\cache on Windows
      --  unless the settings name another.
      function Toolchains_Dir return String is
         Set_Dir   : constant String := Setting ("toolchain.dir");
         Set_Cache : constant String := Setting ("cache.dir");
         Xdg       : constant String := Env ("XDG_DATA_HOME");
         Home      : constant String := Env ("HOME");
         Local     : constant String := Env ("LOCALAPPDATA");
      begin
         if Set_Dir /= "" and then Ada.Directories.Exists (Set_Dir) then
            return Set_Dir;
         elsif Set_Cache /= ""
           and then Ada.Directories.Exists (Set_Cache & "/toolchains")
         then
            return Set_Cache & "/toolchains";
         elsif Xdg /= ""
           and then Ada.Directories.Exists (Xdg & "/alire/toolchains")
         then
            return Xdg & "/alire/toolchains";
         elsif Home /= ""
           and then Ada.Directories.Exists
                      (Home & "/.local/share/alire/toolchains")
         then
            return Home & "/.local/share/alire/toolchains";
         elsif Local /= ""
           and then Ada.Directories.Exists
                      (Local & "\alire\cache\toolchains")
         then
            return Local & "\alire\cache\toolchains";
         else
            return "";
         end if;
      end Toolchains_Dir;

      --  The directory-name prefix of the selected gnat toolchain in
      --  Alire's toolchain directory: gnat = "gnat_native=16.1.0" in
      --  [toolchain.use] gives "gnat_native_16.1.0_" (a hash that varies
      --  from machine to machine follows it).
      function Selected_Toolchain_Prefix return String is
         Value    : constant String := Setting ("toolchain.use.gnat");
         Inner_Eq : constant Natural := Ada.Strings.Fixed.Index (Value, "=");
      begin
         if Inner_Eq = 0 then
            return "";
         end if;
         return
           Value (Value'First .. Inner_Eq - 1) & "_" &
           Value (Inner_Eq + 1 .. Value'Last) & "_";
      end Selected_Toolchain_Prefix;

      Prefix : constant String := Selected_Toolchain_Prefix;
      Base   : constant String := Toolchains_Dir;
      Suffix : GNAT.OS_Lib.String_Access := GNAT.OS_Lib.Get_Executable_Suffix;
      Exe    : constant String := "gnatls" & Suffix.all;
      Search : Ada.Directories.Search_Type;
      Item   : Ada.Directories.Directory_Entry_Type;
   begin
      GNAT.OS_Lib.Free (Suffix);
      if Prefix = "" or else Base = "" then
         return "";
      end if;

      Ada.Directories.Start_Search
        (Search, Base, "",
         (Ada.Directories.Directory => True, others => False));
      while Ada.Directories.More_Entries (Search) loop
         Ada.Directories.Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Ada.Directories.Simple_Name (Item);
         begin
            if Name'Length > Prefix'Length
              and then Name (Name'First .. Name'First + Prefix'Length - 1) =
                         Prefix
            then
               declare
                  Bin_Dir : constant String :=
                    Ada.Directories.Full_Name (Item) & "/bin";
               begin
                  if Ada.Directories.Exists (Bin_Dir & "/" & Exe) then
                     Ada.Directories.End_Search (Search);
                     return Bin_Dir;
                  end if;
               end;
            end if;
         end;
      end loop;
      Ada.Directories.End_Search (Search);
      return "";
   exception
      when others =>
         return "";
   end Locate_Alire_Gnatls_Dir;

   --  The GNAT projects among Projects: those the compiler checks build
   --  with gprbuild. The sources of an ObjectAda project are compiled one
   --  by one, as files named on the command line are.
   function GNAT_Projects
     (Projects : File_Name_Vectors.Vector) return File_Name_Vectors.Vector
   is
      Result : File_Name_Vectors.Vector;
   begin
      for Project of Projects loop
         if not Adalang_Analyzer.Project_Files.Is_ObjectAda_Project (Project)
         then
            Result.Append (Project);
         end if;
      end loop;
      return Result;
   end GNAT_Projects;

   procedure Run is
      Files_To_Process   : File_Name_Vectors.Vector;
      --  Sources of imported projects holding generic units that the run
      --  instantiates in SPARK code: verified for their obligations alone.
      Imported_Generic_Files : File_Name_Vectors.Vector;
      Project_Gpr_Files  : File_Name_Vectors.Vector;
      Seen_Projects      : File_Name_Vectors.Vector;
      Apex_Views_Given   : File_Name_Vectors.Vector;
      --  The Apex views named with --apex-view, whose sources are analyzed.
      Apex_Imports_Given : File_Name_Vectors.Vector;
      --  The Apex views named with --apex-import, which resolve names.
      Scenario_Vars      : File_Name_Vectors.Vector;
      Merged_Args        : File_Name_Vectors.Vector;
      Config_Token_Count : Natural := 0;
      Config_File_Path   : Unbounded_String := Null_Unbounded_String;
      Argument_Count     : Natural := 0;
      Current_Arg        : Natural := 1;
      Options_Ended      : Boolean := False;
      Ctx                : Libadalang.Analysis.Analysis_Context;
      Jobs_Started       : Boolean := False;

      --  A preset replaces the selection of checks made before it, and does
      --  not merge with it; a preset after --verify also turns its
      --  verification off. That is how a real flag overrides the config
      --  file, which stays silent; on the real command line alone two
      --  selections are almost always meant to combine, so it is said.
      Earlier_Selection : Unbounded_String;
      --  The last preset, or -checks= before any, on the real command line.

      procedure Note_Preset (Name : String) is
      begin
         if Current_Arg <= Config_Token_Count then
            return;
         end if;
         if Earlier_Selection /= Null_Unbounded_String then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "adalang-analyzer: warning: " & Name &
               " replaces the checks selected before it by " &
               To_String (Earlier_Selection) &
               (if To_String (Earlier_Selection) = "--verify"
                  and then Name /= "--verify"
                then ", and turns verification off"
                else "") &
               "; presets do not combine (add checks after the last one " &
               "with -checks=+<check>)");
         end if;
         Earlier_Selection := To_Unbounded_String (Name);
      end Note_Preset;

      --  True when Arg is "--profile=...", "--ada-version=...",
      --  "--changed-since=...", "--scope=..." or "--style-scope=...".
      function Is_Valued_Option (Arg : String) return Boolean is
      begin
         for Name of Valued_Options loop
            if Arg'Length > Name.all'Length + 1
              and then Arg (Arg'First .. Arg'First + Name.all'Length) =
                       Name.all & "="
            then
               return True;
            end if;
         end loop;
         return False;
      end Is_Valued_Option;

      --  Name is the option, Value what follows it; both calls name them.
      procedure Apply_Valued_Option
        (Name  : String;
         Value : String)  --  adalang-analyzer: ignore Swappable_Parameters
      is
         Valid : Boolean;
      begin
         if Name = "--profile" then
            Note_Preset ("--profile");
            Enable_Profile_Preset (Value);
         elsif Name = "--ada-version" then
            declare
               Version : Language_Versions.Ada_Version;
            begin
               Language_Versions.Parse (Value, Version, Valid);
               if Valid then
                  Language_Versions.Set_Default (Version);
               else
                  Ada.Text_IO.Put_Line
                    ("adalang-analyzer: invalid --ada-version '" & Value &
                     "' (expected 83, 95, 2005, 2012 or 2022)");
                  Invalid_Options := True;
               end if;
            end;
         elsif Name = "--changed-since" then
            if Value = "" then
               Ada.Text_IO.Put_Line
                 ("adalang-analyzer: expected a revision for " &
                  "--changed-since");
               Invalid_Options := True;
            else
               Change_Scope.Set_Changed_Since (Value);
            end if;
         elsif Name = "--scope" or else Name = "--style-scope" then
            Change_Scope.Parse_Scope
              (Value, For_Style => Name = "--style-scope", Valid => Valid);
            if not Valid then
               Invalid_Options := True;
            end if;
         end if;
      end Apply_Valued_Option;

      procedure Note_Checks is
      begin
         if Current_Arg > Config_Token_Count
           and then Earlier_Selection = Null_Unbounded_String
         then
            Earlier_Selection := To_Unbounded_String ("-checks=");
         end if;
      end Note_Checks;
   begin
      --  Proof obligations have a run lifecycle independent from ordinary
      --  rule findings. No producer or reporter is connected yet, but reset
      --  the registry here so its ownership is explicit from the outset.
      Adalang_Analyzer.Proof_Obligations.Reset;

      --  Resolve an optional project configuration file before anything
      --  else. --config/--config=<file>/--no-config are pulled out of the
      --  real command line here (they are not recognized by the main
      --  switch loop below), and the config file's tokens -- if any -- are
      --  placed ahead of the remaining real arguments in Merged_Args. The
      --  main loop then simply scans Merged_Args left to right exactly as
      --  it always scanned Ada.Command_Line.Argument, so a real
      --  command-line flag naturally overrides whatever the config file
      --  set, by virtue of being processed second through the same mutable
      --  Config state -- no separate precedence logic is needed.
      declare
         Raw_Count   : constant Natural := Ada.Command_Line.Argument_Count;
         Raw_Index   : Natural := 1;
         Skip_Next   : Boolean := False;
         Config_Path : Unbounded_String := Null_Unbounded_String;
         No_Config   : Boolean := False;
         Real_Args   : File_Name_Vectors.Vector;
      begin
         while Raw_Index <= Raw_Count loop
            declare
               Raw_Arg : constant String :=
                 Ada.Command_Line.Argument (Raw_Index);
            begin
               if Skip_Next then
                  Skip_Next := False;
               elsif Raw_Arg = "--config" then
                  if Raw_Index = Raw_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for --config");
                     Invalid_Options := True;
                  else
                     Config_Path := To_Unbounded_String
                       (Ada.Command_Line.Argument (Raw_Index + 1));
                     Skip_Next := True;
                  end if;
               elsif Raw_Arg'Length > 9
                 and then Ada.Strings.Fixed.Index
                   (Raw_Arg, "--config=") = Raw_Arg'First
               then
                  Config_Path :=
                    To_Unbounded_String (Raw_Arg (Raw_Arg'First + 9 .. Raw_Arg'Last));
               elsif Raw_Arg = "--no-config" then
                  No_Config := True;
               else
                  File_Name_Vectors.Append (Real_Args, Raw_Arg);
               end if;
            end;
            Raw_Index := Raw_Index + 1;
         end loop;

         if Config_Path /= Null_Unbounded_String and then No_Config then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "adalang-analyzer: --config and --no-config cannot be " &
               "combined");
            Invalid_Options := True;
         end if;

         if not Invalid_Options then
            declare
               Result : constant Config_File.Resolution :=
                 Config_File.Resolve (To_String (Config_Path), No_Config);
            begin
               if Result.Found then
                  Config_File_Path := Result.Path;
                  begin
                     Merged_Args :=
                       Config_File.Load_Tokens (To_String (Result.Path));
                  exception
                     when E : others =>
                        Ada.Text_IO.Put_Line
                          (Ada.Text_IO.Standard_Error,
                           "adalang-analyzer: could not load config file '" &
                           To_String (Result.Path) & "': " &
                           Ada.Exceptions.Exception_Message (E));
                        Ada.Command_Line.Set_Exit_Status
                          (Ada.Command_Line.Failure);
                        return;
                  end;
               elsif Config_Path /= Null_Unbounded_String then
                  Ada.Text_IO.Put_Line
                    (Ada.Text_IO.Standard_Error,
                     "adalang-analyzer: config file not found: " &
                     To_String (Config_Path));
                  Ada.Command_Line.Set_Exit_Status
                    (Ada.Command_Line.Failure);
                  return;
               end if;
            end;
         end if;

         Config_Token_Count := Natural (File_Name_Vectors.Length (Merged_Args));
         for A of Real_Args loop
            File_Name_Vectors.Append (Merged_Args, A);
         end loop;
      end;

      Argument_Count := Natural (File_Name_Vectors.Length (Merged_Args));

      --  Left-to-right scan of the command line: switches update the mode
      --  flags/rule states above, everything else (or anything after "--")
      --  is collected as either a project file (-P) or a source file name.
      while Current_Arg <= Argument_Count loop
         declare
            Arg : constant String :=
              File_Name_Vectors.Element (Merged_Args, Current_Arg);
         begin
            if not Options_Ended then
               if Arg = "--" then
                  Options_Ended := True;  --  adalang-analyzer: ignore Dead_Store
               elsif Arg = "-h" or else Arg = "--help" or else Arg = "-help" then
                  Show_Help_Flag := True;
               elsif Arg = "-version" or else Arg = "--version" then
                  Show_Version := True;
               elsif Arg = "-list-checks" or else Arg = "-list-rules" then
                  List_Checks_Only := True;
               elsif Arg = "--recommended" or else Arg = "-recommended" then
                  Note_Preset ("--recommended");
                  Enable_Recommended_Preset;
               elsif Arg = "--spark" or else Arg = "-spark" then
                  Note_Preset ("--spark");
                  Enable_SPARK_Preset;
               elsif Arg = "--verify" or else Arg = "-verify" then
                  Note_Preset ("--verify");
                  Enable_Verification_Preset;
               elsif Arg = "--automotive" or else Arg = "-automotive" then
                  Note_Preset ("--automotive");
                  Enable_Automotive_Preset;
               elsif Arg = "--do178c" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected level for --do178c");
                     Invalid_Options := True;
                  else
                     Note_Preset ("--do178c");
                     Enable_DO_178C_Preset
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 9
                 and then Ada.Strings.Fixed.Index
                   (Arg, "--do178c=") = Arg'First
               then
                  Note_Preset ("--do178c");
                  Enable_DO_178C_Preset
                    (Arg (Arg'First + 9 .. Arg'Last));
               elsif Arg = "--profile"
                 or else Arg = "--ada-version"
                 or else Arg = "--changed-since"
                 or else Arg = "--scope"
                 or else Arg = "--style-scope"
               then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for " & Arg);
                     Invalid_Options := True;
                  else
                     Apply_Valued_Option
                       (Name  => Arg,
                        Value => File_Name_Vectors.Element
                                   (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Is_Valued_Option (Arg) then
                  declare
                     Equal : constant Natural :=
                       Ada.Strings.Fixed.Index (Arg, "=");
                  begin
                     Apply_Valued_Option
                       (Name  => Arg (Arg'First .. Equal - 1),
                        Value => Arg (Equal + 1 .. Arg'Last));
                  end;
               elsif Arg = "--format" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for --format");
                     Invalid_Options := True;
                  else
                     Set_Report_Format
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 9
                 and then Ada.Strings.Fixed.Index
                   (Arg, "--format=") = Arg'First
               then
                  Set_Report_Format
                    (Arg (Arg'First + 9 .. Arg'Last));
               elsif Arg = "--output" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for --output");
                     Invalid_Options := True;
                  else
                     Report_Filename := To_Unbounded_String
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 9
                 and then Ada.Strings.Fixed.Index
                   (Arg, "--output=") = Arg'First
               then
                  Report_Filename :=
                    To_Unbounded_String (Arg (Arg'First + 9 .. Arg'Last));
               elsif Arg = "--baseline" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for --baseline");
                     Invalid_Options := True;
                  else
                     Baseline_File := To_Unbounded_String
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 11
                 and then Ada.Strings.Fixed.Index
                   (Arg, "--baseline=") = Arg'First
               then
                  Baseline_File :=
                    To_Unbounded_String (Arg (Arg'First + 11 .. Arg'Last));
               elsif Arg = "--gnatprove-log" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for " &
                        "--gnatprove-log");
                     Invalid_Options := True;
                  else
                     Gnatprove_Logs.Append
                       (File_Name_Vectors.Element
                          (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > Gnatprove_Log_Option'Length
                 and then Ada.Strings.Fixed.Index
                   (Arg, Gnatprove_Log_Option) = Arg'First
               then
                  Gnatprove_Logs.Append
                    (Arg (Arg'First + Gnatprove_Log_Option'Length ..
                            Arg'Last));
               elsif Arg = "--apex-view" or else Arg = "--apex-import" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for " & Arg);
                     Invalid_Options := True;
                  else
                     declare
                        View : constant String :=
                          File_Name_Vectors.Element
                            (Merged_Args, Current_Arg + 1);
                     begin
                        if Arg = "--apex-view" then
                           Apex_Views_Given.Append (View);
                        else
                           Apex_Imports_Given.Append (View);
                        end if;
                     end;
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > Apex_View_Option'Length
                 and then Ada.Strings.Fixed.Index
                   (Arg, Apex_View_Option) = Arg'First
               then
                  Apex_Views_Given.Append
                    (Arg (Arg'First + Apex_View_Option'Length .. Arg'Last));
               elsif Arg'Length > Apex_Import_Option'Length
                 and then Ada.Strings.Fixed.Index
                   (Arg, Apex_Import_Option) = Arg'First
               then
                  Apex_Imports_Given.Append
                    (Arg (Arg'First + Apex_Import_Option'Length .. Arg'Last));
               elsif Arg'Length > Solver_Steps_Option'Length
                 and then Ada.Strings.Fixed.Index
                   (Arg, Solver_Steps_Option) = Arg'First
               then
                  Set_Solver_Steps
                    (Arg (Arg'First + Solver_Steps_Option'Length ..
                            Arg'Last));
               elsif Arg = "-j" or else Arg = "--jobs" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for " & Arg);
                     Invalid_Options := True;
                  else
                     Set_Jobs
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > Jobs_Option'Length
                 and then Ada.Strings.Fixed.Index (Arg, Jobs_Option) =
                   Arg'First
               then
                  Set_Jobs (Arg (Arg'First + Jobs_Option'Length .. Arg'Last));
               elsif Arg'Length > 2
                 and then Arg (Arg'First .. Arg'First + 1) = "-j"
               then
                  Set_Jobs (Arg (Arg'First + 2 .. Arg'Last));
               elsif Arg'Length > Jobs.Worker_Option'Length
                 and then Ada.Strings.Fixed.Index (Arg, Jobs.Worker_Option) =
                   Arg'First
               then
                  Worker_Directory := To_Unbounded_String
                    (Arg (Arg'First + Jobs.Worker_Option'Length .. Arg'Last));
               elsif Arg'Length > Solver_Timeout_Option'Length
                 and then Ada.Strings.Fixed.Index
                   (Arg, Solver_Timeout_Option) = Arg'First
               then
                  Set_Solver_Timeout
                    (Arg (Arg'First + Solver_Timeout_Option'Length ..
                            Arg'Last));
               elsif Arg = "--write-baseline" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for --write-baseline");
                     Invalid_Options := True;
                  else
                     Baseline_Output := To_Unbounded_String
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 17
                 and then Ada.Strings.Fixed.Index
                   (Arg, "--write-baseline=") = Arg'First
               then
                  Baseline_Output :=
                    To_Unbounded_String (Arg (Arg'First + 17 .. Arg'Last));
               elsif Arg = "--compliance-report" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for " &
                        "--compliance-report");
                     Invalid_Options := True;
                  else
                     Set_Compliance_Report_Standard
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 20
                 and then Ada.Strings.Fixed.Index
                   (Arg, "--compliance-report=") = Arg'First
               then
                  Set_Compliance_Report_Standard
                    (Arg (Arg'First + 20 .. Arg'Last));
               elsif Arg = "--compliance-report-output" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for " &
                        "--compliance-report-output");
                     Invalid_Options := True;
                  else
                     Compliance_Report_Output := To_Unbounded_String
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 27
                 and then Ada.Strings.Fixed.Index
                   (Arg, "--compliance-report-output=") = Arg'First
               then
                  Compliance_Report_Output :=
                    To_Unbounded_String (Arg (Arg'First + 27 .. Arg'Last));
               elsif Arg = "--compliance-report-format" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected argument for " &
                        "--compliance-report-format");
                     Invalid_Options := True;
                  else
                     Set_Compliance_Report_Format
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 27
                 and then Ada.Strings.Fixed.Index
                   (Arg, "--compliance-report-format=") = Arg'First
               then
                  Set_Compliance_Report_Format
                    (Arg (Arg'First + 27 .. Arg'Last));
               elsif Arg = "-q" or else Arg = "-quiet" then
                  Quiet_Mode := True;
               elsif Arg = "-v" or else Arg = "-verbose" then
                  Verbose_Mode := True;  --  adalang-analyzer: ignore Dead_Store
               elsif Arg = "-checks" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line ("adalang-analyzer: expected argument for -checks");
                     Invalid_Options := True;
                  else
                     Note_Checks;
                     Parse_Checks_Option
                       ("-checks="
                        & File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 8
                 and then Arg (Arg'First .. Arg'First + 7) = "-checks="
               then
                  Note_Checks;
                  Parse_Checks_Option (Arg);
               elsif Arg = "-complexity-threshold" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected positive threshold value");
                     Invalid_Options := True;
                  else
                     Set_Complexity_Threshold
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 22  --  adalang-analyzer: ignore Magic_Number
                 and then Arg (Arg'First .. Arg'First + 21) =  --  adalang-analyzer: ignore Magic_Number
                   "-complexity-threshold="
               then
                  Set_Complexity_Threshold
                    (Arg (Arg'First + 22 .. Arg'Last));  --  adalang-analyzer: ignore Magic_Number
               elsif Arg = "-nesting-threshold" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected positive threshold value");
                     Invalid_Options := True;
                  else
                     Set_Nesting_Threshold
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 19  --  adalang-analyzer: ignore Magic_Number
                 and then Arg (Arg'First .. Arg'First + 18) =  --  adalang-analyzer: ignore Magic_Number
                   "-nesting-threshold="
               then
                  Set_Nesting_Threshold
                    (Arg (Arg'First + 19 .. Arg'Last));  --  adalang-analyzer: ignore Magic_Number
               elsif Arg = "-parameter-threshold" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected positive threshold value");
                     Invalid_Options := True;
                  else
                     Set_Parameter_Threshold
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 21  --  adalang-analyzer: ignore Magic_Number
                 and then Arg (Arg'First .. Arg'First + 20) =  --  adalang-analyzer: ignore Magic_Number
                   "-parameter-threshold="
               then
                  Set_Parameter_Threshold
                    (Arg (Arg'First + 21 .. Arg'Last));  --  adalang-analyzer: ignore Magic_Number
               elsif Arg'Length > 12  --  adalang-analyzer: ignore Magic_Number
                 and then Arg (Arg'First .. Arg'First + 11) =  --  adalang-analyzer: ignore Magic_Number
                   "-rule-param="
               then
                  Parse_Rule_Parameter
                    (Arg (Arg'First + 12 .. Arg'Last));  --  adalang-analyzer: ignore Magic_Number
               elsif Arg = "-line-length-threshold" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected positive threshold value");
                     Invalid_Options := True;
                  else
                     Set_Line_Length_Threshold
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 23  --  adalang-analyzer: ignore Magic_Number
                 and then Arg (Arg'First .. Arg'First + 22) =  --  adalang-analyzer: ignore Magic_Number
                   "-line-length-threshold="
               then
                  Set_Line_Length_Threshold
                    (Arg (Arg'First + 23 .. Arg'Last));  --  adalang-analyzer: ignore Magic_Number
               elsif Arg = "-generic-threshold" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected positive threshold value");
                     Invalid_Options := True;
                  else
                     Set_Generic_Threshold
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 19
                 and then Arg (Arg'First .. Arg'First + 18) =
                   "-generic-threshold="
               then
                  Set_Generic_Threshold
                    (Arg (Arg'First + 19 .. Arg'Last));
               elsif Arg = "-dependency-threshold" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line
                       ("adalang-analyzer: expected positive threshold value");
                     Invalid_Options := True;
                  else
                     Set_Dependency_Threshold
                       (File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 22
                 and then Arg (Arg'First .. Arg'First + 21) =
                   "-dependency-threshold="
               then
                  Set_Dependency_Threshold
                    (Arg (Arg'First + 22 .. Arg'Last));
               elsif Arg = "-P" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line ("adalang-analyzer: expected argument for -P");
                     Invalid_Options := True;
                  else
                     File_Name_Vectors.Append
                       (Project_Gpr_Files,
                        File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 2
                 and then Arg (Arg'First .. Arg'First + 1) = "-P"
               then
                  File_Name_Vectors.Append
                    (Project_Gpr_Files, Arg (Arg'First + 2 .. Arg'Last));
               elsif Arg = "-X" then
                  if Current_Arg = Argument_Count then
                     Ada.Text_IO.Put_Line ("adalang-analyzer: expected argument for -X");
                     Invalid_Options := True;
                  else
                     File_Name_Vectors.Append
                       (Scenario_Vars,
                        File_Name_Vectors.Element (Merged_Args, Current_Arg + 1));
                     Current_Arg := Current_Arg + 1;
                  end if;
               elsif Arg'Length > 2
                 and then Arg (Arg'First .. Arg'First + 1) = "-X"
               then
                  File_Name_Vectors.Append
                    (Scenario_Vars, Arg (Arg'First + 2 .. Arg'Last));
               elsif Arg (Arg'First) = '+' or else Arg (Arg'First) = '-' then
                  if Arg'Length > 2 and then Arg (Arg'First + 1) = 'R' then  --  adalang-analyzer: ignore Magic_Number
                     Process_Command_Switch (Arg);
                  else
                     Ada.Text_IO.Put_Line ("adalang-analyzer: unknown option '" & Arg & "'");
                     Invalid_Options := True;
                  end if;
               else
                  File_Name_Vectors.Append (Files_To_Process, Arg);
               end if;
            else
               File_Name_Vectors.Append (Files_To_Process, Arg);
            end if;
         end;
         Current_Arg := Current_Arg + 1;  --  adalang-analyzer: ignore Dead_Store
      end loop;

      --  --compliance-report-output and --compliance-report-format only do
      --  anything paired with --compliance-report=<standard>; given alone,
      --  they would otherwise be silently ignored -- the run analyzes the
      --  source normally and no compliance report, and no diagnostic about
      --  one, ever appears.
      if Compliance_Report_Standard = Null_Unbounded_String then
         if Compliance_Report_Output /= Null_Unbounded_String then
            Ada.Text_IO.Put_Line
              ("adalang-analyzer: --compliance-report-output was given " &
               "without --compliance-report=<standard>; no compliance " &
               "report would be written");
            Invalid_Options := True;
         elsif Compliance_Report_Format_Set then
            Ada.Text_IO.Put_Line
              ("adalang-analyzer: --compliance-report-format was given " &
               "without --compliance-report=<standard>; no compliance " &
               "report would be written");
            Invalid_Options := True;
         end if;
      end if;

      if Change_Scope.Needs_Changes and then Change_Scope.Changed_Since = ""
      then
         Ada.Text_IO.Put_Line
           ("adalang-analyzer: the scope items changed-lines and " &
            "changed-files need --changed-since=<revision>");
         Invalid_Options := True;
      elsif Change_Scope.Changed_Since /= ""
        and then not Change_Scope.Needs_Changes
      then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: warning: --changed-since has no effect " &
            "without --scope or --style-scope naming changed-lines or " &
            "changed-files");
      end if;

      if Show_Help_Flag then
         Show_Help;
         return;
      elsif Show_Version then
         Print_Version;
         return;
      elsif Invalid_Options then
         if Config_Token_Count > 0 then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "adalang-analyzer: note: " &
               Ada.Strings.Fixed.Trim
                 (Config_Token_Count'Image, Ada.Strings.Left) &
               " of the above arguments were expanded from config file '" &
               To_String (Config_File_Path) & "'");
         end if;
         Show_Help;
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      elsif List_Checks_Only then
         Print_Check_List;
         return;
      end if;

      declare
         Any_Check_Enabled : Boolean := False;
      begin
         for Rule in Rule_Kind loop
            if Rule_States (Rule) = Enabled then
               Any_Check_Enabled := True;
               exit;  --  adalang-analyzer: ignore No_Exit
            end if;
         end loop;

         --  A run with no active check always finds zero violations and
         --  exits successfully, which reads as "all clear" rather than
         --  "nothing was actually checked". Warning here (rather than
         --  failing outright: --do178c=<level> combined with -checks='-*'
         --  is a legitimate way to record assurance-profile metadata
         --  without running any check) turns a misconfigured invocation
         --  (e.g. a missing -checks= or preset flag in a CI script) from
         --  silent into visible, without breaking that metadata-only use.
         if not Any_Check_Enabled then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "adalang-analyzer: warning: no checks are enabled; pass " &
               "-checks=<list>, --recommended, --spark, --verify, " &
               "--automotive, --do178c=<level>, or --profile=<list> to " &
               "actually analyze the source");
         end if;
      end;

      --  Both the -P and project-less paths resolve with'd units (Interfaces,
      --  Ada.*, System, ...) through Libadalang.Unit_Files.Default_Provider,
      --  which in turn asks GNATCOLL.Projects to run "gnatls -v" to locate
      --  the default runtime's predefined source path; -P contributes the
      --  project's own source list, and the sources of a runtime the
      --  project names with a Runtime attribute, which come first (see
      --  Project_Files.Unit_Lookup_Sources). Without a "gnatls" on PATH,
      --  that lookup finds nothing, so any with'd runtime package is entirely
      --  unresolved -- which reliably (not just occasionally) trips a
      --  Libadalang defect deep in privacy/type resolution for subtypes of
      --  such packages (see known_analysis_issues.tsv, FP-029), silently
      --  degrading the affected checks instead of merely losing precision.
      --  Warning here turns a missing-toolchain environment from a quiet,
      --  scattered coverage gap into something the user can actually fix.
      declare
         Gnatls : GNAT.OS_Lib.String_Access :=
           GNAT.OS_Lib.Locate_Exec_On_Path ("gnatls");
      begin
         if Gnatls = null then
            declare
               Alire_Bin : constant String := Locate_Alire_Gnatls_Dir;
            begin
               if Alire_Bin /= "" then
                  Ada.Environment_Variables.Set
                    ("PATH",
                     Alire_Bin & GNAT.OS_Lib.Path_Separator &
                     Ada.Environment_Variables.Value ("PATH", ""));
                  Gnatls := GNAT.OS_Lib.Locate_Exec_On_Path ("gnatls");
               end if;
            end;
         end if;

         if Gnatls = null then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "adalang-analyzer: warning: no 'gnatls' found on PATH; " &
               "types from with'd runtime packages (Interfaces, Ada.*, " &
               "System, ...) will not resolve, which silently degrades " &
               "some checks (see known_analysis_issues.tsv, FP-029); add " &
               "a GNAT toolchain to PATH to avoid this");
         else
            GNAT.OS_Lib.Free (Gnatls);
         end if;
      end;

      if Report_Format = Text_Output
        and then Report_Filename /= Null_Unbounded_String
      then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: --output requires --format=json or sarif");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;

      Set_Output (Report_Format, To_String (Report_Filename));
      Set_Configuration_Files
        (Config_Path   => To_String (Config_File_Path),
         Baseline_Path => To_String (Baseline_File));
      for P of Project_Gpr_Files loop
         Record_Project_File (P);
      end loop;
      for Scenario of Scenario_Vars loop
         Record_Scenario_Variable (Scenario);
      end loop;

      if Baseline_File /= Null_Unbounded_String then
         begin
            Load_Baseline (To_String (Baseline_File));
         exception
            when E : others =>
               Ada.Text_IO.Put_Line
                 (Ada.Text_IO.Standard_Error,
                  "adalang-analyzer: could not load baseline '" &
                  To_String (Baseline_File) & "': " &
                  Ada.Exceptions.Exception_Message (E));
               Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
               return;
         end;
      end if;

      declare
         Loaded : Boolean;
      begin
         Change_Scope.Load_Changes (Loaded);
         if not Loaded then
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
            return;
         end if;
         if Change_Scope.Needs_Changes then
            Log_Verbose
              ("Changes since " & Change_Scope.Changed_Since & " (merge " &
               "base " & Change_Scope.Base_Commit & "):" &
               Change_Scope.Changed_File_Count'Image & " files");
         end if;
      end;

      --  GNATprove's verdicts go beside obligations, and only --verify
      --  raises any.
      if not Gnatprove_Logs.Is_Empty and then not Verification_Mode then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: --gnatprove-log requires --verify");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;

      Adalang_Analyzer.Gnatprove_Import.Reset;
      for Log of Gnatprove_Logs loop
         begin
            Adalang_Analyzer.Gnatprove_Import.Load (Log);
         exception
            when E : others =>
               Ada.Text_IO.Put_Line
                 (Ada.Text_IO.Standard_Error,
                  "adalang-analyzer: could not read GNATprove log '" &
                  Log & "': " & Ada.Exceptions.Exception_Message (E));
               Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
               return;
         end;
      end loop;

      --  The sources of an ObjectAda project, or of an Apex view, are not
      --  compiled by GNAT, and the base ranges GNAT chooses are not theirs.
      GNAT_Compiled :=
        Apex_Views_Given.Is_Empty and then Apex_Imports_Given.Is_Empty;
      for P of Project_Gpr_Files loop
         if Adalang_Analyzer.Project_Files.Is_ObjectAda_Project (P) then
            GNAT_Compiled := False;
         end if;
      end loop;

      --  Project files contribute their own Ada sources on top of any file
      --  names given directly on the command line.
      for P of Project_Gpr_Files loop
         Load_Project_File (P, Files_To_Process, Seen_Projects, Scenario_Vars);
      end loop;

      --  So do the views of Apex subsystems; those of the views they import
      --  serve name resolution, as the sources of an imported project do.
      declare
         procedure Load_Apex_View (View : String; Analyzed : Boolean) is
            Sources : File_Name_Vectors.Vector;
         begin
            --  Called here, and not in the declaration of Sources, so that
            --  the handler below catches what it raises.
            Sources := Adalang_Analyzer.Apex_Views.Sources (View);
            Log_Verbose
              ("Apex " & (if Analyzed then "view " else "import ") & View
               & ": " & To_Decimal (Natural (Sources.Length)) & " sources");
            if Sources.Is_Empty then
               Ada.Text_IO.Put_Line
                 (Ada.Text_IO.Standard_Error,
                  "adalang-analyzer: warning: Apex view " & View
                  & " holds no Ada source (*.ada)");
            elsif Analyzed then
               Files_To_Process.Append_Vector (Sources);
            else
               Adalang_Analyzer.Project_Files.Add_Import_Sources (Sources);
            end if;
         exception
            when Error : Adalang_Analyzer.Apex_Views.View_Error =>
               Ada.Text_IO.Put_Line
                 (Ada.Text_IO.Standard_Error,
                  "adalang-analyzer: "
                  & Ada.Exceptions.Exception_Message (Error));
               Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         end Load_Apex_View;
      begin
         for View of Apex_Views_Given loop
            Load_Apex_View (View, Analyzed => True);
         end loop;
         for View of Apex_Imports_Given loop
            Load_Apex_View (View, Analyzed => False);
         end loop;
      end;

      --  A source may be named repeatedly, through path aliases, or both
      --  explicitly and by a project. Analyze each normalized input once.
      Deduplicate_Files (Files_To_Process);

      if File_Name_Vectors.Is_Empty (Files_To_Process) then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: error: no source files provided.");
         Show_Help;
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;

      --  --jobs: the workers start now, while this process is small, and
      --  build their summaries while it builds its own. A worker checks that
      --  it found the sources the run did, and analyzes nothing otherwise.
      if Worker_Directory /= Null_Unbounded_String then
         if not Adalang_Analyzer.Jobs.Same_Files
           (To_String (Worker_Directory), Files_To_Process)
         then
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
            return;
         end if;
         VC_Prover.Use_Query_Digests;
      elsif Jobs_Count > 1
        and then Natural (File_Name_Vectors.Length (Files_To_Process)) > 1
      then
         Adalang_Analyzer.Jobs.Start
           (Count   =>
              Positive'Min
                (Jobs_Count,
                 Natural (File_Name_Vectors.Length (Files_To_Process))),
            Files   => Files_To_Process,
            Started => Jobs_Started);
         if Jobs_Started then
            VC_Prover.Use_Query_Digests;
         end if;
      end if;

      --  Build semantic unit lookup from the complete source set.  The
      --  default Libadalang provider derives unit filenames relative to the
      --  process working directory, so a package body passed as
      --  "../sources/foo.adb" cannot otherwise find its sibling foo.ads.
      --  The auto provider records the actual paths supplied directly or
      --  discovered through -P, making semantic checks independent of where
      --  the analyzer was launched.
      --  The sources of imported projects join the lookup, after the
      --  analyzed ones, so that a name denoting one of their entities
      --  resolves. They are not analyzed themselves.
      declare
         Lookup_Files : constant File_Name_Vectors.Vector :=
           Adalang_Analyzer.Project_Files.Unit_Lookup_Sources
             (Files_To_Process);
         Input_Files  : GNATCOLL.VFS.File_Array
           (File_Name_Vectors.First_Index (Lookup_Files) ..
              File_Name_Vectors.Last_Index (Lookup_Files));
         Source_Units : Libadalang.Analysis.Unit_Provider_Reference;
      begin
         Log_Verbose
           ("Unit lookup covers " &
            To_Decimal (Natural (File_Name_Vectors.Length (Lookup_Files))) &
            " sources, " &
            To_Decimal (Natural (File_Name_Vectors.Length (Files_To_Process))) &
            " of them analyzed");

         for Index in Input_Files'Range loop
            Input_Files (Index) := GNATCOLL.VFS.Create_From_UTF8
              (Host_File_Name
                 (File_Name_Vectors.Element (Lookup_Files, Index)),
               Normalize => True);
         end loop;

         --  Units are looked up among the listed sources; those of files
         --  that only parse once preprocessed come first, because the
         --  provider over the list does not know them.
         Source_Units :=
           Libadalang.Auto_Provider.Create_Auto_Provider_Reference
             (Input_Files);
         declare
            use type Libadalang.Analysis.Unit_Provider_Reference;

            Preprocessed : constant
              Libadalang.Analysis.Unit_Provider_Reference :=
                Adalang_Analyzer.Unit_Provider.Create_Preprocessed_Index
                  (Lookup_Files,
                   Adalang_Analyzer.Project_Files.Source_Reader);
         begin
            if Preprocessed /= Libadalang.Analysis.No_Unit_Provider_Reference
            then
               Source_Units := Adalang_Analyzer.Unit_Provider.Create
                 (Primary => Preprocessed, Fallback => Source_Units);
            end if;
         end;

         --  Summary discovery deliberately uses a separate context. Semantic
         --  property failures are memoized by Libadalang; isolating this
         --  speculative whole-input pass prevents one failed summary query
         --  from changing which ordinary checks later run in the main
         --  context.
         declare
            Summary_Ctx : constant Libadalang.Analysis.Analysis_Context :=
              Libadalang.Analysis.Create_Context
                (Charset       =>
                   Adalang_Analyzer.Project_Files.Source_Charset,
                 Unit_Provider =>
                   Adalang_Analyzer.Unit_Provider.Create
                     (Primary  => Source_Units,
                      Fallback =>
                        Libadalang.Unit_Files.Default_Provider),
                 File_Reader   =>
                   Adalang_Analyzer.Project_Files.Source_Reader);
         begin
            Adalang_Analyzer.Subprogram_Summaries.Reset;
            Adalang_Analyzer.Termination.Reset;
            Adalang_Analyzer.Flow_Contracts.Reset;
            --  Their summaries, and the instantiations they hold, are
            --  needed by the run's own obligations.
            Imported_Generic_Files :=
              Adalang_Analyzer.Flow_Interp.Imported_Generics
                (Summary_Ctx, Files_To_Process);
            if not Imported_Generic_Files.Is_Empty then
               Log_Verbose
                 ("Generic units of imported projects: " &
                  To_Decimal
                    (Natural (File_Name_Vectors.Length
                                (Imported_Generic_Files))) &
                  " sources verified, nothing in them reported");
            end if;
            for F of Files_To_Process loop
               Adalang_Analyzer.Subprogram_Summaries.Scan_Unit
                 (Summary_Ctx.Get_From_File (F));
            end loop;
            for F of Imported_Generic_Files loop
               Adalang_Analyzer.Subprogram_Summaries.Scan_Unit
                 (Summary_Ctx.Get_From_File (F));
            end loop;
            Adalang_Analyzer.Subprogram_Summaries.Complete;
         end;

         Ctx := Libadalang.Analysis.Create_Context
           (Charset       => Adalang_Analyzer.Project_Files.Source_Charset,
            Unit_Provider =>
              Adalang_Analyzer.Unit_Provider.Create
                (Primary  => Source_Units,
                 Fallback => Libadalang.Unit_Files.Default_Provider),
            File_Reader   => Adalang_Analyzer.Project_Files.Source_Reader);
      end;

      Log_Verbose
        ("Built " &
         To_Decimal (Adalang_Analyzer.Subprogram_Summaries.Count) &
         " subprogram summaries");

      if Worker_Directory /= Null_Unbounded_String then
         Adalang_Analyzer.Jobs.Work
           (To_String (Worker_Directory), Files_To_Process, Ctx,
            Process_File'Access);
         return;
      elsif Jobs_Started then
         Adalang_Analyzer.Jobs.Finish
           (Files_To_Process, Ctx, Process_File'Access);
      else
         for F of Files_To_Process loop
            Process_File (F, Ctx);
         end loop;
      end if;

      if Verification_Mode then
         for F of Imported_Generic_Files loop
            Verify_Imported_File (F, Ctx);
         end loop;
         declare
            All_Files : File_Name_Vectors.Vector := Files_To_Process;
         begin
            All_Files.Append_Vector (Imported_Generic_Files);
            Adalang_Analyzer.Flow_Interp.Verify_Instances (Ctx, All_Files);
         end;
      end if;

      if Rule_States (Circular_Package_Dependency) = Enabled then
         Adalang_Analyzer.Circular_Dependencies.Analyze
           (Ctx, Files_To_Process);
      end if;

      Checks.Evaluate_Sources
        (Ctx,
         (Analyzed => Files_To_Process,
          Known    =>
            Adalang_Analyzer.Project_Files.Lookup_Sources
              (Files_To_Process)));
      Adalang_Analyzer.Compiler_Checks.Analyze
        ((Files         => Files_To_Process,
          Lookup_Files  =>
            Adalang_Analyzer.Project_Files.Lookup_Sources (Files_To_Process),
          Projects      => GNAT_Projects (Project_Gpr_Files),
          Scenario_Vars => Scenario_Vars));

      if Rule_States (Duplicate_Subprogram) = Enabled then
         Adalang_Analyzer.Clone_Detection.Analyze (Ctx, Files_To_Process);
      end if;

      if Adalang_Analyzer.Gnatprove_Import.Active then
         Adalang_Analyzer.Gnatprove_Import.Pair;
      end if;

      Finalize_Output;

      if Baseline_Output /= Null_Unbounded_String then
         Write_Baseline (To_String (Baseline_Output));
      end if;

      if Compliance_Report_Standard /= Null_Unbounded_String then
         Write_Compliance_Report
           (To_String (Compliance_Report_Standard),
            To_String (Compliance_Report_Output),
            Compliance_Report_Format);
      end if;

      if Selected_Output_Format = Text_Output and then not Quiet_Mode then
         Ada.Text_IO.New_Line;
         if Active_Assurance_Profile /= No_Assurance_Profile then
            Ada.Text_IO.Put_Line
              ("Assurance profile: " & Assurance_Profile_Name);
            Ada.Text_IO.Put_Line
              ("Coverage objective: " & Structural_Coverage_Objective &
               " (external evidence required)");
            Ada.Text_IO.Put_Line
              ("Certification claim: verification support only");
         end if;
         Ada.Text_IO.Put_Line ("Files scanned : " & To_Decimal (Source_File_Count));
         Ada.Text_IO.Put_Line ("Violations    : " & To_Decimal (Violations));
         if Change_Scope.Out_Of_Scope_Findings > 0 then
            Ada.Text_IO.Put_Line
              ("Out of scope  : " &
               To_Decimal (Change_Scope.Out_Of_Scope_Findings) &
               " (--scope " & Change_Scope.Scope_Image (False) &
               ", --style-scope " & Change_Scope.Scope_Image (True) & ")");
         end if;

         if Adalang_Analyzer.Proof_Obligations.Count > 0 then
            Ada.Text_IO.Put_Line ("");
            Ada.Text_IO.Put_Line
              ("Proof obligations (" &
               Adalang_Analyzer.Proof_Obligations.Scope_Description & "):");
            Ada.Text_IO.Put_Line
              ("  Total : " &
               To_Decimal (Adalang_Analyzer.Proof_Obligations.Count));
            for Status in
              Adalang_Analyzer.Proof_Obligations.Obligation_Status
            loop
               declare
                  Status_Count : constant Natural :=
                    Adalang_Analyzer.Proof_Obligations.Count (Status);
               begin
                  if Status_Count > 0 then
                     Ada.Text_IO.Put_Line
                       ("  " &
                        Adalang_Analyzer.Proof_Obligations.Status_Name
                          (Status) &
                        " : " & To_Decimal (Status_Count));
                  end if;
               end;
            end loop;

            if Verbose_Mode then
               Ada.Text_IO.Put_Line ("  Details:");
               for Index in
                 1 .. Adalang_Analyzer.Proof_Obligations.Count
               loop
                  declare
                     package Proof renames
                       Adalang_Analyzer.Proof_Obligations;
                     Item : constant Proof.Obligation :=
                       Proof.Element (Index);
                  begin
                     Ada.Text_IO.Put_Line
                       ("    " & To_String (Item.Location.Filename) & ":" &
                        To_Decimal (Item.Location.Line) & ":" &
                        To_Decimal (Item.Location.Column) & " [" &
                        Proof.Kind_Name (Item.Kind) & "] " &
                        Proof.Status_Name (Item.Status));
                     Ada.Text_IO.Put_Line
                       ("      method: " & Proof.Method_Name (Item.Method));
                     if Adalang_Analyzer.Gnatprove_Import.Has_Verdict (Index)
                     then
                        Ada.Text_IO.Put_Line
                          ("      GNATprove: " &
                           Adalang_Analyzer.Gnatprove_Import.Verdict_Name
                             (Adalang_Analyzer.Gnatprove_Import.Verdict_Of
                                (Index)));
                     end if;
                     if Item.Explanation /= Null_Unbounded_String then
                        Ada.Text_IO.Put_Line
                          ("      why: " & To_String (Item.Explanation));
                     end if;
                     if Item.Abstract_State /= Null_Unbounded_String then
                        Ada.Text_IO.Put_Line
                          ("      evidence: " &
                           To_String (Item.Abstract_State));
                     end if;
                     if Item.Imprecision_Source /= Null_Unbounded_String then
                        Ada.Text_IO.Put_Line
                          ("      imprecision: " &
                           To_String (Item.Imprecision_Source));
                     end if;
                     if Item.Reason_Code /= Null_Unbounded_String then
                        Ada.Text_IO.Put_Line
                          ("      reason: " & To_String (Item.Reason_Code));
                     end if;
                     if Item.Blocking_Expression /= Null_Unbounded_String then
                        Ada.Text_IO.Put_Line
                          ("      blocked at: " &
                           To_String (Item.Blocking_Expression));
                     end if;
                     if Item.Inline_Path /= Null_Unbounded_String then
                        Ada.Text_IO.Put_Line
                          ("      inline path: " &
                           To_String (Item.Inline_Path));
                     end if;
                  end;
               end loop;
            else
               Ada.Text_IO.Put_Line
                 ("  (details suppressed; rerun with -v to list each" &
                  " proof obligation)");
            end if;
         end if;

         if Adalang_Analyzer.Gnatprove_Import.Active then
            Put_Gnatprove_Summary;
         end if;

         if Baseline_Matches > 0 then
            Ada.Text_IO.Put_Line
              ("Baseline matches: " & To_Decimal (Baseline_Matches));
         end if;

         if Skipped_Nodes > 0 then
            --  Surfaced even without -verbose: a nonzero count here means
            --  checks were silently incomplete at some source locations, not
            --  just noisy diagnostics, so it belongs in the default summary.
            Ada.Text_IO.Put_Line
              ("Skipped checks: " & To_Decimal (Skipped_Nodes) &
               " location(s) (semantic resolution limits; rerun with -v for" &
               " details)");
         end if;

         if Violations > 0 then
            Ada.Text_IO.Put_Line ("");
            Ada.Text_IO.Put_Line ("Violations by check:");

            for Rule in Rule_Kind loop
               if Rule_Violations (Rule) > 0 then
                  Ada.Text_IO.Put_Line
                    ("  " & To_String (Rule_Infos (Rule).Name) &
                     " : " & To_Decimal (Rule_Violations (Rule)) & "  [" &
                     Quality_Name (Rule_Infos (Rule).Quality) & "/" &
                     Severity_Name (Rule_Infos (Rule).Severity) & "]");
               end if;
            end loop;

            Ada.Text_IO.Put_Line ("");
            Ada.Text_IO.Put_Line ("Violations by software quality:");

            for Quality in Software_Quality loop
               declare
                  Quality_Total : Natural := 0;
               begin
                  for Rule in Rule_Kind loop
                     if Rule_Infos (Rule).Quality = Quality then
                        Quality_Total := Quality_Total + Rule_Violations (Rule);
                     end if;
                  end loop;

                  if Quality_Total > 0 then
                     Ada.Text_IO.Put_Line
                       ("  " & Quality_Name (Quality) & " : " &
                        To_Decimal (Quality_Total));
                  end if;
               end;
            end loop;

            Ada.Text_IO.Put_Line ("");
            Ada.Text_IO.Put_Line ("Violations by severity:");

            for Severity in Issue_Severity loop
               declare
                  Severity_Total : Natural := 0;
               begin
                  for Rule in Rule_Kind loop
                     if Rule_Infos (Rule).Severity = Severity then
                        Severity_Total := Severity_Total + Rule_Violations (Rule);
                     end if;
                  end loop;

                  if Severity_Total > 0 then
                     Ada.Text_IO.Put_Line
                       ("  " & Severity_Name (Severity) & " : " &
                        To_Decimal (Severity_Total));
                  end if;
               end;
            end loop;
         end if;
      end if;

      if Violations > 0 then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;

   exception
      when E : others =>
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                               "Internal error: " & Ada.Exceptions.Exception_Information (E));
         Ada.Command_Line.Set_Exit_Status (2);  --  adalang-analyzer: ignore Magic_Number
   end Run;

end Adalang_Analyzer.CLI;
