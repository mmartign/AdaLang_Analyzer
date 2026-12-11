--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Adalang_Analyzer.Rules;

--  Which findings a run reports, by where they are: --scope for every
--  check, --style-scope in addition for the checks of the style profile
--  (Rules.Style_Rules). A scope is a list of items, and a finding is in it
--  when one of them holds:
--
--    all            everywhere (the default)
--    changed-lines  on a line added or changed since --changed-since
--    changed-files  in a file added or changed since --changed-since
--    ada95, ada2005, ada2012, ada2022
--                   in a source of that edition of Ada or a later one
--                   (Language_Versions)
--
--  So "--style-scope=ada2012,changed-lines" keeps the style findings in
--  sources of Ada 2012 and later, and on the changed lines of the older
--  ones. A finding out of scope is not reported, is not counted, does not
--  make the run fail and is not written to --write-baseline; the report
--  states how many there were.
--
--  The changes are those of the work tree, uncommitted ones and files git
--  does not track yet included, against the commit where the history of
--  HEAD and of the --changed-since revision meet (git merge-base): for a
--  branch, what it changed since it left the revision, whatever the
--  revision did after. git is run in the current directory.
package Adalang_Analyzer.Change_Scope is

   procedure Set_Changed_Since (Revision : String);
   --  The revision --changed-since names.

   function Changed_Since return String;
   --  The revision --changed-since names, or "".

   procedure Parse_Scope
     (Text : String; For_Style : Boolean; Valid : out Boolean);
   --  Reads the comma-separated items of --scope (For_Style False) or
   --  --style-scope (For_Style True); Valid is False when an item is not
   --  one of those above, and an error has been printed.

   function Scope_Image (For_Style : Boolean) return String;
   --  The items of --scope or --style-scope, comma-separated, as given;
   --  "all" when none was given.

   function Needs_Changes return Boolean;
   --  True when an item of either scope is about changes.

   procedure Load_Changes (Success : out Boolean);
   --  Runs git to find the changes since Changed_Since. On failure prints
   --  why to standard error. Needs a revision; does nothing when no scope
   --  needs the changes.

   function Base_Commit return String;
   --  The commit the changes are measured from, once loaded; or "".

   function Changed_File_Count return Natural;
   --  The number of files the changes touch, once loaded.

   function In_Scope
     (Rule : Rules.Rule_Kind; Filename : String; Line : Natural)
      return Boolean;
   --  True when a finding of Rule at Line of Filename is to be reported.

   Out_Of_Scope_Findings : Natural := 0;
   --  The findings In_Scope left out, counted by Report.

end Adalang_Analyzer.Change_Scope;
