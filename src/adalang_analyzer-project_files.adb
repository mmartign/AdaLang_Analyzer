--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Characters.Handling;
with Ada.Command_Line;
with Ada.Containers.Indefinite_Hashed_Sets;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with GNAT.OS_Lib;

with GPR2;
with GPR2.Build.Source;
with GPR2.Build.Source.Sets;
with GPR2.Options;
with GPR2.Path_Name;
with GPR2.Project.Attribute;
with GPR2.Project.Attribute_Index;
with GPR2.Project.Registry.Attribute;
with GPR2.Project.Tree;
with GPR2.Project.View;

with Libadalang.Preprocessing;
with Libadalang.Project_Provider;

with Adalang_Analyzer.Config;
with Adalang_Analyzer.Language_Versions;
with Adalang_Analyzer.ObjectAda_Projects;
with Adalang_Analyzer.Text_Utils;

package body Adalang_Analyzer.Project_Files is

   use type GPR2.Language_Id;
   use type GPR2.Optional_Name_Type;

   package PRA renames GPR2.Project.Registry.Attribute;

   --  Sources of the projects whose configuration pragmas turn SPARK_Mode
   --  on.
   SPARK_Sources : File_Name_Vectors.Vector;
   Import_Sources : File_Name_Vectors.Vector;

   --  The Ada sources of the run-time library a loaded project names with
   --  a Runtime attribute, for Unit_Lookup_Sources.
   Runtime_Sources : File_Name_Vectors.Vector;

   --  The preprocessing the loaded projects ask for, if any.
   Preprocessor : Langkit_Support.File_Readers.File_Reader_Reference;

   function Source_Reader
     return Langkit_Support.File_Readers.File_Reader_Reference
   is (Preprocessor);

   --  "utf-8" once a loaded project asks for it.
   Charset : Ada.Strings.Unbounded.Unbounded_String :=
     Ada.Strings.Unbounded.To_Unbounded_String ("iso-8859-1");

   function Source_Charset return String is
     (Ada.Strings.Unbounded.To_String (Charset));

   --  Records the character set Tree's compiler switches ask for.
   procedure Note_Charset (Tree : GPR2.Project.Tree.Object) is
   begin
      if Ada.Characters.Handling.To_Lower
           (Libadalang.Project_Provider.Default_Charset_From_Project (Tree))
         = "utf-8"
      then
         Charset := Ada.Strings.Unbounded.To_Unbounded_String ("utf-8");
      end if;
   exception
      when Error : others =>
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: warning: could not read the project's "
            & "character set ("
            & Ada.Exceptions.Exception_Message (Error)
            & "); sources are read as ISO-8859-1");
   end Note_Charset;

   --  Records the preprocessing Tree's compiler switches ask for. A
   --  project that asks for none leaves an earlier project's in place.
   procedure Note_Preprocessing (Tree : GPR2.Project.Tree.Object) is
      Default_Config : Libadalang.Preprocessing.File_Config;
      File_Configs   : Libadalang.Preprocessing.File_Config_Maps.Map;
   begin
      Libadalang.Preprocessing.Extract_Preprocessor_Data_From_Project
        (Tree           => Tree,
         Default_Config => Default_Config,
         File_Configs   => File_Configs);
      if Default_Config.Enabled or else not File_Configs.Is_Empty then
         Preprocessor := Libadalang.Preprocessing.Create_Preprocessor
           (Default_Config, File_Configs);
      end if;
   exception
      when Error : others =>
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: warning: could not read the project's "
            & "preprocessing switches ("
            & Ada.Exceptions.Exception_Message (Error)
            & "); sources that use the preprocessor will not parse");
   end Note_Preprocessing;

   --  True when the configuration pragma file at Path holds "pragma
   --  SPARK_Mode;" or "pragma SPARK_Mode (On);". Comments are ignored, as
   --  are case and spacing.
   function File_Sets_SPARK_Mode (Path : String) return Boolean is
      File  : Ada.Text_IO.File_Type;
      Found : Boolean := False;
   begin
      if not Ada.Directories.Exists (Path) then
         return False;
      end if;

      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Path);
      while not Found and then not Ada.Text_IO.End_Of_File (File) loop
         declare
            Line    : constant String := Ada.Text_IO.Get_Line (File);
            Compact : String (1 .. Line'Length);
            Length  : Natural := 0;
         begin
            for Index in Line'Range loop
               exit when Line (Index) = '-'
                 and then Index < Line'Last
                 and then Line (Index + 1) = '-';
               if Line (Index) not in ' ' | ASCII.HT | ASCII.CR then
                  Length := Length + 1;
                  Compact (Length) :=
                    Ada.Characters.Handling.To_Lower (Line (Index));
               end if;
            end loop;
            Found := Compact (1 .. Length) in
              "pragmaspark_mode;" | "pragmaspark_mode(on);";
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
   end File_Sets_SPARK_Mode;

   --  True when View names a configuration pragma file, through Attribute,
   --  that turns SPARK_Mode on.
   function View_Sets_SPARK_Mode
     (View      : GPR2.Project.View.Object;
      Attribute : GPR2.Q_Attribute_Id) return Boolean
   is
   begin
      if not View.Has_Attribute (Attribute) then
         return False;
      end if;

      declare
         Name : constant String :=
           String (View.Attribute (Attribute).Value.Text);
      begin
         return Name /= ""
           and then File_Sets_SPARK_Mode
             (if GNAT.OS_Lib.Is_Absolute_Path (Name) then Name
              else View.Dir_Name.Compose
                (GPR2.Filename_Type (Name)).String_Value);
      end;
   exception
      when others =>
         return False;
   end View_Sets_SPARK_Mode;

   --  Records the edition of Ada that View's compiler switches give to
   --  its source Source, if they give one: the last
   --  -gnat83, -gnat95, -gnat2005, -gnat2012 or -gnat2022 switch (or a
   --  short form) of Builder'Global_Compilation_Switches ("Ada"), then of
   --  Compiler'Switches for the source when the project gives them, or
   --  else of Compiler'Default_Switches ("Ada"), in the order gprbuild
   --  passes them to the compiler.
   procedure Note_Ada_Version
     (View : GPR2.Project.View.Object; Source : GPR2.Path_Name.Object)
   is
      Path    : constant String := String (Source.Value);
      Simple  : constant String := String (Source.Simple_Name);
      Version : Language_Versions.Ada_Version;
      Found   : Boolean := False;

      procedure Scan (Name : GPR2.Q_Attribute_Id;
                      Index : GPR2.Project.Attribute_Index.Object;
                      Given : out Boolean)
      is
         Attribute : constant GPR2.Project.Attribute.Object :=
           View.Attribute (Name, Index);
         Switch_Version : Language_Versions.Ada_Version;
      begin
         Given := Attribute.Is_Defined;
         if Given then
            for Value of Attribute.Values loop
               if Language_Versions.Switch_Version
                    (String (Value.Text), Switch_Version)
               then
                  Version := Switch_Version;
                  Found := True;
               end if;
            end loop;
         end if;
      end Scan;

      Ada_Index    : constant GPR2.Project.Attribute_Index.Object :=
        GPR2.Project.Attribute_Index.Create (GPR2.Ada_Language);
      Source_Index : constant GPR2.Project.Attribute_Index.Object :=
        GPR2.Project.Attribute_Index.Create_Source
          (GPR2.Simple_Name (Simple));
      Global_Given : Boolean;
      Given        : Boolean;
   begin
      Scan (PRA.Builder.Global_Compilation_Switches, Ada_Index, Global_Given);
      Scan (PRA.Compiler.Switches, Source_Index, Given);
      if not Given then
         Scan (PRA.Compiler.Default_Switches, Ada_Index, Given);
      end if;
      if Found then
         Language_Versions.Set_Project_Version (Path, Version);
      end if;
   exception
      when Error : others =>
         Config.Log_Verbose
           ("Could not read the compiler switches of " & Simple & ": "
            & Ada.Exceptions.Exception_Message (Error));
   end Note_Ada_Version;

   procedure Add_Import_Sources (Sources : File_Name_Vectors.Vector) is
   begin
      Import_Sources.Append_Vector (Sources);
   end Add_Import_Sources;

   function Is_ObjectAda_Project (Project_File : String) return Boolean is
     (ObjectAda_Projects.Is_ObjectAda_Project_Name (Project_File));

   function Lookup_Sources
     (Files : File_Name_Vectors.Vector) return File_Name_Vectors.Vector
   is
      package Name_Sets is new Ada.Containers.Indefinite_Hashed_Sets
        (Element_Type        => String,
         Hash                => Ada.Strings.Hash,
         Equivalent_Elements => "=");

      Known  : Name_Sets.Set;
      Result : File_Name_Vectors.Vector := Files;
   begin
      for F of Files loop
         Known.Include (Ada.Directories.Simple_Name (F));
      end loop;

      for F of Import_Sources loop
         if not Known.Contains (Ada.Directories.Simple_Name (F)) then
            Known.Include (Ada.Directories.Simple_Name (F));
            File_Name_Vectors.Append (Result, F);
         end if;
      end loop;
      return Result;
   end Lookup_Sources;

   function Unit_Lookup_Sources
     (Files : File_Name_Vectors.Vector) return File_Name_Vectors.Vector
   is
      package Name_Sets is new Ada.Containers.Indefinite_Hashed_Sets
        (Element_Type        => String,
         Hash                => Ada.Strings.Hash,
         Equivalent_Elements => "=");

      Known  : Name_Sets.Set;
      Result : File_Name_Vectors.Vector := Lookup_Sources (Files);
   begin
      for F of Result loop
         Known.Include (Ada.Directories.Simple_Name (F));
      end loop;

      for F of Runtime_Sources loop
         if not Known.Contains (Ada.Directories.Simple_Name (F)) then
            Known.Include (Ada.Directories.Simple_Name (F));
            File_Name_Vectors.Append (Result, F);
         end if;
      end loop;
      return Result;
   end Unit_Lookup_Sources;

   function Vector_Contains
     (Items : File_Name_Vectors.Vector; Item : String) return Boolean is
   begin
      for I of Items loop
         if I = Item then
            return True;
         end if;
      end loop;
      return False;
   end Vector_Contains;

   function Under_Project_SPARK_Mode (Filename : String) return Boolean is
     (Vector_Contains (SPARK_Sources, Filename));

   --  Keep the historical command-line behavior when explicit files and a
   --  project both name the same source. GPR2 itself has already resolved
   --  source visibility within the project tree at this point.
   procedure Append_Or_Replace_By_Simple_Name
     (Files : in out File_Name_Vectors.Vector; Name : String)
   is
      Target : constant String := Ada.Directories.Simple_Name (Name);
   begin
      for Index in File_Name_Vectors.First_Index (Files) ..
                   File_Name_Vectors.Last_Index (Files)
      loop
         if Ada.Directories.Simple_Name
              (File_Name_Vectors.Element (Files, Index)) = Target
         then
            File_Name_Vectors.Replace_Element (Files, Index, Name);
            return;
         end if;
      end loop;

      File_Name_Vectors.Append (Files, Name);
   end Append_Or_Replace_By_Simple_Name;

   --  Appends the sources an ObjectAda project file lists to Files, and
   --  records those of the libraries it links to for Lookup_Sources. A
   --  listed source or a library that cannot be found is reported, and the
   --  others are analyzed all the same, as the ObjectAda IDE builds a
   --  project with a missing file that nothing needs.
   procedure Load_ObjectAda_Project
     (Project_File : String;
      Files        : in out File_Name_Vectors.Vector)
   is
      use type Ada.Strings.Unbounded.Unbounded_String;

      Loaded : ObjectAda_Projects.Project;
   begin
      Loaded := ObjectAda_Projects.Load (Project_File);
      Config.Log_Verbose
        ("Read ObjectAda project " & Project_File
         & (if Loaded.Target = Ada.Strings.Unbounded.Null_Unbounded_String
            then ""
            else ", target " & Ada.Strings.Unbounded.To_String (Loaded.Target))
         & ":" & Loaded.Listed'Image & " sources listed,"
         & Loaded.Sources.Length'Image & " found,"
         & Loaded.Library_Sources.Length'Image & " library sources");

      for Name of Loaded.Missing loop
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: warning: " & Project_File
            & ": listed source not found: " & Name);
      end loop;
      for Link of Loaded.Unresolved_Links loop
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: warning: " & Project_File
            & ": no source found for library " & Link
            & "; the names it declares will not resolve");
      end loop;

      if Loaded.Sources.Is_Empty then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: ObjectAda project " & Project_File
            & (if Loaded.Listed = 0 then " lists no source"
               else ": none of its sources was found"));
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;

      Files.Append_Vector (Loaded.Sources);
      Import_Sources.Append_Vector (Loaded.Library_Sources);
   exception
      when Error : ObjectAda_Projects.Format_Error =>
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: could not read ObjectAda project "
            & Project_File & ": " & Ada.Exceptions.Exception_Message (Error));
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end Load_ObjectAda_Project;

   procedure Load_Project_File
     (Project_File  : String;
      Files         : in out File_Name_Vectors.Vector;
      Seen          : in out File_Name_Vectors.Vector;
      Scenario_Vars : File_Name_Vectors.Vector := File_Name_Vectors.Empty_Vector)
   is
      Actual : constant String :=
        (if Text_Utils.Has_Suffix (Project_File, ".gpr")
           or else Is_ObjectAda_Project (Project_File)
         then Project_File
         else Project_File & ".gpr");
      Options : GPR2.Options.Object;
      Tree    : GPR2.Project.Tree.Object;
   begin
      if Vector_Contains (Seen, Actual) then
         return;
      end if;
      File_Name_Vectors.Append (Seen, Actual);

      if not Ada.Directories.Exists (Actual) then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: project file not found: " & Actual);
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;

      if Is_ObjectAda_Project (Actual) then
         Load_ObjectAda_Project (Actual, Files);
         return;
      end if;

      Config.Log_Verbose ("Reading project with GPR2: " & Actual);
      Options.Add_Switch (GPR2.Options.P, Actual);

      for Var of Scenario_Vars loop
         Config.Log_Verbose ("Applying scenario variable: " & Var);
         Options.Add_Switch (GPR2.Options.X, Var);
      end loop;

      --  The run-time is asked for because Libadalang wants it to read the
      --  preprocessing switches, and for the sources of one the project
      --  names; its sources are not analyzed.
      if not Tree.Load
               (Options,
                With_Runtime         => True,
                Artifacts_Info_Level => GPR2.Sources_Only)
      then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: could not load project: " & Actual);
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: hint: configure the project's GPR environment"
            & " (for Alire projects, use `alr exec -- ./bin/"
            & "adalang_analyzer ...`)");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;

      declare
         Sources  : constant GPR2.Build.Source.Sets.Object :=
           Tree.Root_Project.Sources;
         In_SPARK : constant Boolean :=
           View_Sets_SPARK_Mode
             (Tree.Root_Project, PRA.Compiler.Local_Configuration_Pragmas)
           or else View_Sets_SPARK_Mode
             (Tree.Root_Project, PRA.Builder.Global_Configuration_Pragmas);
      begin
         for Src of Sources loop
            if Src.Language = GPR2.Ada_Language then
               Append_Or_Replace_By_Simple_Name
                 (Files, String (Src.Path_Name.Value));
               Note_Ada_Version (Tree.Root_Project, Src.Path_Name);
               if In_SPARK then
                  File_Name_Vectors.Append
                    (SPARK_Sources, String (Src.Path_Name.Value));
               end if;
            end if;
         end loop;
      end;

      --  The other projects of the tree only serve name resolution.
      for View of Tree loop
         if not GPR2.Project.View."=" (View, Tree.Root_Project)
           and then not View.Is_Runtime
         then
            for Src of View.Sources loop
               if Src.Language = GPR2.Ada_Language then
                  File_Name_Vectors.Append
                    (Import_Sources, String (Src.Path_Name.Value));
               end if;
            end loop;
         end if;
      end loop;

      --  A run-time the project names with a Runtime attribute (a path, or
      --  a run-time of the toolchain such as light-tasking-stm32f4) is not
      --  the one "gnatls -v" reports, which the fallback provider reads:
      --  its units resolve against its own sources, so that a call of
      --  System.Atomic_Operations.Atomic_Test_And_Set or of an
      --  Interfaces.C.Strings.Strlen taking an address, which that
      --  run-time declares and the native one does not, resolves.
      if Tree.Runtime (GPR2.Ada_Language) /= ""
        and then Tree.Has_Runtime_Project
      then
         for Src of Tree.Runtime_Project.Sources loop
            if Src.Language = GPR2.Ada_Language then
               File_Name_Vectors.Append
                 (Runtime_Sources, String (Src.Path_Name.Value));
            end if;
         end loop;
         Config.Log_Verbose
           ("Run-time " & String (Tree.Runtime (GPR2.Ada_Language)) & ":" &
            Runtime_Sources.Length'Image & " sources for name resolution");
      end if;

      Note_Preprocessing (Tree);
      Note_Charset (Tree);

      Tree.Unload;
   exception
      when Error : others =>
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "adalang-analyzer: could not load project " & Actual & ": "
            & Ada.Exceptions.Exception_Message (Error));
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end Load_Project_File;

end Adalang_Analyzer.Project_Files;
