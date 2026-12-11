--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

--  The body on Windows, which has no posix_spawn: GNAT.OS_Lib.Spawn starts
--  a process there without a fork.
package body Adalang_Analyzer.Solver_Spawn is

   procedure Spawn
     (Program     : String;
      Args        : GNAT.OS_Lib.Argument_List;
      Output_File : String;
      Success     : out Boolean;
      Return_Code : out Integer) is
   begin
      GNAT.OS_Lib.Spawn
        (Program, Args, Output_File, Success, Return_Code,
         Err_To_Out => True);
   end Spawn;

   procedure Without_Broken_Pipe_Signal is
   begin
      Write;
   end Without_Broken_Pipe_Signal;

end Adalang_Analyzer.Solver_Spawn;
