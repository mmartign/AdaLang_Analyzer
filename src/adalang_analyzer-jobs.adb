--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Command_Line;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;

with GNAT.OS_Lib;

with Adalang_Analyzer.Config;
with Adalang_Analyzer.Job_Records;
with Adalang_Analyzer.Proof_Obligations;
with Adalang_Analyzer.Report;
with Adalang_Analyzer.VC_Prover;

package body Adalang_Analyzer.Jobs is

   package Proof renames Adalang_Analyzer.Proof_Obligations;
   package Records renames Adalang_Analyzer.Job_Records;
   use type GNAT.OS_Lib.Process_Id;
   use type GNAT.OS_Lib.String_Access;
   use type Records.Entry_Kind;

   package Pid_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => GNAT.OS_Lib.Process_Id);

   package Index_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Positive);

   Run_Directory : Unbounded_String;
   Workers       : Pid_Vectors.Vector;

   function Image (Value : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (Value), Ada.Strings.Left));

   function Path (Directory, Name : String) return String is
     (Ada.Directories.Compose (Directory, Name));

   function List_Path (Directory : String) return String is
     (Path (Directory, "files.txt"));

   function Claim_Path (Directory : String; Index : Positive) return String is
     (Path (Directory, "claim-" & Image (Index)));

   function Record_Path (Directory : String; Index : Positive) return String
   is (Path (Directory, "record-" & Image (Index)));

   --  The analyzer's own executable, or "" when the command it was started
   --  with does not tell.
   function Own_Executable return String is
      Command : constant String := Ada.Command_Line.Command_Name;
      Located : GNAT.OS_Lib.String_Access;
   begin
      if Ada.Strings.Fixed.Index (Command, "/") > 0
        or else Ada.Strings.Fixed.Index (Command, "\") > 0
      then
         return GNAT.OS_Lib.Normalize_Pathname (Command);
      end if;
      Located := GNAT.OS_Lib.Locate_Exec_On_Path (Command);
      if Located = null then
         return "";
      end if;
      declare
         Result : constant String :=
           GNAT.OS_Lib.Normalize_Pathname (Located.all);
      begin
         GNAT.OS_Lib.Free (Located);
         return Result;
      end;
   end Own_Executable;

   --  The directory of temporary files: TMPDIR, TMP or TEMP, else /tmp,
   --  else the current directory. GNAT.OS_Lib.Create_Temp_File creates its
   --  files in the current directory, which is often the analyzed project.
   function Temporary_Root return String is
      function Value_Of (Name : String) return String is
         Value : GNAT.OS_Lib.String_Access := GNAT.OS_Lib.Getenv (Name);
      begin
         return Text : constant String := Value.all do
            GNAT.OS_Lib.Free (Value);
         end return;
      end Value_Of;

      TMPDIR : constant String := Value_Of ("TMPDIR");
      TMP    : constant String := Value_Of ("TMP");
      TEMP   : constant String := Value_Of ("TEMP");
   begin
      if GNAT.OS_Lib.Is_Directory (TMPDIR) then
         return TMPDIR;
      elsif GNAT.OS_Lib.Is_Directory (TMP) then
         return TMP;
      elsif GNAT.OS_Lib.Is_Directory (TEMP) then
         return TEMP;
      elsif GNAT.OS_Lib.Is_Directory ("/tmp") then
         return "/tmp";
      else
         return GNAT.OS_Lib.Normalize_Pathname (".");
      end if;
   end Temporary_Root;

   --  A new directory for the run, or "" when none could be made. Its name
   --  holds the id of the process; one left by an earlier process of the
   --  same id is passed over. A directory that is not this run's is never
   --  used: one made by another between the test and the creation makes
   --  the creation fail.
   function New_Directory return String is
      Root : constant String := Temporary_Root;
      Id   : constant String :=
        Ada.Strings.Fixed.Trim
          (GNAT.OS_Lib.Pid_To_Integer
             (GNAT.OS_Lib.Current_Process_Id)'Image,
           Ada.Strings.Both);
   begin
      for Attempt in 1 .. 100 loop
         declare
            Directory : constant String :=
              GNAT.OS_Lib.Normalize_Pathname
                ("adalang-jobs-" & Id & "-" &
                 Ada.Strings.Fixed.Trim (Attempt'Image, Ada.Strings.Both),
                 Root);
         begin
            if not Ada.Directories.Exists (Directory) then
               Ada.Directories.Create_Directory (Directory);
               return Directory;
            end if;
         end;
      end loop;
      return "";
   exception
      when others =>
         return "";
   end New_Directory;

   procedure Start
     (Count   : Positive;
      Files   : Project_Files.File_Name_Vectors.Vector;
      Started : out Boolean)
   is
      Program   : constant String := Own_Executable;
      Directory : constant String :=
        (if Program = "" then "" else New_Directory);
      List      : Ada.Text_IO.File_Type;
      Arguments : GNAT.OS_Lib.Argument_List
        (1 .. Ada.Command_Line.Argument_Count + 1);
   begin
      Started := False;
      if Directory = "" then
         return;
      end if;
      Run_Directory := To_Unbounded_String (Directory);

      Ada.Text_IO.Create (List, Ada.Text_IO.Out_File, List_Path (Directory));
      for F of Files loop
         Ada.Text_IO.Put_Line (List, F);
      end loop;
      Ada.Text_IO.Close (List);

      --  First, so that it is an option whatever the arguments after it.
      Arguments (1) := new String'(Worker_Option & Directory);
      for Index in 1 .. Ada.Command_Line.Argument_Count loop
         Arguments (Index + 1) :=
           new String'(Ada.Command_Line.Argument (Index));
      end loop;
      for Worker in 1 .. Count loop
         declare
            Pid : constant GNAT.OS_Lib.Process_Id :=
              GNAT.OS_Lib.Non_Blocking_Spawn
                (Program_Name => Program,
                 Args         => Arguments,
                 Output_File  =>
                   Path (Directory, "worker-" & Image (Worker) & ".log"),
                 Err_To_Out   => True);
         begin
            if Pid /= GNAT.OS_Lib.Invalid_Pid then
               Workers.Append (Pid);
            end if;
         end;
      end loop;
      for Item of Arguments loop
         GNAT.OS_Lib.Free (Item);
      end loop;
      Started := not Workers.Is_Empty;
      if not Started then
         Ada.Directories.Delete_Tree (Directory);
      end if;
   exception
      when others =>
         if Ada.Text_IO.Is_Open (List) then
            Ada.Text_IO.Close (List);
         end if;
         Started := not Workers.Is_Empty;
   end Start;

   function Same_Files
     (Directory : String;
      Files     : Project_Files.File_Name_Vectors.Vector) return Boolean
   is
      List  : Ada.Text_IO.File_Type;
      Index : Natural := 0;
      Same  : Boolean := True;
   begin
      Ada.Text_IO.Open (List, Ada.Text_IO.In_File, List_Path (Directory));
      while Same and then not Ada.Text_IO.End_Of_File (List) loop
         Index := Index + 1;
         Same := Index <= Natural (Files.Length)
           and then Ada.Text_IO.Get_Line (List) = Files (Index);
      end loop;
      Ada.Text_IO.Close (List);
      return Same and then Index = Natural (Files.Length);
   exception
      when others =>
         if Ada.Text_IO.Is_Open (List) then
            Ada.Text_IO.Close (List);
         end if;
         return False;
   end Same_Files;

   --  The indexes of Files, the largest file first: a large source left to
   --  the end would be analyzed while the other workers wait.
   function Claim_Order
     (Files : Project_Files.File_Name_Vectors.Vector)
      return Index_Vectors.Vector
   is
      type Size_Array is array (1 .. Natural (Files.Length)) of
        Long_Long_Integer;
      Sizes  : Size_Array := (others => 0);
      Result : Index_Vectors.Vector;

      function Before (Left, Right : Positive) return Boolean is
        (Sizes (Left) > Sizes (Right)
         or else (Sizes (Left) = Sizes (Right) and then Left < Right));

      package Sorting is new Index_Vectors.Generic_Sorting ("<" => Before);
   begin
      for Index in Sizes'Range loop
         begin
            Sizes (Index) :=
              Long_Long_Integer (Ada.Directories.Size (Files (Index)));
         exception
            when others =>
               Sizes (Index) := 0;
         end;
         Result.Append (Index);
      end loop;
      Sorting.Sort (Result);
      return Result;
   end Claim_Order;

   function Claim (Directory : String; Index : Positive) return Boolean is
      use type GNAT.OS_Lib.File_Descriptor;
      FD : constant GNAT.OS_Lib.File_Descriptor :=
        GNAT.OS_Lib.Create_New_File
          (Claim_Path (Directory, Index), GNAT.OS_Lib.Binary);
   begin
      if FD = GNAT.OS_Lib.Invalid_FD then
         return False;
      end if;
      GNAT.OS_Lib.Close (FD);
      return True;
   end Claim;

   procedure Work
     (Directory : String;
      Files     : Project_Files.File_Name_Vectors.Vector;
      Ctx       : Libadalang.Analysis.Analysis_Context;
      Process   : File_Processor) is
   begin
      for Index of Claim_Order (Files) loop
         if Claim (Directory, Index) then
            Records.Clear;
            Records.Recording := True;
            Process (Files (Index), Ctx);
            Records.Recording := False;
            Records.Save (Record_Path (Directory, Index));
         end if;
      end loop;
   end Work;

   --  Waits for the workers to end. A worker that ended with an error left
   --  the sources it had not written a record of to the run; its log in
   --  the directory of the run tells why, and -v names the sources.
   procedure Wait_For_Workers is
      Pid      : GNAT.OS_Lib.Process_Id;
      Success  : Boolean;
      Running  : Natural := Natural (Workers.Length);
      Attempts : Natural := 0;
   begin
      while Running > 0 loop
         GNAT.OS_Lib.Wait_Process (Pid, Success);
         if Pid = GNAT.OS_Lib.Invalid_Pid then
            --  No process left to wait for, or the wait was interrupted.
            Attempts := Attempts + 1;
            exit when Attempts > 3;
         elsif Workers.Contains (Pid) then
            Running := Running - 1;
            if not Success then
               Config.Log_Verbose
                 ("--jobs: a worker ended with an error (process" &
                  Integer'Image (GNAT.OS_Lib.Pid_To_Integer (Pid)) & ")");
            end if;
         end if;
      end loop;
   end Wait_For_Workers;

   type Kind_And_Status is record
      Kind   : Proof.Obligation_Kind;
      Status : Proof.Obligation_Status;
   end record;

   package State_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Kind_And_Status,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   --  Whether registering the obligations of the record loaded would raise:
   --  the analysis of the source would have raised where it registered one,
   --  and may have handled it, which the record cannot tell.
   function Would_Raise return Boolean is
      Registered : State_Maps.Map;
   begin
      for Index in 1 .. Records.Length loop
         declare
            Item   : constant Records.Job_Entry := Records.Element (Index);
         begin
            if Item.Kind = Records.Obligation then
               declare
                  Id     : constant String := Records.Text (Item, 1);
                  Kind   : constant Proof.Obligation_Kind :=
                    Proof.Obligation_Kind'Val (Item.Numbers (1));
                  Status : constant Proof.Obligation_Status :=
                    Proof.Obligation_Status'Val (Item.Numbers (2));
                  Final  : constant Boolean := Item.Numbers (6) = 1;
                  Known  : Kind_And_Status;
                  Found  : Boolean := True;
               begin
                  if Registered.Contains (Id) then
                     Known := Registered.Element (Id);
                  elsif Proof.Find (Id) /= 0 then
                     Known :=
                       (Kind   => Proof.Element (Proof.Find (Id)).Kind,
                        Status => Proof.Element (Proof.Find (Id)).Status);
                  else
                     Found := False;
                     Registered.Insert (Id, (Kind, Status));
                  end if;
                  if Found then
                     declare
                        use type Proof.Merge_Action;
                        Action : constant Proof.Merge_Action :=
                          Proof.Merge_Of
                            (Known.Kind, Known.Status, Kind, Status, Final);
                     begin
                        if Action in Proof.Conflicting_Kind
                                   | Proof.Contradictory
                        then
                           return True;
                        elsif Action = Proof.Replace then
                           Registered.Include (Id, (Known.Kind, Status));
                        end if;
                     end;
                  end if;
               end;
            end if;
         end;
      end loop;
      return False;
   end Would_Raise;

   --  The record loaded, through the procedures its entries were recorded
   --  in place of.
   procedure Replay is
      use Records;
   begin
      for Index in 1 .. Records.Length loop
         declare
            Item : constant Job_Entry := Records.Element (Index);
         begin
            case Item.Kind is
               when Finding =>
                  Report.Report_Recorded_Finding (Item);
               when Obligation | Obligation_Subject | Obligation_Position =>
                  Proof.Replay (Item);
               when Verbose_Line =>
                  Config.Log_Verbose (Text (Item, 1));
               when Verbose_Once =>
                  Config.Replay_Once (Text (Item, 1), Warning => False);
               when Warning_Once =>
                  Config.Replay_Once (Text (Item, 1), Warning => True);
               when Error_Line =>
                  Ada.Text_IO.Put_Line
                    (Ada.Text_IO.Standard_Error, Text (Item, 1));
               when Failure =>
                  Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
               when Counted =>
                  Report.Source_File_Count := Report.Source_File_Count + 1;
                  Report.Record_Analyzed_File (Text (Item, 1));
               when Skipped_Node =>
                  Report.Skipped_Nodes := Report.Skipped_Nodes + 1;
               when Solver_Query =>
                  VC_Prover.Replay_Query (Item);
            end case;
         end;
      end loop;
   end Replay;

   procedure Finish
     (Files   : Project_Files.File_Name_Vectors.Vector;
      Ctx     : Libadalang.Analysis.Analysis_Context;
      Process : File_Processor)
   is
      Directory : constant String := To_String (Run_Directory);
      Loaded    : Boolean;
   begin
      Wait_For_Workers;
      for Index in 1 .. Natural (Files.Length) loop
         Records.Load (Record_Path (Directory, Index), Loaded);
         if not Loaded then
            Config.Log_Verbose
              ("--jobs: no record of " & Files (Index) &
               ", analyzed by the run");
            Process (Files (Index), Ctx);
         elsif Would_Raise then
            Config.Log_Verbose
              ("--jobs: the record of " & Files (Index) &
               " contradicts a proof result, analyzed by the run");
            Process (Files (Index), Ctx);
         else
            begin
               Replay;
            exception
               when Exc : others =>
                  Ada.Text_IO.Put_Line
                    (Ada.Text_IO.Standard_Error,
                     "Error processing " & Files (Index) & ": " &
                     Ada.Exceptions.Exception_Message (Exc));
                  Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
            end;
         end if;
      end loop;
      Records.Clear;
      begin
         Ada.Directories.Delete_Tree (Directory);
      exception
         when others =>
            Config.Log_Verbose ("--jobs: could not remove " & Directory);
      end;
   end Finish;

end Adalang_Analyzer.Jobs;
