--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Strings.Unbounded;
with GNAT.OS_Lib;

--  Solvers kept running for the queries of a --verify run. A solver started
--  for each query takes longer to start than to answer many of them: one
--  process per solver and set of options answers query after query, read
--  from its standard input. A (reset) after each query gives the next one
--  the solver as it started, and its limits afresh: Z3 and CVC5 count the
--  time and the steps of each query after a reset as they count those of a
--  process of its own, and answer the same.
--
--  The processes are started with GNAT.Expect, on every host. A process
--  that ends, or does not finish a query in the time it is given, is
--  stopped, and the next query starts another. If none can be started, or
--  one fails before it ever answered, the caller starts a solver for each
--  query from then on, as releases before did.
--
--  Nothing stops the processes when the analyzer ends: its ends of their
--  pipes close with it, none of them is inherited by another solver, and a
--  solver that reads the end of its input ends. (Closing them from a
--  library-level Finalize raised Program_Error on Windows at the end of
--  every --verify run.)
package Adalang_Analyzer.Solver_Processes is

   type Outcome is
     (Answered,
      --  The solver printed its output for the query: First_Line is the
      --  first line of it, as the solver printed it.
      Not_Answered,
      --  The process ended, or did not finish the query in time: it was
      --  stopped, and nothing is known of the query.
      Not_Started);
      --  No process runs the solver: the caller runs it otherwise.

   procedure Ask
     (Program    : String;
      Args       : GNAT.OS_Lib.Argument_List;
      Query      : String;
      Patience   : Positive;
      First_Line : out Ada.Strings.Unbounded.Unbounded_String;
      Result     : out Outcome);
   --  Gives Query, the SMT-LIB text of a whole query, to the process that
   --  runs Program with Args, started first if none does, and waits at most
   --  Patience milliseconds for its output.

end Adalang_Analyzer.Solver_Processes;
