--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Langkit_Support.Text;
with Libadalang.Common;

with Adalang_Analyzer.Ada_Text;  use Adalang_Analyzer.Ada_Text;
with Adalang_Analyzer.Node_Memo;
with Adalang_Analyzer.Subprogram_Summaries;
with Adalang_Analyzer.Text_Utils;

package body Adalang_Analyzer.Checks.Data_Flow is

   use type Libadalang.Analysis.Ada_Node;
   use type Libadalang.Analysis.Basic_Decl;
   use type Libadalang.Common.Ada_Node_Kind_Type;
   use type Libadalang.Common.Call_Expr_Kind;

   --  The object an identifier denotes, through object renamings.
   function Identifier_Declaration
     (Node : Libadalang.Analysis.Ada_Node) return Libadalang.Analysis.Basic_Decl
   is
      function Ultimate_Object
        (Decl : Libadalang.Analysis.Basic_Decl;
         Depth : Natural := 0) return Libadalang.Analysis.Basic_Decl
      is
      begin
         if Libadalang.Analysis.Is_Null (Decl)
           or else Depth >= 16
           or else Decl.Kind not in Libadalang.Common.Ada_Object_Decl_Range
         then
            return Decl;
         end if;

         declare
            Clause : constant Libadalang.Analysis.Renaming_Clause :=
              Decl.As_Object_Decl.F_Renaming_Clause;
         begin
            if Libadalang.Analysis.Is_Null (Clause)
              or else Clause.F_Renamed_Object.Kind /=
                Libadalang.Common.Ada_Identifier
            then
               return Decl;
            end if;

            return Ultimate_Object
              (Clause.F_Renamed_Object.P_Referenced_Decl
                 (Imprecise_Fallback => True),
               Depth + 1);
         end;
      exception
         when others =>
            return Decl;
      end Ultimate_Object;
   begin
      return Ultimate_Object
        (Node.As_Name.P_Referenced_Decl (Imprecise_Fallback => True));
   exception
      when others =>
         return Libadalang.Analysis.No_Basic_Decl;
   end Identifier_Declaration;

   --  The data-flow checks ask this of every identifier of the statements
   --  after each assignment, and Libadalang raises an exception for each
   --  that does not resolve, so each is asked once.
   package Declaration_Memo is new Node_Memo
     (Result_Type => Libadalang.Analysis.Basic_Decl,
      Compute     => Identifier_Declaration);

   function Referenced_Declaration
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Basic_Decl is
   begin
      if not Libadalang.Analysis.Is_Null (Node)
        and then Node.Kind = Libadalang.Common.Ada_Identifier
      then
         return Declaration_Memo.Get (Node.As_Ada_Node);
      end if;

      return Libadalang.Analysis.No_Basic_Decl;
   exception
      when others =>
         return Libadalang.Analysis.No_Basic_Decl;
   end Referenced_Declaration;

   function Matches_Declaration
     (Node : Libadalang.Analysis.Ada_Node'Class;
      Decl : Libadalang.Analysis.Basic_Decl) return Boolean
   is
      Resolved : constant Libadalang.Analysis.Basic_Decl :=
        Referenced_Declaration (Node);
   begin
      --  An attribute designator ("Last" in "Data'Last", "First" in
      --  "Data'First", ...) is syntactically an identifier but never
      --  refers to a declaration -- Libadalang's own resolution correctly
      --  returns null for it, which would otherwise fall through to the
      --  spelling-based fallback below and get mistaken for an unrelated
      --  local variable of the same name. "First" and "Last" are also two
      --  of the most common variable names for tracking string/array
      --  bounds, the exact scenario this collides with; observed in the
      --  wild misclassifying "Last := Fixed.Index (Data (First .. Data
      --  'Last), ...);" -- Last's own initializing assignment -- as a
      --  read of Last because "Data'Last" was matched by spelling.
      --  Checking the node's own prefix identity (not just its Kind and
      --  parent's Kind) is required so a genuine reference used as an
      --  attribute prefix, e.g. "Last'Size" where Last really is the
      --  tracked variable, is not also excluded.
      if Node.Kind = Libadalang.Common.Ada_Identifier
        and then Node.Parent.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Libadalang.Analysis.Ada_Node
          (Node.Parent.As_Attribute_Ref.F_Attribute) =
            Libadalang.Analysis.Ada_Node (Node)
      then
         return False;
      end if;

      --  A named-actual designator ("LSB" in "To_Integer_16 (LSB =>
      --  Buffer (0), ...)") names the *callee's* formal, never a
      --  reference to any declaration visible at the call site -- the
      --  same shape as the attribute-designator case above, and reached
      --  the same way: a generic recursive walk (e.g. Reads_Declaration's
      --  own fallback over an unhandled node) visits a Param_Assoc's
      --  children indiscriminately, including F_Designator alongside
      --  F_R_Expr, with no way to tell "this is the formal name" from
      --  "this is part of the actual expression" except by checking
      --  identity against the parent's own F_Designator. Observed in the
      --  wild: a local "LSB : Float" (an unrelated running total) never
      --  otherwise assigned, colliding by spelling with the LSB formal of
      --  an unrelated To_Integer_16 (LSB, MSB : UInt8) function called
      --  with named actuals a few lines later -- misclassified as a read
      --  of the local before its own eventual initialization.
      if Node.Kind = Libadalang.Common.Ada_Identifier
        and then Node.Parent.Kind = Libadalang.Common.Ada_Param_Assoc
        and then Node.Parent.As_Param_Assoc.F_Designator =
          Libadalang.Analysis.Ada_Node (Node)
      then
         return False;
      end if;

      --  The name in a declaration ("X" in a nested "X : Integer := 0;")
      --  introduces an entity and never reads one. Resolution returns null
      --  for it, so without this the spelling fallback below would match a
      --  shadowed outer declaration of the same name (FP-071).
      if Node.Kind = Libadalang.Common.Ada_Identifier
        and then Node.Parent.Kind = Libadalang.Common.Ada_Defining_Name
      then
         return False;
      end if;

      --  A pragma argument naming an entity ("Has_Succeed" in "pragma
      --  Unreferenced (Has_Succeed);") is never read at runtime: unlike an
      --  executable pragma such as Assert, whose argument is a genuine
      --  boolean expression evaluated when execution reaches it,
      --  Unreferenced/Unmodified/Warnings are pure compiler directives
      --  that merely name a declaration without ever inspecting its
      --  value. Gated on the pragma's own name (not every pragma
      --  argument) so a bare-identifier condition in an executable
      --  pragma, e.g. "pragma Assert (Is_Ready);", still counts as a
      --  read. Observed in the wild: "pragma Unreferenced
      --  (Has_Succeed);" right after Has_Succeed's own declaration,
      --  misclassified by First_Access's generic child walk as a read of
      --  Has_Succeed before its first real assignment.
      if Node.Kind = Libadalang.Common.Ada_Identifier
        and then Node.Parent.Kind =
          Libadalang.Common.Ada_Pragma_Argument_Assoc
        and then not Libadalang.Analysis.Is_Null (Node.Parent.Parent)
        and then not Libadalang.Analysis.Is_Null (Node.Parent.Parent.Parent)
        and then Node.Parent.Parent.Parent.Kind =
          Libadalang.Common.Ada_Pragma_Node
      then
         declare
            Pragma_Name : constant String :=
              Canonical_Text
                (Node.Parent.Parent.Parent.As_Pragma_Node.F_Id);
         begin
            if Pragma_Name = "unreferenced"
              or else Pragma_Name = "unmodified"
              or else Pragma_Name = "warnings"
            then
               return False;
            end if;
         end;
      end if;

      if not Libadalang.Analysis.Is_Null (Resolved) then
         return Resolved = Decl;
      end if;

      --  Semantic resolution of a local identifier can fail when an outer
      --  call is unresolved. Fall back to its spelling so a possible read is
      --  retained. This may suppress a finding in shadowing-heavy incomplete
      --  code, which is preferable to reporting a false dead store.
      return Node.Kind = Libadalang.Common.Ada_Identifier
        and then Canonical_Text (Node) /= ""
        and then Canonical_Text (Node) =
          Canonical_Text (Decl.P_Defining_Name);
   exception
      when others =>
         return False;
   end Matches_Declaration;

   --  True when any identifier under Node resolves to Decl. Used as the
   --  "is this object mentioned at all" building block for Reads_Declaration.
   function References_Declaration
     (Node : Libadalang.Analysis.Ada_Node'Class;
      Decl : Libadalang.Analysis.Basic_Decl) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Libadalang.Analysis.Is_Null (Decl)
      then
         return False;
      end if;

      if Node.Kind = Libadalang.Common.Ada_Identifier
        and then Matches_Declaration (Node, Decl)
      then
         return True;
      end if;

      for I in 1 .. Node.Children_Count loop
         if References_Declaration (Node.Child (I), Decl) then
            return True;
         end if;
      end loop;

      return False;
   end References_Declaration;

   --  The object a view conversion given as an actual converts ("Get
   --  (Long_Float (Y))"): for an out parameter, the call stores into it and
   --  does not read it (RM 6.4.1(15)). The actual itself otherwise.
   function Without_View_Conversion
     (Actual : Libadalang.Analysis.Expr) return Libadalang.Analysis.Expr
   is
      Current : Libadalang.Analysis.Expr := Actual;
   begin
      while Current.Kind = Libadalang.Common.Ada_Call_Expr
        and then Current.As_Call_Expr.P_Kind =
          Libadalang.Common.Type_Conversion
        and then Current.As_Call_Expr.F_Suffix.Kind =
          Libadalang.Common.Ada_Assoc_List
        and then Current.As_Call_Expr.F_Suffix.Children_Count = 1
        and then Current.As_Call_Expr.F_Suffix.Child (1).Kind =
          Libadalang.Common.Ada_Param_Assoc
      loop
         Current :=
           Current.As_Call_Expr.F_Suffix.Child (1).As_Param_Assoc.F_R_Expr;
      end loop;
      return Current;
   exception
      when others =>
         return Actual;
   end Without_View_Conversion;

   --  True when Node holds a target name, "@" (RM 5.2.1), which reads the
   --  destination of the assignment it is in.
   function Has_Target_Name
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Node.Kind = Libadalang.Common.Ada_Target_Name then
         return True;
      end if;
      for I in 1 .. Node.Children_Count loop
         if Has_Target_Name (Node.Child (I)) then
            return True;
         end if;
      end loop;
      return False;
   end Has_Target_Name;

   function Reads_Declaration
     (Node : Libadalang.Analysis.Ada_Node'Class;
      Decl : Libadalang.Analysis.Basic_Decl) return Boolean
   is
      function Association_Reads_Actual
        (Assoc : Libadalang.Analysis.Param_Assoc) return Boolean
      is
         Found_Formal : Boolean := False;
      begin
         for Formal_Name of
           Assoc.P_Get_Params (Imprecise_Fallback => True)
         loop
            declare
               Ancestor : Libadalang.Analysis.Ada_Node := Formal_Name.Parent;
            begin
               while not Libadalang.Analysis.Is_Null (Ancestor)
                 and then Ancestor.Kind not in
                   Libadalang.Common.Ada_Param_Spec_Range
               loop
                  Ancestor := Ancestor.Parent;
               end loop;

               if not Libadalang.Analysis.Is_Null (Ancestor) then
                  Found_Formal := True;
                  if Ancestor.As_Param_Spec.F_Mode.Kind not in
                    Libadalang.Common.Ada_Mode_Out_Range
                  then
                     return True;
                  end if;
               end if;
            end;
         end loop;

         --  If resolution fails, retaining a possible read avoids creating a
         --  dead-store false positive on incomplete code.
         return not Found_Formal;
      exception
         when others =>
            return True;
      end Association_Reads_Actual;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Node.Kind = Libadalang.Common.Ada_Assign_Stmt then
         --  A simple assignment destination is a write, while expressions in
         --  the value (and in a complex destination) remain reads.
         declare
            Stmt : constant Libadalang.Analysis.Assign_Stmt :=
              Node.As_Assign_Stmt;
         begin
            return References_Declaration (Stmt.F_Expr, Decl)
              or else ((Stmt.F_Dest.Kind /= Libadalang.Common.Ada_Identifier
                        or else Has_Target_Name (Stmt.F_Expr))
                       and then References_Declaration (Stmt.F_Dest, Decl));
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Call_Expr then
         if Reads_Declaration (Node.As_Call_Expr.F_Name, Decl) then
            return True;
         end if;

         for I in 1 .. Node.As_Call_Expr.F_Suffix.Children_Count loop
            declare
               Child : constant Libadalang.Analysis.Ada_Node :=
                 Node.As_Call_Expr.F_Suffix.Child (I);
            begin
               if Child.Kind = Libadalang.Common.Ada_Param_Assoc
                 and then Without_View_Conversion
                   (Child.As_Param_Assoc.F_R_Expr).Kind =
                   Libadalang.Common.Ada_Identifier
                 and then Matches_Declaration
                   (Without_View_Conversion
                      (Child.As_Param_Assoc.F_R_Expr), Decl)
               then
                  if Association_Reads_Actual (Child.As_Param_Assoc) then
                     return True;
                  end if;
               elsif Reads_Declaration (Child, Decl) then
                  return True;
               end if;
            end;
         end loop;
         return False;
      end if;

      if Node.Kind = Libadalang.Common.Ada_Identifier
        and then Matches_Declaration (Node, Decl)
      then
         return True;
      end if;

      for I in 1 .. Node.Children_Count loop
         if Reads_Declaration (Node.Child (I), Decl) then
            return True;
         end if;
      end loop;

      return False;
   end Reads_Declaration;

   --  Param's formal mode, found by walking up from its Defining_Name to
   --  the enclosing Param_Spec. Mirrors Adalang_Analyzer.SPARK_Readiness.
   --  Formal_Mode.
   function Formal_Mode
     (Param : Libadalang.Analysis.Defining_Name'Class)
      return Libadalang.Common.Ada_Node_Kind_Type
   is
      Current : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Param);
   begin
      while not Libadalang.Analysis.Is_Null (Current) loop
         if Current.Kind = Libadalang.Common.Ada_Param_Spec then
            return Current.As_Param_Spec.F_Mode.Kind;
         end if;
         Current := Current.Parent;
      end loop;
      return Libadalang.Common.Ada_Mode_Default;
   exception
      when others =>
         return Libadalang.Common.Ada_Mode_Default;
   end Formal_Mode;

   --  Every candidate subprogram sharing Call's callee name that has the
   --  same total (flattened) formal count as Call has actuals, used only
   --  when Call.F_Name.P_Referenced_Decl (Imprecise_Fallback => True)
   --  itself returns nothing usable -- observed for a family of same-named
   --  overloads where one profile carries a System.Address-typed formal
   --  and the actuals are purely positional: enough on its own to make
   --  Libadalang's own ad-hoc imprecise-fallback resolution resolve the
   --  call right back to the (unrelated, differently-shaped) enclosing
   --  subprogram itself rather than the sibling overload actually called.
   --  Mirrors Adalang_Analyzer.SPARK_Readiness.Callee_Candidate_By_Arity --
   --  see that function's own commentary for the full rationale, including
   --  why specs and bodies are never compared against each other to avoid
   --  double-counting one subprogram as two same-arity candidates, and why
   --  P_All_Env_Elements is called with Seq => False (see FP-044).
   function Total_Formal_Count
     (Spec : Libadalang.Analysis.Base_Subp_Spec) return Natural
   is
      Count : Natural := 0;
   begin
      if Libadalang.Analysis.Is_Null (Spec) then
         return 0;
      end if;
      for Formal of Spec.P_Params loop
         Count := Count + Formal.F_Ids.Children_Count;
      end loop;
      return Count;
   end Total_Formal_Count;

   function Callee_Candidate_By_Arity
     (Call : Libadalang.Analysis.Call_Expr'Class)
      return Libadalang.Analysis.Base_Subp_Spec
   is
      Actual_Count : constant Natural :=
        Call.F_Suffix.Children_Count + Prefix_Actual_Count (Call);

      function Best_Of_Kind
        (Skip_Bodies : Boolean) return Libadalang.Analysis.Base_Subp_Spec
      is
         Result : Libadalang.Analysis.Base_Subp_Spec :=
           Libadalang.Analysis.No_Base_Subp_Spec;
      begin
         for Candidate of
           Call.F_Name.P_All_Env_Elements (Seq => False)
         loop
            if not Libadalang.Analysis.Is_Null (Candidate)
              and then Candidate.Kind in Libadalang.Common.Ada_Basic_Decl
              and then
                (not Skip_Bodies
                 or else Candidate.Kind /=
                   Libadalang.Common.Ada_Subp_Body)
            then
               declare
                  Spec : constant Libadalang.Analysis.Base_Subp_Spec :=
                    Candidate.As_Basic_Decl.P_Subp_Spec_Or_Null;
               begin
                  if not Libadalang.Analysis.Is_Null (Spec)
                    and then Total_Formal_Count (Spec) = Actual_Count
                  then
                     if not Libadalang.Analysis.Is_Null (Result) then
                        return Libadalang.Analysis.No_Base_Subp_Spec;
                     end if;
                     Result := Spec;
                  end if;
               end;
            end if;
         end loop;
         return Result;
      end Best_Of_Kind;
   begin
      declare
         Decl_Match : constant Libadalang.Analysis.Base_Subp_Spec :=
           Best_Of_Kind (Skip_Bodies => True);
      begin
         if not Libadalang.Analysis.Is_Null (Decl_Match) then
            return Decl_Match;
         end if;
      end;
      return Best_Of_Kind (Skip_Bodies => False);
   exception
      when others =>
         return Libadalang.Analysis.No_Base_Subp_Spec;
   end Callee_Candidate_By_Arity;

   --  Return the callable profile when Callee denotes a component or
   --  discriminant of an access-to-subprogram type.  Such an indirect call
   --  resolves to the object declaration, whose P_Subp_Spec_Or_Null is null;
   --  the formal list lives in the Access_To_Subp_Def of the object's type.
   --  Mirrors Adalang_Analyzer.SPARK_Readiness.
   function Access_To_Subprogram_Profile
     (Callee : Libadalang.Analysis.Basic_Decl'Class)
      return Libadalang.Analysis.Base_Subp_Spec
   is
      Type_Expression : Libadalang.Analysis.Type_Expr :=
        Libadalang.Analysis.No_Type_Expr;
      Type_Declaration : Libadalang.Analysis.Base_Type_Decl :=
        Libadalang.Analysis.No_Base_Type_Decl;
      Type_Definition : Libadalang.Analysis.Type_Def :=
        Libadalang.Analysis.No_Type_Def;
   begin
      case Callee.Kind is
         when Libadalang.Common.Ada_Component_Decl =>
            Type_Expression :=
              Callee.As_Component_Decl.F_Component_Def.F_Type_Expr;
         when Libadalang.Common.Ada_Discriminant_Spec =>
            Type_Expression := Callee.As_Discriminant_Spec.F_Type_Expr;
         when others =>
            return Libadalang.Analysis.No_Base_Subp_Spec;
      end case;

      Type_Declaration := Type_Expression.P_Designated_Type_Decl;
      if Libadalang.Analysis.Is_Null (Type_Declaration)
        or else Type_Declaration.Kind not in Libadalang.Common.Ada_Type_Decl
      then
         return Libadalang.Analysis.No_Base_Subp_Spec;
      end if;

      Type_Definition := Type_Declaration.As_Type_Decl.F_Type_Def;
      if Type_Definition.Kind = Libadalang.Common.Ada_Access_To_Subp_Def then
         return Libadalang.Analysis.Base_Subp_Spec
           (Type_Definition.As_Access_To_Subp_Def.F_Subp_Spec);
      end if;
      return Libadalang.Analysis.No_Base_Subp_Spec;
   exception
      when others =>
         return Libadalang.Analysis.No_Base_Subp_Spec;
   end Access_To_Subprogram_Profile;

   --  The Position'th formal (1-based, flattening multi-name Param_Specs
   --  like "A, B : out Integer" into two positions) of Call's callee,
   --  resolved leniently: only the callee name itself needs to resolve,
   --  not which exact overload was selected. Valid only for a purely
   --  positional actual at that position. Mirrors Adalang_Analyzer.
   --  SPARK_Readiness.Callee_Formal_At_Position -- duplicated rather than
   --  shared, consistent with this project's existing style of small,
   --  explicit per-module helpers over cross-module reuse for this kind
   --  of narrow, leaf-level function.
   function Callee_Formal_At_Position
     (Call     : Libadalang.Analysis.Call_Expr'Class;
      Position : Positive) return Libadalang.Analysis.Defining_Name
   is
      --  The prefix of a call in prefix notation is its first actual.
      Shift        : constant Natural := Prefix_Actual_Count (Call);
      Actual_Count : constant Natural := Call.F_Suffix.Children_Count + Shift;

      Callee : constant Libadalang.Analysis.Basic_Decl :=
        Call.F_Name.P_Referenced_Decl (Imprecise_Fallback => True);

      function Formal_At
        (Spec : Libadalang.Analysis.Base_Subp_Spec)
         return Libadalang.Analysis.Defining_Name
      is
         Index : Natural := 0;
      begin
         if Libadalang.Analysis.Is_Null (Spec) then
            return Libadalang.Analysis.No_Defining_Name;
         end if;
         for Formal of Spec.P_Params loop
            for Id of Formal.F_Ids loop
               Index := Index + 1;
               if Index = Position + Shift then
                  return Id.As_Defining_Name;
               end if;
            end loop;
         end loop;
         return Libadalang.Analysis.No_Defining_Name;
      end Formal_At;

      Primary_Spec : Libadalang.Analysis.Base_Subp_Spec :=
        Libadalang.Analysis.No_Base_Subp_Spec;

      Result : Libadalang.Analysis.Defining_Name :=
        Libadalang.Analysis.No_Defining_Name;
   begin
      if not Libadalang.Analysis.Is_Null (Callee) then
         Primary_Spec := Callee.P_Subp_Spec_Or_Null;

         --  Trust the primary (name-only) resolution only when it has
         --  enough formals to legally accept this call. Actual_Count
         --  exceeding the resolved spec's own formal count is impossible
         --  for a legal call and proves Callee is the wrong same-named
         --  overload (observed for a same-name, same-scope call resolving
         --  back to the enclosing overload itself); trusting Formal_At on
         --  it regardless would risk returning a plausible-looking formal
         --  at Position that has the wrong identity purely by coincidence
         --  of range, rather than falling through to the arity-based
         --  Callee_Candidate_By_Arity retry below (see FP-044). Not the
         --  stricter "formal counts must match exactly": a correctly-
         --  resolved callee can legally have more formals than actuals
         --  when trailing ones default, an ordinary shape (observed live
         --  on GNATCOLL's own Full_Parse calls) an exact-equality gate
         --  would otherwise wrongly distrust.
         if not Libadalang.Analysis.Is_Null (Primary_Spec)
           and then Actual_Count <= Total_Formal_Count (Primary_Spec)
         then
            Result := Formal_At (Primary_Spec);
         end if;
         if Libadalang.Analysis.Is_Null (Result) then
            Result := Formal_At (Access_To_Subprogram_Profile (Callee));
         end if;
      end if;
      if Libadalang.Analysis.Is_Null (Result) then
         Result := Formal_At (Callee_Candidate_By_Arity (Call));
      end if;
      return Result;
   exception
      when others =>
         return Libadalang.Analysis.No_Defining_Name;
   end Callee_Formal_At_Position;

   --  The callee's formal (of any name) whose own name matches
   --  Designator_Name (already normalized), resolved as leniently as
   --  Callee_Formal_At_Position. Mirrors Adalang_Analyzer.SPARK_Readiness.
   --  Callee_Formal_By_Name.
   function Callee_Formal_By_Name
     (Call            : Libadalang.Analysis.Call_Expr'Class;
      Designator_Name : String) return Libadalang.Analysis.Defining_Name
   is
      Actual_Count : constant Natural :=
        Call.F_Suffix.Children_Count + Prefix_Actual_Count (Call);

      Callee : constant Libadalang.Analysis.Basic_Decl :=
        Call.F_Name.P_Referenced_Decl (Imprecise_Fallback => True);

      function Formal_Named
        (Spec : Libadalang.Analysis.Base_Subp_Spec)
         return Libadalang.Analysis.Defining_Name
      is
      begin
         if Libadalang.Analysis.Is_Null (Spec) then
            return Libadalang.Analysis.No_Defining_Name;
         end if;
         for Formal of Spec.P_Params loop
            for Id of Formal.F_Ids loop
               if Text_Utils.Normalize_Rule_Name (Node_Text (Id)) =
                 Designator_Name
               then
                  return Id.As_Defining_Name;
               end if;
            end loop;
         end loop;
         return Libadalang.Analysis.No_Defining_Name;
      end Formal_Named;

      Primary_Spec : Libadalang.Analysis.Base_Subp_Spec :=
        Libadalang.Analysis.No_Base_Subp_Spec;

      Result : Libadalang.Analysis.Defining_Name :=
        Libadalang.Analysis.No_Defining_Name;
   begin
      if not Libadalang.Analysis.Is_Null (Callee) then
         Primary_Spec := Callee.P_Subp_Spec_Or_Null;

         --  Same relaxed arity gate as Callee_Formal_At_Position, and for
         --  the same reason (FP-044): a wrong same-named overload can
         --  still have a formal of the right name purely by coincidence.
         if not Libadalang.Analysis.Is_Null (Primary_Spec)
           and then Actual_Count <= Total_Formal_Count (Primary_Spec)
         then
            Result := Formal_Named (Primary_Spec);
         end if;
         if Libadalang.Analysis.Is_Null (Result) then
            Result := Formal_Named (Access_To_Subprogram_Profile (Callee));
         end if;
      end if;
      if Libadalang.Analysis.Is_Null (Result) then
         Result := Formal_Named (Callee_Candidate_By_Arity (Call));
      end if;
      return Result;
   exception
      when others =>
         return Libadalang.Analysis.No_Defining_Name;
   end Callee_Formal_By_Name;

   --  Whether Assoc (the Position'th positional or named actual, matched
   --  as writing Decl) is passed to an out/in-out formal, per Assoc.
   --  P_Get_Params's own precise per-actual resolution when that
   --  resolves at least one formal, or else -- since P_Get_Params can
   --  fail entirely (return an empty result) even for an otherwise-
   --  unambiguous call, the same Libadalang resolution fragility already
   --  documented for Statement_Writes_Parameter (SPARK_Readiness,
   --  Uninitialized_Output's own write detection): heavily overloaded
   --  callees, or a formal typed Ada.Calendar.Time, are both confirmed
   --  triggers -- the same lenient fallback used there: resolving just
   --  the callee name and pairing by position or designator.
   function Association_Writes_Actual
     (Call     : Libadalang.Analysis.Call_Expr;
      Assoc    : Libadalang.Analysis.Param_Assoc;
      Position : Positive) return Boolean
   is
      Found_Formal : Boolean := False;
   begin
      for Formal_Name of
        Assoc.P_Get_Params (Imprecise_Fallback => True)
      loop
         declare
            Ancestor : Libadalang.Analysis.Ada_Node := Formal_Name.Parent;
         begin
            while not Libadalang.Analysis.Is_Null (Ancestor)
              and then Ancestor.Kind not in
                Libadalang.Common.Ada_Param_Spec_Range
            loop
               Ancestor := Ancestor.Parent;
            end loop;

            if not Libadalang.Analysis.Is_Null (Ancestor) then
               Found_Formal := True;
               if
                 (if Adalang_Analyzer.Subprogram_Summaries
                       .Callee_State_Effects_Known (Call)
                  then Adalang_Analyzer.Subprogram_Summaries
                    .Callee_Formal_May_Write (Call, Formal_Name)
                  else Ancestor.As_Param_Spec.F_Mode.Kind in
                    Libadalang.Common.Ada_Mode_Out_Range
                      | Libadalang.Common.Ada_Mode_In_Out_Range)
               then
                  return True;
               end if;
            end if;
         end;
      end loop;

      if Found_Formal then
         return False;
      end if;

      declare
         Formal : constant Libadalang.Analysis.Defining_Name :=
           (if Libadalang.Analysis.Is_Null (Assoc.F_Designator) then
               Callee_Formal_At_Position (Call, Position)
            else
               Callee_Formal_By_Name
                 (Call,
                  Text_Utils.Normalize_Rule_Name
                    (Node_Text (Assoc.F_Designator))));
      begin
         return not Libadalang.Analysis.Is_Null (Formal)
           and then
             (if Adalang_Analyzer.Subprogram_Summaries
                   .Callee_State_Effects_Known (Call)
              then Adalang_Analyzer.Subprogram_Summaries
                .Callee_Formal_May_Write (Call, Formal)
              else Formal_Mode (Formal) in
                Libadalang.Common.Ada_Mode_Out_Range
                  | Libadalang.Common.Ada_Mode_In_Out_Range);
      end;
   exception
      when others =>
         return False;
   end Association_Writes_Actual;

   --  The read-side counterpart to Association_Writes_Actual, with the
   --  same fallback for the same reason.
   function Association_Reads_Simple_Actual
     (Call     : Libadalang.Analysis.Call_Expr;
      Assoc    : Libadalang.Analysis.Param_Assoc;
      Position : Positive) return Boolean
   is
      Found_Formal : Boolean := False;
   begin
      for Formal_Name of
        Assoc.P_Get_Params (Imprecise_Fallback => True)
      loop
         declare
            Ancestor : Libadalang.Analysis.Ada_Node := Formal_Name.Parent;
         begin
            while not Libadalang.Analysis.Is_Null (Ancestor)
              and then Ancestor.Kind not in
                Libadalang.Common.Ada_Param_Spec_Range
            loop
               Ancestor := Ancestor.Parent;
            end loop;

            if not Libadalang.Analysis.Is_Null (Ancestor) then
               Found_Formal := True;
               if
                 (if Adalang_Analyzer.Subprogram_Summaries
                       .Callee_State_Effects_Known (Call)
                  then Adalang_Analyzer.Subprogram_Summaries
                    .Callee_Formal_May_Read (Call, Formal_Name)
                  else Ancestor.As_Param_Spec.F_Mode.Kind not in
                    Libadalang.Common.Ada_Mode_Out_Range)
               then
                  return True;
               end if;
            end if;
         end;
      end loop;

      if Found_Formal then
         return False;
      end if;

      declare
         Formal : constant Libadalang.Analysis.Defining_Name :=
           (if Libadalang.Analysis.Is_Null (Assoc.F_Designator) then
               Callee_Formal_At_Position (Call, Position)
            else
               Callee_Formal_By_Name
                 (Call,
                  Text_Utils.Normalize_Rule_Name
                    (Node_Text (Assoc.F_Designator))));
      begin
         return not Libadalang.Analysis.Is_Null (Formal)
           and then
             (if Adalang_Analyzer.Subprogram_Summaries
                   .Callee_State_Effects_Known (Call)
              then Adalang_Analyzer.Subprogram_Summaries
                .Callee_Formal_May_Read (Call, Formal)
              else Formal_Mode (Formal) not in
                Libadalang.Common.Ada_Mode_Out_Range);
      end;
   exception
      when others =>
         return False;
   end Association_Reads_Simple_Actual;

   function Call_Writes_Declaration
     (Node : Libadalang.Analysis.Call_Expr;
      Decl : Libadalang.Analysis.Basic_Decl) return Boolean
   is
      Position : Natural := 0;
   begin
      for I in 1 .. Node.F_Suffix.Children_Count loop
         declare
            Child : constant Libadalang.Analysis.Ada_Node :=
              Node.F_Suffix.Child (I);
         begin
            if Child.Kind = Libadalang.Common.Ada_Param_Assoc then
               Position := Position + 1;
               if Without_View_Conversion
                    (Child.As_Param_Assoc.F_R_Expr).Kind =
                    Libadalang.Common.Ada_Identifier
                 and then Matches_Declaration
                   (Without_View_Conversion (Child.As_Param_Assoc.F_R_Expr),
                    Decl)
                 and then Association_Writes_Actual
                   (Node, Child.As_Param_Assoc, Position)
               then
                  return True;
               end if;
            end if;
         end;
      end loop;

      return False;
   end Call_Writes_Declaration;

   function Call_Reads_Simple_Actual
     (Node : Libadalang.Analysis.Call_Expr;
      Decl : Libadalang.Analysis.Basic_Decl) return Boolean
   is
      Position : Natural := 0;
   begin
      for I in 1 .. Node.F_Suffix.Children_Count loop
         declare
            Child : constant Libadalang.Analysis.Ada_Node :=
              Node.F_Suffix.Child (I);
         begin
            if Child.Kind = Libadalang.Common.Ada_Param_Assoc then
               Position := Position + 1;
               if Without_View_Conversion
                    (Child.As_Param_Assoc.F_R_Expr).Kind =
                    Libadalang.Common.Ada_Identifier
                 and then Matches_Declaration
                   (Without_View_Conversion (Child.As_Param_Assoc.F_R_Expr),
                    Decl)
                 and then Association_Reads_Simple_Actual
                   (Node, Child.As_Param_Assoc, Position)
               then
                  return True;
               end if;
            end if;
         end;
      end loop;

      return False;
   exception
      when others =>
         return False;
   end Call_Reads_Simple_Actual;

   function Has_Simple_Actual
     (Node : Libadalang.Analysis.Call_Expr;
      Decl : Libadalang.Analysis.Basic_Decl) return Boolean
   is
   begin
      for I in 1 .. Node.F_Suffix.Children_Count loop
         declare
            Child : constant Libadalang.Analysis.Ada_Node :=
              Node.F_Suffix.Child (I);
         begin
            if Child.Kind = Libadalang.Common.Ada_Param_Assoc
              and then Without_View_Conversion
                (Child.As_Param_Assoc.F_R_Expr).Kind =
                Libadalang.Common.Ada_Identifier
              and then Matches_Declaration
                (Without_View_Conversion (Child.As_Param_Assoc.F_R_Expr),
                 Decl)
            then
               return True;
            end if;
         end;
      end loop;

      return False;
   end Has_Simple_Actual;

   --  True when Node, with the syntax of a call, names an object or a type,
   --  not a subprogram: "A (I)" of an array A, "Integer (I)", "R.Table (I)".
   --  Not known (False) when the name does not resolve, or when it is a
   --  call ("F (I)" of a function F, of an access-to-subprogram object).
   function Names_No_Subprogram
     (Node : Libadalang.Analysis.Call_Expr) return Boolean
   is
      Referenced : Libadalang.Analysis.Basic_Decl;
   begin
      if Node.F_Name.P_Is_Call then
         return False;
      end if;
      Referenced := Node.F_Name.P_Referenced_Decl;
      return not Libadalang.Analysis.Is_Null (Referenced)
        and then Referenced.Kind in
          Libadalang.Common.Ada_Object_Decl_Range
          | Libadalang.Common.Ada_Param_Spec
          | Libadalang.Common.Ada_Component_Decl
          | Libadalang.Common.Ada_Generic_Formal_Obj_Decl
          | Libadalang.Common.Ada_Base_Type_Decl
          | Libadalang.Common.Ada_Generic_Formal_Type_Decl;
   exception
      when others =>
         return False;
   end Names_No_Subprogram;

   function Assigned_Declaration
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Basic_Decl is
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind /= Libadalang.Common.Ada_Assign_Stmt
      then
         return Libadalang.Analysis.No_Basic_Decl;
      end if;

      declare
         Dest : constant Libadalang.Analysis.Name :=
           Node.As_Assign_Stmt.F_Dest;
      begin
         if Dest.Kind = Libadalang.Common.Ada_Identifier then
            return Referenced_Declaration (Dest);
         elsif Dest.Kind = Libadalang.Common.Ada_Call_Expr
           and then Dest.As_Call_Expr.F_Name.Kind =
             Libadalang.Common.Ada_Identifier
         then
            --  "P (I) := X;" with P of an access type implicitly
            --  dereferences P and writes the designated object, not P
            --  itself (FP-070), so it is not a write to P's declaration.
            declare
               Prefix_Type : Libadalang.Analysis.Base_Type_Decl;
            begin
               Prefix_Type := Dest.As_Call_Expr.F_Name.P_Expression_Type;
               if Libadalang.Analysis.Is_Null (Prefix_Type)
                 or else Prefix_Type.P_Is_Access_Type
               then
                  return Libadalang.Analysis.No_Basic_Decl;
               end if;
            exception
               when others =>
                  return Libadalang.Analysis.No_Basic_Decl;
            end;
            return Referenced_Declaration (Dest.As_Call_Expr.F_Name);
         else
            return Libadalang.Analysis.No_Basic_Decl;
         end if;
      end;
   end Assigned_Declaration;

   function Is_Trackable_Index
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return True;
      elsif Node.Kind = Libadalang.Common.Ada_Identifier then
         declare
            Decl : constant Libadalang.Analysis.Basic_Decl :=
              Referenced_Declaration (Node);
         begin
            return not Libadalang.Analysis.Is_Null (Decl)
              and then Decl.Kind in Libadalang.Common.Ada_Object_Decl_Range
                | Libadalang.Common.Ada_Param_Spec_Range;
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Call_Expr then
         --  Calls used as indices can mutate hidden state between textual
         --  occurrences, so only ordinary expressions are cacheable.
         return False;
      end if;

      for I in 1 .. Node.Children_Count loop
         if not Is_Trackable_Index (Node.Child (I)) then
            return False;
         end if;
      end loop;
      return True;
   end Is_Trackable_Index;

   function Is_Trackable_Assignment
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
   begin
      if Libadalang.Analysis.Is_Null (Assigned_Declaration (Node)) then
         return False;
      end if;

      declare
         Dest : constant Libadalang.Analysis.Name :=
           Node.As_Assign_Stmt.F_Dest;
      begin
         return Dest.Kind = Libadalang.Common.Ada_Identifier
           or else
             (Dest.Kind = Libadalang.Common.Ada_Call_Expr
              and then Is_Trackable_Index (Dest.As_Call_Expr.F_Suffix));
      end;
   end Is_Trackable_Assignment;

   function Indices_Unchanged_Between
     (Assignment : Libadalang.Analysis.Assign_Stmt;
      Later      : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Dest : constant Libadalang.Analysis.Name := Assignment.F_Dest;

      function Is_Index_Declaration
        (Decl : Libadalang.Analysis.Basic_Decl;
         Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
      is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif Node.Kind = Libadalang.Common.Ada_Identifier
           and then Referenced_Declaration (Node) = Decl
         then
            return True;
         end if;

         for I in 1 .. Node.Children_Count loop
            if Is_Index_Declaration (Decl, Node.Child (I)) then
               return True;
            end if;
         end loop;
         return False;
      end Is_Index_Declaration;

      function Is_Strictly_Between
        (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         return
           (Natural (Node.Sloc_Range.Start_Line) >
              Natural (Assignment.Sloc_Range.End_Line)
            or else
             (Natural (Node.Sloc_Range.Start_Line) =
                Natural (Assignment.Sloc_Range.End_Line)
              and then Natural (Node.Sloc_Range.Start_Column) >=
                Natural (Assignment.Sloc_Range.End_Column)))
           and then
           (Natural (Node.Sloc_Range.End_Line) <
              Natural (Later.Sloc_Range.Start_Line)
            or else
              (Natural (Node.Sloc_Range.End_Line) =
                Natural (Later.Sloc_Range.Start_Line)
              and then Natural (Node.Sloc_Range.End_Column) <=
                Natural (Later.Sloc_Range.Start_Column)));
      end Is_Strictly_Between;

      function Contains_Index_Write
        (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
      is
         function References_An_Index
           (Candidate : Libadalang.Analysis.Ada_Node'Class) return Boolean
         is
         begin
            if Libadalang.Analysis.Is_Null (Candidate) then
               return False;
            elsif Candidate.Kind = Libadalang.Common.Ada_Identifier then
               declare
                  Referenced : constant Libadalang.Analysis.Basic_Decl :=
                    Referenced_Declaration (Candidate);
               begin
                  return not Libadalang.Analysis.Is_Null (Referenced)
                    and then Is_Index_Declaration
                      (Referenced, Dest.As_Call_Expr.F_Suffix);
               end;
            end if;

            for I in 1 .. Candidate.Children_Count loop
               if References_An_Index (Candidate.Child (I)) then
                  return True;
               end if;
            end loop;
            return False;
         end References_An_Index;
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif Node.Kind = Libadalang.Common.Ada_Assign_Stmt
           and then Is_Strictly_Between (Node)
         then
            declare
               Written : constant Libadalang.Analysis.Basic_Decl :=
                 Assigned_Declaration (Node);
            begin
               return not Libadalang.Analysis.Is_Null (Written)
                 and then Is_Index_Declaration
                   (Written, Dest.As_Call_Expr.F_Suffix);
            end;
         elsif Node.Kind = Libadalang.Common.Ada_Call_Stmt
           and then Is_Strictly_Between (Node)
           and then References_An_Index (Node)
         then
            --  Without a fully resolved profile, a call mentioning an index
            --  might pass it as out or in out. Invalidating is conservative.
            return True;
         end if;

         for I in 1 .. Node.Children_Count loop
            if Contains_Index_Write (Node.Child (I)) then
               return True;
            end if;
         end loop;
         return False;
      end Contains_Index_Write;

      Root : Libadalang.Analysis.Ada_Node := Assignment.As_Ada_Node;
   begin
      if Dest.Kind /= Libadalang.Common.Ada_Call_Expr then
         return True;
      end if;

      while not Libadalang.Analysis.Is_Null (Root.Parent) loop
         Root := Root.Parent;
      end loop;
      return not Contains_Index_Write (Root);
   end Indices_Unchanged_Between;

   function Same_Assigned_Target
     (Left, Right : Libadalang.Analysis.Ada_Node'Class) return Boolean is
   begin
      return Is_Trackable_Assignment (Left)
        and then Is_Trackable_Assignment (Right)
        and then Assigned_Declaration (Left) = Assigned_Declaration (Right)
        and then Canonical_Text (Left.As_Assign_Stmt.F_Dest) =
          Canonical_Text (Right.As_Assign_Stmt.F_Dest)
        and then Indices_Unchanged_Between
          (Left.As_Assign_Stmt, Right);
   end Same_Assigned_Target;

   function Reads_Assigned_Target
     (Node       : Libadalang.Analysis.Ada_Node'Class;
      Assignment : Libadalang.Analysis.Assign_Stmt) return Boolean
   is
      Target_Decl : constant Libadalang.Analysis.Basic_Decl :=
        Assigned_Declaration (Assignment);
      Target_Dest : constant Libadalang.Analysis.Name := Assignment.F_Dest;
      Target_Text : constant String := Canonical_Text (Target_Dest);

      --  Whether Expr is an index whose value its spelling alone fixes: an
      --  integer or character literal, or an enumeration literal.
      function Is_Static_Index
        (Expr : Libadalang.Analysis.Expr) return Boolean is
      begin
         case Expr.Kind is
            when Libadalang.Common.Ada_Int_Literal
               | Libadalang.Common.Ada_Char_Literal =>
               return True;
            when Libadalang.Common.Ada_Identifier =>
               declare
                  Decl : constant Libadalang.Analysis.Basic_Decl :=
                    Referenced_Declaration (Expr);
               begin
                  return not Libadalang.Analysis.Is_Null (Decl)
                    and then Decl.Kind =
                      Libadalang.Common.Ada_Enum_Literal_Decl;
               end;
            when others =>
               return False;
         end case;
      end Is_Static_Index;

      --  Whether Candidate indexes a component provably disjoint from the
      --  target's: every index on both sides is static and at least one
      --  pair differs. A variable index or a slice range may overlap the
      --  written component (FP-073: "Key (I)" after "Key (0 .. 31) := ...").
      function Provably_Other_Component
        (Candidate : Libadalang.Analysis.Call_Expr) return Boolean
      is
         Left  : constant Libadalang.Analysis.Ada_Node :=
           Target_Dest.As_Call_Expr.F_Suffix.As_Ada_Node;
         Right : constant Libadalang.Analysis.Ada_Node :=
           Candidate.F_Suffix.As_Ada_Node;
         Differs : Boolean := False;
      begin
         if Left.Kind /= Libadalang.Common.Ada_Assoc_List
           or else Right.Kind /= Libadalang.Common.Ada_Assoc_List
           or else Left.Children_Count /= Right.Children_Count
         then
            return False;
         end if;

         for I in 1 .. Left.Children_Count loop
            if Left.Child (I).Kind /= Libadalang.Common.Ada_Param_Assoc
              or else Right.Child (I).Kind /= Libadalang.Common.Ada_Param_Assoc
            then
               return False;
            end if;

            declare
               L : constant Libadalang.Analysis.Expr :=
                 Left.Child (I).As_Param_Assoc.F_R_Expr;
               R : constant Libadalang.Analysis.Expr :=
                 Right.Child (I).As_Param_Assoc.F_R_Expr;
            begin
               if not Is_Static_Index (L) or else not Is_Static_Index (R) then
                  return False;
               elsif Canonical_Text (L) /= Canonical_Text (R) then
                  Differs := True;
               end if;
            end;
         end loop;

         return Differs;
      exception
         when others =>
            return False;
      end Provably_Other_Component;

      function Reads_Component
        (Candidate : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Candidate) then
            return False;
         elsif Candidate.Kind = Libadalang.Common.Ada_Assign_Stmt then
            --  The destination is a write. Only its value can consume the
            --  component's previous value.
            return Reads_Component (Candidate.As_Assign_Stmt.F_Expr);
         elsif Candidate.Kind = Libadalang.Common.Ada_Call_Expr
           and then Candidate.As_Call_Expr.F_Name.Kind =
             Libadalang.Common.Ada_Identifier
           and then Matches_Declaration
             (Candidate.As_Call_Expr.F_Name, Target_Decl)
         then
            if Canonical_Text (Candidate) = Target_Text then
               return Indices_Unchanged_Between (Assignment, Candidate);
            end if;

            --  A provably different component is not a read of this target.
            --  Its index expression can still contain a nested read,
            --  however. Any other component may be the one written.
            if not Provably_Other_Component (Candidate.As_Call_Expr) then
               return True;
            end if;
            return Reads_Component (Candidate.As_Call_Expr.F_Suffix);
         elsif Candidate.Kind = Libadalang.Common.Ada_Identifier
           and then Matches_Declaration (Candidate, Target_Decl)
         then
            --  Reading the complete array consumes every component value.
            return True;
         end if;

         for I in 1 .. Candidate.Children_Count loop
            if Reads_Component (Candidate.Child (I)) then
               return True;
            end if;
         end loop;
         return False;
      end Reads_Component;
   begin
      if Target_Dest.Kind = Libadalang.Common.Ada_Identifier then
         return Reads_Declaration (Node, Target_Decl);
      else
         return Reads_Component (Node);
      end if;
   end Reads_Assigned_Target;

   function Has_Read_After
     (Node       : Libadalang.Analysis.Ada_Node'Class;
      Decl       : Libadalang.Analysis.Basic_Decl;
      Assignment : Libadalang.Analysis.Assign_Stmt) return Boolean
   is
      --  Whether Candidate starts at or after the end of Assignment, used
      --  to ignore reads that are the assignment's own destination/value.
      function Starts_After_Assignment
        (Candidate : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         return Natural (Candidate.Sloc_Range.Start_Line) >
             Natural (Assignment.Sloc_Range.End_Line)
           or else
             (Natural (Candidate.Sloc_Range.Start_Line) =
                Natural (Assignment.Sloc_Range.End_Line)
              and then Natural (Candidate.Sloc_Range.Start_Column) >=
                Natural (Assignment.Sloc_Range.End_Column));
      end Starts_After_Assignment;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Libadalang.Analysis.Ada_Node (Node) =
        Libadalang.Analysis.Ada_Node (Assignment)
      then
         return False;
      elsif Starts_After_Assignment (Node) then
         --  Reads_Assigned_Target already walks this complete subtree. Do not
         --  descend again when it returns False: doing so would reinterpret
         --  the base name in a different component (Arr in Arr (3)) as a
         --  whole-array read of the tracked component Arr (2).
         return Reads_Assigned_Target (Node, Assignment);
      end if;

      for I in 1 .. Node.Children_Count loop
         if Has_Read_After (Node.Child (I), Decl, Assignment) then
            return True;
         end if;
      end loop;

      return False;
   end Has_Read_After;

   function Has_Read_After_Node
     (Node       : Libadalang.Analysis.Ada_Node'Class;
      Decl       : Libadalang.Analysis.Basic_Decl;
      Write_Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      function Starts_After_Write
        (Candidate : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         return Natural (Candidate.Sloc_Range.Start_Line) >
             Natural (Write_Node.Sloc_Range.End_Line)
           or else
             (Natural (Candidate.Sloc_Range.Start_Line) =
                Natural (Write_Node.Sloc_Range.End_Line)
              and then Natural (Candidate.Sloc_Range.Start_Column) >=
                Natural (Write_Node.Sloc_Range.End_Column));
      end Starts_After_Write;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Libadalang.Analysis.Ada_Node (Node) =
        Libadalang.Analysis.Ada_Node (Write_Node)
      then
         return False;
      elsif Starts_After_Write (Node) then
         return Reads_Declaration (Node, Decl);
      end if;

      for I in 1 .. Node.Children_Count loop
         if Has_Read_After_Node (Node.Child (I), Decl, Write_Node) then
            return True;
         end if;
      end loop;
      return False;
   end Has_Read_After_Node;

   --  How deep First_Access_At may go into the bodies of nested
   --  subprograms, following calls of them (Nested_Call_Access): it
   --  bounds the walk through those that call one another.
   Max_Nested_Call_Depth : constant := 4;

   --  Whether the destination Dest of an assignment is the object Decl as
   --  a whole: its identifier, or an expanded name of it ("G.X := N;" for
   --  an X declared in a package G, which may be declared in the
   --  subprogram itself: ayacc's "yy.action", zip-ada's
   --  "UnZ_Glob.compsize", FP-177). An expanded name is told from a
   --  selected component by its suffix, which resolves to the object
   --  itself where a component's resolves to the component; there is no
   --  fallback to the spelling for it.
   function Is_Whole_Destination
     (Dest : Libadalang.Analysis.Name;
      Decl : Libadalang.Analysis.Basic_Decl) return Boolean is
   begin
      if Dest.Kind = Libadalang.Common.Ada_Identifier then
         return Matches_Declaration (Dest, Decl);
      elsif Dest.Kind = Libadalang.Common.Ada_Dotted_Name then
         declare
            Resolved : constant Libadalang.Analysis.Basic_Decl :=
              Referenced_Declaration (Dest.As_Dotted_Name.F_Suffix);
         begin
            return not Libadalang.Analysis.Is_Null (Resolved)
              and then Resolved = Decl;
         end;
      end if;
      return False;
   exception
      when others =>
         return False;
   end Is_Whole_Destination;

   function First_Access_At
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Decl  : Libadalang.Analysis.Basic_Decl;
      After : Libadalang.Analysis.Ada_Node'Class;
      Depth : Natural) return Access_Result
   is
      function Starts_At_Or_After
        (Candidate : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         return Natural (Candidate.Sloc_Range.Start_Line) >
             Natural (After.Sloc_Range.End_Line)
           or else
             (Natural (Candidate.Sloc_Range.Start_Line) =
                Natural (After.Sloc_Range.End_Line)
              and then Natural (Candidate.Sloc_Range.Start_Column) >=
                Natural (After.Sloc_Range.End_Column));
      end Starts_At_Or_After;

      --  FP-146: a call of a subprogram declared inside the one that
      --  declares Decl runs, here, a body that may read or write Decl as
      --  an up-level object. What that body does to Decl first, found as
      --  here, is what the call does: a write is the call's write. A read
      --  there, or an access not known, is not taken as evidence either
      --  way, as this walk does not follow the order of the calls the body
      --  makes. A body that does not mention Decl leaves the walk going.
      function Nested_Call_Access
        (Call_Name : Libadalang.Analysis.Name'Class) return Access_Result
      is
         None    : constant Access_Result :=
           (Kind => No_Access, Node => Libadalang.Analysis.No_Ada_Node);
         Unknown : constant Access_Result :=
           (Kind => Unknown_Access,
            Node => Libadalang.Analysis.Ada_Node (Call_Name));
         Callee    : Libadalang.Analysis.Basic_Decl;
         Body_Part : Libadalang.Analysis.Basic_Decl;
         Scope     : Libadalang.Analysis.Subp_Body;
         Ancestor  : Libadalang.Analysis.Ada_Node;
      begin
         if not Call_Name.P_Is_Call then
            return None;
         end if;
         Callee := Call_Name.P_Referenced_Decl;
         if Libadalang.Analysis.Is_Null (Callee) then
            return None;
         end if;
         Body_Part :=
           (if Callee.Kind in Libadalang.Common.Ada_Base_Subp_Body
            then Callee
            else Libadalang.Analysis.Basic_Decl
                   (Callee.P_Body_Part_For_Decl));
         if Libadalang.Analysis.Is_Null (Body_Part)
           or else Body_Part.Kind not in Libadalang.Common.Ada_Base_Subp_Body
         then
            return None;
         end if;

         Scope := Enclosing_Subprogram (Decl);
         if Libadalang.Analysis.Is_Null (Scope) then
            return None;
         end if;
         Ancestor := Body_Part.Parent;
         while not Libadalang.Analysis.Is_Null (Ancestor)
           and then Ancestor /= Libadalang.Analysis.Ada_Node (Scope)
         loop
            Ancestor := Ancestor.Parent;
         end loop;
         if Libadalang.Analysis.Is_Null (Ancestor) then
            return None;
         elsif Depth >= Max_Nested_Call_Depth then
            return Unknown;
         end if;

         declare
            Result : constant Access_Result :=
              First_Access_At
                (Body_Part, Decl,
                 Body_Part.As_Base_Subp_Body.F_Subp_Spec, Depth + 1);
         begin
            case Result.Kind is
               when No_Access =>
                  return None;
               when Write_Access =>
                  return (Kind => Write_Access,
                          Node => Libadalang.Analysis.Ada_Node (Call_Name));
               when Read_Access | Unknown_Access =>
                  return Unknown;
            end case;
         end;
      exception
         when others =>
            return Unknown;
      end Nested_Call_Access;

      --  FP-179: the default expression of a formal that a call gives no
      --  actual is evaluated at the call, not where the subprogram is
      --  declared (the walk below passes over it there). A subprogram
      --  declared inside the one that declares Decl can name Decl in such
      --  a default: GWindows' "function CreateWindowEx (... dwStyle :
      --  Interfaces.C.unsigned := Style; ...)", imported, declared before
      --  Style is set and called after. What the default does to Decl
      --  first is what the call does.
      function Default_Access
        (Call_Name : Libadalang.Analysis.Name'Class;
         Call      : Libadalang.Analysis.Name'Class) return Access_Result
      is
         None     : constant Access_Result :=
           (Kind => No_Access, Node => Libadalang.Analysis.No_Ada_Node);
         Callee   : Libadalang.Analysis.Basic_Decl;
         Scope    : Libadalang.Analysis.Subp_Body;
         Ancestor : Libadalang.Analysis.Ada_Node;
      begin
         if not Call_Name.P_Is_Call then
            return None;
         end if;

         --  A pragma argument names the subprogram and calls it only in a
         --  pragma that evaluates its arguments ("pragma Assert (Ready)"):
         --  "pragma Machine_Attribute (SendMessage, "ms_abi");", which
         --  Libadalang takes for a call (GWindows' Immediate_Popup_Menu),
         --  evaluates no default.
         if Call_Name.Parent.Kind =
              Libadalang.Common.Ada_Pragma_Argument_Assoc
           and then not Libadalang.Analysis.Is_Null (Call_Name.Parent.Parent)
           and then not Libadalang.Analysis.Is_Null
                          (Call_Name.Parent.Parent.Parent)
           and then Call_Name.Parent.Parent.Parent.Kind =
                      Libadalang.Common.Ada_Pragma_Node
           and then Canonical_Text
                      (Call_Name.Parent.Parent.Parent.As_Pragma_Node.F_Id)
                    not in "assert" | "assert_and_cut" | "assume" | "check"
                         | "loop_invariant" | "loop_variant" | "debug"
         then
            return None;
         end if;

         Callee := Call_Name.P_Referenced_Decl;
         Scope := Enclosing_Subprogram (Decl);
         if Libadalang.Analysis.Is_Null (Callee)
           or else Libadalang.Analysis.Is_Null (Scope)
         then
            return None;
         end if;
         Ancestor := Callee.Parent;
         while not Libadalang.Analysis.Is_Null (Ancestor)
           and then Ancestor /= Libadalang.Analysis.Ada_Node (Scope)
         loop
            Ancestor := Ancestor.Parent;
         end loop;
         if Libadalang.Analysis.Is_Null (Ancestor) then
            return None;
         elsif Depth >= Max_Nested_Call_Depth then
            return (Kind => Unknown_Access,
                    Node => Libadalang.Analysis.Ada_Node (Call));
         end if;

         for Pair of Call.P_Call_Params loop
            declare
               Value : constant Libadalang.Analysis.Expr :=
                 Libadalang.Analysis.Actual (Pair).As_Expr;
               Spec  : Libadalang.Analysis.Param_Spec;
            begin
               if not Libadalang.Analysis.Is_Null (Value)
                 and then Value.Parent.Kind = Libadalang.Common.Ada_Param_Spec
               then
                  Spec := Value.Parent.As_Param_Spec;
                  if Libadalang.Analysis.Ada_Node (Spec.F_Default_Expr) =
                    Libadalang.Analysis.Ada_Node (Value)
                  then
                     declare
                        Result : constant Access_Result :=
                          First_Access_At
                            (Value, Decl, Spec.F_Type_Expr, Depth + 1);
                     begin
                        if Result.Kind /= No_Access then
                           return (Kind => Result.Kind,
                                   Node => Libadalang.Analysis.Ada_Node (Call));
                        end if;
                     end;
                  end if;
               end if;
            end;
         end loop;
         return None;
      exception
         when others =>
            return (Kind => Unknown_Access,
                    Node => Libadalang.Analysis.Ada_Node (Call));
      end Default_Access;

      --  What the parts of Node do to Decl first, in the order of the text.
      function Access_In_Parts return Access_Result is
      begin
         for I in 1 .. Node.Children_Count loop
            declare
               Child : constant Libadalang.Analysis.Ada_Node := Node.Child (I);
            begin
               --  A nested subprogram or entry body is a declaration: it is
               --  elaborated, not executed, at its own textual position, so
               --  a read or write inside it does not happen "here" the way a
               --  statement does. This plain pre-order walk has no notion of
               --  actual call order, so without this exclusion a read deep
               --  inside a nested body declared earlier in the enclosing
               --  declarative part -- but only ever called later, after Decl
               --  is genuinely initialized by a statement of the enclosing
               --  subprogram itself -- would be mistaken for happening
               --  before that initialization (observed in the wild: AWS.
               --  Headers.Values.Split's nested To_Set calls Next_Value,
               --  whose out-mode formals initialize To_Set's own locals,
               --  before ever invoking its own nested Element, which reads
               --  them as up-level references; Element's declaration,
               --  though, textually precedes that Next_Value call). This
               --  trades away detecting a genuine read through a nested body
               --  invoked before Decl's initialization -- unrecognized here,
               --  not soundly ruled out -- for not flagging the common,
               --  correct case; consistent with this project's general bias
               --  toward fewer false positives. An expression function is
               --  such a body too (FP-146: Alire's Is_Valid_Choice, which
               --  reads an up-level object the procedure that calls it has
               --  set by then), and so is a task body, which runs once the
               --  task is activated. A call of a nested subprogram, here,
               --  is followed into its body (Nested_Call_Access). The aspects
               --  of a subprogram, entry or type declaration are not
               --  evaluated where it is declared either: Pre, Post and
               --  predicates are evaluated where it is called or checked,
               --  and Global and Depends never (qoi's "procedure Pop ...
               --  with Pre => P in Data'Range" before P is set, libkeccak's
               --  "Global => (Output => (Aba, ...))", FP-170). Nor is the
               --  default expression of a formal: a call that gives the
               --  formal no actual evaluates it (Default_Access, FP-179).
               if Libadalang.Analysis.Is_Null (Child)
                 or else
                   (Child.Kind not in Libadalang.Common.Ada_Base_Subp_Body
                      | Libadalang.Common.Ada_Entry_Body
                      | Libadalang.Common.Ada_Task_Body
                    and then not
                      (Child.Kind = Libadalang.Common.Ada_Aspect_Spec
                       and then Node.Kind in
                         Libadalang.Common.Ada_Basic_Subp_Decl
                         | Libadalang.Common.Ada_Base_Type_Decl)
                    and then not
                      (Node.Kind = Libadalang.Common.Ada_Param_Spec
                       and then Child =
                         Libadalang.Analysis.Ada_Node
                           (Node.As_Param_Spec.F_Default_Expr)))
               then
                  declare
                     Result : constant Access_Result :=
                       First_Access_At (Child, Decl, After, Depth);
                  begin
                     if Result.Kind /= No_Access then
                        return Result;
                     end if;
                  end;
               end if;
            end;
         end loop;

         return (Kind => No_Access, Node => Libadalang.Analysis.No_Ada_Node);
      end Access_In_Parts;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return (Kind => No_Access, Node => Libadalang.Analysis.No_Ada_Node);
      end if;

      if Starts_At_Or_After (Node) then
         if Node.Kind = Libadalang.Common.Ada_Assign_Stmt then
            declare
               Stmt    : constant Libadalang.Analysis.Assign_Stmt :=
                 Node.As_Assign_Stmt;
               --  The value is walked as any expression is, so that
               --  passing Decl as a pure out actual -- itself a write,
               --  not a read of its prior value -- is a write, and passing
               --  it to a call whose formals Libadalang does not resolve
               --  is an access not known, not a read (FP-172: Ada-Lisp-
               --  Embedded's "temp := i2c_ptr.read (addr,
               --  BBS.embed.i2c.MCP23017.IOCON, err);", a call that no
               --  longer resolves once the constant of another package is
               --  an actual). Reads_Declaration, which takes such an
               --  actual for a read for Dead_Store's purposes, judges the
               --  value no more. A read is reported at the statement.
               Value : constant Access_Result :=
                 First_Access_At (Stmt.F_Expr, Decl, After, Depth);
               Whole : constant Boolean :=
                 Is_Whole_Destination (Stmt.F_Dest, Decl);
               --  "X := @ + 1" reads X first.
               Is_Read : constant Boolean :=
                 Value.Kind = Read_Access
                 or else
                   (Stmt.F_Dest.Kind /= Libadalang.Common.Ada_Identifier
                    and then not Whole
                    and then Reads_Declaration (Stmt.F_Dest, Decl))
                 or else
                   (Has_Target_Name (Stmt.F_Expr)
                    and then
                      (if Stmt.F_Dest.Kind = Libadalang.Common.Ada_Identifier
                         or else Whole
                       then Whole
                       else Reads_Declaration (Stmt.F_Dest, Decl)));
            begin
               if Is_Read then
                  return (Kind => Read_Access,
                           Node => Libadalang.Analysis.Ada_Node (Node));
               elsif Value.Kind /= No_Access then
                  --  An out actual of a call in the value ("Nb_Touch :=
                  --  This.I2C_Read (Reg, Status);", an ordinary Ada
                  --  function with an out parameter), or a call that may
                  --  read or write Decl.
                  return Value;
               elsif Whole then
                  --  The whole object, by its identifier or an expanded
                  --  name. Assigned_Declaration alone would miss this write
                  --  whenever Libadalang's own semantic resolution fails
                  --  for the destination identifier (e.g. an unrelated
                  --  Property_Error elsewhere in the same declarative
                  --  region poisons name resolution for the whole
                  --  subprogram): it relies solely on exact declaration
                  --  identity, with no fallback, while Matches_Declaration
                  --  already falls back to comparing spelling in that
                  --  case -- the same fallback Reads_Declaration relies on
                  --  for a plain-identifier read. Without this, a genuine
                  --  "Decl := Expr;" earlier in the same subprogram went
                  --  unrecognized as a write, and First_Access read right
                  --  past it to report the next, later read of Decl as if
                  --  it were the first access. Observed in the wild in
                  --  AdaCore/Certyflie's stabilizer.adb, Stabilizer_Alt_
                  --  Hold_Update: Prev_Integ, Baro_V_Speed, and Alt_Hold_
                  --  PID_Out are each written by a plain assignment earlier
                  --  in the same if-branch, but every name in that
                  --  subprogram fails semantic resolution once Libadalang's
                  --  own equation solving touches the Interfaces-derived
                  --  subtypes in types.ads (see FP-029).
                  return (Kind => Write_Access,
                           Node => Libadalang.Analysis.Ada_Node (Node));
               end if;
               return (Kind => No_Access,
                       Node => Libadalang.Analysis.No_Ada_Node);
            end;
         elsif Node.Kind = Libadalang.Common.Ada_Identifier
           and then Matches_Declaration (Node, Decl)
         then
            if Is_Attribute_Out_Argument (Node) then
               --  The item of T'Read, the object of T'Asm_Output: stored
               --  into (HiRTOS, rp2040_hal: "Asm ("mrs %0, ipsr",
               --  UInt32'Asm_Output ("=r", IPSR))").
               return (Kind => Write_Access,
                        Node => Libadalang.Analysis.Ada_Node (Node));
            elsif Is_Escaping_Attribute_Prefix (Node) then
               --  X'Access, X'Address: what is done with the value is not
               --  followed; it may store into X (simple_components'
               --  "BIO_Write (..., Count'Access)", powerjoular, utilada).
               return (Kind => Unknown_Access,
                        Node => Libadalang.Analysis.Ada_Node (Node));
            end if;
            return (Kind => Read_Access,
                     Node => Libadalang.Analysis.Ada_Node (Node));
         elsif Node.Kind = Libadalang.Common.Ada_Identifier then
            --  A call with no actual ("Set;", "X := Next;").
            declare
               Defaults : constant Access_Result :=
                 Default_Access (Node.As_Identifier, Node.As_Identifier);
               Result   : constant Access_Result :=
                 (if Defaults.Kind /= No_Access then Defaults
                  else Nested_Call_Access (Node.As_Identifier));
            begin
               if Result.Kind /= No_Access then
                  return Result;
               end if;
            end;
         elsif Node.Kind = Libadalang.Common.Ada_Call_Expr then
            if Has_Simple_Actual (Node.As_Call_Expr, Decl) then
               --  Reads_Declaration deliberately treats an unresolved formal
               --  as a possible read to avoid false Dead_Store reports.
               --  Uninitialized_Read needs the opposite policy: without a
               --  resolved mode there is not enough evidence to say that
               --  the incoming value is consumed.
               if Call_Reads_Simple_Actual (Node.As_Call_Expr, Decl) then
                  return (Kind => Read_Access,
                           Node => Libadalang.Analysis.Ada_Node (Node));
               elsif Call_Writes_Declaration (Node.As_Call_Expr, Decl) then
                  return (Kind => Write_Access,
                           Node => Libadalang.Analysis.Ada_Node (Node));
               elsif Names_No_Subprogram (Node.As_Call_Expr) then
                  --  "A (I)", "Integer (I)": an index or the operand of a
                  --  conversion is read; there is no formal to resolve.
                  return (Kind => Read_Access,
                           Node => Libadalang.Analysis.Ada_Node (Node));
               end if;
               --  The actual is present but its formal mode remains
               --  unresolved. The call may initialize it, so continuing to a
               --  later read and reporting that read as definitely preceding
               --  every write is unsound. Preserve the uncertainty as a
               --  terminal first-access result.
               return (Kind => Unknown_Access,
                        Node => Libadalang.Analysis.Ada_Node (Node));
            elsif Reads_Declaration (Node, Decl) then
               --  Decl may be named in the call only as what an attribute
               --  stores into (T'Asm_Output, T'Read) or as the prefix of
               --  X'Access / X'Address, which is no read of its value.
               declare
                  Escapes, Stored, Other : Boolean := False;

                  procedure Classify
                    (Item : Libadalang.Analysis.Ada_Node'Class) is
                  begin
                     if Libadalang.Analysis.Is_Null (Item) then
                        return;
                     elsif Item.Kind = Libadalang.Common.Ada_Identifier
                       and then Matches_Declaration (Item, Decl)
                     then
                        if Is_Escaping_Attribute_Prefix (Item) then
                           Escapes := True;
                        elsif Is_Attribute_Out_Argument (Item) then
                           Stored := True;
                        else
                           Other := True;
                        end if;
                     end if;
                     for Index in 1 .. Item.Children_Count loop
                        Classify (Item.Child (Index));
                     end loop;
                  end Classify;
               begin
                  Classify (Node);
                  if not Other and then Escapes then
                     return (Kind => Unknown_Access,
                              Node => Libadalang.Analysis.Ada_Node (Node));
                  elsif not Other and then Stored then
                     return (Kind => Write_Access,
                              Node => Libadalang.Analysis.Ada_Node (Node));
                  end if;
               end;

               --  An actual can be a call with Decl as an out actual, and
               --  read Decl after it: "Assert (Parse ("git(1)", Name,
               --  Section) and then Section = 1, ...)" (aclida; FP-217).
               declare
                  Result : constant Access_Result := Access_In_Parts;
               begin
                  if Result.Kind in Write_Access | Unknown_Access then
                     return Result;
                  end if;
               end;
               return (Kind => Read_Access,
                        Node => Libadalang.Analysis.Ada_Node (Node));
            end if;
            declare
               Defaults : constant Access_Result :=
                 Default_Access
                   (Node.As_Call_Expr.F_Name, Node.As_Call_Expr);
               Result   : constant Access_Result :=
                 (if Defaults.Kind /= No_Access then Defaults
                  else Nested_Call_Access (Node.As_Call_Expr.F_Name));
            begin
               if Result.Kind /= No_Access then
                  return Result;
               end if;
            end;
            --  Decl is no simple actual of this call and nothing here reads
            --  it, but an actual can be a call of its own with Decl as an
            --  out actual: "R := Twice (Run (Command, Status));" (ravenadm's
            --  "HT.USS (Unix.piped_command (command, status))", BBS-BBB-
            --  Ada's "uint8_to_status (self.hw.read (..., err))"). The
            --  walk goes on into the parts of the call, below, where that
            --  call is found.
         end if;
      end if;

      return Access_In_Parts;
   end First_Access_At;

   function First_Access
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Decl  : Libadalang.Analysis.Basic_Decl;
      After : Libadalang.Analysis.Ada_Node'Class) return Access_Result
   is (First_Access_At (Node, Decl, After, Depth => 0));

   function Enclosing_Subprogram
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Subp_Body
   is
      Ancestor : Libadalang.Analysis.Ada_Node := Node.Parent;
   begin
      while not Libadalang.Analysis.Is_Null (Ancestor) loop
         if Ancestor.Kind = Libadalang.Common.Ada_Subp_Body then
            return Ancestor.As_Subp_Body;
         end if;
         Ancestor := Ancestor.Parent;
      end loop;

      return Libadalang.Analysis.No_Subp_Body;
   end Enclosing_Subprogram;

   function Is_Direct_Recursive_Call
     (Call       : Libadalang.Analysis.Call_Expr;
      Subprogram : Libadalang.Analysis.Subp_Body) return Boolean
   is
      Referenced : constant Libadalang.Analysis.Basic_Decl :=
        Call.F_Name.P_Referenced_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Referenced) then
         return False;
      end if;

      return Referenced.P_Canonical_Part =
        Libadalang.Analysis.Basic_Decl (Subprogram).P_Canonical_Part;
   exception
      when others =>
         return False;
   end Is_Direct_Recursive_Call;

   --  True when Sibling is "for <Decl's name>'Address use ...;": the
   --  pre-Ada-2012 attribute-definition-clause spelling of an address
   --  clause, written as its own declarative item rather than as part of
   --  Decl's declaration, so neither P_Has_Aspect nor P_Get_Aspect sees it
   --  from Decl alone.
   function Is_Address_Clause_For
     (Sibling   : Libadalang.Analysis.Ada_Node'Class;
      Decl_Name : String) return Boolean
   is
   begin
      if Sibling.Kind /= Libadalang.Common.Ada_Attribute_Def_Clause then
         return False;
      end if;

      declare
         Attribute_Expr : constant Libadalang.Analysis.Name :=
           Sibling.As_Attribute_Def_Clause.F_Attribute_Expr;
      begin
         return not Libadalang.Analysis.Is_Null (Attribute_Expr)
           and then Attribute_Expr.Kind = Libadalang.Common.Ada_Attribute_Ref
           and then Canonical_Text
             (Attribute_Expr.As_Attribute_Ref.F_Attribute) = "address"
           and then Canonical_Text
             (Attribute_Expr.As_Attribute_Ref.F_Prefix) = Decl_Name;
      end;
   end Is_Address_Clause_For;

   function Is_Externally_Observable
     (Decl : Libadalang.Analysis.Basic_Decl'Class) return Boolean
   is
      --  P_Has_Aspect only answers for boolean aspects (it always reports
      --  Address as absent, aspect-specification or attribute-clause form
      --  alike); P_Get_Aspect / Exists is the general form that covers a
      --  value aspect such as Address too -- but only its aspect-
      --  specification spelling ("with Address => ..."). Checked
      --  individually, not as one "or else" chain: resolving a
      --  representation-clause-form Address can raise a Libadalang
      --  property error on an otherwise unrelated declaration, and that
      --  must not suppress a Volatile/Atomic match already found, nor the
      --  attribute-definition-clause fallback below.
      function Has_Named_Aspect (Name : String) return Boolean is
      begin
         return Libadalang.Analysis.Exists
           (Decl.P_Get_Aspect
              (Langkit_Support.Text.To_Unbounded_Text
                 (Langkit_Support.Text.To_Text (Name))));
      exception
         when others =>
            return False;
      end Has_Named_Aspect;
      --  "pragma Import (C, Sep, ...)" (clic) or the Import aspect.
      function Is_Imported return Boolean is
      begin
         return Decl.P_Is_Imported;
      exception
         when others =>
            return False;
      end Is_Imported;
   begin
      if Is_Imported
        or else Has_Named_Aspect ("Volatile")
        or else Has_Named_Aspect ("Atomic")
        or else Has_Named_Aspect ("Volatile_Full_Access")
        or else Has_Named_Aspect ("Address")
      then
         return True;
      end if;

      declare
         Decl_Name : constant String :=
           Canonical_Text (Decl.P_Defining_Name);
         Decl_List : constant Libadalang.Analysis.Ada_Node := Decl.Parent;
      begin
         if Decl_Name = "" or else Libadalang.Analysis.Is_Null (Decl_List)
         then
            return False;
         end if;

         for I in 1 .. Decl_List.Children_Count loop
            if Is_Address_Clause_For (Decl_List.Child (I), Decl_Name) then
               return True;
            end if;
         end loop;
      end;

      return False;
   exception
      when others =>
         --  Name resolution can legitimately fail for incomplete source.
         return False;
   end Is_Externally_Observable;

   function Is_Declared_Unreferenced
     (Decl : Libadalang.Analysis.Basic_Decl'Class) return Boolean
   is
      --  Whether the pragma Item names an object of Decl.
      function Names_Object
        (Item : Libadalang.Analysis.Pragma_Node) return Boolean is
      begin
         for Arg of Item.F_Args loop
            for Name of Decl.P_Defining_Names loop
               if Canonical_Text (Arg.As_Pragma_Argument_Assoc.F_Expr) =
                 Canonical_Text (Name)
               then
                  return True;
               end if;
            end loop;
         end loop;
         return False;
      end Names_Object;

      Aspects : constant Libadalang.Analysis.Aspect_Spec := Decl.F_Aspects;
      Item    : Libadalang.Analysis.Ada_Node;
   begin
      if not Libadalang.Analysis.Is_Null (Aspects) then
         for Assoc of Aspects.F_Aspect_Assocs loop
            if Canonical_Text (Assoc.F_Id) in "unreferenced" | "unused"
              and then
                (Libadalang.Analysis.Is_Null (Assoc.F_Expr)
                 or else Canonical_Text (Assoc.F_Expr) = "true")
            then
               return True;
            end if;
         end loop;
      end if;

      Item := Decl.Next_Sibling;
      while not Libadalang.Analysis.Is_Null (Item) loop
         if Item.Kind = Libadalang.Common.Ada_Pragma_Node
           and then Canonical_Text (Item.As_Pragma_Node.F_Id) in
             "unreferenced" | "unused"
           and then Names_Object (Item.As_Pragma_Node)
         then
            return True;
         end if;
         Item := Item.Next_Sibling;
      end loop;
      return False;
   exception
      when others =>
         return False;
   end Is_Declared_Unreferenced;

end Adalang_Analyzer.Checks.Data_Flow;
