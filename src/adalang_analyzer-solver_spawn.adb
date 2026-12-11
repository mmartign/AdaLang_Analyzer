--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Interfaces.C;         use Interfaces.C;
with Interfaces.C.Strings; use Interfaces.C.Strings;
with System;
with System.Storage_Elements;

--  The body on macOS and Linux: posix_spawn, which starts the program
--  without copying the analyzer first. The output file is opened here and
--  given to the program as its descriptors 1 and 2, so no open flags of
--  the system are needed.
package body Adalang_Analyzer.Solver_Spawn is

   --  posix_spawn_file_actions_t: a pointer on macOS, 80 bytes with glibc;
   --  this is room for either.
   type File_Actions is array (1 .. 64) of Interfaces.C.long
     with Convention => C;

   function File_Actions_Init (Actions : access File_Actions) return int
     with Import, Convention => C,
          External_Name => "posix_spawn_file_actions_init";

   --  Its status says only whether Actions was initialized, which it was.
   procedure File_Actions_Destroy (Actions : access File_Actions)
     with Import, Convention => C,
          External_Name => "posix_spawn_file_actions_destroy";

   function File_Actions_Add_Dup2
     (Actions : access File_Actions;
      From    : int;
      To      : int) return int
     with Import, Convention => C,
          External_Name => "posix_spawn_file_actions_adddup2";

   function File_Actions_Add_Close
     (Actions : access File_Actions;
      Fd      : int) return int
     with Import, Convention => C,
          External_Name => "posix_spawn_file_actions_addclose";

   function Posix_Spawn
     (Pid     : access int;
      Path    : chars_ptr;
      Actions : access File_Actions;
      Attr    : System.Address;
      Argv    : System.Address;
      Envp    : System.Address) return int
     with Import, Convention => C, External_Name => "posix_spawn";

   function Wait_Pid
     (Pid     : int;
      Status  : access int;
      Options : int) return int
     with Import, Convention => C, External_Name => "waitpid";

   Environ : System.Address
     with Import, Convention => C, External_Name => "environ";

   EINTR : constant := 4;  --  The same on macOS and Linux

   --  signal(2). Its handlers SIG_IGN, 1, and SIG_ERR, all bits set, and the
   --  number of SIGPIPE, 13, are the same on macOS and Linux.
   function Set_Signal
     (Signal  : int;
      Handler : System.Address) return System.Address
     with Import, Convention => C, External_Name => "signal";

   SIGPIPE : constant := 13;
   SIG_IGN : constant System.Address := System'To_Address (1);
   SIG_ERR : constant System.Address :=
     System'To_Address (System.Storage_Elements.Integer_Address'Last);

   procedure Spawn
     (Program     : String;
      Args        : GNAT.OS_Lib.Argument_List;
      Output_File : String;
      Success     : out Boolean;
      Return_Code : out Integer)
   is
      use type GNAT.OS_Lib.File_Descriptor;

      Output  : constant GNAT.OS_Lib.File_Descriptor :=
        GNAT.OS_Lib.Create_File (Output_File, GNAT.OS_Lib.Binary);
      Argv    : chars_ptr_array (0 .. size_t (Args'Length) + 1) :=
        (others => Null_Ptr);
      Actions : aliased File_Actions := (others => 0);
      Pid     : aliased int := 0;
      Status  : aliased int := 0;
      Waited  : int := -1;
      Path    : chars_ptr := Null_Ptr;
   begin
      Success := False;
      Return_Code := -1;

      --  Descriptors 0 to 2 are the analyzer's own; one of them would be
      --  given here only if the analyzer had closed it.
      if Output = GNAT.OS_Lib.Invalid_FD or else Output <= 2 then
         if Output /= GNAT.OS_Lib.Invalid_FD then
            GNAT.OS_Lib.Close (Output);
         end if;
         GNAT.OS_Lib.Spawn
           (Program, Args, Output_File, Success, Return_Code,
            Err_To_Out => True);
         return;
      end if;

      Path := New_String (Program);
      Argv (0) := New_String (Program);
      for Index in Args'Range loop
         Argv (size_t (Index - Args'First + 1)) :=
           New_String (Args (Index).all);
      end loop;

      if File_Actions_Init (Actions'Access) = 0 then
         if File_Actions_Add_Dup2 (Actions'Access, int (Output), 1) = 0
           and then File_Actions_Add_Dup2 (Actions'Access, int (Output), 2) = 0
           and then File_Actions_Add_Close (Actions'Access, int (Output)) = 0
           and then Posix_Spawn
             (Pid'Access, Path, Actions'Access, System.Null_Address,
              Argv (0)'Address, Environ) = 0
         then
            loop
               Waited := Wait_Pid (Pid, Status'Access, 0);
               exit when Waited /= -1 or else GNAT.OS_Lib.Errno /= EINTR;
            end loop;
            --  Exited, not ended by a signal: the low seven bits are 0, and
            --  the exit status is the next byte.
            if Waited = Pid and then Status mod 128 = 0 then
               Return_Code := Integer ((Status / 256) mod 256);
               Success := True;
            end if;
         end if;
         File_Actions_Destroy (Actions'Access);
      end if;

      GNAT.OS_Lib.Close (Output);
      Free (Path);
      for Item of Argv loop
         Free (Item);
      end loop;
   end Spawn;

   procedure Without_Broken_Pipe_Signal is
      Previous : constant System.Address := Set_Signal (SIGPIPE, SIG_IGN);

      procedure Restore is
         use type System.Address;
         Ignored : System.Address;
      begin
         if Previous /= SIG_ERR then
            Ignored := Set_Signal (SIGPIPE, Previous);
         end if;
      end Restore;
   begin
      Write;
      Restore;
   exception
      when others =>
         Restore;
         raise;
   end Without_Broken_Pipe_Signal;

end Adalang_Analyzer.Solver_Spawn;
