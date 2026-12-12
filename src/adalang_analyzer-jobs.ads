--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Libadalang.Analysis;

with Adalang_Analyzer.Project_Files;

--  --jobs=N: the sources of a run analyzed by N worker processes, and
--  reported as a run of one process reports them.
--
--  A worker is the analyzer started again with the arguments of the run
--  and Worker_Option, which names a directory of the run's own. It finds
--  the same sources and builds the same summaries, then takes the sources
--  one at a time, the largest first, each by creating a file in the
--  directory that only one process can create. It analyzes a source with
--  Job_Records.Recording set, and writes what the analysis did (findings,
--  proof obligations, diagnostics, solver queries, counters) to the
--  directory; it reports nothing itself.
--
--  The run builds its summaries while the workers analyze, waits for them,
--  then replays the records of the sources in the order of the sources,
--  through the procedures that a run of one process calls: what is
--  reported, and in which order, is what that run reports. A source with
--  no record (its worker ended before writing it), or whose record would
--  raise what the analysis of the source would have handled (two results
--  of one proof obligation that contradict each other), the run analyzes
--  itself, in its place. The passes over the whole program (generic
--  instances, cycles, clones) then run in the run itself, as before.
--
--  A run that is killed leaves its workers to themselves: they end at the
--  next source or solver query (Leave_If_Orphaned). A run that is
--  interrupted with its workers (Ctrl-C) leaves its directory: the next
--  run with --jobs deletes it.
package Adalang_Analyzer.Jobs is

   Worker_Option : constant String := "--jobs-worker=";

   type File_Processor is access procedure
     (Filename : String; Ctx : Libadalang.Analysis.Analysis_Context);
   --  The analysis of one source: CLI.Process_File.

   procedure Start
     (Count   : Positive;
      Files   : Project_Files.File_Name_Vectors.Vector;
      Started : out Boolean);
   --  Makes the directory of the run, writes the list of Files to it, and
   --  starts Count workers. Started is False when none could be started:
   --  the run then analyzes the sources itself.

   function Same_Files
     (Directory : String;
      Files     : Project_Files.File_Name_Vectors.Vector) return Boolean;
   --  In a worker: whether Files are the sources the run listed, in the
   --  same order. A worker that found others analyzes nothing.

   procedure Work
     (Directory : String;
      Files     : Project_Files.File_Name_Vectors.Vector;
      Ctx       : Libadalang.Analysis.Analysis_Context;
      Process   : File_Processor);
   --  In a worker: takes the sources not yet taken, analyzes each with
   --  Process, and writes its record. Before it takes one, it calls
   --  Leave_If_Orphaned.

   procedure Leave_If_Orphaned;
   --  In a worker, once the run that started it has ended (killed, or
   --  ended by an error): deletes the directory of the run, as far as it
   --  can, and ends the process, whose records no one would read. Its
   --  solvers end with it. Called before each source and before each
   --  solver query of a source, so that a worker does not go on with the
   --  sources left. Elsewhere it does nothing.

   procedure Finish
     (Files   : Project_Files.File_Name_Vectors.Vector;
      Ctx     : Libadalang.Analysis.Analysis_Context;
      Process : File_Processor);
   --  Waits for the workers that Start started, replays the records of
   --  Files in their order (or analyzes a source with Process), and deletes
   --  the directory.

end Adalang_Analyzer.Jobs;
