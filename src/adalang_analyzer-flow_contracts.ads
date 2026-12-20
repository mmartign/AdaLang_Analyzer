--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Libadalang.Analysis;

--  The obligations a subprogram takes on with its flow contracts.
--
--  Data dependencies: a subprogram with a Global aspect reads and writes no
--  object declared outside it that the aspect does not allow. The
--  obligation is raised at the aspect, which is where GNATprove reports its
--  check, and it is the same check: each such object the body may read is
--  to be listed, with a mode other than Proof_In unless it is only read in
--  assertions, and each one it may write is to be listed as Output or
--  In_Out. An entry of the aspect that the body does not use, or uses less
--  than its mode allows, does not fail it.
--
--  It is proved from an over-approximation of what the body touches: every
--  name in it that denotes an outside object, through renamings and
--  dereferences, and the effects of every subprogram it calls, taken from
--  that subprogram's own Global aspect or, when it has none, worked out from
--  its body in the same way. Where the effects of a callee are not known --
--  no contract and no body, a call that dispatches or goes through an access
--  value, recursion without a contract -- the obligation is Unproved, as it
--  is when something the body touches is not allowed by the aspect.
--
--  Flow dependencies: a subprogram with a Depends aspect has an obligation
--  at that aspect, where GNATprove reports its check, and it is the same
--  check: each output depends on what the aspect lists for it and on
--  nothing else. What each output may depend on is worked out from the
--  body, path by path: what is assigned to it, the conditions the
--  assignment is under, the conditions under which a loop goes round or
--  is left, under which a return is taken, and what each call makes of its
--  outputs, taken from the callee's Depends aspect or, when it has none,
--  from its body or its Global aspect. The components of a record object
--  are followed one by one, an array as a whole. The value on entry of an
--  out parameter or of an object the Global aspect lists as Output is no
--  input: reading it is an initialization error, the business of another
--  obligation. Proved_Safe when what is worked out is what the aspect
--  says; Unproved when the dependencies are not worked out, or differ.
--  Depends_Contract_Mismatch reports the differences.
package Adalang_Analyzer.Flow_Contracts is

   procedure Reset;
   --  Forgets what earlier runs established.

   procedure Verify_Unit (Unit : Libadalang.Analysis.Analysis_Unit);
   --  Raises the data-dependencies obligation of each subprogram body and
   --  expression function in Unit that has a Global aspect, and the
   --  flow-dependencies obligation of each one that has a Depends aspect.

   --  What Check_Depends finds of a Depends aspect.
   type Mismatch_Kind is
     (Not_Analyzed,
      --  The dependencies of the body were not worked out; Input says why.
      Unlisted_Output,
      --  Output, outside the body, is written and the aspect does not
      --  name it as an output.
      Missing_Flow,
      --  Output may depend on Input, which the aspect does not list for it.
      Extra_Flow,
      --  The aspect lists Input for Output, which does not depend on it.
      Proof_Flow);
      --  Output may depend on Input, which the Global aspect lists as
      --  Proof_In.

   procedure Check_Depends
     (Subprogram : Libadalang.Analysis.Base_Subp_Body'Class;
      Depends    : Libadalang.Analysis.Expr'Class;
      Report     : not null access procedure
        (Kind : Mismatch_Kind; Output, Input : String));
   --  Works out what each output of Subprogram, a body or an expression
   --  function, may depend on and calls Report for each way that differs
   --  from its Depends aspect, the names given as written. Nothing but
   --  Not_Analyzed is reported when the dependencies are not worked out.

   function Encapsulating_State
     (Object : Libadalang.Analysis.Defining_Name'Class;
      From   : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Defining_Name;
   --  The state abstraction Object is a constituent of, by its own Part_Of
   --  or by the Refined_State of a package body that From is in. Null when
   --  it is a constituent of none.

   function Same_Formals
     (First, Other : Libadalang.Analysis.Basic_Decl'Class) return Boolean;
   --  True when the subprograms First and Other have the same formals, by
   --  name and in order: First is then a declaration of the subprogram
   --  that Other completes, not another subprogram of the same name.

   function Own_Declaration
     (Subprogram : Libadalang.Analysis.Basic_Decl'Class;
      Found      : Libadalang.Analysis.Basic_Decl'Class)
      return Libadalang.Analysis.Basic_Decl;
   --  The declaration that Subprogram, a body, completes: Found, as a
   --  property of Libadalang found it, when it has the same formals; else
   --  the declaration of the same name and formals in the package that
   --  holds the body, in its body before it or in its declaration. A
   --  lookup by name may give another subprogram of the name (FP-182:
   --  libgfxinit's two Panel.Setup_PP_Sequencer; Ada_Drivers_Library's
   --  overloaded STM32.Timers.Configure_Channel_Output). Null when there
   --  is none.

   function Caller_Global
     (Callee : Libadalang.Analysis.Basic_Decl'Class;
      Caller : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Expr;
   --  The Global contract a call to Callee made from Caller is held to:
   --  the Refined_Global of its body where Caller sees the refinement
   --  (inside the package body that holds it), else its Global aspect.
   --  Null when it has neither.

   function Is_Not_A_Global
     (Name          : Libadalang.Analysis.Defining_Name'Class;
      Through_Calls : Boolean := False) return Boolean;
   --  True when the object Name declares is not a global of any
   --  subprogram: a constant whose value depends on no variable, or a
   --  generic formal object of mode in. SPARK lists no such object in a
   --  Global aspect. A constant whose value is worked out by calling a
   --  function with "Global => null" is one too, and is taken for one with
   --  Through_Calls: for the checks of contracts. The proof of initialization
   --  goes by the inputs of a subprogram (For_Each_Entry_Input), which have
   --  a value on entry: it keeps such a constant among them.

   function Object_Of
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Depth : Natural := 0) return Libadalang.Analysis.Defining_Name;
   --  The object Node is, or is a part of, or designates: the root of a
   --  name, behind any renaming. Null when Node is not such a name.

   function Written_First
     (Subprogram   : Libadalang.Analysis.Base_Subp_Body'Class;
      Object       : Libadalang.Analysis.Defining_Name;
      As_GNATprove : Boolean := False) return Boolean;
   --  True when the body of Subprogram gives the whole of Object a value
   --  before anything in it may read Object, on every path, so that no
   --  read of Object takes the value it had on entry. False where that is
   --  not shown. With As_GNATprove, an imported subprogram with no Global
   --  aspect is taken to touch nothing, as GNATprove takes it: for a check
   --  that says what GNATprove would report, never for an obligation.

   function Touches_Nothing_Outside
     (Callee : Libadalang.Analysis.Basic_Decl'Class;
      Caller : Libadalang.Analysis.Ada_Node'Class) return Boolean;
   --  True when a call to Callee made from Caller is known to read and to
   --  write no object declared outside Callee: its Global aspect is null,
   --  or it has none and its body, with all it calls, was followed to the
   --  end and touches none. A constant whose value depends on no variable
   --  is not such an object. False whenever the effects are not known.

   function Runs_Machine_Code
     (Callee : Libadalang.Analysis.Basic_Decl'Class;
      Caller : Libadalang.Analysis.Ada_Node'Class) return Boolean;
   --  True when a call to Callee made from Caller may run machine code
   --  (System.Machine_Code.Asm), in Callee or in what it calls: what that
   --  reads and changes, the registers and the state of the processor, no
   --  Ada object stands for (HiRTOS's Cpu_In_Privileged_Mode, FP-165).

   procedure For_Each_Input
     (Callee : Libadalang.Analysis.Basic_Decl'Class;
      Caller : Libadalang.Analysis.Ada_Node'Class;
      Visit  : not null access procedure
        (Object : Libadalang.Analysis.Defining_Name));
   --  Calls Visit for each object declared outside Callee that a call to
   --  Callee made from Caller takes as it finds it: every global its
   --  contract lists with a mode other than Output -- the Refined_Global
   --  where Caller sees the body it is on -- or, with no Global aspect,
   --  what its body and all it calls were followed to the end and found
   --  only to read. Nothing is visited for an object such a body writes,
   --  which it is not known to read first, nor for a parameter, which is
   --  not the callers' to establish. What is visited for Callee with
   --  Caller inside it is what its body assumes on entry; what is visited
   --  for a call is what that call is then to establish, so the two go by
   --  the same list.

   procedure For_Each_Entry_Input
     (Subprogram : Libadalang.Analysis.Basic_Decl'Class;
      Visit      : not null access procedure
        (Object : Libadalang.Analysis.Defining_Name));
   --  What Subprogram's body may take as initialized on entry: what
   --  For_Each_Input visits for Subprogram from inside it and, when that
   --  is its Refined_Global, also what its Global lists with a mode other
   --  than Output. The callers establish the abstract states the Global
   --  names, so each of their constituents has a value on entry too, and
   --  the contracts on the declaration (Pre) read those states by name.

   procedure For_Each_Output
     (Callee : Libadalang.Analysis.Basic_Decl'Class;
      Caller : Libadalang.Analysis.Ada_Node'Class;
      Visit  : not null access procedure
        (Object : Libadalang.Analysis.Defining_Name));
   --  Calls Visit for each global the contract of Callee, as Caller sees
   --  it, lists as Output: the callee leaves it initialized, which is an
   --  obligation of the callee's own body.

end Adalang_Analyzer.Flow_Contracts;
