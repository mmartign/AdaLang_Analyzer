--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Strings.Unbounded;

with Langkit_Support.Slocs;
with Libadalang.Analysis;

with Adalang_Analyzer.Job_Records;

--  Data model and per-run registry for verification obligations. Obligations
--  are deliberately separate from rule findings: a rule reports an observed
--  condition, while an obligation records the outcome of asking whether one
--  specific run-time or contract failure is absent.
--
--  This package does not itself perform analysis. Producers must supply an
--  explicit result status and the evidence supporting it; no default can
--  silently mean "proved." Text and JSON reporters expose the registry.
package Adalang_Analyzer.Proof_Obligations is

   use Ada.Strings.Unbounded;

   type Obligation_Kind is
     (Division_By_Zero_Check,
      Integer_Overflow_Check,
      Range_Check,
      Index_Check,
      Length_Check,
      Discriminant_Check,
      Predicate_Check,
      Pointer_Dereference_Check,
      Resource_Leak_Check,
      Non_Aliasing_Check,
      Initialization_Check,
      Assertion_Check,
      Precondition_Check,
      Postcondition_Check,
      Loop_Invariant_Initialization,
      Loop_Invariant_Preservation,
      Loop_Variant_Check,
      Termination_Check,
      Data_Dependencies_Check,
      Flow_Dependencies_Check);
   --  The last three are about a subprogram as a whole: that it returns
   --  (a function, or a procedure that says so with Always_Terminates),
   --  that it reads and writes no outside object its Global aspect does
   --  not allow, and that its outputs depend on its inputs as its Depends
   --  aspect says.

   type Obligation_Status is
     (Proved_Safe,
      Definite_Error,
      Unproved,
      Unreachable,
      Unsupported);

   --  Method records how a result was obtained, not how strong it is.
   --  Result strength comes from Status together with the documented
   --  supported subset, assumptions, and evidence.
   type Analysis_Method is
     (No_Analysis,
      Static_Evaluation,
      Flow_Analysis,
      Abstract_Interpretation,
      Contract_Transfer,
      External_Prover);

   type Source_Position is record
      Filename : Unbounded_String;
      Line     : Natural := 0;
      Column   : Natural := 0;
   end record;

   No_Source_Position : constant Source_Position :=
     (Filename => Null_Unbounded_String, Line => 0, Column => 0);

   type Obligation is record
      --  Stable_Id is supplied by the producer because only it knows which
      --  source operation and configuration facts distinguish the obligation.
      --  The registry rejects empty and duplicate identifiers.
      Stable_Id : Unbounded_String;
      Kind      : Obligation_Kind;
      Location  : Source_Position := No_Source_Position;
      Status    : Obligation_Status;
      Method    : Analysis_Method;

      Operation          : Unbounded_String;
      Assumptions        : Unbounded_String;
      Abstract_State     : Unbounded_String;
      Explanation        : Unbounded_String;
      Imprecision_Source : Unbounded_String;
      Reason_Code        : Unbounded_String;
      Blocking_Expression : Unbounded_String;
      Inline_Path        : Unbounded_String;
      Configuration_Id   : Unbounded_String;

      --  Where the object the obligation is about is declared, when the
      --  obligation is about one object and is not located there itself:
      --  an initialization check is located at a read, and its subject is
      --  the declaration of the object read. It lets the reads of one
      --  object be gathered, which is how GNATprove reports them.
      Subject : Source_Position := No_Source_Position;
   end record;

   function Create
     (Stable_Id          : String;
      Kind               : Obligation_Kind;
      Status             : Obligation_Status;
      Method             : Analysis_Method;
      Filename           : String := "";
      Line               : Natural := 0;
      Column             : Natural := 0;
      Operation          : String := "";
      Assumptions        : String := "";
      Abstract_State     : String := "";
      Explanation        : String := "";
      Imprecision_Source : String := "";
      Reason_Code        : String := "";
      Blocking_Expression : String := "";
      Inline_Path        : String := "";
      Configuration_Id   : String := "") return Obligation;
   --  Constructs an obligation and rejects an empty Stable_Id.

   function Kind_Name (Kind : Obligation_Kind) return String;
   function Status_Name (Status : Obligation_Status) return String;
   function Method_Name (Method : Analysis_Method) return String;
   function Scope_Description return String;
   --  Stable lower-case, hyphenated names intended for structured output.

   function Stable_Id_For
     (Unit      : Libadalang.Analysis.Analysis_Unit;
      Node      : Libadalang.Analysis.Ada_Node'Class;
      Kind      : Obligation_Kind;
      Operation : String := "") return String;
   --  Derives a deterministic proof/v2 identifier from the source path as
   --  the reports show it (relative to the current directory), source span,
   --  obligation kind, and operation text. It is stable for unchanged source
   --  wherever the sources are, but does not yet promise stability across
   --  line movement or expression rewriting. (proof/v1, up to 1.16.0, hashed
   --  the absolute path, and so changed with the checkout's location.)

   procedure Register_At
     (Unit               : Libadalang.Analysis.Analysis_Unit;
      Node               : Libadalang.Analysis.Ada_Node'Class;
      Kind               : Obligation_Kind;
      Status             : Obligation_Status;
      Method             : Analysis_Method;
      Operation          : String := "";
      Assumptions        : String := "";
      Abstract_State     : String := "";
      Explanation        : String := "";
      Imprecision_Source : String := "";
      Reason_Code        : String := "";
      Blocking_Expression : String := "";
      Inline_Path        : String := "";
      Configuration_Id   : String := "";
      Final              : Boolean := False);
   --  Creates and registers an obligation anchored at Node. Repeated
   --  registration of the same status is idempotent. When analysis passes
   --  overlap, the registry preserves the strongest sound outcome:
   --  reachable results supersede Unreachable, Definite_Error supersedes
   --  Unsupported, and Unsupported or Unreachable supersede Proved_Safe.
   --
   --  Final marks a recording as authoritative and always overwrites
   --  whatever is already registered for the same Stable_Id, bypassing the
   --  above ordering and the contradictory-result check. It exists for
   --  producers that recompute a result once from a value known to be
   --  final (e.g. a fixed point that has fully converged), after other,
   --  non-final recordings may already have registered a provisional
   --  result for the same obligation from an intermediate, not-yet-settled
   --  value seen earlier in the same computation.

   procedure Replay (Item : Job_Records.Job_Entry);
   --  Register_At, Set_Subject or Set_Position, as a worker of --jobs
   --  recorded it: given the identifier, the file, the place and the
   --  operation text they compute from their nodes. While
   --  Job_Records.Recording is set, those three record what they are
   --  given, and register nothing (Adalang_Analyzer.Jobs).

   type Merge_Action is
     (Add_New, Keep, Replace, Conflicting_Kind, Contradictory);
   --  What registering an obligation of Kind and Status does to one already
   --  registered with the same identifier: Keep it, Replace its result, or
   --  raise Constraint_Error (Conflicting_Kind, Contradictory). Add_New is
   --  for a caller that found none.

   function Merge_Of
     (Existing_Kind   : Obligation_Kind;
      Existing_Status : Obligation_Status;
      Kind            : Obligation_Kind;
      Status          : Obligation_Status;
      Final           : Boolean) return Merge_Action;

   procedure Set_Subject
     (Unit    : Libadalang.Analysis.Analysis_Unit;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Kind    : Obligation_Kind;
      Subject : Libadalang.Analysis.Ada_Node'Class;
      Operation : String := "");
   --  Records Subject's position as the subject of the obligation of Kind
   --  that Register_At anchored at Node, under Operation if it was given
   --  one. Does nothing when there is no such obligation or Subject is
   --  null.

   procedure Set_Position
     (Unit   : Libadalang.Analysis.Analysis_Unit;
      Node   : Libadalang.Analysis.Ada_Node'Class;
      Kind   : Obligation_Kind;
      Place  : Langkit_Support.Slocs.Source_Location);
   --  Reports the obligation of Kind that Register_At anchored at Node at
   --  Place in the same file, not at the start of Node: for a
   --  check that belongs to a token the tree has no node for, the ":=" of
   --  an assignment. The identifier stays that of Node. Does nothing when
   --  there is no such obligation.

   procedure Reset;
   --  Removes all obligations from the per-run registry.

   procedure Begin_Capture;
   --  Sets the registry aside and starts an empty one, for a pass whose
   --  results are read (Count, Element) and then dropped: End_Capture
   --  brings the registry back as it was. Captures do not nest.

   procedure End_Capture;

   procedure Register (Item : Obligation);
   --  Adds Item. Raises Constraint_Error when Stable_Id is empty or already
   --  registered, preventing ambiguous updates and report identities.

   function Count return Natural;

   function Count (Status : Obligation_Status) return Natural;

   function Find (Stable_Id : String) return Natural;
   --  The Positive registry index for Stable_Id, or 0 when it is absent.

   function Element (Index : Positive) return Obligation;
   --  Raises Constraint_Error when Index is not present.

   procedure Update_Result
     (Stable_Id          : String;
      Status             : Obligation_Status;
      Method             : Analysis_Method;
      Abstract_State     : String := "";
      Explanation        : String := "";
      Imprecision_Source : String := "";
      Reason_Code        : String := "";
      Blocking_Expression : String := "";
      Inline_Path        : String := "");
   --  Replaces only result fields, preserving identity, kind, source context,
   --  operation, assumptions, and configuration. Raises Constraint_Error
   --  when Stable_Id is absent.

end Adalang_Analyzer.Proof_Obligations;
