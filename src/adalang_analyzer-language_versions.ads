--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Adalang_Analyzer.Rules;

--  The edition of Ada each analyzed source is written in. Libadalang
--  parses every edition with one grammar, so a source of Ada 83 and one of
--  Ada 2022 parse alike; what the edition decides is which advice can be
--  followed in the source. A check that recommends a construct the source's
--  edition does not have (a for-of loop, an if expression, the overriding
--  indicator) reports nothing in it.
--
--  The edition of a source is, in order:
--  1. the one its configuration pragma names (pragma Ada_83, Ada_95,
--     Ada_05/Ada_2005, Ada_12/Ada_2012, Ada_22/Ada_2022) before the unit,
--     as GNAT reads it;
--  2. the one the project's compiler switches give it (-gnat83, -gnat95,
--     -gnat05/-gnat2005, -gnat12/-gnat2012, -gnat22/-gnat2022, -gnatX),
--     for the source itself (Compiler'Switches) or for all of them
--     (Compiler'Default_Switches, Builder'Global_Compilation_Switches);
--  3. the one --ada-version gives;
--  4. Ada 2022, GNAT's default.
package Adalang_Analyzer.Language_Versions is

   type Ada_Version is (Ada_83, Ada_95, Ada_2005, Ada_2012, Ada_2022);

   type Version_Origin is
     (From_Default, From_Option, From_Project, From_Pragma);
   --  Where the edition of a source was found, for the report.

   function Image (Version : Ada_Version) return String;
   --  "83", "95", "2005", "2012" or "2022".

   function Origin_Image (Origin : Version_Origin) return String;
   --  "default", "option", "project" or "pragma".

   procedure Parse
     (Text    : String;
      Version : out Ada_Version;
      Valid   : out Boolean);
   --  Reads an edition as --ada-version and the scope items give it: 83,
   --  95, 2005 (or 05), 2012 (or 12), 2022 (or 22), with or without a
   --  leading "ada" ("Ada2012", "ada_83").

   function Switch_Version (Switch : String; Version : out Ada_Version)
     return Boolean;
   --  True when Switch is a GNAT switch that selects an edition (-gnat83,
   --  -gnat95, -gnat05, -gnat2005, -gnat12, -gnat2012, -gnat22,
   --  -gnat2022, -gnatX, -gnatX0), and the edition it selects.

   procedure Set_Default (Version : Ada_Version);
   --  The edition --ada-version gives, for the sources whose edition
   --  neither their configuration pragma nor the project gives.

   function Default_Version return Ada_Version;
   function Default_Origin return Version_Origin;

   procedure Set_Project_Version (Filename : String; Version : Ada_Version);
   --  The edition the project's compiler switches give to the source
   --  Filename (an absolute path, as the project lists it).

   function Version_Of (Filename : String) return Ada_Version;
   function Origin_Of (Filename : String) return Version_Origin;
   --  The edition of the source Filename, and where it was found. The
   --  source is read once, for its configuration pragmas.

   function Reserved_Since (Word : String) return String;
   --  "Ada 95", "Ada 2005", "Ada 2012" or "Ada 2022": the edition that made
   --  Word (any case) a reserved word, for the eleven reserved words Ada 83
   --  did not have (abstract, aliased, protected, requeue, tagged, until;
   --  interface, overriding, synchronized; some; parallel). "" for any
   --  other word. Libadalang lexes these words as identifiers and reads
   --  them as reserved words where the syntax of Ada 2022 has them, so
   --  that an Ada 83 source may name an object Interface.

   function Pragma_Since (Name : String) return Ada_Version;
   --  The edition that made Name (any case) a pragma of the language: Ada 95
   --  for Elaborate_Body, Import, Volatile and the other pragmas Ada 95
   --  added (RM95 Annex L), Ada 2005 for Assert, Assertion_Policy,
   --  No_Return, Unsuppress and the other pragmas Ada 2005 added, Ada 2012
   --  for CPU, Default_Storage_Pool, Dispatching_Domain, Independent and
   --  Independent_Components, Ada 2022 for Admission_Policy,
   --  Conflict_Check_Policy and Generate_Deadlines; Ada 83 for the pragmas
   --  of Ada 83 and for any other name. In a source of an earlier edition
   --  such a pragma is not the language's: GNAT takes it as its own.

   function Minimum_Version (Rule : Rules.Rule_Kind) return Ada_Version;
   --  The first edition in which what Rule recommends can be written:
   --  Ada 2005 for Missing_Overriding_Indicator, Ada 2012 for
   --  Use_For_Of_Loop and Use_If_Expression, Ada 95 for
   --  Membership_For_Validity ('Valid) and
   --  Obsolescent_Feature (what is obsolescent since Ada 95 is the language
   --  itself in Ada 83). Ada 83 for the others.

   function Permits (Rule : Rules.Rule_Kind; Filename : String)
     return Boolean;
   --  True unless Filename is written in an edition before
   --  Minimum_Version (Rule).

end Adalang_Analyzer.Language_Versions;
