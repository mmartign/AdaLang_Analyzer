--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Characters.Handling;
with Ada.Containers.Indefinite_Hashed_Sets;
with Ada.Directories;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Adalang_Analyzer.Text_Utils;

package body Adalang_Analyzer.Apex_Views is

   package File_Name_Vectors renames Project_Files.File_Name_Vectors;

   package Sorting is new File_Name_Vectors.Generic_Sorting;

   package Name_Sets is new Ada.Containers.Indefinite_Hashed_Sets
     (Element_Type        => String,
      Hash                => Ada.Strings.Hash,
      Equivalent_Elements => "=");

   function Lower (Text : String) return String
     renames Ada.Characters.Handling.To_Lower;

   --  Name without the directory separators it ends with: "util.ss/" is
   --  "util.ss".
   function Without_Trailing_Separators (Name : String) return String is
      Last : Natural := Name'Last;
   begin
      while Last > Name'First and then Name (Last) in '/' | '\' loop
         Last := Last - 1;
      end loop;
      return Name (Name'First .. Last);
   end Without_Trailing_Separators;

   --  The views of the subsystem directory Subsystem, " (main.wrk, ...)",
   --  or "" when it has none.
   function Views_Of (Subsystem : String) return String is
      use Ada.Strings.Unbounded;

      Names : File_Name_Vectors.Vector;
      List  : Unbounded_String;

      procedure Note (Item : Ada.Directories.Directory_Entry_Type) is
         Name : constant String := Ada.Directories.Simple_Name (Item);
      begin
         if Text_Utils.Has_Suffix (Lower (Name), ".wrk")
           or else Text_Utils.Has_Suffix (Lower (Name), ".rel")
         then
            Names.Append (Name);
         end if;
      end Note;
   begin
      Ada.Directories.Search
        (Subsystem, "", (Ada.Directories.Directory => True, others => False),
         Note'Access);
      Sorting.Sort (Names);
      for Name of Names loop
         Append (List, (if List = Null_Unbounded_String then "" else ", "));
         Append (List, Name);
      end loop;
      return (if List = Null_Unbounded_String then ""
              else " (" & To_String (List) & ")");
   exception
      when others =>
         return "";
   end Views_Of;

   function Sources
     (View : String) return Project_Files.File_Name_Vectors.Vector
   is
      Directory : constant String := Without_Trailing_Separators (View);
      Result    : File_Name_Vectors.Vector;
      Visited   : Name_Sets.Set;

      procedure Walk (Path : String) is
         Real : constant String :=
           GNAT.OS_Lib.Normalize_Pathname (Path, Resolve_Links => True);
         Subdirectories : File_Name_Vectors.Vector;

         procedure Note (Item : Ada.Directories.Directory_Entry_Type) is
            use type Ada.Directories.File_Kind;

            Name : constant String := Ada.Directories.Simple_Name (Item);
         begin
            if Name'Length = 0 or else Name (Name'First) = '.' then
               return;
            elsif Ada.Directories.Kind (Item) = Ada.Directories.Directory then
               Subdirectories.Append (Ada.Directories.Full_Name (Item));
            elsif Name'Length > 4
              and then Text_Utils.Has_Suffix (Lower (Name), ".ada")
            then
               Result.Append (Ada.Directories.Full_Name (Item));
            end if;
         end Note;
      begin
         if Visited.Contains (Real) then
            return;
         end if;
         Visited.Include (Real);
         Ada.Directories.Search
           (Path, "",
            (Ada.Directories.Directory     => True,
             Ada.Directories.Ordinary_File => True,
             Ada.Directories.Special_File  => False),
            Note'Access);
         for Subdirectory of Subdirectories loop
            Walk (Subdirectory);
         end loop;
      end Walk;
   begin
      if not GNAT.OS_Lib.Is_Directory (Directory) then
         raise View_Error with
           "Apex view not found: " & View & " is not a directory";
      end if;
      if Text_Utils.Has_Suffix
           (Lower (Ada.Directories.Simple_Name (Directory)), ".ss")
      then
         raise View_Error with
           View & " is an Apex subsystem; name one of its views"
           & Views_Of (Directory);
      end if;

      Walk (Directory);
      Sorting.Sort (Result);
      return Result;
   end Sources;

end Adalang_Analyzer.Apex_Views;
