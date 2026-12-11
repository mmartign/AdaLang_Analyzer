--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Characters.Handling;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

package body Adalang_Analyzer.Language_Versions is

   use Adalang_Analyzer.Rules;

   type Known_Version is record
      Version : Ada_Version;
      Origin  : Version_Origin;
   end record;

   package Version_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Known_Version,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   Project_Versions : Version_Maps.Map;
   --  The editions the project's switches give, by full file name.

   Source_Versions  : Version_Maps.Map;
   --  The editions found so far, by file name as asked for.

   Option_Version : Ada_Version := Ada_2022;
   Option_Given   : Boolean := False;

   function Lower (Text : String) return String
     renames Ada.Characters.Handling.To_Lower;

   function Image (Version : Ada_Version) return String is
     (case Version is
         when Ada_83   => "83",
         when Ada_95   => "95",
         when Ada_2005 => "2005",
         when Ada_2012 => "2012",
         when Ada_2022 => "2022");

   function Origin_Image (Origin : Version_Origin) return String is
     (case Origin is
         when From_Default => "default",
         when From_Option  => "option",
         when From_Project => "project",
         when From_Pragma  => "pragma");

   procedure Parse
     (Text    : String;
      Version : out Ada_Version;
      Valid   : out Boolean)
   is
      Low   : constant String :=
        Lower (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));
      First : Positive := Low'First;
   begin
      Version := Ada_2022;
      Valid := True;
      if Low'Length > 3 and then Low (First .. First + 2) = "ada" then
         First := First + 3;
         if First <= Low'Last and then Low (First) in '_' | '-' then
            First := First + 1;
         end if;
      end if;

      declare
         Number : constant String := Low (First .. Low'Last);
      begin
         if Number in "83" | "1983" then
            Version := Ada_83;
         elsif Number in "95" | "1995" then
            Version := Ada_95;
         elsif Number in "05" | "2005" then
            Version := Ada_2005;
         elsif Number in "12" | "2012" then
            Version := Ada_2012;
         elsif Number in "22" | "2022" then
            Version := Ada_2022;
         else
            Valid := False;
         end if;
      end;
   end Parse;

   function Switch_Version (Switch : String; Version : out Ada_Version)
     return Boolean
   is
   begin
      Version := Ada_2022;
      if Switch = "-gnat83" then
         Version := Ada_83;
      elsif Switch = "-gnat95" then
         Version := Ada_95;
      elsif Switch in "-gnat05" | "-gnat2005" then
         Version := Ada_2005;
      elsif Switch in "-gnat12" | "-gnat2012" then
         Version := Ada_2012;
      elsif Switch in "-gnat22" | "-gnat2022" | "-gnatX" | "-gnatX0" then
         Version := Ada_2022;
      else
         return False;
      end if;
      return True;
   end Switch_Version;

   procedure Set_Default (Version : Ada_Version) is
   begin
      Option_Version := Version;
      Option_Given := True;
      Source_Versions.Clear;
   end Set_Default;

   function Default_Version return Ada_Version is (Option_Version);

   function Default_Origin return Version_Origin is
     (if Option_Given then From_Option else From_Default);

   --  Filename as an absolute path, or as given when it cannot be one.
   function Full_Name (Filename : String) return String is
   begin
      return Ada.Directories.Full_Name (Filename);
   exception
      when others =>
         return Filename;
   end Full_Name;

   procedure Set_Project_Version (Filename : String; Version : Ada_Version)
   is
   begin
      Project_Versions.Include
        (Full_Name (Filename), (Version => Version, Origin => From_Project));
      Source_Versions.Clear;
   end Set_Project_Version;

   --  The edition the configuration pragmas at the start of Filename name,
   --  before its first compilation unit: GNAT's pragmas Ada_83, Ada_95,
   --  Ada_05, Ada_2005, Ada_12, Ada_2012, Ada_22 and Ada_2022. The last one
   --  given counts. Context clauses may come between them; comments and
   --  string literals are skipped. False when there is none, or when the
   --  file cannot be read.
   function Pragma_Version
     (Filename : String; Version : out Ada_Version) return Boolean
   is
      type Scan_State is
        (Clause_Start,      --  before a pragma, a context clause or the unit
         After_Private,     --  "private": "private with" or a private unit
         Pragma_Name,       --  after "pragma"
         Clause_Rest,       --  inside a clause, up to its ';'
         Done);

      File    : Ada.Text_IO.File_Type;
      State   : Scan_State := Clause_Start;
      Name    : Ada.Strings.Unbounded.Unbounded_String;
      Found   : Boolean := False;
      In_Text : Boolean := False;

      procedure Word (Text : String) is
         Low : constant String := Lower (Text);
      begin
         case State is
            when Clause_Start =>
               if Low = "pragma" then
                  State := Pragma_Name;
               elsif Low in "with" | "use" | "limited" then
                  State := Clause_Rest;
               elsif Low = "private" then
                  State := After_Private;
               else
                  State := Done;
               end if;
            when After_Private =>
               State := (if Low = "with" then Clause_Rest else Done);
            when Pragma_Name =>
               Name := Ada.Strings.Unbounded.To_Unbounded_String (Low);
               State := Clause_Rest;
            when Clause_Rest | Done =>  --  adalang-analyzer: ignore Null_Case_Alternative
               --  A word of a clause or pragma already read, or after the
               --  configuration pragmas: nothing to note.
               null;
         end case;
      end Word;

      procedure Semicolon is
         Pragma_Id : constant String := Ada.Strings.Unbounded.To_String (Name);
      begin
         if State = Clause_Rest then
            if Pragma_Id in "ada_83" then
               Version := Ada_83;
               Found := True;
            elsif Pragma_Id = "ada_95" then
               Version := Ada_95;
               Found := True;
            elsif Pragma_Id in "ada_05" | "ada_2005" then
               Version := Ada_2005;
               Found := True;
            elsif Pragma_Id in "ada_12" | "ada_2012" then
               Version := Ada_2012;
               Found := True;
            elsif Pragma_Id in "ada_22" | "ada_2022" then
               Version := Ada_2022;
               Found := True;
            end if;
            State := Clause_Start;
         elsif State /= Done then
            State := Done;
         end if;
         Name := Ada.Strings.Unbounded.Null_Unbounded_String;
      end Semicolon;

      function Is_Word_Character (C : Character) return Boolean is
        (Ada.Characters.Handling.Is_Alphanumeric (C) or else C = '_');
   begin
      Version := Ada_2022;
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Filename);
      while State /= Done and then not Ada.Text_IO.End_Of_File (File) loop
         declare
            Line  : constant String := Ada.Text_IO.Get_Line (File);
            Index : Natural := Line'First;
         begin
            while State /= Done and then Index <= Line'Last loop
               declare
                  C : constant Character := Line (Index);
               begin
                  if In_Text then
                     if C = '"' then
                        In_Text := False;
                     end if;
                     Index := Index + 1;
                  elsif C = '"' then
                     In_Text := True;
                     Index := Index + 1;
                  elsif C = '-'
                    and then Index < Line'Last
                    and then Line (Index + 1) = '-'
                  then
                     exit;
                  elsif C = ';' then
                     Semicolon;
                     Index := Index + 1;
                  elsif Is_Word_Character (C) then
                     declare
                        Last : Natural := Index;
                     begin
                        while Last < Line'Last
                          and then Is_Word_Character (Line (Last + 1))
                        loop
                           Last := Last + 1;
                        end loop;
                        Word (Line (Index .. Last));
                        Index := Last + 1;
                     end;
                  else
                     Index := Index + 1;
                  end if;
               end;
            end loop;
         end;
      end loop;
      Ada.Text_IO.Close (File);
      return Found;
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
         return False;
   end Pragma_Version;

   function Known (Filename : String) return Known_Version is
      Position : constant Version_Maps.Cursor :=
        Source_Versions.Find (Filename);
      Result   : Known_Version :=
        (Version => Option_Version, Origin => Default_Origin);
      Found    : Ada_Version;
   begin
      if Version_Maps.Has_Element (Position) then
         return Version_Maps.Element (Position);
      end if;

      if Pragma_Version (Filename, Found) then
         Result := (Version => Found, Origin => From_Pragma);
      else
         declare
            In_Project : constant Version_Maps.Cursor :=
              Project_Versions.Find (Full_Name (Filename));
         begin
            if Version_Maps.Has_Element (In_Project) then
               Result := Version_Maps.Element (In_Project);
            end if;
         end;
      end if;
      Source_Versions.Include (Filename, Result);
      return Result;
   end Known;

   function Version_Of (Filename : String) return Ada_Version is
     (Known (Filename).Version);

   function Origin_Of (Filename : String) return Version_Origin is
     (Known (Filename).Origin);

   function Reserved_Since (Word : String) return String is
      Low : constant String := Lower (Word);
   begin
      if Low in "abstract" | "aliased" | "protected" | "requeue" | "tagged"
              | "until"
      then
         return "Ada 95";
      elsif Low in "interface" | "overriding" | "synchronized" then
         return "Ada 2005";
      elsif Low = "some" then
         return "Ada 2012";
      elsif Low = "parallel" then
         return "Ada 2022";
      end if;
      return "";
   end Reserved_Since;

   function Pragma_Since (Name : String) return Ada_Version is
      Low : constant String := Lower (Name);
   begin
      if Low in "all_calls_remote" | "asynchronous" | "atomic"
              | "atomic_components" | "attach_handler" | "convention"
              | "discard_names" | "elaborate_all" | "elaborate_body"
              | "export" | "import" | "inspection_point"
              | "interrupt_handler" | "interrupt_priority"
              | "linker_options" | "locking_policy" | "normalize_scalars"
              | "preelaborate" | "pure" | "queuing_policy"
              | "remote_call_interface" | "remote_types" | "restrictions"
              | "reviewable" | "shared_passive" | "storage_size"
              | "task_dispatching_policy" | "volatile"
              | "volatile_components"
      then
         return Ada_95;
      elsif Low in "assert" | "assertion_policy" | "detect_blocking"
                 | "no_return" | "partition_elaboration_policy"
                 | "preelaborable_initialization"
                 | "priority_specific_dispatching" | "profile"
                 | "relative_deadline" | "unchecked_union" | "unsuppress"
      then
         return Ada_2005;
      elsif Low in "cpu" | "default_storage_pool" | "dispatching_domain"
                 | "independent" | "independent_components"
      then
         return Ada_2012;
      elsif Low in "admission_policy" | "conflict_check_policy"
                 | "generate_deadlines"
      then
         return Ada_2022;
      end if;
      return Ada_83;
   end Pragma_Since;

   function Minimum_Version (Rule : Rules.Rule_Kind) return Ada_Version is
     (case Rule is
         when Missing_Overriding_Indicator => Ada_2005,
         when Use_For_Of_Loop | Use_If_Expression => Ada_2012,
         when Membership_For_Validity
            | Obsolescent_Feature => Ada_95,
         when others => Ada_83);

   function Permits (Rule : Rules.Rule_Kind; Filename : String)
     return Boolean
   is
   begin
      return Minimum_Version (Rule) = Ada_83
        or else Version_Of (Filename) >= Minimum_Version (Rule);
   end Permits;

end Adalang_Analyzer.Language_Versions;
