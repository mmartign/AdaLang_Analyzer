--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Strings.Unbounded;

--  What the analysis of one source did to the run, in the order it did it,
--  for --jobs: a worker process analyzes a source with Recording set, and
--  every place that would change what the run reports adds an entry here
--  instead (a finding, a proof obligation, a diagnostic line, a solver
--  query, a counter). The run then replays the entries of each source, in
--  the order of the sources, through the same procedures a run of one
--  process calls (see Adalang_Analyzer.Jobs). This package depends on no
--  other of the analyzer, so that each of them can record.
package Adalang_Analyzer.Job_Records is

   type Entry_Kind is
     (Finding,
      --  Report.Report_Violation_At: Texts 1 to 5 the file, message,
      --  explanation, evidence and the text of the line as it was read;
      --  Numbers 1 to 4 the line, column, caret width and the position of
      --  the rule.
      Obligation,
      --  Proof_Obligations.Register_At: Texts 1 to 11 the identifier,
      --  file, operation, assumptions, abstract state, explanation,
      --  imprecision source, reason code, blocking expression, inline path
      --  and configuration; Numbers 1 to 6 the positions of the kind,
      --  status and method, the line, the column, and 1 if Final.
      Obligation_Subject,
      --  Proof_Obligations.Set_Subject: Texts 1 and 2 the identifier and
      --  the file of the subject; Numbers 1 and 2 its line and column.
      Obligation_Position,
      --  Proof_Obligations.Set_Position: Text 1 the identifier; Numbers 1
      --  and 2 the line and column.
      Verbose_Line,
      --  Config.Log_Verbose, when it prints: Text 1 the message.
      Verbose_Once,
      --  Config.Log_Verbose_Once: Text 1 the message, canonical.
      Warning_Once,
      --  Config.Report_Recoverable_Failure_Once: Text 1 the warning,
      --  canonical.
      Error_Line,
      --  A line the analysis of a source writes to standard error: Text 1.
      Failure,
      --  The analysis of a source sets the exit status to Failure.
      Counted,
      --  The source is counted as analyzed: Text 1 its name.
      Skipped_Node,
      --  Checks.Note_Skipped_Check counts a node.
      Solver_Query);
      --  VC_Prover.Query: Text 1 the key of the query; Numbers 1 to 4: 1
      --  if negated, the position of the answer, and the solver runs and
      --  the runs stopped by the time limit that obtained it.

   Text_Count   : constant := 11;
   Number_Count : constant := 6;

   type Text_Array is
     array (1 .. Text_Count) of Ada.Strings.Unbounded.Unbounded_String;
   type Number_Array is array (1 .. Number_Count) of Long_Long_Integer;

   type Job_Entry is record
      Kind    : Entry_Kind := Error_Line;
      Texts   : Text_Array;
      Numbers : Number_Array := (others => 0);
   end record;

   Recording : Boolean := False;
   --  Set while a worker analyzes a source: the places that record add an
   --  entry and change nothing else.

   procedure Add
     (Kind    : Entry_Kind;
      Texts   : Text_Array := (others => <>);
      Numbers : Number_Array := (others => 0));

   function "+" (Text : String) return Ada.Strings.Unbounded.Unbounded_String
     renames Ada.Strings.Unbounded.To_Unbounded_String;

   procedure Clear;
   --  Removes the entries.

   function Length return Natural;

   function Element (Index : Positive) return Job_Entry;

   function Text (Item : Job_Entry; Index : Positive) return String;

   procedure Save (Path : String);
   --  Writes the entries to Path: to another file first, renamed Path once
   --  written, so that Path is there only whole.

   procedure Load (Path : String; Success : out Boolean);
   --  Replaces the entries with those Save wrote to Path. Success is False,
   --  and there are no entries, if Path is not there or not read whole.

end Adalang_Analyzer.Job_Records;
