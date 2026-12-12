--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

--  Whether a process still runs, for --jobs: a worker ends when the run
--  that started it has ended, and a run deletes the directories of runs
--  that ended without deleting their own (see Adalang_Analyzer.Jobs). On
--  macOS and Linux, by getppid and kill; on Windows, by a handle of the
--  process (adalang_analyzer.gpr chooses the body).
package Adalang_Analyzer.Processes is

   procedure Watch_Parent (Pid : Integer);
   --  Notes Pid, the id of the process that started this one, as the one
   --  Parent_Ended tells about.

   function Parent_Ended return Boolean;
   --  Whether the process Watch_Parent noted has ended. False before
   --  Watch_Parent, and False when this process cannot tell.

   function Running (Pid : Integer) return Boolean;
   --  Whether a process of id Pid runs. A process this one may not look at
   --  (another user's) is taken to run; an id that is not positive names
   --  none.

end Adalang_Analyzer.Processes;
