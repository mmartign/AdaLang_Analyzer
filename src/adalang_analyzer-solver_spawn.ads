--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with GNAT.OS_Lib;

--  How --verify starts a solver for a query. On macOS and Linux, by
--  posix_spawn: GNAT.OS_Lib.Spawn forks first, and a fork of the analyzer,
--  hundreds of megabytes once a project is parsed, costs more than the
--  solver run itself (AWS, --verify: 121 s with it, 73 s without, on
--  macOS). On Windows, where there is no posix_spawn and GNAT.OS_Lib.Spawn
--  does not fork, by GNAT.OS_Lib.Spawn (adalang_analyzer.gpr chooses the
--  body).
package Adalang_Analyzer.Solver_Spawn is

   procedure Spawn
     (Program     : String;
      Args        : GNAT.OS_Lib.Argument_List;
      Output_File : String;
      Success     : out Boolean;
      Return_Code : out Integer);
   --  Runs Program with Args, its standard output and standard error both
   --  written to Output_File, and waits for it. Success is True when it ran
   --  and exited, and then Return_Code is its exit status; a program that a
   --  signal ended is not a success.

end Adalang_Analyzer.Solver_Spawn;
