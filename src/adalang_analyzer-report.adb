--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Characters.Latin_1;
with Ada.Containers;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Strings;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Text_IO;
with Interfaces;

with Adalang_Analyzer.Change_Scope;
with Adalang_Analyzer.Compliance_Mapping;
with Adalang_Analyzer.Config;
with Adalang_Analyzer.Gnatprove_Import;
with Adalang_Analyzer.Language_Versions;
with Adalang_Analyzer.Proof_Obligations;
with Adalang_Analyzer.Text_Utils;
with Adalang_Analyzer.VC_Prover;

package body Adalang_Analyzer.Report is

   use Ada.Strings.Unbounded;
   use type Adalang_Analyzer.Config.Rule_State;
   use type Adalang_Analyzer.Config.Assurance_Profile;
   use type Adalang_Analyzer.Rules.Rule_Kind;

   type Finding is record
      Filename       : Unbounded_String;
      Line_Number    : Natural;
      Column         : Natural;
      Caret_Width    : Natural;
      Rule           : Rules.Rule_Kind;
      Message        : Unbounded_String;
      Explanation    : Unbounded_String;
      Evidence       : Unbounded_String;
      Source_Text    : Unbounded_String;
      Fingerprint    : Unbounded_String;
      Matches_Base   : Boolean := False;
   end record;

   package Finding_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Finding);

   --  One entry per finding dropped by an inline "adalang-analyzer: ignore"
   --  comment. Report_Violation_At records these instead of only silently
   --  discarding them, so Write_Compliance_Report can show a suppression
   --  rationale trail rather than an unaccountable gap between findings
   --  detected and findings reported.
   type Suppressed_Finding is record
      Filename    : Unbounded_String;
      Line_Number : Natural;
      Rule        : Rules.Rule_Kind;
      Rationale   : Unbounded_String;
   end record;

   package Suppressed_Finding_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Suppressed_Finding);

   package String_Vectors is new Ada.Containers.Indefinite_Vectors
     (Index_Type => Positive, Element_Type => String);

   --  A count per fingerprint, not a plain set: two distinct findings can
   --  legitimately share one fingerprint (it deliberately excludes line and
   --  column so line churn doesn't manufacture a new finding), e.g. two
   --  identical "null;" placeholders in the same file. Tracking how many
   --  occurrences were actually baselined, and consuming one per match,
   --  keeps a genuinely new occurrence of an already-baselined shape from
   --  being silently treated as pre-existing.
   package Fingerprint_Count_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Natural,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   Findings           : Finding_Vectors.Vector;
   Suppressed_Findings : Suppressed_Finding_Vectors.Vector;
   Baseline          : Fingerprint_Count_Maps.Map;
   Current_Format    : Output_Format := Text_Output;
   Output_Filename   : Unbounded_String;
   Config_Filename   : Unbounded_String;
   Baseline_Filename : Unbounded_String;
   Project_Files     : String_Vectors.Vector;
   Scenario_Variables : String_Vectors.Vector;
   Analyzed_Files    : String_Vectors.Vector;

   function Selected_Output_Format return Output_Format is (Current_Format);

   procedure Set_Output
     (Format   : Output_Format;
      Filename : String := "") is
   begin
      Current_Format  := Format;
      Output_Filename := To_Unbounded_String (Filename);
   end Set_Output;

   procedure Set_Configuration_Files
     (Config_Path   : String;
      Baseline_Path : String) is
   begin
      Config_Filename := To_Unbounded_String (Config_Path);
      Baseline_Filename := To_Unbounded_String (Baseline_Path);
   end Set_Configuration_Files;

   procedure Record_Project_File (Filename : String) is
   begin
      Project_Files.Append (Filename);
   end Record_Project_File;

   procedure Record_Scenario_Variable (Value : String) is
   begin
      Scenario_Variables.Append (Value);
   end Record_Scenario_Variable;

   procedure Record_Analyzed_File (Filename : String) is
   begin
      Analyzed_Files.Append (Filename);
   end Record_Analyzed_File;

   function Normalized_Path (Filename : String) return String
     renames Text_Utils.Report_Path;

   function Hex_Digit (Value : Interfaces.Unsigned_64) return Character is
      Hex_Chars : constant String := "0123456789abcdef";
   begin
      return Hex_Chars (Natural (Value) + 1);
   end Hex_Digit;

   function Stable_Fingerprint
     (Filename    : String;
      Rule_Name   : String;
      Message     : String;
      Source_Text : String) return String
   is
      use type Interfaces.Unsigned_64;

      Hash  : Interfaces.Unsigned_64 := 16#CBF29CE484222325#;
      Prime : constant Interfaces.Unsigned_64 := 16#100000001B3#;
      Key   : constant String :=
        Normalized_Path (Filename) & Character'Val (0) &
        Rule_Name & Character'Val (0) & Message & Character'Val (0) &
        Ada.Strings.Fixed.Trim (Source_Text, Ada.Strings.Both);
      Result : String (1 .. 16);
      Value  : Interfaces.Unsigned_64;
   begin
      for C of Key loop
         Hash := (Hash xor Interfaces.Unsigned_64 (Character'Pos (C))) * Prime;
      end loop;

      Value := Hash;
      for Index in reverse Result'Range loop
         Result (Index) := Hex_Digit (Value and 16#F#);
         Value := Interfaces.Shift_Right (Value, 4);
      end loop;
      return Result;
   end Stable_Fingerprint;

   function JSON_Escape (Value : String) return String is
      Result : Unbounded_String;
      Hex    : constant String := "0123456789abcdef";
   begin
      for C of Value loop
         case C is
            when '"' =>
               Append (Result, '\');
               Append (Result, '"');
            when '\' =>
               Append (Result, '\');
               Append (Result, '\');
            when Ada.Characters.Latin_1.LF =>
               Append (Result, "\n");
            when Ada.Characters.Latin_1.CR =>
               Append (Result, "\r");
            when Ada.Characters.Latin_1.HT =>
               Append (Result, "\t");
            when others =>
               if Character'Pos (C) < 32 then
                  Append (Result, "\u00");
                  Append
                    (Result,
                     Hex (Character'Pos (C) / 16 + 1));
                  Append
                    (Result,
                     Hex (Character'Pos (C) mod 16 + 1));
               else
                  Append (Result, C);
               end if;
         end case;
      end loop;
      return To_String (Result);
   end JSON_Escape;

   --  Percent-encodes Value so it is a syntactically valid URI reference,
   --  as SARIF's artifactLocation.uri requires. A space, '#', '?', '%', or
   --  any other byte outside the unreserved set (and '/', kept literal so
   --  the path structure survives) would otherwise produce a URI a strict
   --  SARIF consumer can reject outright.
   function URI_Escape (Value : String) return String is
      Result : Unbounded_String;
      Hex    : constant String := "0123456789ABCDEF";
   begin
      for C of Value loop
         case C is
            when 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9'
               | '-' | '.' | '_' | '~' | '/' =>
               Append (Result, C);
            when others =>
               Append (Result, '%');
               Append (Result, Hex (Character'Pos (C) / 16 + 1));
               Append (Result, Hex (Character'Pos (C) mod 16 + 1));
         end case;
      end loop;
      return To_String (Result);
   end URI_Escape;

   --  The SARIF URI of a file named Path, as Normalized_Path gives it. A
   --  path on a Windows drive, which Normalized_Path leaves absolute when
   --  it is not under the current directory, is a "file:" URI: its drive
   --  letter would otherwise read as a URI scheme.
   function Artifact_URI (Path : String) return String is
     (if Path'Length >= 3
        and then Path (Path'First) in 'A' .. 'Z' | 'a' .. 'z'
        and then Path (Path'First + 1) = ':'
        and then Path (Path'First + 2) = '/'
      then "file:///" & Path (Path'First .. Path'First + 1)
           & URI_Escape (Path (Path'First + 2 .. Path'Last))
      else URI_Escape (Path));

   --  Records one more baselined occurrence of Fingerprint.
   procedure Add_Baseline_Occurrence (Fingerprint : String) is
      Cursor : constant Fingerprint_Count_Maps.Cursor :=
        Fingerprint_Count_Maps.Find (Baseline, Fingerprint);
   begin
      if Fingerprint_Count_Maps.Has_Element (Cursor) then
         Fingerprint_Count_Maps.Replace_Element
           (Baseline, Cursor,
            Fingerprint_Count_Maps.Element (Cursor) + 1);
      else
         Fingerprint_Count_Maps.Insert (Baseline, Fingerprint, 1);
      end if;
   end Add_Baseline_Occurrence;

   --  Claims one baselined occurrence of Fingerprint if any remain, so a
   --  shape baselined N times excuses only its first N occurrences in this
   --  run; any further occurrence of the same shape is reported as new.
   function Consume_Baseline_Occurrence (Fingerprint : String) return Boolean
   is
      Cursor : constant Fingerprint_Count_Maps.Cursor :=
        Fingerprint_Count_Maps.Find (Baseline, Fingerprint);
   begin
      if not Fingerprint_Count_Maps.Has_Element (Cursor) then
         return False;
      end if;

      declare
         Remaining : constant Natural := Fingerprint_Count_Maps.Element (Cursor);
      begin
         if Remaining = 0 then
            return False;
         elsif Remaining = 1 then
            Fingerprint_Count_Maps.Delete (Baseline, Fingerprint);
         else
            Fingerprint_Count_Maps.Replace_Element
              (Baseline, Cursor, Remaining - 1);
         end if;
         return True;
      end;
   end Consume_Baseline_Occurrence;

   procedure Load_Baseline (Filename : String) is
      File : Ada.Text_IO.File_Type;
   begin
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Filename);
      while not Ada.Text_IO.End_Of_File (File) loop
         declare
            Line : constant String :=
              Ada.Strings.Fixed.Trim
                (Text_Utils.Without_CR (Ada.Text_IO.Get_Line (File)),
                 Ada.Strings.Both);
         begin
            if Line /= "" and then Line (Line'First) /= '#' then
               Add_Baseline_Occurrence (Line);
            end if;
         end;
      end loop;
      Ada.Text_IO.Close (File);
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
         raise;
   end Load_Baseline;

   procedure Write_Baseline (Filename : String) is
      File : Ada.Text_IO.File_Type;
   begin
      Ada.Text_IO.Create (File, Ada.Text_IO.Out_File, Filename);
      Ada.Text_IO.Put_Line
        (File, "# AdaLang Analyzer finding fingerprints, version 2");
      --  One line per finding, not deduplicated: a fingerprint that
      --  legitimately occurs N times in this run must be written N times,
      --  so Load_Baseline restores the same per-shape occurrence count
      --  rather than only ever excusing a single occurrence.
      for Item of Findings loop
         Ada.Text_IO.Put_Line (File, To_String (Item.Fingerprint));
      end loop;
      Ada.Text_IO.Close (File);
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
         raise;
   end Write_Baseline;

   --  Standard is assumed already validated by the caller (Adalang_Analyzer.
   --  CLI checks it against Compliance_Mapping.Lookup_Standard before ever
   --  calling this procedure). Format is likewise assumed already
   --  restricted to Text_Output or JSON_Output by the caller.
   procedure Write_Compliance_Report
     (Standard : String;
      Filename : String;
      Format   : Output_Format := Text_Output)
   is
      Found : Boolean;
      Kind  : constant Compliance_Mapping.Standard_Kind :=
        Compliance_Mapping.Lookup_Standard (Standard, Found);
      pragma Unreferenced (Found);
      --  Found is unused: the CLI validates Standard before ever calling
      --  this procedure, so Kind is always the resolved, supported value.

      Standard_Text : constant String := Compliance_Mapping.Standard_Name (Kind);

      Objectives : constant Compliance_Mapping.Objective_Array :=
        (case Kind is
           when Compliance_Mapping.DO_178C =>
             Compliance_Mapping.DO_178C_Objectives,
           when Compliance_Mapping.ISO_26262 =>
             Compliance_Mapping.ISO_26262_Objectives,
           when Compliance_Mapping.EN_50128 =>
             Compliance_Mapping.EN_50128_Objectives);

      Unsupported : constant Compliance_Mapping.Unsupported_Array :=
        (case Kind is
           when Compliance_Mapping.DO_178C =>
             Compliance_Mapping.DO_178C_Unsupported,
           when Compliance_Mapping.ISO_26262 =>
             Compliance_Mapping.ISO_26262_Unsupported,
           when Compliance_Mapping.EN_50128 =>
             Compliance_Mapping.EN_50128_Unsupported);

      File    : Ada.Text_IO.File_Type;
      To_File : constant Boolean := Filename /= "";

      procedure Line (Text : String) is
      begin
         if To_File then
            Ada.Text_IO.Put_Line (File, Text);
         else
            Ada.Text_IO.Put_Line (Text);
         end if;
      end Line;

      function Contains
        (List : Rules.Rule_List; Rule : Rules.Rule_Kind) return Boolean is
      begin
         for R of List loop
            if R = Rule then
               return True;
            end if;
         end loop;
         return False;
      end Contains;

      --  Renders List as a JSON array of check-name strings, e.g.
      --  ["Dead_Store", "Overwritten_Assignment"]. Used only by the JSON
      --  branch below; the Markdown branch instead joins the same names
      --  into a comma-separated table cell.
      function Rule_Array_JSON (List : Rules.Rule_List) return String is
         Result : Unbounded_String;
      begin
         Append (Result, "[");
         for Index in List'Range loop
            if Index /= List'First then
               Append (Result, ", ");
            end if;
            Append
              (Result,
               """" &
               JSON_Escape (To_String (Rules.Rule_Infos (List (Index)).Name)) &
               """");
         end loop;
         Append (Result, "]");
         return To_String (Result);
      end Rule_Array_JSON;

      Disclaimer : constant String :=
        "This report is verification-support evidence, not a compliance " &
        "determination. A clean result means only that the checks listed " &
        "below produced no finding this run; it does not prove absence " &
        "of defects and does not by itself satisfy any " & Standard_Text &
        " objective. Objective labels are AdaLang Analyzer's own " &
        "non-normative paraphrase of general " & Standard_Text &
        "-relevant safety themes, not a reproduction of " & Standard_Text &
        "'s normative text or its official numbering. Verify wording and " &
        "applicability against your licensed copy of " & Standard_Text &
        " and your certification or functional-safety review process.";

      Enabled_Rule_Count : Natural := 0;

      --  "" when at least one check is enabled; otherwise the banner shown
      --  both inline (so the report file is self-diagnosing even if stderr
      --  went unseen, e.g. piped into CI log storage nobody reads) and on
      --  stderr (so an interactive run notices immediately). A report with
      --  zero enabled checks shows every objective at "0 open findings",
      --  which reads exactly like a clean pass unless this is called out --
      --  the usual cause is a --compliance-report invocation missing the
      --  paired --do178c=<level> or --automotive that selects its checks.
      function No_Checks_Warning return String is
      begin
         if Enabled_Rule_Count > 0 then
            return "";
         end if;
         return
           "No checks are enabled for this run. Every objective below " &
           "shows zero open findings only because nothing was checked, " &
           "not because the source is clean. Pass --do178c=<level> (for " &
           "a do178c report) or --automotive (for an iso26262 or en50128 " &
           "report) to select the checks this report is meant to " &
           "evidence.";
      end No_Checks_Warning;
   begin
      for Rule in Rules.Rule_Kind loop
         if Config.Rule_States (Rule) = Config.Enabled then
            Enabled_Rule_Count := Enabled_Rule_Count + 1;
         end if;
      end loop;

      if Enabled_Rule_Count = 0 then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: warning: --compliance-report=" & Standard &
            " was written with no checks enabled; it has no analytical " &
            "content (see the warning inside the report itself)");
      end if;

      if To_File then
         Ada.Text_IO.Create (File, Ada.Text_IO.Out_File, Filename);
      end if;

      if Format = JSON_Output then
         Line ("{");
         Line ("  ""version"": ""1.0"",");
         Line ("  ""standard"": """ & JSON_Escape (Standard_Text) & """,");
         Line
           ("  ""toolVersion"": """ &
            JSON_Escape (Config.Analyzer_Version) & """,");
         Line
           ("  ""assuranceProfile"": """ &
            JSON_Escape
              (if Config.Active_Assurance_Profile =
                 Config.No_Assurance_Profile
               then "none selected for this run"
               else Config.Assurance_Profile_Name) & """,");
         Line
           ("  ""filesAnalyzed"": " &
            Text_Utils.To_Decimal (Source_File_Count) & ",");
         Line
           ("  ""enabledChecks"": " &
            Text_Utils.To_Decimal (Enabled_Rule_Count) & ",");
         Line ("  ""disclaimer"": """ & JSON_Escape (Disclaimer) & """,");
         Line
           ("  ""warning"": """ & JSON_Escape (No_Checks_Warning) & """,");

         Line ("  ""objectives"": [");
         for Obj_Index in Objectives'Range loop
            declare
               Obj           : Compliance_Mapping.Objective renames
                 Objectives (Obj_Index);
               List          : Rules.Rule_List renames Obj.Mapped_Rules.all;
               Enabled_Count : Natural := 0;
               Open_Count    : Natural := 0;
               Base_Count    : Natural := 0;
            begin
               for R of List loop
                  if Config.Rule_States (R) = Config.Enabled then
                     Enabled_Count := Enabled_Count + 1;
                  end if;
               end loop;

               for F of Findings loop
                  if Contains (List, F.Rule) then
                     if F.Matches_Base then
                        Base_Count := Base_Count + 1;
                     else
                        Open_Count := Open_Count + 1;
                     end if;
                  end if;
               end loop;

               Line ("    {");
               Line
                 ("      ""id"": """ & JSON_Escape (To_String (Obj.Id)) &
                  """,");
               Line
                 ("      ""description"": """ &
                  JSON_Escape (To_String (Obj.Description)) & """,");
               Line
                 ("      ""mappedChecks"": " & Rule_Array_JSON (List) & ",");
               Line
                 ("      ""enabledThisRun"": """ &
                  (if Enabled_Count = 0 then "no"
                   elsif Enabled_Count = List'Length then "yes"
                   else "partial") & """,");
               Line
                 ("      ""openFindings"": " &
                  Text_Utils.To_Decimal (Open_Count) & ",");
               Line
                 ("      ""baselinedFindings"": " &
                  Text_Utils.To_Decimal (Base_Count) & ",");
               Line
                 ("      ""manualNote"": """ &
                  JSON_Escape (To_String (Obj.Manual_Note)) & """");
               Line
                 ("    }" &
                  (if Obj_Index = Objectives'Last then "" else ","));
            end;
         end loop;
         Line ("  ],");

         Line ("  ""suppressionRationaleTrail"": [");
         for Index in
           Suppressed_Findings.First_Index .. Suppressed_Findings.Last_Index
         loop
            declare
               Item : Suppressed_Finding renames Suppressed_Findings (Index);
            begin
               Line
                 ("    {""file"": """ &
                  JSON_Escape (To_String (Item.Filename)) &
                  """, ""line"": " &
                  Text_Utils.To_Decimal (Item.Line_Number) &
                  ", ""check"": """ &
                  JSON_Escape
                    (To_String (Rules.Rule_Infos (Item.Rule).Name)) &
                  """, ""rationale"": """ &
                  JSON_Escape (To_String (Item.Rationale)) & """}" &
                  (if Index = Suppressed_Findings.Last_Index then ""
                   else ","));
            end;
         end loop;
         Line ("  ],");

         Line ("  ""baselineMatchedFindings"": [");
         declare
            Base_Total : Natural := 0;
            Emitted    : Natural := 0;
         begin
            for F of Findings loop
               if F.Matches_Base then
                  Base_Total := Base_Total + 1;
               end if;
            end loop;

            for F of Findings loop
               if F.Matches_Base then
                  Emitted := Emitted + 1;
                  Line
                    ("    {""file"": """ &
                     JSON_Escape (To_String (F.Filename)) &
                     """, ""line"": " &
                     Text_Utils.To_Decimal (F.Line_Number) &
                     ", ""check"": """ &
                     JSON_Escape
                       (To_String (Rules.Rule_Infos (F.Rule).Name)) &
                     """}" & (if Emitted = Base_Total then "" else ","));
               end if;
            end loop;
         end;
         Line ("  ],");

         Line ("  ""unsupportedObjectives"": [");
         for Index in Unsupported'Range loop
            Line
              ("    {""name"": """ &
               JSON_Escape (To_String (Unsupported (Index).Name)) &
               """, ""note"": """ &
               JSON_Escape (To_String (Unsupported (Index).Note)) &
               """}" & (if Index = Unsupported'Last then "" else ","));
         end loop;
         Line ("  ]");
         Line ("}");
      else
         Line
           ("# AdaLang Analyzer -- " & Standard_Text &
            " compliance evidence report");
         Line ("");
         Line ("Tool version: " & Config.Analyzer_Version);
         Line ("Standard: " & Standard_Text);
         Line
           ("Assurance profile: " &
            (if Config.Active_Assurance_Profile = Config.No_Assurance_Profile
             then "none selected for this run"
             else Config.Assurance_Profile_Name));
         Line ("Files analyzed: " & Text_Utils.To_Decimal (Source_File_Count));
         Line ("Enabled checks: " & Text_Utils.To_Decimal (Enabled_Rule_Count));
         Line ("");
         if Enabled_Rule_Count = 0 then
            Line ("> **WARNING:** " & No_Checks_Warning);
            Line ("");
         end if;
         Line ("> " & Disclaimer);
         Line ("");
         Line ("## Objectives");
         Line ("");
         Line
           ("| Objective | Mapped checks | Enabled this run | Open findings" &
            " | Baselined findings | Manual note |");
         Line ("|---|---|---|---|---|---|");

         for Obj of Objectives loop
            declare
               List          : Rules.Rule_List renames Obj.Mapped_Rules.all;
               Enabled_Count : Natural := 0;
               Open_Count    : Natural := 0;
               Base_Count    : Natural := 0;
               Names         : Unbounded_String;
               First         : Boolean := True;
            begin
               for R of List loop
                  if not First then
                     Append (Names, ", ");
                  end if;
                  First := False;
                  Append (Names, Rules.Rule_Infos (R).Name);

                  if Config.Rule_States (R) = Config.Enabled then
                     Enabled_Count := Enabled_Count + 1;
                  end if;
               end loop;

               for F of Findings loop
                  if Contains (List, F.Rule) then
                     if F.Matches_Base then
                        Base_Count := Base_Count + 1;
                     else
                        Open_Count := Open_Count + 1;
                     end if;
                  end if;
               end loop;

               Line
                 ("| " & To_String (Obj.Id) & " | " & To_String (Names) &
                  " | " &
                  (if Enabled_Count = 0 then "no"
                   elsif Enabled_Count = List'Length then "yes"
                   else "partial") &
                  " | " & Text_Utils.To_Decimal (Open_Count) & " | " &
                  Text_Utils.To_Decimal (Base_Count) & " | " &
                  To_String (Obj.Manual_Note) & " |");
            end;
         end loop;

         Line ("");
         Line ("## Suppression rationale trail");
         Line ("");
         Line
           ("Every inline `adalang-analyzer: ignore` suppression recorded " &
            "during this run, not limited to the objectives above:");
         Line ("");
         Line ("| File | Line | Check | Rationale |");
         Line ("|---|---|---|---|");
         for Item of Suppressed_Findings loop
            Line
              ("| " & To_String (Item.Filename) & " | " &
               Text_Utils.To_Decimal (Item.Line_Number) & " | " &
               To_String (Rules.Rule_Infos (Item.Rule).Name) & " | " &
               (if Length (Item.Rationale) = 0
                then "*(none recorded)*" else To_String (Item.Rationale)) &
               " |");
         end loop;

         Line ("");
         Line ("## Baseline-matched findings");
         Line ("");
         Line
           ("Findings matching a `--baseline` entry are excluded from the " &
            "open-finding counts above. Baseline entries carry no rationale " &
            "metadata, unlike the inline suppressions above:");
         Line ("");
         Line ("| File | Line | Check |");
         Line ("|---|---|---|");
         for Item of Findings loop
            if Item.Matches_Base then
               Line
                 ("| " & To_String (Item.Filename) & " | " &
                  Text_Utils.To_Decimal (Item.Line_Number) & " | " &
                  To_String (Rules.Rule_Infos (Item.Rule).Name) & " |");
            end if;
         end loop;

         Line ("");
         Line ("## Objectives with no automated support");
         Line ("");
         for Item of Unsupported loop
            Line ("- **" & To_String (Item.Name) & "**: " &
                  To_String (Item.Note));
         end loop;

         Line ("");
         Line ("> " & Disclaimer);
      end if;

      if To_File then
         Ada.Text_IO.Close (File);
      end if;
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
         raise;
   end Write_Compliance_Report;

   function SARIF_Level (Severity : Rules.Issue_Severity) return String is
   begin
      case Severity is
         when Rules.Severity_Blocker | Rules.Severity_High =>
            return "error";
         when Rules.Severity_Medium =>
            return "warning";
         when Rules.Severity_Low =>
            return "note";
      end case;
   end SARIF_Level;

   procedure Emit_String_Array
     (File       : Ada.Text_IO.File_Type;
      Indent     : String;
      Name       : String;
      Items      : String_Vectors.Vector;
      Paths      : Boolean := False;
      Followed_By_More : Boolean := True)
   is
      First : Boolean := True;
   begin
      Ada.Text_IO.Put_Line (File, Indent & """" & Name & """: [");
      for Item of Items loop
         if not First then
            Ada.Text_IO.Put_Line (File, ",");
         end if;
         First := False;
         Ada.Text_IO.Put
           (File, Indent & "  """ &
            JSON_Escape
              ((if Paths then Normalized_Path (Item) else Item)) & """");
      end loop;
      Ada.Text_IO.New_Line (File);
      Ada.Text_IO.Put_Line
        (File, Indent & "]" & (if Followed_By_More then "," else ""));
   end Emit_String_Array;

   procedure Emit_Enabled_Rules
     (File   : Ada.Text_IO.File_Type;
      Indent : String)
   is
      First : Boolean := True;
   begin
      Ada.Text_IO.Put_Line (File, Indent & """enabledRules"": [");
      for Rule in Rules.Rule_Kind loop
         if Config.Rule_States (Rule) = Config.Enabled then
            if not First then
               Ada.Text_IO.Put_Line (File, ",");
            end if;
            First := False;
            Ada.Text_IO.Put
              (File, Indent & "  """ &
               JSON_Escape (To_String (Rules.Rule_Infos (Rule).Name)) & """");
         end if;
      end loop;
      Ada.Text_IO.New_Line (File);
      Ada.Text_IO.Put_Line (File, Indent & "],");
   end Emit_Enabled_Rules;

   procedure Emit_Analysis_Configuration
     (File       : Ada.Text_IO.File_Type;
      Indent     : String;
      Followed_By_More : Boolean := True)
   is
      Inner : constant String := Indent & "  ";
   begin
      Ada.Text_IO.Put_Line (File, Indent & """analysisConfiguration"": {");
      Ada.Text_IO.Put_Line
        (File, Inner & """toolVersion"": """ &
         JSON_Escape (Config.Analyzer_Version) & """,");
      Ada.Text_IO.Put_Line
        (File, Inner & """selectedPreset"": """ &
         JSON_Escape (Config.Preset_Name) & """,");
      Emit_Enabled_Rules (File, Inner);
      Ada.Text_IO.Put_Line
        (File, Inner & """thresholds"": {""cyclomaticComplexity"": " &
         Text_Utils.To_Decimal (Config.Complexity_Threshold) &
         ", ""nestingDepth"": " &
         Text_Utils.To_Decimal (Config.Nesting_Threshold) &
         ", ""parameterCount"": " &
         Text_Utils.To_Decimal (Config.Parameter_Threshold) &
         ", ""lineLength"": " &
         Text_Utils.To_Decimal (Config.Line_Length_Threshold) &
         ", ""genericInstantiations"": " &
         Text_Utils.To_Decimal (Config.Generic_Threshold) &
         ", ""dependencies"": " &
         Text_Utils.To_Decimal (Config.Dependency_Threshold) & "},");
      --  What each external solver was given per query decides which
      --  proofs a run can find (VC_Prover).
      Ada.Text_IO.Put_Line
        (File, Inner & """solverLimit"": """ &
         JSON_Escape (VC_Prover.Solver_Limit_Image) & """,");
      Ada.Text_IO.Put_Line
        (File, Inner & """configFile"": """ &
         JSON_Escape
           (Normalized_Path (To_String (Config_Filename))) & """,");
      Ada.Text_IO.Put_Line
        (File, Inner & """baselineFile"": """ &
         JSON_Escape
           (Normalized_Path (To_String (Baseline_Filename))) & """,");
      Emit_String_Array
        (File, Inner, "projectFiles", Project_Files, Paths => True);
      Emit_String_Array
        (File, Inner, "scenarioVariables", Scenario_Variables);
      Emit_String_Array
        (File, Inner, "analyzedFiles", Analyzed_Files, Paths => True);
      --  The edition each analyzed source was taken to be written in, and
      --  where that was found (Language_Versions), then the scopes.
      Ada.Text_IO.Put_Line
        (File, Inner & """adaVersion"": {""default"": """ &
         Language_Versions.Image (Language_Versions.Default_Version) &
         """, ""origin"": """ &
         Language_Versions.Origin_Image (Language_Versions.Default_Origin) &
         """},");
      Ada.Text_IO.Put (File, Inner & """sourceEditions"": [");
      declare
         First : Boolean := True;
      begin
         for Item of Analyzed_Files loop
            Ada.Text_IO.Put
              (File,
               (if First then "" else ",") & ASCII.LF & Inner &
               "  {""file"": """ & JSON_Escape (Normalized_Path (Item)) &
               """, ""edition"": """ &
               Language_Versions.Image (Language_Versions.Version_Of (Item)) &
               """, ""origin"": """ &
               Language_Versions.Origin_Image
                 (Language_Versions.Origin_Of (Item)) & """}");
            First := False;
         end loop;
         Ada.Text_IO.Put_Line
           (File, (if First then "" else ASCII.LF & Inner) & "],");
      end;
      Ada.Text_IO.Put_Line
        (File, Inner & """changedSince"": """ &
         JSON_Escape (Change_Scope.Changed_Since) &
         """, ""changedBase"": """ &
         JSON_Escape (Change_Scope.Base_Commit) & """,");
      Ada.Text_IO.Put_Line
        (File, Inner & """scope"": """ &
         JSON_Escape (Change_Scope.Scope_Image (False)) &
         """, ""styleScope"": """ &
         JSON_Escape (Change_Scope.Scope_Image (True)) &
         """, ""outOfScopeFindings"": " &
         Text_Utils.To_Decimal (Change_Scope.Out_Of_Scope_Findings) & ",");
      Ada.Text_IO.Put_Line
        (File, Inner & """skippedChecks"": " &
         Text_Utils.To_Decimal (Skipped_Nodes));
      Ada.Text_IO.Put_Line
        (File, Indent & "}" & (if Followed_By_More then "," else ""));
   end Emit_Analysis_Configuration;

   --  The member that says what GNATprove said of the check the
   --  obligation at Index stands for; nothing where no log says anything
   --  of it. The status of the obligation is AdaLang's and stays as it is.
   function Gnatprove_Field (Index : Positive) return String
   is (if Gnatprove_Import.Has_Verdict (Index)
       then ", ""gnatprove"": """ &
            Gnatprove_Import.Verdict_Name
              (Gnatprove_Import.Verdict_Of (Index)) & """"
       else "");

   --  The counts of the verdicts read from GNATprove logs, as one member
   --  followed by a comma.
   procedure Emit_Gnatprove_Summary
     (File : Ada.Text_IO.File_Type; Indent : String)
   is
      Sum : constant Gnatprove_Import.Summary := Gnatprove_Import.Totals;
   begin
      Ada.Text_IO.Put (File, Indent & """gnatproveImport"": {""logs"": [");
      for Index in 1 .. Gnatprove_Import.Log_Count loop
         Ada.Text_IO.Put
           (File,
            (if Index > 1 then ", " else "") & """" &
            JSON_Escape (Normalized_Path (Gnatprove_Import.Log_Name (Index))) &
            """");
      end loop;
      Ada.Text_IO.Put_Line
        (File,
         "], ""checks"": " & Text_Utils.To_Decimal (Sum.Checks) &
         ", ""proved"": " & Text_Utils.To_Decimal (Sum.Proved) &
         ", ""justified"": " & Text_Utils.To_Decimal (Sum.Justified) &
         ", ""notProved"": " & Text_Utils.To_Decimal (Sum.Not_Proved) &
         ", ""provedByBoth"": " &
         Text_Utils.To_Decimal (Sum.Proved_By_Both) &
         ", ""provedByGnatproveOnObligation"": " &
         Text_Utils.To_Decimal (Sum.On_Obligation) &
         ", ""provedByGnatproveWithoutObligation"": " &
         Text_Utils.To_Decimal (Sum.Without_Obligation) &
         ", ""definiteErrorWhereGnatproveProved"": " &
         Text_Utils.To_Decimal (Sum.Error_Where_Proved) &
         ", ""provedSafeWhereGnatproveNotProved"": " &
         Text_Utils.To_Decimal (Sum.Proved_Where_Not_Proved) &
         ", ""obligationsWithVerdict"": " &
         Text_Utils.To_Decimal (Sum.Obligations_With_Verdict) & "},");
   end Emit_Gnatprove_Summary;

   --  The summary and every check of the logs, with the obligation that
   --  stands for it or why none does.
   procedure Emit_Gnatprove_Import (File : Ada.Text_IO.File_Type) is
      package Proof renames Adalang_Analyzer.Proof_Obligations;
   begin
      Emit_Gnatprove_Summary (File, "  ");
      Ada.Text_IO.Put_Line (File, "  ""gnatproveChecks"": [");
      for Index in 1 .. Gnatprove_Import.Check_Count loop
         declare
            Item : constant Gnatprove_Import.Check :=
              Gnatprove_Import.Element (Index);
         begin
            Ada.Text_IO.Put
              (File,
               (if Index > 1 then "," & Ada.Characters.Latin_1.LF else "") &
               "    {""file"": """ & JSON_Escape (To_String (Item.Filename)) &
               """, ""line"": " & Text_Utils.To_Decimal (Item.Line) &
               ", ""column"": " & Text_Utils.To_Decimal (Item.Column) &
               ", ""check"": """ & JSON_Escape (To_String (Item.Label)) &
               """, ""kind"": " &
               (if Item.Has_Kind
                then """" & Proof.Kind_Name (Item.Kind) & """"
                else "null") &
               ", ""verdict"": """ &
               Gnatprove_Import.Verdict_Name (Item.Result) &
               """, ""instances"": " &
               Text_Utils.To_Decimal (Item.Instances) &
               ", ""adalang"": """ & Gnatprove_Import.Outcome_Name (Item) &
               """, ""obligation"": " &
               (if Item.Obligation = 0 then "null"
                else """" &
                  JSON_Escape
                    (To_String (Proof.Element (Item.Obligation).Stable_Id)) &
                  """") &
               (if Item.Grouped = 0 then ""
                else ", ""obligationsAboutTheObject"": " &
                  Text_Utils.To_Decimal (Item.Grouped)) &
               "}");
         end;
      end loop;
      Ada.Text_IO.New_Line (File);
      Ada.Text_IO.Put_Line (File, "  ]");
   end Emit_Gnatprove_Import;

   procedure Emit_JSON (File : Ada.Text_IO.File_Type) is
      First : Boolean := True;
   begin
      Ada.Text_IO.Put_Line (File, "{");
      Ada.Text_IO.Put_Line
        (File, "  ""version"": ""1.0"",");
      Ada.Text_IO.Put_Line
        (File, "  ""assuranceProfile"": """ &
         JSON_Escape (Config.Assurance_Profile_Name) & """,");
      Ada.Text_IO.Put_Line
        (File, "  ""structuralCoverageObjective"": """ &
         JSON_Escape (Config.Structural_Coverage_Objective) & """,");
      Ada.Text_IO.Put_Line
        (File, "  ""certificationClaim"": " &
         """verification support only; not a compliance determination"",");
      Emit_Analysis_Configuration (File, "  ");
      Ada.Text_IO.Put_Line
        (File, "  ""filesScanned"": " &
         Text_Utils.To_Decimal (Source_File_Count) & ",");
      Ada.Text_IO.Put_Line
        (File, "  ""newViolations"": " &
         Text_Utils.To_Decimal (Violations) & ",");
      Ada.Text_IO.Put_Line
        (File, "  ""baselineMatches"": " &
         Text_Utils.To_Decimal (Baseline_Matches) & ",");
      Ada.Text_IO.Put_Line
        (File, "  ""proofSummary"": {""scope"": " &
         """" &
         JSON_Escape
           (Adalang_Analyzer.Proof_Obligations.Scope_Description) &
         """, ""total"": " &
         Text_Utils.To_Decimal
           (Adalang_Analyzer.Proof_Obligations.Count) &
         ", ""provedSafe"": " &
         Text_Utils.To_Decimal
           (Adalang_Analyzer.Proof_Obligations.Count
              (Adalang_Analyzer.Proof_Obligations.Proved_Safe)) &
         ", ""definiteError"": " &
         Text_Utils.To_Decimal
           (Adalang_Analyzer.Proof_Obligations.Count
              (Adalang_Analyzer.Proof_Obligations.Definite_Error)) &
         ", ""unproved"": " &
         Text_Utils.To_Decimal
           (Adalang_Analyzer.Proof_Obligations.Count
              (Adalang_Analyzer.Proof_Obligations.Unproved)) &
         ", ""unreachable"": " &
         Text_Utils.To_Decimal
           (Adalang_Analyzer.Proof_Obligations.Count
              (Adalang_Analyzer.Proof_Obligations.Unreachable)) &
         ", ""unsupported"": " &
         Text_Utils.To_Decimal
           (Adalang_Analyzer.Proof_Obligations.Count
              (Adalang_Analyzer.Proof_Obligations.Unsupported)) & "},");
      if Config.Verification_Mode then
         --  How many solver runs a time limit stopped: none means that,
         --  with --solver-steps, the steps alone decided every answer.
         Ada.Text_IO.Put_Line
           (File, "  ""solverStatistics"": {""runs"": " &
            Text_Utils.To_Decimal (VC_Prover.Solver_Runs) &
            ", ""stoppedByTime"": " &
            Text_Utils.To_Decimal (VC_Prover.Solver_Time_Stops) & "},");
      end if;
      Ada.Text_IO.Put_Line (File, "  ""findings"": [");
      for Item of Findings loop
         if not First then
            Ada.Text_IO.Put_Line (File, ",");
         end if;
         First := False;
         declare
            Info : Rules.Rule_Info renames Rules.Rule_Infos (Item.Rule);
         begin
            Ada.Text_IO.Put
              (File,
               "    {""ruleId"": """ &
               JSON_Escape (To_String (Info.Name)) &
               """, ""message"": """ &
               JSON_Escape (To_String (Item.Message)) &
               """, ""explanation"": """ &
               JSON_Escape (To_String (Item.Explanation)) &
               """, ""evidence"": """ &
               JSON_Escape (To_String (Item.Evidence)) &
               """, ""file"": """ &
               JSON_Escape (Normalized_Path (To_String (Item.Filename))) &
               """, ""line"": " &
               Text_Utils.To_Decimal (Item.Line_Number) &
               ", ""column"": " & Text_Utils.To_Decimal (Item.Column) &
               ", ""severity"": """ &
               JSON_Escape (Rules.Severity_Name (Info.Severity)) &
               """, ""quality"": """ &
               JSON_Escape (Rules.Quality_Name (Info.Quality)) &
               """, ""fingerprint"": """ &
               To_String (Item.Fingerprint) &
               """, ""baseline"": " &
               (if Item.Matches_Base then "true" else "false") &
               ", ""profile"": """ &
               Rules.Profile_Name (Rules.Profile_Of (Item.Rule)) & """}");
         end;
      end loop;
      Ada.Text_IO.New_Line (File);
      Ada.Text_IO.Put_Line (File, "  ],");
      Ada.Text_IO.Put_Line (File, "  ""proofObligations"": [");
      First := True;
      for Index in 1 .. Adalang_Analyzer.Proof_Obligations.Count loop
         if not First then
            Ada.Text_IO.Put_Line (File, ",");
         end if;
         First := False;
         declare
            package Proof renames Adalang_Analyzer.Proof_Obligations;
            Item : constant Proof.Obligation := Proof.Element (Index);
         begin
            Ada.Text_IO.Put
              (File,
               "    {""id"": """ &
               JSON_Escape (To_String (Item.Stable_Id)) &
               """, ""kind"": """ & Proof.Kind_Name (Item.Kind) &
               """, ""status"": """ & Proof.Status_Name (Item.Status) &
               """, ""method"": """ & Proof.Method_Name (Item.Method) &
               """, ""file"": """ &
               JSON_Escape
                 (Normalized_Path (To_String (Item.Location.Filename))) &
               """, ""line"": " &
               Text_Utils.To_Decimal (Item.Location.Line) &
               ", ""column"": " &
               Text_Utils.To_Decimal (Item.Location.Column) &
               ", ""operation"": """ &
               JSON_Escape (To_String (Item.Operation)) &
               """, ""assumptions"": """ &
               JSON_Escape (To_String (Item.Assumptions)) &
               """, ""abstractState"": """ &
               JSON_Escape (To_String (Item.Abstract_State)) &
               """, ""explanation"": """ &
               JSON_Escape (To_String (Item.Explanation)) &
               """, ""imprecisionSource"": """ &
               JSON_Escape (To_String (Item.Imprecision_Source)) &
               """, ""reasonCode"": """ &
               JSON_Escape (To_String (Item.Reason_Code)) &
               """, ""blockingExpression"": """ &
               JSON_Escape (To_String (Item.Blocking_Expression)) &
               """, ""inlinePath"": """ &
               JSON_Escape (To_String (Item.Inline_Path)) &
               """, ""configurationId"": """ &
               JSON_Escape (To_String (Item.Configuration_Id)) & """" &
               --  The declaration an obligation is about, when it has one.
               (if Item.Subject.Line = 0 then ""
                else ", ""subject"": {""file"": """ &
                  JSON_Escape
                    (Normalized_Path (To_String (Item.Subject.Filename))) &
                  """, ""line"": " &
                  Text_Utils.To_Decimal (Item.Subject.Line) &
                  ", ""column"": " &
                  Text_Utils.To_Decimal (Item.Subject.Column) & "}") &
               --  What GNATprove said of the same check, when a log of it
               --  was given and has one.
               Gnatprove_Field (Index) &
               "}");
         end;
      end loop;
      Ada.Text_IO.New_Line (File);
      if Gnatprove_Import.Active then
         Ada.Text_IO.Put_Line (File, "  ],");
         Emit_Gnatprove_Import (File);
      else
         Ada.Text_IO.Put_Line (File, "  ]");
      end if;
      Ada.Text_IO.Put_Line (File, "}");
   end Emit_JSON;

   procedure Emit_SARIF (File : Ada.Text_IO.File_Type) is
      First : Boolean := True;
   begin
      Ada.Text_IO.Put_Line
        (File, "{""version"": ""2.1.0"", ""$schema"": " &
         """https://json.schemastore.org/sarif-2.1.0.json"", ""runs"": [{");
      Ada.Text_IO.Put_Line
        (File, "  ""tool"": {""driver"": {""name"": ""AdaLang Analyzer"", " &
         """version"": """ & Config.Analyzer_Version & """, " &
         """informationUri"": " &
         """https://spazioit.com/"", ""rules"": [");
      for Rule in Rules.Rule_Kind loop
         if not First then
            Ada.Text_IO.Put_Line (File, ",");
         end if;
         First := False;
         Ada.Text_IO.Put
           (File,
            "    {""id"": """ &
            JSON_Escape (To_String (Rules.Rule_Infos (Rule).Name)) &
            """, ""shortDescription"": {""text"": """ &
            JSON_Escape (To_String (Rules.Rule_Infos (Rule).Description)) &
            """}, ""help"": {""text"": """ &
            JSON_Escape (To_String (Rules.Rule_Infos (Rule).Guidance)) &
            """}}");
      end loop;
      Ada.Text_IO.New_Line (File);
      Ada.Text_IO.Put_Line (File, "  ]}},");
      Ada.Text_IO.Put_Line (File, "  ""properties"": {");
      Ada.Text_IO.Put_Line
        (File, "    ""assuranceProfile"": """ &
         JSON_Escape (Config.Assurance_Profile_Name) & """,");
      Ada.Text_IO.Put_Line
        (File, "    ""structuralCoverageObjective"": """ &
         JSON_Escape (Config.Structural_Coverage_Objective) & """,");
      Ada.Text_IO.Put_Line
        (File, "    ""certificationClaim"": " &
         """verification support only; not a compliance determination"",");
      Ada.Text_IO.Put_Line (File, "    ""proofObligations"": [");
      First := True;
      for Index in 1 .. Adalang_Analyzer.Proof_Obligations.Count loop
         if not First then
            Ada.Text_IO.Put_Line (File, ",");
         end if;
         First := False;
         declare
            package Proof renames Adalang_Analyzer.Proof_Obligations;
            Item : constant Proof.Obligation := Proof.Element (Index);
         begin
            Ada.Text_IO.Put
              (File,
               "      {""id"": """ &
               JSON_Escape (To_String (Item.Stable_Id)) &
               """, ""kind"": """ & Proof.Kind_Name (Item.Kind) &
               """, ""status"": """ & Proof.Status_Name (Item.Status) &
               """, ""reasonCode"": """ &
               JSON_Escape (To_String (Item.Reason_Code)) &
               """, ""blockingExpression"": """ &
               JSON_Escape (To_String (Item.Blocking_Expression)) &
               """, ""inlinePath"": """ &
               JSON_Escape (To_String (Item.Inline_Path)) & """" &
               Gnatprove_Field (Index) & "}");
         end;
      end loop;
      Ada.Text_IO.New_Line (File);
      Ada.Text_IO.Put_Line (File, "    ],");
      if Gnatprove_Import.Active then
         Emit_Gnatprove_Summary (File, "    ");
      end if;
      Emit_Analysis_Configuration
        (File, "    ", Followed_By_More => False);
      Ada.Text_IO.Put_Line (File, "  },");
      Ada.Text_IO.Put_Line (File, "  ""results"": [");
      First := True;
      for Item of Findings loop
         if not First then
            Ada.Text_IO.Put_Line (File, ",");
         end if;
         First := False;
         declare
            Info : Rules.Rule_Info renames Rules.Rule_Infos (Item.Rule);
         begin
            Ada.Text_IO.Put
              (File,
               "    {""ruleId"": """ &
               JSON_Escape (To_String (Info.Name)) &
               """, ""level"": """ & SARIF_Level (Info.Severity) &
               """, ""message"": {""text"": """ &
               JSON_Escape (To_String (Item.Message)) &
               """}, ""baselineState"": """ &
               (if Item.Matches_Base then "unchanged" else "new") &
               """, ""properties"": {""severity"": """ &
               JSON_Escape (Rules.Severity_Name (Info.Severity)) &
               """, ""quality"": """ &
               JSON_Escape (Rules.Quality_Name (Info.Quality)) &
               """, ""explanation"": """ &
               JSON_Escape (To_String (Item.Explanation)) &
               """, ""evidence"": """ &
               JSON_Escape (To_String (Item.Evidence)) &
               """, ""profile"": """ &
               Rules.Profile_Name (Rules.Profile_Of (Item.Rule)) &
               """}, ""partialFingerprints"": {""adalang/v1"": """ &
               To_String (Item.Fingerprint) &
               """}, ""locations"": [{""physicalLocation"": {" &
               """artifactLocation"": {""uri"": """ &
               JSON_Escape
                 (Artifact_URI (Normalized_Path (To_String (Item.Filename))))
               &
               """}, ""region"": {""startLine"": " &
               Text_Utils.To_Decimal (Item.Line_Number) &
               ", ""startColumn"": " &
               Text_Utils.To_Decimal (Item.Column) &
               "}}}]}");
         end;
      end loop;
      Ada.Text_IO.New_Line (File);
      Ada.Text_IO.Put_Line (File, "  ]");
      Ada.Text_IO.Put_Line (File, "}]}");
   end Emit_SARIF;

   procedure Finalize_Output is
      File : Ada.Text_IO.File_Type;
      Name : constant String := To_String (Output_Filename);
   begin
      if Current_Format = Text_Output then
         return;
      end if;

      if Name = "" then
         if Current_Format = JSON_Output then
            Emit_JSON (Ada.Text_IO.Standard_Output);
         else
            Emit_SARIF (Ada.Text_IO.Standard_Output);
         end if;
      else
         Ada.Text_IO.Create (File, Ada.Text_IO.Out_File, Name);
         if Current_Format = JSON_Output then
            Emit_JSON (File);
         else
            Emit_SARIF (File);
         end if;
         Ada.Text_IO.Close (File);
      end if;
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
         raise;
   end Finalize_Output;

   function Source_Line
     (Filename : String; Line_Number : Natural) return String
   is
      File         : Ada.Text_IO.File_Type;
      Current_Line : Natural := 0;
   begin
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Filename);

      while not Ada.Text_IO.End_Of_File (File) loop
         declare
            Line : constant String :=
              Text_Utils.Without_CR (Ada.Text_IO.Get_Line (File));
         begin
            Current_Line := Current_Line + 1;

            if Current_Line = Line_Number then
               Ada.Text_IO.Close (File);
               return Line;
            end if;
         end;
      end loop;

      Ada.Text_IO.Close (File);
      return "";

   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;

         return "";
   end Source_Line;

   function Is_Suppressed
     (Source_Text : String; Rule_Name : String) return Boolean
   is
      Marker : constant String :=
        "adalang-analyzer: ignore " & Rule_Name;
   begin
      return Ada.Strings.Fixed.Index (Source_Text, Marker) /= 0;
   end Is_Suppressed;

   --  Text following "rationale:" on a suppression line, trimmed; "" when
   --  the suppression carries no rationale (Suppression_Without_Rationale
   --  reports that gap separately -- this just records what is present).
   function Extract_Rationale (Source_Text : String) return String is
      Marker : constant String := "rationale:";
      Pos    : constant Natural :=
        Ada.Strings.Fixed.Index (Source_Text, Marker);
   begin
      if Pos = 0 then
         return "";
      end if;

      return Ada.Strings.Fixed.Trim
        (Source_Text (Pos + Marker'Length .. Source_Text'Last),
         Ada.Strings.Both);
   end Extract_Rationale;

   function Is_Generated_Config_File (Filename : String) return Boolean is
      Suffix : constant String := "_config.ads";
   begin
      return Filename'Length >= Suffix'Length
        and then Filename
          (Filename'Last - Suffix'Length + 1 .. Filename'Last) = Suffix;
   end Is_Generated_Config_File;

   function Highlight_Width
     (Node : Libadalang.Analysis.Ada_Node'Class) return Natural
   is
      Start_Line   : constant Natural := Natural (Node.Sloc_Range.Start_Line);
      End_Line     : constant Natural := Natural (Node.Sloc_Range.End_Line);
      Start_Column : constant Natural := Natural (Node.Sloc_Range.Start_Column);
      End_Column   : constant Natural := Natural (Node.Sloc_Range.End_Column);
      Width        : Natural := 1;
   begin
      if Start_Line = End_Line and then End_Column > Start_Column then
         Width := End_Column - Start_Column;
      end if;

      if Width > Maximum_Highlight_Width then
         return Maximum_Highlight_Width;
      else
         return Width;
      end if;
   end Highlight_Width;

   --  True when Findings already holds this exact (location, rule, message)
   --  triple. A bounded-verification check reachable from Verify_Subprogram's
   --  live Process_Node processing can call Report_Rule_Violation once per
   --  CFG re-visit of the same node as its fixed point converges, rather
   --  than once for the node's final, settled state (the ordinary-findings
   --  counterpart to the proof-obligation staleness fixed for
   --  initialization-check in FP-031); without this check, one genuine
   --  violation is counted once per re-visit instead of once.
   function Already_Reported
     (Filename    : String;
      Line_Number : Natural;
      Column      : Natural;
      Rule        : Rules.Rule_Kind;
      Message     : String) return Boolean
   is
   begin
      for Item of Findings loop
         if Item.Line_Number = Line_Number
           and then Item.Column = Column
           and then Item.Rule = Rule
           and then To_String (Item.Filename) = Filename
           and then To_String (Item.Message) = Message
         then
            return True;
         end if;
      end loop;
      return False;
   end Already_Reported;

   Is_Muted : Boolean := False;

   procedure Set_Muted (Muted : Boolean) is
   begin
      Is_Muted := Muted;
   end Set_Muted;

   --  The finding Item, with the text of its line as Source_Line read it
   --  when the finding was made, and no fingerprint yet: what
   --  Report_Violation_At and Report_Recorded_Finding report.
   procedure Report_Finding (Item : Finding) is
      Filename     : constant String := To_String (Item.Filename);
      Line_Number  : constant Natural := Item.Line_Number;
      Column       : constant Natural := Item.Column;
      Caret_Width  : constant Natural := Item.Caret_Width;
      Rule         : constant Rules.Rule_Kind := Item.Rule;
      Message      : constant String :=
        Config.Without_Memo_Marks (To_String (Item.Message));
      Explanation  : constant String :=
        Config.Without_Memo_Marks (To_String (Item.Explanation));
      Evidence     : constant String :=
        Config.Without_Memo_Marks (To_String (Item.Evidence));
      Source_Text  : constant String := To_String (Item.Source_Text);
      Rule_Name    : constant String :=
        Ada.Strings.Unbounded.To_String (Rules.Rule_Infos (Rule).Name);
   begin
      if Is_Muted then
         return;
      end if;
      --  A worker of --jobs: the run reports it, in its place among the
      --  findings of the sources before (Adalang_Analyzer.Jobs).
      if Job_Records.Recording then
         declare
            use Job_Records;
         begin
            Add
              (Job_Records.Finding,
               Texts   =>
                 (+Filename, +Message, +Explanation, +Evidence, +Source_Text,
                  others => <>),
               Numbers =>
                 (Long_Long_Integer (Line_Number), Long_Long_Integer (Column),
                  Long_Long_Integer (Caret_Width), Rules.Rule_Kind'Pos (Rule),
                  others => 0));
         end;
         return;
      end if;
      --  Advice the edition of the source cannot follow is not given: no
      --  for-of loop for a source of Ada 95, no overriding indicator for
      --  one of Ada 83.
      if not Language_Versions.Permits (Rule, Filename) then
         return;
      end if;
      if Already_Reported (Filename, Line_Number, Column, Rule, Message) then
         return;
      end if;
      --  A finding --scope or --style-scope leaves out is counted, and is
      --  neither reported nor written to a baseline.
      if not Change_Scope.In_Scope (Rule, Filename, Line_Number) then
         Change_Scope.Out_Of_Scope_Findings :=
           Change_Scope.Out_Of_Scope_Findings + 1;
         return;
      end if;

      declare
         Fingerprint  : constant String :=
           Stable_Fingerprint (Filename, Rule_Name, Message, Source_Text);
         Matches_Base : constant Boolean :=
           Consume_Baseline_Occurrence (Fingerprint);
      begin
         if Is_Suppressed (Source_Text, Rule_Name) then
            Suppressed_Finding_Vectors.Append
              (Suppressed_Findings,
               (Filename    => To_Unbounded_String (Filename),
                Line_Number => Line_Number,
                Rule        => Rule,
                Rationale   =>
                  To_Unbounded_String (Extract_Rationale (Source_Text))));
            return;
         end if;

         Finding_Vectors.Append
           (Findings,
            (Filename     => To_Unbounded_String (Filename),
             Line_Number  => Line_Number,
             Column       => Column,
             Caret_Width  => Caret_Width,
             Rule         => Rule,
             Message      => To_Unbounded_String (Message),
             Explanation  => To_Unbounded_String (Explanation),
             Evidence     => To_Unbounded_String (Evidence),
             Source_Text  => To_Unbounded_String (Source_Text),
             Fingerprint  => To_Unbounded_String (Fingerprint),
             Matches_Base => Matches_Base));

         if Matches_Base then
            Baseline_Matches := Baseline_Matches + 1;
         else
            Violations := Violations + 1;
            Rule_Violations (Rule) := Rule_Violations (Rule) + 1;
         end if;

         if not Matches_Base
           and then Current_Format = Text_Output
           and then not Config.Quiet_Mode
         then
            Ada.Text_IO.Put_Line (Filename & ":" &
                      Text_Utils.To_Decimal (Line_Number) & ":" &
                      Text_Utils.To_Decimal (Column) &
                      ": warning: " & Message & " [" &
                      Rule_Name & "]");
            Ada.Text_IO.Put_Line ("  rule: " &
                      Ada.Strings.Unbounded.To_String
                        (Rules.Rule_Infos (Rule).Description));
            Ada.Text_IO.Put_Line ("  advice: " &
                      Ada.Strings.Unbounded.To_String
                        (Rules.Rule_Infos (Rule).Guidance));
            if Explanation /= "" then
               Ada.Text_IO.Put_Line ("  why: " & Explanation);
            end if;
            if Evidence /= "" then
               Ada.Text_IO.Put_Line ("  evidence: " & Evidence);
            end if;
            Ada.Text_IO.Put_Line ("  quality: " &
                      Rules.Quality_Name (Rules.Rule_Infos (Rule).Quality) &
                      " (" &
                      Rules.Severity_Name (Rules.Rule_Infos (Rule).Severity) &
                      ")");

            if Source_Text /= "" then
               Ada.Text_IO.Put_Line ("  source:");
               Ada.Text_IO.Put_Line ("    " & Source_Text);

               if Column > 0 then
                  Ada.Text_IO.Put_Line
                    ("    " & Text_Utils.Repeat_Char (' ', Column - 1) &
                     Text_Utils.Repeat_Char ('^', Caret_Width));
               end if;
            end if;
         end if;
      end;
   end Report_Finding;

   procedure Report_Violation_At
     (Filename    : String;
      Line_Number : Natural;
      Column      : Natural;
      Caret_Width : Natural;
      Rule        : Rules.Rule_Kind;
      Message     : String;
      Explanation : String := "";
      Evidence    : String := "")
   is
   begin
      Report_Finding
        ((Filename     => To_Unbounded_String (Filename),
          Line_Number  => Line_Number,
          Column       => Column,
          Caret_Width  => Caret_Width,
          Rule         => Rule,
          Message      => To_Unbounded_String (Message),
          Explanation  => To_Unbounded_String (Explanation),
          Evidence     => To_Unbounded_String (Evidence),
          Source_Text  =>
            To_Unbounded_String (Source_Line (Filename, Line_Number)),
          Fingerprint  => Null_Unbounded_String,
          Matches_Base => False));
   end Report_Violation_At;

   procedure Report_Recorded_Finding (Item : Job_Records.Job_Entry) is
   begin
      Report_Finding
        ((Filename     => Item.Texts (1),
          Line_Number  => Natural (Item.Numbers (1)),
          Column       => Natural (Item.Numbers (2)),
          Caret_Width  => Natural (Item.Numbers (3)),
          Rule         => Rules.Rule_Kind'Val (Item.Numbers (4)),
          Message      => Item.Texts (2),
          Explanation  => Item.Texts (3),
          Evidence     => Item.Texts (4),
          Source_Text  => Item.Texts (5),
          Fingerprint  => Null_Unbounded_String,
          Matches_Base => False));
   end Report_Recorded_Finding;

   procedure Report_Rule_Violation
     (Unit    : Libadalang.Analysis.Analysis_Unit;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Rule    : Rules.Rule_Kind;
      Message : String;
      Explanation : String := "";
      Evidence    : String := "") is
   begin
      --  The file is the one Node is written in, which is not always the
      --  unit being analyzed: a contract is in the specification and is
      --  evaluated while the body is.
      Report_Violation_At
        (Filename    =>
           (if Libadalang.Analysis.Is_Null (Node) then Unit.Get_Filename
            else Node.Unit.Get_Filename),
         Line_Number => Natural (Node.Sloc_Range.Start_Line),
         Column      => Natural (Node.Sloc_Range.Start_Column),
         Caret_Width => Highlight_Width (Node),
         Rule        => Rule,
         Message     => Message,
         Explanation => Explanation,
         Evidence    => Evidence);
   end Report_Rule_Violation;

   procedure Report_Line_Violation
     (Filename    : String;
      Line_Number : Natural;
      Column      : Natural;
      Caret_Width : Natural;
      Rule        : Rules.Rule_Kind;
      Message     : String;
      Explanation : String := "";
      Evidence    : String := "") is
   begin
      Report_Violation_At
        (Filename    => Filename,
         Line_Number => Line_Number,
         Column      => Column,
         Caret_Width => Caret_Width,
         Rule        => Rule,
         Message     => Message,
         Explanation => Explanation,
         Evidence    => Evidence);
   end Report_Line_Violation;

   procedure Report_Scanned_Line (Item : Scanned_Line_Finding) is
   begin
      Report_Finding
        ((Filename     => Item.Filename,
          Line_Number  => Item.Line_Number,
          Column       => Item.Column,
          Caret_Width  => Item.Caret_Width,
          Rule         => Item.Rule,
          Message      => Item.Message,
          Explanation  => Null_Unbounded_String,
          Evidence     => Null_Unbounded_String,
          Source_Text  => Item.Line,
          Fingerprint  => Null_Unbounded_String,
          Matches_Base => False));
   end Report_Scanned_Line;

end Adalang_Analyzer.Report;
