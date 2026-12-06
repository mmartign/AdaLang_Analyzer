--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Adalang_Analyzer.Project_Files;

--  The views of Rational Apex and ApexAda subsystems, named on the command
--  line with --apex-view (analyzed) and --apex-import (read for name
--  resolution only). A view is a directory of a subsystem, such as
--  util.ss/main.wrk, whose Ada sources Apex names after their units:
--  counters.1.ada for a specification, counters.2.ada for a body. The
--  files in which Apex records a view's switches and imports are not read.
package Adalang_Analyzer.Apex_Views is

   View_Error : exception;

   function Sources
     (View : String) return Project_Files.File_Name_Vectors.Vector;
   --  The Ada sources of the view directory View: the files whose names
   --  end in ".ada", in any case, in View and its subdirectories, in the
   --  order of their path names. A file or subdirectory whose name begins
   --  with a dot is left out: Apex keeps what it compiles in .Rational. A
   --  directory reached twice through symbolic links is read once. Raises
   --  View_Error, with a message for the user, when View is not a
   --  directory, or is a subsystem (*.ss) rather than one of its views.

end Adalang_Analyzer.Apex_Views;
