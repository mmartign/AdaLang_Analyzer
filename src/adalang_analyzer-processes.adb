--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Interfaces.C;

with GNAT.OS_Lib;

--  macOS and Linux. A process whose parent ends gets another parent (init,
--  launchd or a subreaper), so getppid tells that the parent has ended
--  without asking about a process id that another process may reuse.
package body Adalang_Analyzer.Processes is

   use type Interfaces.C.int;

   function Get_Parent_Id return Interfaces.C.int
     with Import, Convention => C, External_Name => "getppid";

   function Kill
     (Pid    : Interfaces.C.int;
      Signal : Interfaces.C.int) return Interfaces.C.int
     with Import, Convention => C, External_Name => "kill";

   --  kill's errno for a process that runs and that this one may not
   --  signal: 1 on macOS and on Linux.
   EPERM : constant := 1;

   Parent : Interfaces.C.int := 0;

   procedure Watch_Parent (Pid : Integer) is
   begin
      Parent := Interfaces.C.int (Pid);
   end Watch_Parent;

   function Parent_Ended return Boolean is
     (Parent > 0 and then Get_Parent_Id /= Parent);

   function Running (Pid : Integer) return Boolean is
   begin
      --  kill with 0 or a negative id signals a group of processes.
      if Pid <= 0 then
         return False;
      end if;
      --  Signal 0 sends nothing: kill only checks the process.
      return Kill (Interfaces.C.int (Pid), 0) = 0
        or else GNAT.OS_Lib.Errno = EPERM;
   end Running;

end Adalang_Analyzer.Processes;
