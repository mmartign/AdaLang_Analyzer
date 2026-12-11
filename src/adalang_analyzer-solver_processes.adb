--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Finalization;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Unchecked_Deallocation;
with GNAT.Expect;
with GNAT.Regpat;
with Adalang_Analyzer.Solver_Spawn;

package body Adalang_Analyzer.Solver_Processes is

   use Ada.Strings.Unbounded;
   use type GNAT.Expect.Expect_Match;

   --  Printed after the output of each query, by (echo): Z3 prints it as it
   --  is, CVC5 between quotes.
   End_Mark : constant String := "adalang-analyzer-end-of-query";

   --  What follows each query: the mark, then the reset.
   Query_End : constant String :=
     "(echo """ & End_Mark & """)" & ASCII.LF & "(reset)" & ASCII.LF;

   --  The line of the mark, from the quote before it if there is one.
   --  (GNAT.Regpat takes a line feed written \n, not as it is.)
   End_Pattern : constant GNAT.Regpat.Pattern_Matcher :=
     GNAT.Regpat.Compile ("""?" & End_Mark & "[^\n]*\n");

   --  A process that has answered this many queries is replaced by a new
   --  one, so that what a solver keeps from query to query, memory it does
   --  not give back, stays bounded.
   Max_Answers : constant := 1_000;

   type Descriptor_Access is access GNAT.Expect.Process_Descriptor;

   procedure Free is new Ada.Unchecked_Deallocation
     (GNAT.Expect.Process_Descriptor, Descriptor_Access);

   type Process is record
      Key        : Unbounded_String;
      Descriptor : Descriptor_Access;
      Answers    : Natural := 0;
   end record;

   package Process_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Process);

   Processes : Process_Vectors.Vector;

   --  For each solver program: True once a process of it has answered,
   --  False once one failed before any had. One that fails then is not
   --  started again: on this host, its processes cannot be kept.
   package Program_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Boolean,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   Programs : Program_Maps.Map;

   function Key_Of
     (Program : String;
      Args    : GNAT.OS_Lib.Argument_List) return String
   is
      Key : Unbounded_String := To_Unbounded_String (Program);
   begin
      for Arg of Args loop
         Append (Key, ASCII.NUL & Arg.all);
      end loop;
      return To_String (Key);
   end Key_Of;

   --  Ends the process at Index (GNAT.Expect.Close kills it and waits for
   --  it) and forgets it.
   procedure Stop (Index : Positive) is
      Descriptor : Descriptor_Access := Processes (Index).Descriptor;
   begin
      Processes.Delete (Index);
      GNAT.Expect.Close (Descriptor.all);
      Free (Descriptor);
   end Stop;

   --  The index of the process that runs Program with Args, started first
   --  if none does, or 0 if none could be started.
   function Process_For
     (Program : String;
      Args    : GNAT.OS_Lib.Argument_List) return Natural
   is
      Key : constant String := Key_Of (Program, Args);
   begin
      for Index in Processes.First_Index .. Processes.Last_Index loop
         if Processes (Index).Key = Key then
            if Processes (Index).Answers < Max_Answers then
               return Index;
            end if;
            Stop (Index);
            exit;
         end if;
      end loop;

      declare
         Descriptor : Descriptor_Access := new GNAT.Expect.Process_Descriptor;
      begin
         GNAT.Expect.Non_Blocking_Spawn
           (Descriptor.all, Program, Args,
            Buffer_Size => 0,  --  Everything it prints, however long
            Err_To_Out  => True);
         Processes.Append
           ((Key => To_Unbounded_String (Key), Descriptor => Descriptor,
             Answers => 0));
         return Processes.Last_Index;
      exception
         when others =>
            Free (Descriptor);
            return 0;
      end;
   end Process_For;

   procedure Ask
     (Program    : String;
      Args       : GNAT.OS_Lib.Argument_List;
      Query      : String;
      Patience   : Positive;
      First_Line : out Unbounded_String;
      Result     : out Outcome)
   is
      Known  : constant Program_Maps.Cursor := Programs.Find (Program);
      Proven : constant Boolean :=
        Program_Maps.Has_Element (Known) and then Programs (Known);
      Index  : Natural;

      --  The process at Index did not end the query: it is stopped. If no
      --  process of Program ever answered, none is started again.
      procedure Give_Up is
      begin
         Stop (Index);
         if Proven then
            Result := Not_Answered;
         else
            Programs.Include (Program, False);
            Result := Not_Started;
         end if;
      end Give_Up;
   begin
      First_Line := Null_Unbounded_String;
      Result := Not_Started;
      if Program_Maps.Has_Element (Known) and then not Proven then
         return;
      end if;

      Index := Process_For (Program, Args);
      if Index = 0 then
         Programs.Include (Program, False);
         return;
      end if;

      declare
         Descriptor : constant Descriptor_Access :=
           Processes (Index).Descriptor;
         Matched    : GNAT.Regpat.Match_Array (0 .. 0);
         Code       : GNAT.Expect.Expect_Match;

         procedure Write is
         begin
            GNAT.Expect.Send
              (Descriptor.all, Query & Query_End, Add_LF => False);
         end Write;

         procedure Send is new Solver_Spawn.Without_Broken_Pipe_Signal
           (Write);
      begin
         Send;
         GNAT.Expect.Expect
           (Descriptor.all, Code, End_Pattern, Matched, Timeout => Patience);
         if Code = 1 then
            declare
               --  From the first character the process printed for the
               --  query to the end of the mark's line.
               Output   : constant String :=
                 GNAT.Expect.Expect_Out (Descriptor.all);
               Before   : constant String :=
                 Output (Output'First .. Matched (0).First - 1);
               Line_End : constant Natural :=
                 Ada.Strings.Fixed.Index (Before, (1 => ASCII.LF));
            begin
               First_Line := To_Unbounded_String
                 (if Line_End = 0 then Before
                  else Before (Before'First .. Line_End - 1));
            end;
            Processes.Reference (Index).Answers :=
              Processes (Index).Answers + 1;
            Programs.Include (Program, True);
            Result := Answered;
         else
            Give_Up;  --  Not ended in time
         end if;
      exception
         when others =>  --  GNAT.Expect.Process_Died, above all
            Give_Up;
      end;
   end Ask;

   --  Ends the processes when the analyzer ends.
   type Stopper is new Ada.Finalization.Limited_Controlled with null record;

   overriding procedure Finalize (Object : in out Stopper);

   overriding procedure Finalize (Object : in out Stopper) is
      pragma Unreferenced (Object);
   begin
      while not Processes.Is_Empty loop
         Stop (Processes.Last_Index);
      end loop;
   end Finalize;

   Processes_Stopper : Stopper;
   pragma Unreferenced (Processes_Stopper);

end Adalang_Analyzer.Solver_Processes;
