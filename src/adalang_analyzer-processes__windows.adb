--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Interfaces.C;
with System;

--  Windows. A worker keeps a handle of its parent from its start: the
--  handle tells that this very process has ended, even when another takes
--  its id.
package body Adalang_Analyzer.Processes is

   use type Interfaces.C.int;
   use type Interfaces.Unsigned_32;
   use type System.Address;

   subtype DWORD is Interfaces.Unsigned_32;

   SYNCHRONIZE                       : constant DWORD := 16#0010_0000#;
   PROCESS_QUERY_LIMITED_INFORMATION : constant DWORD := 16#0000_1000#;
   WAIT_OBJECT_0                     : constant DWORD := 0;
   STILL_ACTIVE                      : constant DWORD := 259;
   ERROR_ACCESS_DENIED               : constant DWORD := 5;
   ERROR_INVALID_PARAMETER           : constant DWORD := 87;

   function Open_Process
     (Desired_Access : DWORD;
      Inherit_Handle : Interfaces.C.int;
      Process_Id     : DWORD) return System.Address
     with Import, Convention => Stdcall, External_Name => "OpenProcess";

   function Wait_For_Single_Object
     (Handle       : System.Address;
      Milliseconds : DWORD) return DWORD
     with Import, Convention => Stdcall,
          External_Name => "WaitForSingleObject";

   function Get_Exit_Code_Process
     (Handle    : System.Address;
      Exit_Code : access DWORD) return Interfaces.C.int
     with Import, Convention => Stdcall,
          External_Name => "GetExitCodeProcess";

   function Close_Handle (Handle : System.Address) return Interfaces.C.int
     with Import, Convention => Stdcall, External_Name => "CloseHandle";

   function Get_Last_Error return DWORD
     with Import, Convention => Stdcall, External_Name => "GetLastError";

   Parent      : System.Address := System.Null_Address;
   Parent_Gone : Boolean := False;

   procedure Watch_Parent (Pid : Integer) is
   begin
      if Pid <= 0 then
         return;
      end if;
      Parent := Open_Process (SYNCHRONIZE, 0, DWORD (Pid));
      --  No process has the id: the parent ended before this one looked.
      --  Any other failure leaves Parent_Ended False: this process cannot
      --  tell, and goes on.
      Parent_Gone := Parent = System.Null_Address
        and then Get_Last_Error = ERROR_INVALID_PARAMETER;
   end Watch_Parent;

   function Parent_Ended return Boolean is
   begin
      if Parent = System.Null_Address then
         return Parent_Gone;
      end if;
      return Wait_For_Single_Object (Parent, 0) = WAIT_OBJECT_0;
   end Parent_Ended;

   function Running (Pid : Integer) return Boolean is
      Handle    : System.Address;
      Exit_Code : aliased DWORD := 0;
      Known     : Interfaces.C.int;
      Closed    : Interfaces.C.int;
      pragma Unreferenced (Closed);
   begin
      if Pid <= 0 then
         return False;
      end if;
      Handle :=
        Open_Process (PROCESS_QUERY_LIMITED_INFORMATION, 0, DWORD (Pid));
      if Handle = System.Null_Address then
         return Get_Last_Error = ERROR_ACCESS_DENIED;
      end if;
      Known := Get_Exit_Code_Process (Handle, Exit_Code'Access);
      Closed := Close_Handle (Handle);
      return Known = 0 or else Exit_Code = STILL_ACTIVE;
   end Running;

end Adalang_Analyzer.Processes;
