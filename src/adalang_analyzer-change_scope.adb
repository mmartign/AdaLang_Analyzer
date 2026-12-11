--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Characters.Handling;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with GNAT.OS_Lib;

with Adalang_Analyzer.Language_Versions;

package body Adalang_Analyzer.Change_Scope is

   use Ada.Strings.Unbounded;
   use type Rules.Check_Profile;
   use type Language_Versions.Ada_Version;
   use type GNAT.OS_Lib.String_Access;

   type Item_Kind is
     (All_Item, Changed_Lines_Item, Changed_Files_Item, Edition_Item);

   type Scope_Item is record
      Kind    : Item_Kind := All_Item;
      Edition : Language_Versions.Ada_Version := Language_Versions.Ada_83;
   end record;

   package Item_Vectors is new Ada.Containers.Vectors (Positive, Scope_Item);

   type Line_Range is record
      First, Last : Natural;
   end record;

   package Range_Vectors is new Ada.Containers.Vectors (Positive, Line_Range);

   package Change_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Range_Vectors.Vector,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=",
      "="             => Range_Vectors."=");

   package Name_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => String,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   package Line_Vectors is new Ada.Containers.Indefinite_Vectors
     (Positive, String);

   Whole_File : constant Line_Range := (First => 0, Last => Natural'Last);
   --  The range of a file git does not track yet: every line is new.

   Revision      : Unbounded_String;
   Base          : Unbounded_String;
   General_Items : Item_Vectors.Vector;
   Style_Items   : Item_Vectors.Vector;
   General_Text  : Unbounded_String;
   Style_Text    : Unbounded_String;
   Changes       : Change_Maps.Map;
   Normalized    : Name_Maps.Map;

   procedure Set_Changed_Since (Revision : String) is
   begin
      Change_Scope.Revision := To_Unbounded_String (Revision);
   end Set_Changed_Since;

   function Changed_Since return String is (To_String (Revision));

   function Base_Commit return String is (To_String (Base));

   function Changed_File_Count return Natural is
     (Natural (Changes.Length));

   procedure Parse_Scope
     (Text : String; For_Style : Boolean; Valid : out Boolean)
   is
      Items : Item_Vectors.Vector;
      Start : Positive := Text'First;

      procedure Add (Raw : String) is
         Word    : constant String := Ada.Characters.Handling.To_Lower
           (Ada.Strings.Fixed.Trim (Raw, Ada.Strings.Both));
         Edition : Language_Versions.Ada_Version;
         Known   : Boolean;
      begin
         if Word = "" then
            return;
         elsif Word = "all" then
            Items.Append ((Kind => All_Item, others => <>));
         elsif Word in "changed-lines" | "changed" then
            Items.Append ((Kind => Changed_Lines_Item, others => <>));
         elsif Word = "changed-files" then
            Items.Append ((Kind => Changed_Files_Item, others => <>));
         elsif Word'Length > 3
           and then Word (Word'First .. Word'First + 2) = "ada"
         then
            Language_Versions.Parse (Word, Edition, Known);
            if Known then
               Items.Append ((Kind => Edition_Item, Edition => Edition));
            else
               Valid := False;
            end if;
         else
            Valid := False;
         end if;
         if not Valid then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "adalang-analyzer: unknown "
               & (if For_Style then "--style-scope" else "--scope")
               & " item '" & Raw & "' (expected all, changed-lines, "
               & "changed-files, ada95, ada2005, ada2012 or ada2022)");
         end if;
      end Add;
   begin
      Valid := True;
      for Index in Text'Range loop
         if Text (Index) = ',' then
            Add (Text (Start .. Index - 1));
            Start := Index + 1;
         end if;
         exit when not Valid;
      end loop;
      if Valid and then Start <= Text'Last then
         Add (Text (Start .. Text'Last));
      end if;
      if not Valid then
         return;
      end if;

      if For_Style then
         Style_Items := Items;
         Style_Text := To_Unbounded_String (Text);
      else
         General_Items := Items;
         General_Text := To_Unbounded_String (Text);
      end if;
   end Parse_Scope;

   function Scope_Image (For_Style : Boolean) return String is
      Items : constant Item_Vectors.Vector :=
        (if For_Style then Style_Items else General_Items);
      Text  : constant Unbounded_String :=
        (if For_Style then Style_Text else General_Text);
   begin
      return (if Items.Is_Empty then "all" else To_String (Text));
   end Scope_Image;

   function Needs_Changes return Boolean is
      function Any (Items : Item_Vectors.Vector) return Boolean is
      begin
         for Item of Items loop
            if Item.Kind in Changed_Lines_Item | Changed_Files_Item then
               return True;
            end if;
         end loop;
         return False;
      end Any;
   begin
      return Any (General_Items) or else Any (Style_Items);
   end Needs_Changes;

   --  Filename as an absolute path with symbolic links resolved, the way
   --  the paths git gives are made comparable with it.
   function Normal (Filename : String) return String is
      Position : constant Name_Maps.Cursor := Normalized.Find (Filename);
   begin
      if Name_Maps.Has_Element (Position) then
         return Name_Maps.Element (Position);
      end if;
      declare
         Result : constant String :=
           GNAT.OS_Lib.Normalize_Pathname
             (Filename, Resolve_Links => True, Case_Sensitive => True);
      begin
         Normalized.Include (Filename, Result);
         return Result;
      end;
   end Normal;

   --  Runs git with Arguments in the current directory; Lines is what it
   --  wrote to standard output. Its standard error goes to ours.
   procedure Run_Git
     (Arguments : GNAT.OS_Lib.Argument_List;
      Lines     : out Line_Vectors.Vector;
      Success   : out Boolean)
   is
      Git    : GNAT.OS_Lib.String_Access :=
        GNAT.OS_Lib.Locate_Exec_On_Path ("git");
      FD     : GNAT.OS_Lib.File_Descriptor;
      Name   : GNAT.OS_Lib.String_Access;
      Code   : Integer;
      File   : Ada.Text_IO.File_Type;
      Ignore : Boolean;
   begin
      Lines.Clear;
      Success := False;
      if Git = null then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: git is not on the path; it is needed to "
            & "find the changes since " & Changed_Since);
         return;
      end if;

      GNAT.OS_Lib.Create_Temp_Output_File (FD, Name);
      GNAT.OS_Lib.Spawn
        (Program_Name           => Git.all,
         Args                   => Arguments,
         Output_File_Descriptor => FD,
         Return_Code            => Code,
         Err_To_Out             => False);
      GNAT.OS_Lib.Close (FD);
      GNAT.OS_Lib.Free (Git);

      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Name.all);
      while not Ada.Text_IO.End_Of_File (File) loop
         Lines.Append (Ada.Text_IO.Get_Line (File));
      end loop;
      Ada.Text_IO.Close (File);
      GNAT.OS_Lib.Delete_File (Name.all, Ignore);
      GNAT.OS_Lib.Free (Name);
      Success := Code = 0;
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
         if Name /= null then
            GNAT.OS_Lib.Delete_File (Name.all, Ignore);
            GNAT.OS_Lib.Free (Name);
         end if;
         Success := False;
   end Run_Git;

   function Starts_With (Text : String; Prefix : String) return Boolean is
     (Text'Length >= Prefix'Length
      and then Text (Text'First .. Text'First + Prefix'Length - 1) = Prefix);

   --  Adds to the changes of File the lines a hunk header
   --  "@@ -a,b +c,d @@" says the new text has from c on: d of them (1 when
   --  ",d" is left out).
   procedure Add_Hunk
     (File : Unbounded_String; Header : String)
   is
      Plus  : constant Natural := Ada.Strings.Fixed.Index
        (Header, " +", Header'First + 2);
      Index : Natural;
      First : Natural := 0;
      Count : Natural := 1;
   begin
      if Plus = 0 then
         return;
      end if;
      Index := Plus + 2;
      while Index <= Header'Last and then Header (Index) in '0' .. '9' loop
         First := First * 10
           + (Character'Pos (Header (Index)) - Character'Pos ('0'));
         Index := Index + 1;
      end loop;
      if Index <= Header'Last and then Header (Index) = ',' then
         Count := 0;
         Index := Index + 1;
         while Index <= Header'Last and then Header (Index) in '0' .. '9'
         loop
            Count := Count * 10
              + (Character'Pos (Header (Index)) - Character'Pos ('0'));
            Index := Index + 1;
         end loop;
      end if;
      if Count > 0 then
         declare
            Position : constant Change_Maps.Cursor :=
              Changes.Find (To_String (File));
            Ranges   : Range_Vectors.Vector :=
              Change_Maps.Element (Position);
         begin
            Ranges.Append ((First => First, Last => First + Count - 1));
            Changes.Replace_Element (Position, Ranges);
         end;
      end if;
   end Add_Hunk;

   procedure Load_Changes (Success : out Boolean) is
      use GNAT.OS_Lib;

      Lines : Line_Vectors.Vector;
      Top   : Unbounded_String;
   begin
      Success := True;
      if not Needs_Changes then
         return;
      end if;
      Success := False;

      declare
         Args : Argument_List :=
           (new String'("rev-parse"), new String'("--show-toplevel"));
      begin
         Run_Git (Args, Lines, Success);
         Free (Args (1));
         Free (Args (2));
      end;
      if not Success or else Lines.Is_Empty then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: the current directory is not in a git work "
            & "tree; the changes since " & Changed_Since
            & " cannot be found");
         Success := False;
         return;
      end if;
      Top := To_Unbounded_String (Lines.First_Element);

      declare
         Args : Argument_List :=
           (new String'("merge-base"), new String'(Changed_Since),
            new String'("HEAD"));
      begin
         Run_Git (Args, Lines, Success);
         for Arg of Args loop
            Free (Arg);
         end loop;
      end;
      if not Success or else Lines.Is_Empty then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: git found no common ancestor of "
            & Changed_Since & " and HEAD");
         Success := False;
         return;
      end if;
      Base := To_Unbounded_String (Lines.First_Element);

      declare
         Args : Argument_List :=
           (new String'("-c"), new String'("core.quotePath=false"),
            new String'("diff"), new String'("--no-color"),
            new String'("--no-ext-diff"), new String'("--unified=0"),
            new String'("-M"), new String'("--src-prefix=a/"),
            new String'("--dst-prefix=b/"), new String'(To_String (Base)),
            new String'("--"));
         Current : Unbounded_String;
      begin
         Run_Git (Args, Lines, Success);
         for Arg of Args loop
            Free (Arg);
         end loop;
         if not Success then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "adalang-analyzer: git diff against " & To_String (Base)
               & " failed");
            return;
         end if;
         for Line of Lines loop
            if Starts_With (Line, "+++ ") then
               declare
                  Path : constant String := Line (Line'First + 4 .. Line'Last);
               begin
                  if Starts_With (Path, "b/") then
                     Current := To_Unbounded_String
                       (Normal (To_String (Top) & "/"
                                & Path (Path'First + 2 .. Path'Last)));
                     if not Changes.Contains (To_String (Current)) then
                        Changes.Insert
                          (To_String (Current), Range_Vectors.Empty_Vector);
                     end if;
                  else
                     Current := Null_Unbounded_String;
                  end if;
               end;
            elsif Starts_With (Line, "@@ ") and then Current /= "" then
               Add_Hunk (Current, Line);
            end if;
         end loop;
      end;

      declare
         Args : Argument_List :=
           (new String'("-c"), new String'("core.quotePath=false"),
            new String'("ls-files"), new String'("--others"),
            new String'("--exclude-standard"), new String'("--full-name"));
      begin
         Run_Git (Args, Lines, Success);
         for Arg of Args loop
            Free (Arg);
         end loop;
         if not Success then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "adalang-analyzer: git could not list the untracked files");
            return;
         end if;
         for Line of Lines loop
            if Line /= "" then
               Changes.Include
                 (Normal (To_String (Top) & "/" & Line),
                  Range_Vectors.To_Vector (Whole_File, 1));
            end if;
         end loop;
      end;
      Success := True;
   end Load_Changes;

   function Matches
     (Items : Item_Vectors.Vector; Filename : String; Line : Natural)
      return Boolean
   is
   begin
      if Items.Is_Empty then
         return True;
      end if;
      for Item of Items loop
         case Item.Kind is
            when All_Item =>
               return True;
            when Edition_Item =>
               if Language_Versions.Version_Of (Filename) >= Item.Edition then
                  return True;
               end if;
            when Changed_Files_Item | Changed_Lines_Item =>
               declare
                  Position : constant Change_Maps.Cursor :=
                    Changes.Find (Normal (Filename));
               begin
                  if Change_Maps.Has_Element (Position) then
                     if Item.Kind = Changed_Files_Item then
                        return True;
                     end if;
                     for Changed of Change_Maps.Element (Position) loop
                        if Line in Changed.First .. Changed.Last then
                           return True;
                        end if;
                     end loop;
                  end if;
               end;
         end case;
      end loop;
      return False;
   end Matches;

   function In_Scope
     (Rule : Rules.Rule_Kind; Filename : String; Line : Natural)
      return Boolean
   is
   begin
      return Matches (General_Items, Filename, Line)
        and then (Rules.Profile_Of (Rule) /= Rules.Style_Profile
                  or else Matches (Style_Items, Filename, Line));
   end In_Scope;

end Adalang_Analyzer.Change_Scope;
