--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Characters.Handling;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Indefinite_Hashed_Sets;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Text_IO;

with Adalang_Analyzer.Job_Records;

package body Adalang_Analyzer.Config is

   package Diagnostic_Sets is new Ada.Containers.Indefinite_Hashed_Sets
     (Element_Type        => String,
      Hash                => Ada.Strings.Hash,
      Equivalent_Elements => "=");

   Reported_Diagnostics : Diagnostic_Sets.Set;

   package Parameter_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => String,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   Rule_Parameters : Parameter_Maps.Map;

   function Parameter_Key
     (Rule : Rules.Rule_Kind; Name : String) return String
   is (Rules.Rule_Kind'Image (Rule) & "."
       & Ada.Characters.Handling.To_Lower (Name));

   procedure Set_Rule_Parameter
     (Rule : Rules.Rule_Kind; Name : String; Value : String) is  --  adalang-analyzer: ignore Swappable_Parameters
   begin
      Rule_Parameters.Include (Parameter_Key (Rule, Name), Value);
   end Set_Rule_Parameter;

   function Rule_Parameter
     (Rule    : Rules.Rule_Kind;
      Name    : String;
      Default : String)  --  adalang-analyzer: ignore Swappable_Parameters
      return String
   is
      Position : constant Parameter_Maps.Cursor :=
        Rule_Parameters.Find (Parameter_Key (Rule, Name));
   begin
      return (if Parameter_Maps.Has_Element (Position)
              then Parameter_Maps.Element (Position)
              else Default);
   end Rule_Parameter;

   function Rule_Parameter
     (Rule : Rules.Rule_Kind; Name : String; Default : Natural) return Natural
   is
      Text : constant String := Rule_Parameter (Rule, Name, "");
   begin
      return (if Text = "" then Default else Natural'Value (Text));
   exception
      when Constraint_Error =>
         return Default;
   end Rule_Parameter;

   function Canonical_Diagnostic (Message : String) return String is
      Memoized_Suffix : constant String := " (memoized)";
   begin
      if Message'Length >= Memoized_Suffix'Length
        and then Message
          (Message'Last - Memoized_Suffix'Length + 1 .. Message'Last) =
            Memoized_Suffix
      then
         return
           (if Message'Length = Memoized_Suffix'Length
            then ""
            else Canonical_Diagnostic
              (Message
                 (Message'First ..
                    Message'Last - Memoized_Suffix'Length)));
      end if;
      return Message;
   end Canonical_Diagnostic;

   function Without_Memo_Marks (Text : String) return String is
      Mark     : constant String := " (memoized)";
      Position : constant Natural := Ada.Strings.Fixed.Index (Text, Mark);
   begin
      if Position = 0 then
         return Text;
      end if;
      return Text (Text'First .. Position - 1) &
        Without_Memo_Marks (Text (Position + Mark'Length .. Text'Last));
   end Without_Memo_Marks;

   function Assurance_Profile_Name return String is
   begin
      case Active_Assurance_Profile is
         when No_Assurance_Profile => return "none";
         when DO_178C_Level_A      => return "DO-178C Level A support";
         when DO_178C_Level_B      => return "DO-178C Level B support";
         when DO_178C_Level_C      => return "DO-178C Level C support";
         when DO_178C_Level_D      => return "DO-178C Level D support";
      end case;
   end Assurance_Profile_Name;

   function Preset_Name return String is
   begin
      case Active_Preset is
         when No_Preset           => return "none";
         when Recommended_Preset  => return "recommended";
         when SPARK_Preset        => return "spark";
         when Verification_Preset => return "verify";
         when Automotive_Preset   => return "automotive";
         when DO_178C_Preset      => return "do178c";
         when Profile_Preset      =>
            return
              (if Selected_Profiles (Rules.Bug_Risk_Profile)
                 and then Selected_Profiles (Rules.Style_Profile)
               then "bug-risk,style"
               elsif Selected_Profiles (Rules.Bug_Risk_Profile)
               then "bug-risk"
               else "style");
      end case;
   end Preset_Name;

   function Structural_Coverage_Objective return String is
   begin
      case Active_Assurance_Profile is
         when DO_178C_Level_A =>
            return "MC/DC";
         when DO_178C_Level_B =>
            return "decision";
         when DO_178C_Level_C =>
            return "statement";
         when No_Assurance_Profile | DO_178C_Level_D =>
            return "none";
      end case;
   end Structural_Coverage_Objective;

   procedure Log_Verbose (Message : String) is
   begin
      if Verbose_Mode and then not Quiet_Mode then
         if Job_Records.Recording then
            Job_Records.Add
              (Job_Records.Verbose_Line,
               Texts => (Job_Records."+" (Without_Memo_Marks (Message)),
                         others => <>));
         else
            Ada.Text_IO.Put_Line
              ("adalang-analyzer [INFO]: " & Without_Memo_Marks (Message));
         end if;
      end if;
   end Log_Verbose;

   procedure Log_Verbose_Once (Message : String) is
      Canonical : constant String := Canonical_Diagnostic (Message);
   begin
      if Job_Records.Recording then
         Job_Records.Add
           (Job_Records.Verbose_Once,
            Texts => (Job_Records."+" (Canonical), others => <>));
      else
         Replay_Once (Canonical, Warning => False);
      end if;
   end Log_Verbose_Once;

   procedure Replay_Once (Canonical : String; Warning : Boolean) is
   begin
      if not Reported_Diagnostics.Contains (Canonical) then
         Reported_Diagnostics.Include (Canonical);
         if Warning then
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Canonical);
         else
            Log_Verbose (Canonical);
         end if;
      end if;
   end Replay_Once;

   procedure Report_Recoverable_Failure_Once
     (Rule       : String;
      Operation  : String;
      Source     : String;
      Occurrence : Ada.Exceptions.Exception_Occurrence)
   is
      Detail : constant String :=
        Ada.Exceptions.Exception_Name (Occurrence)
        & (if Ada.Exceptions.Exception_Message (Occurrence)'Length = 0
           then ""
           else ": " & Ada.Exceptions.Exception_Message (Occurrence));
      Message : constant String :=
        "adalang-analyzer: warning: recoverable analysis failure; rule="
        & Rule & "; operation=" & Operation & "; source="
        & (if Source'Length = 0 then "<unknown>" else Source)
        & "; fallback=conservative; exception=" & Detail;
      Canonical : constant String := Canonical_Diagnostic (Message);
   begin
      if Job_Records.Recording then
         Job_Records.Add
           (Job_Records.Warning_Once,
            Texts => (Job_Records."+" (Canonical), others => <>));
      else
         Replay_Once (Canonical, Warning => True);
      end if;
   end Report_Recoverable_Failure_Once;

end Adalang_Analyzer.Config;
