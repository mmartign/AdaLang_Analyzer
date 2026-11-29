--  AdaLang Analyzer
--
--  Copyright (C) 2024, AdaCore
--  Copyright (C) 2026, Spazio IT
--
--  Derived from AdaCore's libadalang-tools and substantially extended,
--  integrated, validated, and maintained by Spazio IT as part of the
--  independent AdaLang Analyzer project.
--
--  AdaLang Analyzer is developed and supported by Spazio IT.
--  This project is not endorsed or sponsored by AdaCore.
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Containers.Indefinite_Vectors;

with Langkit_Support.File_Readers;

--  GNAT project (.gpr) file support backed by GPR2. Project expressions,
--  scenario variables, naming rules, exclusions, recursive source
--  directories, and project extension are evaluated by the GPR2 library.
--  ObjectAda project files (.prj) are read as well, by ObjectAda_Projects.
package Adalang_Analyzer.Project_Files is

   package File_Name_Vectors is new Ada.Containers.Indefinite_Vectors
     (Index_Type   => Positive,
      Element_Type => String);

   procedure Load_Project_File
     (Project_File  : String;
      Files         : in out File_Name_Vectors.Vector;
      Seen          : in out File_Name_Vectors.Vector;
      Scenario_Vars : File_Name_Vectors.Vector := File_Name_Vectors.Empty_Vector);
   --  Loads Project_File (appending ".gpr" if omitted) with GPR2 and appends
   --  the visible Ada sources of its root project to Files; the sources
   --  of the projects it imports are recorded for Imported_Sources. An
   --  ObjectAda project file (named "*.prj") contributes the sources it
   --  lists, and those of the libraries on its search path are recorded
   --  in the same way as an imported project's. Seen avoids
   --  loading a project more than once when it is repeated on the command
   --  line. Scenario_Vars holds "name=value" pairs collected from -X
   --  command-line switches and is applied the same way gprbuild's own -X
   --  switch overrides a scenario variable's project-file default or
   --  ambient environment-variable value.

   function Is_ObjectAda_Project (Project_File : String) return Boolean;
   --  True when Project_File names an ObjectAda project file rather than a
   --  GNAT project: its name ends in ".prj", in any case.

   function Lookup_Sources
     (Files : File_Name_Vectors.Vector) return File_Name_Vectors.Vector;
   --  Files followed by the Ada sources of the projects that the loaded
   --  projects import, directly or not (the run-time library aside). The
   --  added sources are not analyzed: they are there so that names in the
   --  analyzed sources that denote entities of an imported project can be
   --  resolved. A source whose file name Files already holds is not added.

   function Unit_Lookup_Sources
     (Files : File_Name_Vectors.Vector) return File_Name_Vectors.Vector;
   --  Lookup_Sources (Files) followed by the Ada sources of the run-time
   --  library a loaded project names with a Runtime attribute, a source
   --  whose file name is already there aside: the sources the units of the
   --  run are looked up among, before the default run-time "gnatls -v"
   --  reports. Without a Runtime attribute, the same as Lookup_Sources.

   function Source_Reader
     return Langkit_Support.File_Readers.File_Reader_Reference;
   --  A file reader that applies the preprocessing the loaded projects ask
   --  for with -gnatep and -gnateD compiler switches, or a null reference
   --  when they ask for none. Lines that preprocessing removes are left
   --  blank, so positions in the preprocessed text are those of the file.

   function Source_Charset return String;
   --  The character set the sources of the loaded projects are read in:
   --  "utf-8" when their compiler switches hold -gnatW8, as those of every
   --  crate Alire configures do, "iso-8859-1" (GNAT's default) otherwise.
   --  A source with identifiers or literals in UTF-8 read in the latter
   --  does not parse (honki_tonks_zivilisationen).

   function Under_Project_SPARK_Mode (Filename : String) return Boolean;
   --  True when Filename is a source of a loaded project whose
   --  configuration pragmas (Compiler'Local_Configuration_Pragmas or
   --  Builder'Global_Configuration_Pragmas) contain "pragma SPARK_Mode;" or
   --  "pragma SPARK_Mode (On);". Such a source is in SPARK unless it says
   --  otherwise itself.

end Adalang_Analyzer.Project_Files;
