--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Containers.Indefinite_Hashed_Sets;
with Ada.Exceptions;
with Ada.Strings.Hash;
with Ada.Unchecked_Deallocation;

with Langkit_Support.Errors;
with Libadalang.Common;

with Adalang_Analyzer.Ada_Text;      use Adalang_Analyzer.Ada_Text;
with Adalang_Analyzer.Checks.Data_Flow;
with Adalang_Analyzer.Config;        use Adalang_Analyzer.Config;
with Adalang_Analyzer.Flow_Interp;
with Adalang_Analyzer.Report;        use Adalang_Analyzer.Report;
with Adalang_Analyzer.Rules;         use Adalang_Analyzer.Rules;
with Adalang_Analyzer.SPARK_Dependency_Analysis;
with Adalang_Analyzer.SPARK_Readiness;
with Adalang_Analyzer.Text_Utils;    use Adalang_Analyzer.Text_Utils;

package body Adalang_Analyzer.Checks.Declarations is

   use type Libadalang.Analysis.Ada_Node;
   use type Libadalang.Analysis.Basic_Decl;
   use type Libadalang.Common.Ada_Node_Kind_Type;
   use type Adalang_Analyzer.Checks.Data_Flow.Access_Kind;

   package Identifier_Sets is new Ada.Containers.Indefinite_Hashed_Sets
     (Element_Type        => String,
      Hash                => Ada.Strings.Hash,
      Equivalent_Elements => "=");

   type Scope_Record;
   type Scope_Access is access Scope_Record;
   type Scope_Record is record
      Names : Identifier_Sets.Set;
      Outer : Scope_Access;
   end record;

   Current_Scope : Scope_Access;

   procedure Free is new Ada.Unchecked_Deallocation
     (Object => Scope_Record, Name => Scope_Access);

   function Opens_Shadowing_Scope
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
     (Node.Kind in Libadalang.Common.Ada_Subp_Body
        | Libadalang.Common.Ada_Decl_Block
        | Libadalang.Common.Ada_Package_Body);

   procedure Begin_Traversal is
      Old_Scope : Scope_Access;
   begin
      while Current_Scope /= null loop
         Old_Scope := Current_Scope;
         Current_Scope := Current_Scope.Outer;
         Free (Old_Scope);
      end loop;
   end Begin_Traversal;

   procedure Enter_Node (Node : Libadalang.Analysis.Ada_Node'Class) is
   begin
      if Opens_Shadowing_Scope (Node) then
         Current_Scope := new Scope_Record'
           (Names => Identifier_Sets.Empty_Set, Outer => Current_Scope);
      end if;
   end Enter_Node;

   procedure Leave_Node (Node : Libadalang.Analysis.Ada_Node'Class) is
      Old_Scope : Scope_Access;
   begin
      if Opens_Shadowing_Scope (Node) and then Current_Scope /= null then
         Old_Scope := Current_Scope;
         Current_Scope := Current_Scope.Outer;
         Free (Old_Scope);
      end if;
   end Leave_Node;

   procedure Register_Declaration
     (Node : Libadalang.Analysis.Ada_Node'Class) is
   begin
      if Current_Scope = null then
         return;
      elsif Node.Kind = Libadalang.Common.Ada_Object_Decl then
         for Id of Node.As_Object_Decl.F_Ids loop
            Current_Scope.Names.Include (Canonical_Text (Id));
         end loop;
      elsif Node.Kind = Libadalang.Common.Ada_Param_Spec then
         for Id of Node.As_Param_Spec.F_Ids loop
            Current_Scope.Names.Include (Canonical_Text (Id));
         end loop;
      end if;
   end Register_Declaration;

   --  True when some identifier under Node both spells Identifier and
   --  resolves to Decl. The text comparison is checked first (cheap) so
   --  that the semantic resolution call only runs on plausible matches.
   --  Shared by Unused_Parameter (Decl is the parameter's Param_Spec) and
   --  Unused_Variable (Decl is the local object's Object_Decl); matching by
   --  spelling first lets it correctly tell apart names declared together
   --  in one multi-name declaration, which all share the same Basic_Decl.
   function References_Named_Declaration
     (Node       : Libadalang.Analysis.Ada_Node'Class;
      Decl       : Libadalang.Analysis.Basic_Decl;
      Identifier : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Node.Kind = Libadalang.Common.Ada_Identifier
        and then Canonical_Text (Node) = Identifier
      then
         declare
            Referenced : constant Libadalang.Analysis.Basic_Decl :=
              Node.As_Name.P_Referenced_Decl (Imprecise_Fallback => True);
         begin
            --  Use the declaration named directly in the source, rather than
            --  the canonical storage object used by the data-flow checks. A
            --  write through an object rename is a use of the rename itself.
            --  When Libadalang cannot resolve a name in an otherwise valid
            --  unit, conservatively treat the matching spelling as a use.
            return Libadalang.Analysis.Is_Null (Referenced)
              or else Referenced = Decl;
         end;
      end if;

      for I in 1 .. Node.Children_Count loop
         if References_Named_Declaration (Node.Child (I), Decl, Identifier) then
            return True;
         end if;
      end loop;

      return False;
   exception
      when others =>
         --  Mirrors the conservative fallback above: an identifier whose
         --  resolution outright raises, rather than returning null, is
         --  still treated as a use rather than silently propagating and
         --  discarding every other check for the enclosing subprogram.
         return True;
   end References_Named_Declaration;

   function Effective_Package
     (Target : Libadalang.Analysis.Basic_Decl)
      return Libadalang.Analysis.Basic_Decl
   is
      Current : Libadalang.Analysis.Basic_Decl := Target;
   begin
      if Current.Kind = Libadalang.Common.Ada_Package_Renaming_Decl then
         Current :=
           Current.As_Package_Renaming_Decl.P_Final_Renamed_Package;
      end if;
      if not Libadalang.Analysis.Is_Null (Current)
        and then Current.Kind = Libadalang.Common.Ada_Generic_Package_Instantiation
      then
         declare
            Instance : constant
              Libadalang.Analysis.Generic_Package_Instantiation :=
                Current.As_Generic_Package_Instantiation;
         begin
            Current := Libadalang.Analysis.Basic_Decl
              (Instance.P_Designated_Generic_Decl);
         exception
            when others =>
               --  Designating the generic can fail where resolving its
               --  name alone still succeeds.
               Current := Instance.F_Generic_Pkg_Name.P_Referenced_Decl
                 (Imprecise_Fallback => True);
         end;
      end if;
      return (if Libadalang.Analysis.Is_Null (Current) then Target
              else Current);
   exception
      when others =>
         return Target;
   end Effective_Package;

   --  True when some Name under Node resolves to a declaration owned by
   --  the unit at Target_Filename. Unresolved names,
   --  and dotted-name prefixes, are only treated as a conservative
   --  "possible reference" when their spelling matches Simple_Name (the
   --  with'd unit's own relative name) -- unlike
   --  References_Named_Declaration's blanket "unresolved means used"
   --  fallback, since here almost every identifier in the file is
   --  irrelevant to any one with clause, and treating every resolution
   --  failure as a use would make the check never fire.
   function Any_Reference_To_Unit
     (Node            : Libadalang.Analysis.Ada_Node'Class;
      Target_Filename : String;
      Simple_Name     : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Node.Kind = Libadalang.Common.Ada_Identifier then
         declare
            Referenced : constant Libadalang.Analysis.Basic_Decl :=
              Node.As_Name.P_Referenced_Decl (Imprecise_Fallback => True);
         begin
            if (not Libadalang.Analysis.Is_Null (Referenced)
                and then Referenced.Unit.Get_Filename = Target_Filename)
              or else
                (Canonical_Text (Node) = Simple_Name
                 and then
                   (Libadalang.Analysis.Is_Null (Referenced)
                    --  A dotted prefix spelled like the with'd unit
                    --  ("System.Address") counts even when resolution
                    --  picks another unit, e.g. a child GNATCOLL.Mmap.System
                    --  that Ada visibility would not select (FP-069).
                    or else Node.Parent.Kind =
                      Libadalang.Common.Ada_Dotted_Name))
            then
               return True;
            end if;
         end;
      end if;

      for I in 1 .. Node.Children_Count loop
         if Any_Reference_To_Unit (Node.Child (I), Target_Filename, Simple_Name)
         then
            return True;
         end if;
      end loop;

      return False;
   exception
      when others =>
         --  A resolution failure that raises rather than returning null is
         --  treated the same as the explicit null-and-spelling-match case
         --  above: conservatively count this subtree as a possible use.
         return True;
   end Any_Reference_To_Unit;

   function Unresolved_Use_Visible_Reference
     (Unit   : Libadalang.Analysis.Compilation_Unit;
      Target : Libadalang.Analysis.Basic_Decl) return Boolean
   is
      Declared : Identifier_Sets.Set;

      procedure Collect_Declared (Node : Libadalang.Analysis.Ada_Node'Class)
      is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return;
         elsif Node.Kind = Libadalang.Common.Ada_Defining_Name then
            Declared.Include (Canonical_Text (Node.As_Defining_Name.F_Name));
         end if;

         for I in 1 .. Node.Children_Count loop
            Collect_Declared (Node.Child (I));
         end loop;
      end Collect_Declared;

      function Names_Target
        (Name : Libadalang.Analysis.Name'Class) return Boolean
      is
      begin
         --  The use clause's own name may fail to resolve too, so fall back
         --  on its spelling matching the target's full defining name.
         if Canonical_Text (Name) = Canonical_Text (Target.P_Defining_Name)
         then
            return True;
         end if;
         return Name.P_Referenced_Decl (Imprecise_Fallback => True) = Target;
      exception
         when others =>
            return False;
      end Names_Target;

      function Has_Use_Clause
        (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif Node.Kind = Libadalang.Common.Ada_Use_Package_Clause then
            for Pkg of Node.As_Use_Package_Clause.F_Packages loop
               if Names_Target (Pkg) then
                  return True;
               end if;
            end loop;
            return False;
         end if;

         for I in 1 .. Node.Children_Count loop
            if Has_Use_Clause (Node.Child (I)) then
               return True;
            end if;
         end loop;

         return False;
      end Has_Use_Clause;

      function Has_Unresolved_Declared_Name
        (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif Node.Kind = Libadalang.Common.Ada_Identifier
           and then Declared.Contains (Canonical_Text (Node))
         then
            begin
               if Libadalang.Analysis.Is_Null
                 (Node.As_Name.P_Referenced_Decl (Imprecise_Fallback => True))
               then
                  return True;
               end if;
            exception
               when others =>
                  return True;
            end;
         end if;

         for I in 1 .. Node.Children_Count loop
            if Has_Unresolved_Declared_Name (Node.Child (I)) then
               return True;
            end if;
         end loop;

         return False;
      end Has_Unresolved_Declared_Name;
   begin
      if not Has_Use_Clause (Unit) then
         return False;
      end if;

      Collect_Declared (Effective_Package (Target));
      return Has_Unresolved_Declared_Name (Unit.F_Body);
   end Unresolved_Use_Visible_Reference;

   --  The current scope is deliberately skipped: this rule only diagnoses
   --  hiding across a lexical-scope boundary. Each lookup visits the usually
   --  tiny scope stack and performs an O(1) hashed-set query at every level.
   function Shadows_Enclosing_Declaration (Name : String) return Boolean is
      Scope : Scope_Access :=
        (if Current_Scope = null then null else Current_Scope.Outer);
   begin
      while Scope /= null loop
         if Scope.Names.Contains (Name) then
            return True;
         end if;
         Scope := Scope.Outer;
      end loop;
      return False;
   end Shadows_Enclosing_Declaration;

   --  Sums the decision points in Node's subtree (if/elsif, loops,
   --  exception handlers each add 1, an N-way case adds N-1, and each
   --  short-circuit "and then"/"or else" adds 1), the standard count of
   --  independent paths added to a base complexity of 1 per subprogram.
   --  A nested subprogram body stops the walk and contributes 0, since it
   --  is scored separately when Analyze_Subprogram visits it in turn.
   function Cyclomatic_Value
     (Node : Libadalang.Analysis.Ada_Node'Class) return Natural
   is
      Result : Natural := 0;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return 0;
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_If_Stmt
            | Libadalang.Common.Ada_Elsif_Stmt_Part
            | Libadalang.Common.Ada_For_Loop_Stmt
            | Libadalang.Common.Ada_Loop_Stmt
            | Libadalang.Common.Ada_While_Loop_Stmt
            | Libadalang.Common.Ada_Exception_Handler =>
            Result := 1;

         when Libadalang.Common.Ada_Case_Stmt =>
            declare
               Count : constant Natural :=
                 Node.As_Case_Stmt.F_Alternatives.Children_Count;
            begin
               if Count > 0 then
                  Result := Count - 1;
               end if;
            end;

         when Libadalang.Common.Ada_Bin_Op =>
            if Node.As_Bin_Op.F_Op in
              Libadalang.Common.Ada_Op_And_Then
                | Libadalang.Common.Ada_Op_Or_Else
            then
               Result := 1;
            end if;

         when Libadalang.Common.Ada_Subp_Body =>
            --  A nested subprogram has its own independent complexity score.
            return 0;

         when others =>
            null;  --  adalang-analyzer: ignore Null_Statement
      end case;

      for I in 1 .. Node.Children_Count loop
         Result := Result + Cyclomatic_Value (Node.Child (I));
      end loop;

      return Result;
   end Cyclomatic_Value;

   --  Deepest control-flow nesting level reached under Node, starting from
   --  Depth. If, case, loop, extended-return, and declare-block statements
   --  each add one level; elsif/else parts share their enclosing if
   --  statement's level rather than adding their own. A nested subprogram
   --  body stops the walk (it is scored separately in its own
   --  Analyze_Subprogram call), matching Cyclomatic_Value's scoping.
   function Max_Nesting_Depth
     (Node : Libadalang.Analysis.Ada_Node'Class; Depth : Natural) return Natural
   is
      Result      : Natural := Depth;
      Child_Depth : Natural := Depth;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return Depth;
      end if;

      if Node.Kind = Libadalang.Common.Ada_Subp_Body then
         return Depth;
      end if;

      if Node.Kind in Libadalang.Common.Ada_If_Stmt
           | Libadalang.Common.Ada_Case_Stmt
           | Libadalang.Common.Ada_For_Loop_Stmt
           | Libadalang.Common.Ada_While_Loop_Stmt
           | Libadalang.Common.Ada_Loop_Stmt
           | Libadalang.Common.Ada_Extended_Return_Stmt
           | Libadalang.Common.Ada_Decl_Block
      then
         Child_Depth := Depth + 1;
      end if;

      for I in 1 .. Node.Children_Count loop
         declare
            Sub_Depth : constant Natural :=
              Max_Nesting_Depth (Node.Child (I), Child_Depth);
         begin
            if Sub_Depth > Result then
               Result := Sub_Depth;
            end if;
         end;
      end loop;

      return Result;
   end Max_Nesting_Depth;

   --  Number of return statements under Node, not descending into a nested
   --  subprogram body (its own returns belong to that subprogram, not the
   --  one being counted here). Backs No_Multiple_Return.
   function Count_Return_Statements
     (Node : Libadalang.Analysis.Ada_Node'Class) return Natural
   is
      Result : Natural := 0;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return 0;
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Return_Stmt
            | Libadalang.Common.Ada_Extended_Return_Stmt =>
            Result := 1;

         when Libadalang.Common.Ada_Subp_Body =>
            return 0;

         when others =>
            null;  --  adalang-analyzer: ignore Null_Statement
      end case;

      for I in 1 .. Node.Children_Count loop
         Result := Result + Count_Return_Statements (Node.Child (I));
      end loop;

      return Result;
   end Count_Return_Statements;

   function Parameter_Name_Matches
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind /= Libadalang.Common.Ada_Identifier
        or else Canonical_Text (Node) /= Name
      then
         return False;
      end if;

      declare
         Referenced : constant Libadalang.Analysis.Basic_Decl :=
           Node.As_Name.P_Referenced_Decl (Imprecise_Fallback => True);
      begin
         return Libadalang.Analysis.Is_Null (Referenced)
           or else Referenced = Libadalang.Analysis.Basic_Decl (Param)
           or else Referenced.P_Canonical_Part
             (Imprecise_Fallback => True) =
               Libadalang.Analysis.Basic_Decl (Param).P_Canonical_Part
                 (Imprecise_Fallback => True)
           or else Referenced.Kind in Libadalang.Common.Ada_Param_Spec_Range;
      end;
   exception
      when others =>
         return True;
   end Parameter_Name_Matches;

   function Contains_Parameter_Reference
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Parameter_Name_Matches (Node, Param, Name) then
         return True;
      end if;

      for I in 1 .. Node.Children_Count loop
         if Contains_Parameter_Reference (Node.Child (I), Param, Name) then
            return True;
         end if;
      end loop;
      return False;
   end Contains_Parameter_Reference;

   function Association_Uses_Parameter_Mode
     (Assoc    : Libadalang.Analysis.Param_Assoc;
      Param    : Libadalang.Analysis.Param_Spec;
      Name     : String;
      For_Read : Boolean) return Boolean
   is
      Found_Formal : Boolean := False;
   begin
      if not Contains_Parameter_Reference
        (Assoc.F_R_Expr, Param, Name)
      then
         return False;
      end if;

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
               if For_Read
                 and then Ancestor.As_Param_Spec.F_Mode.Kind not in
                   Libadalang.Common.Ada_Mode_Out_Range
               then
                  return True;
               elsif not For_Read
                 and then Ancestor.As_Param_Spec.F_Mode.Kind in
                   Libadalang.Common.Ada_Mode_Out_Range
                     | Libadalang.Common.Ada_Mode_In_Out_Range
               then
                  return True;
               end if;
            end if;
         end;
      end loop;

      --  An unresolved profile is not enough evidence to recommend a mode
      --  change. Conservatively classify the actual as both read and written.
      return not Found_Formal;
   exception
      when others =>
         return True;
   end Association_Uses_Parameter_Mode;

   function Call_Uses_Parameter_Mode
     (Node     : Libadalang.Analysis.Ada_Node'Class;
      Param    : Libadalang.Analysis.Param_Spec;
      Name     : String;
      For_Read : Boolean) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Node.Kind = Libadalang.Common.Ada_Param_Assoc then
         return Association_Uses_Parameter_Mode
           (Node.As_Param_Assoc, Param, Name, For_Read);
      end if;

      for I in 1 .. Node.Children_Count loop
         if Call_Uses_Parameter_Mode
           (Node.Child (I), Param, Name, For_Read)
         then
            return True;
         end if;
      end loop;
      return False;
   end Call_Uses_Parameter_Mode;

   function Dot_Call_Writes_Prefix
     (Callee : Libadalang.Analysis.Name;
      Param  : Libadalang.Analysis.Param_Spec;
      Name   : String) return Boolean;
   --  Given with its body, below.

   function Parameter_Is_Read
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Node.Kind = Libadalang.Common.Ada_Assign_Stmt then
         declare
            Stmt : constant Libadalang.Analysis.Assign_Stmt :=
              Node.As_Assign_Stmt;
         begin
            if Parameter_Is_Read (Stmt.F_Expr, Param, Name) then
               return True;
            elsif Stmt.F_Dest.Kind = Libadalang.Common.Ada_Call_Expr then
               return Parameter_Is_Read
                 (Stmt.F_Dest.As_Call_Expr.F_Suffix, Param, Name);
            elsif Stmt.F_Dest.Kind /= Libadalang.Common.Ada_Identifier then
               return Parameter_Is_Read (Stmt.F_Dest, Param, Name);
            end if;
            return False;
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Call_Expr then
         return Call_Uses_Parameter_Mode
             (Node.As_Call_Expr.F_Suffix, Param, Name, For_Read => True)
           or else
             (Node.Parent.Kind = Libadalang.Common.Ada_Call_Stmt
              and then Contains_Parameter_Reference
                (Node.As_Call_Expr.F_Name, Param, Name))
           --  The prefix of a function call that can write it is an in out
           --  actual, or an out one: "return Self.Parse_Impl (...,
           --  Self.Data.Default_Result, null);" (GNATcoll's Opt_Parse).
           or else Dot_Call_Writes_Prefix
             (Node.As_Call_Expr.F_Name, Param, Name);
      elsif Parameter_Name_Matches (Node, Param, Name) then
         return True;
      end if;

      for I in 1 .. Node.Children_Count loop
         if Parameter_Is_Read (Node.Child (I), Param, Name) then
            return True;
         end if;
      end loop;
      return False;
   end Parameter_Is_Read;

   --  Whether Param is the object an assignment destination ultimately
   --  writes: only the base object a selector/index/dereference chain
   --  reaches is written, not any index, slice bound, or selector suffix
   --  used along the way to reach it (those are reads, and the read-side
   --  walker separately accounts for them). Writing State.Field or
   --  State (Index) writes State even though the destination as a whole is
   --  not the parameter identifier; conversely, writing Arr (Idx) does not
   --  write Idx, even though Idx's own text appears inside Dest. A
   --  destination shape this doesn't specifically recognize (e.g. a slice)
   --  falls back to the older, broader "appears anywhere in Dest" test.
   function Write_Target_Contains_Parameter
     (Dest  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Dest) then
         return False;
      end if;

      case Dest.Kind is
         when Libadalang.Common.Ada_Identifier =>
            return Parameter_Name_Matches (Dest, Param, Name);

         when Libadalang.Common.Ada_Dotted_Name =>
            return Write_Target_Contains_Parameter
              (Dest.As_Dotted_Name.F_Prefix, Param, Name);

         when Libadalang.Common.Ada_Call_Expr =>
            --  Array indexing or slicing: only the prefix identifies the
            --  object being written. The suffix holds index or slice-bound
            --  expressions, which merely read whatever they reference.
            return Write_Target_Contains_Parameter
              (Dest.As_Call_Expr.F_Name, Param, Name);

         when Libadalang.Common.Ada_Explicit_Deref =>
            return Write_Target_Contains_Parameter
              (Dest.As_Explicit_Deref.F_Prefix, Param, Name);

         when others =>
            return Contains_Parameter_Reference (Dest, Param, Name);
      end case;
   end Write_Target_Contains_Parameter;

   --  Whether Loop_Stmt, a "for Element of Container" loop, writes through
   --  its element: the element is a variable view of each component, so an
   --  assignment to it, a prefixed call on it ("Pin.Set;"), or passing it
   --  as an actual may modify Container (FP-076). Any call mentioning the
   --  element counts, since its mode is not resolved here.
   function Loop_Element_Written
     (Loop_Stmt : Libadalang.Analysis.For_Loop_Stmt) return Boolean
   is
      Element : constant String :=
        Canonical_Text
          (Loop_Stmt.F_Spec.As_For_Loop_Spec.F_Var_Decl.F_Id.F_Name);

      function Root_Is_Element
        (Target : Libadalang.Analysis.Ada_Node'Class) return Boolean
      is
         Current : Libadalang.Analysis.Ada_Node := Target.As_Ada_Node;
      begin
         loop
            case Current.Kind is
               when Libadalang.Common.Ada_Dotted_Name =>
                  Current := Current.As_Dotted_Name.F_Prefix.As_Ada_Node;
               when Libadalang.Common.Ada_Call_Expr =>
                  Current := Current.As_Call_Expr.F_Name.As_Ada_Node;
               when Libadalang.Common.Ada_Explicit_Deref =>
                  Current := Current.As_Explicit_Deref.F_Prefix.As_Ada_Node;
               when Libadalang.Common.Ada_Identifier =>
                  return Canonical_Text (Current) = Element;
               when others =>
                  return False;
            end case;
         end loop;
      end Root_Is_Element;

      function Mentions_Element
        (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif Node.Kind = Libadalang.Common.Ada_Identifier then
            return Canonical_Text (Node) = Element;
         end if;
         for I in 1 .. Node.Children_Count loop
            if Mentions_Element (Node.Child (I)) then
               return True;
            end if;
         end loop;
         return False;
      end Mentions_Element;

      function Writes
        (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif (Node.Kind = Libadalang.Common.Ada_Assign_Stmt
                and then Root_Is_Element (Node.As_Assign_Stmt.F_Dest))
           or else
             (Node.Kind = Libadalang.Common.Ada_Call_Stmt
              and then Mentions_Element (Node.As_Call_Stmt.F_Call))
         then
            return True;
         end if;
         for I in 1 .. Node.Children_Count loop
            if Writes (Node.Child (I)) then
               return True;
            end if;
         end loop;
         return False;
      end Writes;
   begin
      return Writes (Loop_Stmt.F_Stmts);
   exception
      when others =>
         return True;
   end Loop_Element_Written;

   --  Whether Node is the address of, or an access value to, Param or a
   --  part of it ("Lock.Is_Locked'Address",
   --  "Item.Owner'Unchecked_Access"): what it is given can write Param
   --  without naming it, as "Atomic_Clear (Lock.Is_Locked'Address,
   --  Mem_Release);" does, an intrinsic whose formal is an in
   --  System.Address (Ironclad's Synchronization.Release, FP-201). Only
   --  the object the prefix denotes counts: in "Data (Slot)'Address", Slot
   --  is read.
   function Is_Parameter_Reference_Given
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is (Node.Kind = Libadalang.Common.Ada_Attribute_Ref
       and then Canonical_Text (Node.As_Attribute_Ref.F_Attribute) in
         "address" | "access" | "unchecked_access" | "unrestricted_access"
       and then Write_Target_Contains_Parameter
         (Node.As_Attribute_Ref.F_Prefix, Param, Name));

   --  Whether Node or a node under it is such an attribute reference.
   function Gives_Away_Parameter
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Is_Parameter_Reference_Given (Node, Param, Name) then
         return True;
      end if;
      for I in 1 .. Node.Children_Count loop
         if Gives_Away_Parameter (Node.Child (I), Param, Name) then
            return True;
         end if;
      end loop;
      return False;
   end Gives_Away_Parameter;

   --  Whether Name, "Param", "Param.Field", "Param.Field (I)"..., reaches its
   --  object through an access value, dereferenced explicitly or not: what
   --  is written there is the object designated, not the parameter.
   function Reached_Through_Access
     (Name : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Current : Libadalang.Analysis.Ada_Node := Name.As_Ada_Node;

      function Is_Access_Value return Boolean is
         Typ : constant Libadalang.Analysis.Base_Type_Decl :=
           Current.As_Expr.P_Expression_Type;
      begin
         return not Libadalang.Analysis.Is_Null (Typ)
           and then Typ.P_Is_Access_Type (Current);
      exception
         when others =>
            return False;
      end Is_Access_Value;
   begin
      loop
         if Current.Kind = Libadalang.Common.Ada_Explicit_Deref
           or else Is_Access_Value
         then
            return True;
         end if;
         case Current.Kind is
            when Libadalang.Common.Ada_Dotted_Name =>
               Current := Current.As_Dotted_Name.F_Prefix.As_Ada_Node;
            when Libadalang.Common.Ada_Call_Expr =>
               Current := Current.As_Call_Expr.F_Name.As_Ada_Node;
            when others =>
               return False;
         end case;
      end loop;
   end Reached_Through_Access;

   --  Whether Callee names a subprogram called in prefixed notation whose
   --  prefix, Param or a part of it, is the actual of a first formal the
   --  subprogram can write: of mode out or in out, or of an anonymous
   --  access type. A function so called inside an expression writes its
   --  prefix as a procedure call statement does ("return S.Connect (CB);",
   --  Connect taking "S : in out Signal": adi2's Adi.Signal.Connect_Unique;
   --  "X := S.Pop;"). Not when the prefix is reached through an access value:
   --  "Temp := Self.Hw.Read (...);", Hw of an access type, only reads Self
   --  (BBS-BBB-Ada's L3GD20H.Present).
   function Dot_Call_Writes_Prefix
     (Callee : Libadalang.Analysis.Name;
      Param  : Libadalang.Analysis.Param_Spec;
      Name   : String) return Boolean
   is
   begin
      if Callee.Kind /= Libadalang.Common.Ada_Dotted_Name
        or else not Callee.P_Is_Dot_Call
        or else not Write_Target_Contains_Parameter
                      (Callee.As_Dotted_Name.F_Prefix, Param, Name)
        or else Reached_Through_Access (Callee.As_Dotted_Name.F_Prefix)
      then
         return False;
      end if;
      declare
         Spec : constant Libadalang.Analysis.Base_Formal_Param_Holder :=
           Callee.P_Called_Subp_Spec;
      begin
         if Libadalang.Analysis.Is_Null (Spec)
           or else Spec.Kind /= Libadalang.Common.Ada_Subp_Spec
         then
            return False;
         end if;
         for First of Spec.As_Subp_Spec.P_Params loop
            return First.F_Mode.Kind in Libadalang.Common.Ada_Mode_Out
                                      | Libadalang.Common.Ada_Mode_In_Out
              or else First.F_Type_Expr.Kind =
                        Libadalang.Common.Ada_Anonymous_Type;
         end loop;
         return False;
      end;
   exception
      when others =>
         return False;
   end Dot_Call_Writes_Prefix;

   function Parameter_Is_Written
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Node.Kind = Libadalang.Common.Ada_Assign_Stmt then
         declare
            Dest : constant Libadalang.Analysis.Name :=
              Node.As_Assign_Stmt.F_Dest;
         begin
            if Write_Target_Contains_Parameter (Dest, Param, Name) then
               return True;
            end if;
            --  Param is not the assignment's own destination, but the RHS
            --  can still be, or contain, a call using Param as an out/
            --  in-out actual -- e.g. a function called for its return
            --  value inside a larger expression, such as "Result :=
            --  Statement_Initialization (..., Bad_Return);" where
            --  Bad_Return is forwarded in-out. This whole Ada_Assign_Stmt
            --  case always returns rather than falling through to the
            --  generic child recursion below, where the Ada_Call_Expr
            --  case that would recognize that write lives, so delegate to
            --  it explicitly over the RHS.
            return Parameter_Is_Written
              (Node.As_Assign_Stmt.F_Expr, Param, Name);
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Call_Expr then
         return Call_Uses_Parameter_Mode
             (Node.As_Call_Expr.F_Suffix, Param, Name, For_Read => False)
           or else
             (Node.Parent.Kind = Libadalang.Common.Ada_Call_Stmt
              and then Contains_Parameter_Reference
                (Node.As_Call_Expr.F_Name, Param, Name))
           or else Dot_Call_Writes_Prefix
             (Node.As_Call_Expr.F_Name, Param, Name)
           or else Gives_Away_Parameter
             (Node.As_Call_Expr.F_Suffix, Param, Name);
      elsif (Node.Kind = Libadalang.Common.Ada_For_Loop_Stmt
             and then Node.As_For_Loop_Stmt.F_Spec.As_For_Loop_Spec
                        .F_Loop_Type.Kind = Libadalang.Common.Ada_Iter_Type_Of
             and then Contains_Parameter_Reference
               (Node.As_For_Loop_Stmt.F_Spec.As_For_Loop_Spec.F_Iter_Expr,
                Param, Name)
             and then Loop_Element_Written (Node.As_For_Loop_Stmt))
        or else Is_Parameter_Reference_Given (Node, Param, Name)
        --  A parameterless function called in prefixed notation.
        or else (Node.Kind = Libadalang.Common.Ada_Dotted_Name
                 and then Dot_Call_Writes_Prefix (Node.As_Name, Param, Name))
      then
         return True;
      elsif Node.Kind = Libadalang.Common.Ada_Call_Stmt
        and then Node.As_Call_Stmt.F_Call.Kind =
          Libadalang.Common.Ada_Dotted_Name
      then
         --  A parameterless prefixed procedure call has no Call_Expr node:
         --  Libadalang represents "Object.Clear;" as a bare dotted name.
         --  Treat the prefix like the controlling actual, consistently with
         --  the Call_Expr case above.
         return Contains_Parameter_Reference
           (Node.As_Call_Stmt.F_Call.As_Dotted_Name.F_Prefix, Param, Name);
      end if;

      for I in 1 .. Node.Children_Count loop
         if Parameter_Is_Written (Node.Child (I), Param, Name) then
            return True;
         end if;
      end loop;
      return False;
   end Parameter_Is_Written;

   --  Whether Node writes Param as a whole -- a direct assignment ("Param
   --  := ...;"), forwarding to another out/in-out formal, or a
   --  parameterless prefixed mutator call ("Param.Operation;") -- as
   --  opposed to only a selected component, indexed component, or slice of
   --  it ("Param.Field := ...;", "Param (I) := ...;"). Recommending mode
   --  "out" for a parameter written only through such a partial
   --  assignment destination would misrepresent its contract: "out"
   --  formally disclaims any need for the incoming value, but a partial
   --  write inherently depends on every part it does not touch already
   --  holding a meaningful value from before the call (observed in the
   --  wild: AWS.Config.Set's single-field config setters, each writing
   --  one element of a many-element parameter array through "O.P
   --  (Some_Key).Some_Field := Value;" while leaving every other
   --  configuration value untouched, which Write_Target_Contains
   --  Parameter's coarse, any-depth unwrap credited as writing the whole
   --  Object). Identical to Parameter_Is_Written except for the
   --  Assign_Stmt case, which requires the destination to be Param
   --  itself rather than unwrapping down to it -- the other write shapes
   --  already forward or fully replace the parameter, so they need no
   --  narrower check here.
   function Parameter_Is_Wholly_Written
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Node.Kind = Libadalang.Common.Ada_Assign_Stmt then
         if Parameter_Name_Matches
           (Node.As_Assign_Stmt.F_Dest, Param, Name)
         then
            return True;
         end if;
         --  See the identical fallthrough in Parameter_Is_Written: a call
         --  forwarding Param as an out/in-out actual, embedded in the
         --  RHS of an assignment to something else, must still count as
         --  writing Param even though the destination doesn't.
         return Parameter_Is_Wholly_Written
           (Node.As_Assign_Stmt.F_Expr, Param, Name);
      elsif Node.Kind = Libadalang.Common.Ada_Call_Expr then
         return Call_Uses_Parameter_Mode
             (Node.As_Call_Expr.F_Suffix, Param, Name, For_Read => False)
           or else
             (Node.Parent.Kind = Libadalang.Common.Ada_Call_Stmt
              and then Contains_Parameter_Reference
                (Node.As_Call_Expr.F_Name, Param, Name));
      elsif Node.Kind = Libadalang.Common.Ada_Call_Stmt
        and then Node.As_Call_Stmt.F_Call.Kind =
          Libadalang.Common.Ada_Dotted_Name
      then
         return Contains_Parameter_Reference
           (Node.As_Call_Stmt.F_Call.As_Dotted_Name.F_Prefix, Param, Name);
      end if;

      for I in 1 .. Node.Children_Count loop
         if Parameter_Is_Wholly_Written (Node.Child (I), Param, Name) then
            return True;
         end if;
      end loop;
      return False;
   end Parameter_Is_Wholly_Written;

   --  Reports Unused_Variable for every local object declared directly in
   --  Decls that is referenced nowhere among its sibling declarations or
   --  within Stmts, then recurses into every nested declare block
   --  reachable through Stmts so a local declared inside one is checked
   --  too, not just a subprogram's own top-level declarations. Does not
   --  descend into a nested subprogram body: its own locals are checked
   --  independently when Analyze_Subprogram runs for it.
   procedure Check_Unused_Variables_In_Scope
     (Unit  : Libadalang.Analysis.Analysis_Unit;
      Decls : Libadalang.Analysis.Ada_Node'Class;
      Stmts : Libadalang.Analysis.Ada_Node'Class)
   is
      procedure Find_Nested_Decl_Blocks
        (Node : Libadalang.Analysis.Ada_Node'Class)
      is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return;
         elsif Node.Kind = Libadalang.Common.Ada_Decl_Block then
            declare
               Block : constant Libadalang.Analysis.Decl_Block :=
                 Node.As_Decl_Block;
            begin
               Check_Unused_Variables_In_Scope
                 (Unit, Block.F_Decls.F_Decls, Block.F_Stmts);
            end;
            return;
         elsif Node.Kind = Libadalang.Common.Ada_Subp_Body then
            return;
         end if;

         for I in 1 .. Node.Children_Count loop
            Find_Nested_Decl_Blocks (Node.Child (I));
         end loop;
      end Find_Nested_Decl_Blocks;
   begin
      for I in 1 .. Decls.Children_Count loop
         declare
            Item : constant Libadalang.Analysis.Ada_Node := Decls.Child (I);
         begin
            if not Libadalang.Analysis.Is_Null (Item)
              and then Item.Kind = Libadalang.Common.Ada_Object_Decl
            then
               declare
                  Decl : constant Libadalang.Analysis.Object_Decl :=
                    Item.As_Object_Decl;
               begin
                  for Id of Decl.F_Ids loop
                     declare
                        Name : constant String := Canonical_Text (Id);
                        Basic : constant Libadalang.Analysis.Basic_Decl :=
                          Libadalang.Analysis.Basic_Decl (Decl);
                        Used_Elsewhere : Boolean := False;
                     begin
                        --  Scan sibling declarations only, skipping this
                        --  declaration's own node: it always contains Id's
                        --  defining occurrence, which would otherwise be
                        --  misread as a use of itself.
                        for J in 1 .. Decls.Children_Count loop
                           if J /= I
                             and then References_Named_Declaration
                               (Decls.Child (J), Basic, Name)
                           then
                              Used_Elsewhere := True;
                              exit;  --  adalang-analyzer: ignore No_Exit
                           end if;
                        end loop;

                        --  "Ignored : constant Result := Run (App);" is
                        --  there for what the call does (FP-221).
                        if not Used_Elsewhere
                          and then not Is_Discard_Name (Name)
                          and then not References_Named_Declaration
                            (Stmts, Basic, Name)
                          and then not Data_Flow.Is_Declared_Unreferenced
                            (Decl)
                        then
                           Report_Rule_Violation
                             (Unit, Id, Unused_Variable,
                              "variable '" & Node_Text (Id) &
                                "' is never referenced");
                        end if;
                     end;
                  end loop;
               end;
            end if;
         end;
      end loop;

      Find_Nested_Decl_Blocks (Stmts);
   end Check_Unused_Variables_In_Scope;

   --  Reports Missing_Overriding_Indicator when Node genuinely overrides an
   --  inherited primitive (Overriding_Field_Value is anything other than
   --  the 'overriding' keyword itself). Resolving whether Node overrides
   --  anything requires semantic analysis that can fail on unresolved or
   --  non-primitive code, so any failure is treated the same as "does not
   --  override" rather than risking a false positive.
   procedure Check_Overriding_Indicator
     (Unit                    : Libadalang.Analysis.Analysis_Unit;
      Node                    : Libadalang.Analysis.Basic_Decl'Class;
      Spec                    : Libadalang.Analysis.Base_Subp_Spec'Class;
      Overriding_Field_Value  : Libadalang.Analysis.Overriding_Node)
   is
   begin
      if Overriding_Field_Value.Kind =
        Libadalang.Common.Ada_Overriding_Overriding
      then
         return;
      end if;

      --  Only primitives of tagged types can override another operation.
      --  Besides avoiding needless semantic work for ordinary helpers, this
      --  guards P_Base_Subp_Declarations from known Libadalang failures on
      --  profiles whose formal types are access-type aliases.
      if Libadalang.Analysis.Is_Null
        (Spec.P_Primitive_Subp_Tagged_Type (Imprecise_Fallback => True))
      then
         return;
      end if;

      declare
         Base : constant Libadalang.Analysis.Basic_Decl_Array :=
           Node.P_Base_Subp_Declarations (Imprecise_Fallback => True);
      begin
         if Base'Length > 1 then
            Report_Rule_Violation
              (Unit, Node, Missing_Overriding_Indicator,
               "subprogram overrides an inherited operation without the " &
               "'overriding' keyword");
         end if;
      end;
   exception
      when E : Langkit_Support.Errors.Property_Error =>
         --  Some otherwise valid profiles cannot be classified as tagged
         --  primitives by Libadalang (notably access-type aliases). An
         --  unresolved profile is not evidence of a missing indicator.
         Log_Verbose_Once
           ("Missing_Overriding_Indicator skipped unresolved profile at "
            & Safe_Filename (Unit) & ":"
            & To_Decimal (Natural (Node.Sloc_Range.Start_Line)) & ": "
            & Ada.Exceptions.Exception_Message (E));
      when E : others =>
         Report_Recoverable_Failure_Once
           (Rule       => "Missing_Overriding_Indicator",
            Operation  => "resolve overridden base declarations",
            Source     =>
              Safe_Filename (Unit) & ":"
              & To_Decimal (Natural (Node.Sloc_Range.Start_Line)),
            Occurrence => E);
   end Check_Overriding_Indicator;

   --  Whether Subprogram's parameter modes are dictated from outside, so a
   --  mode change Wrong_Parameter_Mode would suggest is not possible
   --  (FP-077): it overrides an inherited operation, whose modes it must
   --  conform to, or its name is the prefix of an 'Access-family attribute
   --  or an actual in a generic instantiation in the same unit, binding it
   --  to a fixed profile (e.g. AUnit's "Register_Routine (T,
   --  Test_CRC_Output'Access, ...)"). Matching by name is conservative:
   --  an unrelated overload of the same name also suppresses the advice.
   function Profile_Is_Fixed
     (Unit       : Libadalang.Analysis.Analysis_Unit;
      Subprogram : Libadalang.Analysis.Subp_Body) return Boolean
   is
      Name : constant String :=
        Canonical_Text (Subprogram.F_Subp_Spec.F_Subp_Name.F_Name);

      function Binds_Profile
        (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif Node.Kind = Libadalang.Common.Ada_Attribute_Ref then
            declare
               Attribute : constant String :=
                 Canonical_Text (Node.As_Attribute_Ref.F_Attribute);
               Prefix : constant Libadalang.Analysis.Name :=
                 Node.As_Attribute_Ref.F_Prefix;
            begin
               if (Attribute = "access"
                   or else Attribute = "unrestricted_access"
                   or else Attribute = "unchecked_access")
                 and then
                   (Canonical_Text (Prefix) = Name
                    or else
                      (Prefix.Kind = Libadalang.Common.Ada_Dotted_Name
                       and then Canonical_Text
                         (Prefix.As_Dotted_Name.F_Suffix) = Name))
               then
                  return True;
               end if;
            end;
         elsif Node.Kind = Libadalang.Common.Ada_Param_Assoc
           and then not Libadalang.Analysis.Is_Null (Node.Parent)
           and then not Libadalang.Analysis.Is_Null (Node.Parent.Parent)
           and then Node.Parent.Parent.Kind in
             Libadalang.Common.Ada_Generic_Instantiation
           and then Canonical_Text (Node.As_Param_Assoc.F_R_Expr) = Name
         then
            return True;
         end if;

         for I in 1 .. Node.Children_Count loop
            if Binds_Profile (Node.Child (I)) then
               return True;
            end if;
         end loop;
         return False;
      end Binds_Profile;
      --  Resolution of the overridden operations can fail on profiles
      --  Libadalang cannot classify; that is no evidence of overriding.
      function Overrides_Inherited return Boolean is
      begin
         return Subprogram.P_Base_Subp_Declarations
           (Imprecise_Fallback => True)'Length > 1;
      exception
         when others =>
            return False;
      end Overrides_Inherited;
   begin
      if Subprogram.F_Overriding.Kind =
        Libadalang.Common.Ada_Overriding_Overriding
      then
         return True;
      end if;

      declare
         Previous : constant Libadalang.Analysis.Basic_Decl :=
           Subprogram.P_Previous_Part_For_Decl;
      begin
         if not Libadalang.Analysis.Is_Null (Previous)
           and then Previous.Kind = Libadalang.Common.Ada_Subp_Decl
           and then Previous.As_Subp_Decl.F_Overriding.Kind =
             Libadalang.Common.Ada_Overriding_Overriding
         then
            return True;
         end if;
      end;

      return Overrides_Inherited or else Binds_Profile (Unit.Root);
   exception
      when others =>
         return True;
   end Profile_Is_Fixed;

   --  Whether Subprogram completes a separate declaration. Resolving the
   --  previous part can raise Property_Error; that must not abort the
   --  subprogram's remaining checks, so a failure answers False and the
   --  body is checked as before FP-074.
   function Completes_Declaration
     (Subprogram : Libadalang.Analysis.Subp_Body) return Boolean is
   begin
      return not Libadalang.Analysis.Is_Null
        (Subprogram.P_Previous_Part_For_Decl);
   exception
      when others =>
         return False;
   end Completes_Declaration;

   procedure Analyze_Subprogram  --  adalang-analyzer: ignore Cyclomatic_Complexity
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Subprogram : Libadalang.Analysis.Subp_Body)
   is
      Param_Count : Natural := 0;
      Fixed_Profile : constant Boolean :=
        Rule_States (Wrong_Parameter_Mode) = Enabled
        and then Profile_Is_Fixed (Unit, Subprogram);

      --  Swappable_Parameters state, threaded across every (Param, Id)
      --  pair in call order so adjacency is checked across Param_Spec
      --  boundaries too ("A, B : Integer; C : Integer" makes B and C
      --  adjacent, not just A and B).
      Previous_Id   : Libadalang.Analysis.Defining_Name :=
        Libadalang.Analysis.No_Defining_Name;
      Previous_Mode : Libadalang.Common.Ada_Node_Kind_Type :=
        Libadalang.Common.Ada_Mode_Default;
      Previous_Type : Libadalang.Analysis.Base_Type_Decl :=
        Libadalang.Analysis.No_Base_Type_Decl;
   begin
      --  A body completing a separate declaration need not repeat the
      --  indicator: Ada requires it on the declaration, which
      --  Analyze_Subprogram_Declaration checks (FP-074).
      begin
         if Rule_States (Missing_Overriding_Indicator) = Enabled
           and then not Completes_Declaration (Subprogram)
         then
            Check_Overriding_Indicator
              (Unit, Subprogram, Subprogram.F_Subp_Spec,
               Subprogram.F_Overriding);
         end if;
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;

      begin
         if Rule_States (Unused_Parameter) = Enabled
           or else Rule_States (Wrong_Parameter_Mode) = Enabled
           or else Rule_States (Too_Many_Parameters) = Enabled
           or else Rule_States (Swappable_Parameters) = Enabled
         then
            for Param of Subprogram.F_Subp_Spec.P_Params loop
               for Id of Param.F_Ids loop
                  Param_Count := Param_Count + 1;

                  if Rule_States (Unused_Parameter) = Enabled then
                     declare
                        Name : constant String := Canonical_Text (Id);
                     begin
                        if not References_Named_Declaration
                          (Subprogram.F_Decls,
                           Libadalang.Analysis.Basic_Decl (Param), Name)
                          and then not References_Named_Declaration
                            (Subprogram.F_Stmts,
                             Libadalang.Analysis.Basic_Decl (Param), Name)
                          and then not Data_Flow.Is_Declared_Unreferenced
                            (Param)
                        then
                           Report_Rule_Violation
                             (Unit, Id, Unused_Parameter,
                              "parameter '" & Node_Text (Id) &
                                "' is never referenced");
                        end if;
                     end;
                  end if;

                  if Rule_States (Wrong_Parameter_Mode) = Enabled
                    and then Param.F_Mode.Kind in
                      Libadalang.Common.Ada_Mode_In_Out_Range
                    and then not Fixed_Profile
                  then
                     declare
                        Name : constant String := Canonical_Text (Id);
                        Is_Read : constant Boolean :=
                          Parameter_Is_Read (Subprogram.F_Decls, Param, Name)
                          or else Parameter_Is_Read
                            (Subprogram.F_Stmts, Param, Name);
                        Is_Written : constant Boolean :=
                          Parameter_Is_Written (Subprogram.F_Decls, Param, Name)
                          or else Parameter_Is_Written
                            (Subprogram.F_Stmts, Param, Name);
                        Is_Wholly_Written : constant Boolean :=
                          Parameter_Is_Wholly_Written
                            (Subprogram.F_Decls, Param, Name)
                          or else Parameter_Is_Wholly_Written
                            (Subprogram.F_Stmts, Param, Name);
                     begin
                        if Is_Read and then not Is_Written then
                           Report_Rule_Violation
                             (Unit, Id, Wrong_Parameter_Mode,
                              "parameter '" & Node_Text (Id) &
                                "' is only read; use mode in");
                        elsif Is_Wholly_Written and then not Is_Read
                          --  Mode out would lose the caller's value on a
                          --  path that does not write it ("Override :=
                          --  True" under an if, libgfxinit's
                          --  Check_PP_Delays; FP-187).
                          and then SPARK_Readiness.Written_On_Every_Return
                                     (Subprogram, Param, Id)
                        then
                           Report_Rule_Violation
                             (Unit, Id, Wrong_Parameter_Mode,
                              "parameter '" & Node_Text (Id) &
                                "' is only written; use mode out");
                        end if;
                     end;
                  end if;

                  if Rule_States (Swappable_Parameters) = Enabled then
                     declare
                        --  Default mode (no "in"/"out"/"in out" written at
                        --  all) is mode in by language definition, so it is
                        --  normalized to Ada_Mode_In here; otherwise a bare
                        --  "X : T" next to an explicit "Y : in T" would be
                        --  the same risk but go undetected.
                        Mode : constant Libadalang.Common.Ada_Node_Kind_Type :=
                          (if Param.F_Mode.Kind = Libadalang.Common.Ada_Mode_Default
                           then Libadalang.Common.Ada_Mode_In
                           else Param.F_Mode.Kind);
                        Type_Decl : constant Libadalang.Analysis.Base_Type_Decl :=
                          Param.F_Type_Expr.P_Designated_Type_Decl;
                     begin
                        if not Libadalang.Analysis.Is_Null (Previous_Id)
                          and then not Libadalang.Analysis.Is_Null (Type_Decl)
                          and then not Libadalang.Analysis.Is_Null (Previous_Type)
                          and then Mode = Previous_Mode
                          and then Libadalang.Analysis."=" (Type_Decl, Previous_Type)
                        then
                           Report_Rule_Violation
                             (Unit, Id, Swappable_Parameters,
                              "parameter '" & Node_Text (Id) &
                                "' has the same mode and type as the " &
                                "preceding parameter '" &
                                Node_Text (Previous_Id) &
                                "'; a positional call could swap them " &
                                "undetected");
                        end if;

                        Previous_Id   := Id.As_Defining_Name;
                        Previous_Mode := Mode;
                        Previous_Type := Type_Decl;
                     end;
                  end if;
               end loop;
            end loop;
         end if;
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;

      begin
         if Rule_States (Too_Many_Parameters) = Enabled
           and then Param_Count > Parameter_Threshold
         then
            Report_Rule_Violation
              (Unit, Subprogram.F_Subp_Spec.P_Name, Too_Many_Parameters,
               "parameter count " & To_Decimal (Param_Count) &
                 " exceeds threshold " & To_Decimal (Parameter_Threshold));
         end if;
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;

      begin
         if Rule_States (Unused_Variable) = Enabled then
            Check_Unused_Variables_In_Scope
              (Unit, Subprogram.F_Decls.F_Decls, Subprogram.F_Stmts);
         end if;
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;

      begin
         if Rule_States (Cyclomatic_Complexity) = Enabled then
            declare
               Complexity : constant Natural :=
                 1 + Cyclomatic_Value (Subprogram.F_Stmts);
            begin
               if Complexity > Complexity_Threshold then
                  Report_Rule_Violation
                    (Unit, Subprogram.F_Subp_Spec.P_Name,
                     Cyclomatic_Complexity,
                     "cyclomatic complexity " & To_Decimal (Complexity)
                     & " exceeds threshold " &
                       To_Decimal (Complexity_Threshold));
               end if;
            end;
         end if;
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;

      begin
         if Rule_States (Deep_Nesting) = Enabled then
            declare
               Depth : constant Natural :=
                 Max_Nesting_Depth (Subprogram.F_Stmts, 0);
            begin
               if Depth > Nesting_Threshold then
                  Report_Rule_Violation
                    (Unit, Subprogram.F_Subp_Spec.P_Name, Deep_Nesting,
                     "nesting depth " & To_Decimal (Depth) &
                       " exceeds threshold " & To_Decimal (Nesting_Threshold));
               end if;
            end;
         end if;
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;

      begin
         if Rule_States (No_Multiple_Return) = Enabled then
            declare
               Count : constant Natural :=
                 Count_Return_Statements (Subprogram.F_Stmts);
            begin
               if Count > 1 then
                  Report_Rule_Violation
                    (Unit, Subprogram.F_Subp_Spec.P_Name, No_Multiple_Return,
                     "subprogram has " & To_Decimal (Count) &
                       " return statements");
               end if;
            end;
         end if;
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;

      --  Interpret_Subprogram_Flow itself no-ops unless a flow-sensitive or
      --  contract-aware rule is enabled, so the guard lives there.
      begin
         SPARK_Readiness.Analyze_Subprogram (Unit, Subprogram);
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;
      begin
         SPARK_Dependency_Analysis.Analyze_Subprogram (Unit, Subprogram);
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;
      begin
         Flow_Interp.Interpret_Subprogram_Flow (Unit, Subprogram);
      exception
         when Exc : others =>
            Note_Skipped_Check (Subprogram, Exc);
      end;
   end Analyze_Subprogram;

   --  Whether Decl's type is scalar (an integer, floating-point,
   --  fixed-point, or enumeration type). Only scalar types have no defined
   --  default value in Ada -- a just-declared access value is null, and a
   --  composite/private/tagged type such as a container is default
   --  initialized to its own well-defined initial state -- so reading any
   --  of those before an explicit assignment is not a bug the way reading
   --  an uninitialized scalar is. Resolution failure is treated as "not
   --  scalar" rather than risking a false positive.
   function Is_Scalar_Declaration
     (Decl : Libadalang.Analysis.Object_Decl) return Boolean
   is
      Type_Expr : constant Libadalang.Analysis.Type_Expr := Decl.F_Type_Expr;
   begin
      if Libadalang.Analysis.Is_Null (Type_Expr) then
         return False;
      end if;

      declare
         Base : constant Libadalang.Analysis.Base_Type_Decl :=
           Type_Expr.P_Designated_Type_Decl;
      begin
         return not Libadalang.Analysis.Is_Null (Base)
           and then Base.P_Is_Scalar_Type;
      end;
   exception
      when others =>
         return False;
   end Is_Scalar_Declaration;

   --  FP-148: True when Read, the first access to Decl in Subprogram, may
   --  be made on an iteration of a loop after one that wrote Decl: it is
   --  in the body of a loop, on a path within it that not every iteration
   --  takes (a branch of an if or a case statement or expression, the
   --  right operand of a short-circuit form, the body of an inner loop, an
   --  exception handler), and the loop writes Decl after it. Alire's
   --  toolchain assistant reads Chosen_Origin under "not Selected.Is_Empty"
   --  in a loop over the tools, then sets the tool up, which sets
   --  Chosen_Origin and adds to Selected. A read every iteration makes
   --  before the write is still one before any value, on the first.
   function Read_Of_Earlier_Iteration
     (Read       : Libadalang.Analysis.Ada_Node;
      Decl       : Libadalang.Analysis.Basic_Decl;
      Subprogram : Libadalang.Analysis.Subp_Body) return Boolean
   is
      use Libadalang.Common;

      Child       : Libadalang.Analysis.Ada_Node := Read;
      Parent      : Libadalang.Analysis.Ada_Node;
      Conditional : Boolean := False;
   begin
      loop
         Parent := Child.Parent;
         exit when Libadalang.Analysis.Is_Null (Parent)
           or else Parent = Libadalang.Analysis.Ada_Node (Subprogram);

         case Parent.Kind is
            when Ada_If_Stmt =>
               if Child /= Libadalang.Analysis.Ada_Node
                            (Parent.As_If_Stmt.F_Cond_Expr)
               then
                  Conditional := True;
               end if;

            when Ada_If_Expr =>
               if Child /= Libadalang.Analysis.Ada_Node
                            (Parent.As_If_Expr.F_Cond_Expr)
               then
                  Conditional := True;
               end if;

            when Ada_Case_Stmt_Alternative | Ada_Case_Expr_Alternative
               | Ada_Exception_Handler =>
               Conditional := True;

            when Ada_Bin_Op =>
               if Parent.As_Bin_Op.F_Op.Kind in Ada_Op_And_Then | Ada_Op_Or_Else
                 and then Child = Libadalang.Analysis.Ada_Node
                                    (Parent.As_Bin_Op.F_Right)
               then
                  Conditional := True;
               end if;

            when Ada_Base_Loop_Stmt =>
               if Child /= Libadalang.Analysis.Ada_Node
                            (Parent.As_Base_Loop_Stmt.F_Spec)
               then
                  if Conditional then
                     --  Is Decl written in this loop after Read?
                     declare
                        After  : Libadalang.Analysis.Ada_Node := Read;
                        Access_After : Data_Flow.Access_Result;
                     begin
                        loop
                           Access_After :=
                             Data_Flow.First_Access (Parent, Decl, After);
                           case Access_After.Kind is
                              when Data_Flow.Write_Access =>
                                 return True;
                              when Data_Flow.Read_Access =>
                                 exit when Access_After.Node = After;
                                 After := Access_After.Node;
                              when Data_Flow.No_Access
                                 | Data_Flow.Unknown_Access =>
                                 exit;
                           end case;
                        end loop;
                     end;
                  end if;
                  --  An outer loop runs this one on some of its iterations
                  --  only when this one may run its body no time at all.
                  Conditional := True;
               end if;

            when others =>
               null;
         end case;

         Child := Parent;
      end loop;
      return False;
   exception
      when others =>
         return True;
   end Read_Of_Earlier_Iteration;

   procedure Analyze_Object_Declaration
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Decl : Libadalang.Analysis.Object_Decl) is
   begin
      if Rule_States (Shadowed_Declaration) = Enabled then
         for Id of Decl.F_Ids loop
            if Shadows_Enclosing_Declaration (Canonical_Text (Id))
            then
               Report_Rule_Violation
                 (Unit, Id, Shadowed_Declaration,
                  "declaration shadows an object in an enclosing subprogram");
            end if;
         end loop;
      end if;

      --  A Volatile/Atomic/Address-aspected declaration (the same test
      --  Dead_Store etc. already use, see Data_Flow.Is_Externally_
      --  Observable) gets its value from outside the Ada code -- typically
      --  a memory-mapped register or a "with Import, Address => ..."
      --  overlay onto a buffer some other layer (DMA, a driver call)
      --  already populated -- so its first Ada-level mention being a read
      --  is the expected shape, not a bug.
      if Rule_States (Uninitialized_Read) = Enabled
        and then Libadalang.Analysis.Is_Null (Decl.F_Default_Expr)
        and then Libadalang.Analysis.Is_Null (Decl.F_Renaming_Clause)
        and then Is_Scalar_Declaration (Decl)
        and then not Data_Flow.Is_Externally_Observable (Decl.As_Basic_Decl)
      then
         declare
            Subprogram : constant Libadalang.Analysis.Subp_Body :=
              Data_Flow.Enclosing_Subprogram (Decl);
         begin
            if not Libadalang.Analysis.Is_Null (Subprogram) then
               declare
                  Result : constant Data_Flow.Access_Result :=
                    Data_Flow.First_Access
                      (Subprogram.As_Ada_Node, Decl.As_Basic_Decl, Decl);
               begin
                  if Result.Kind = Data_Flow.Read_Access
                    and then not Read_Of_Earlier_Iteration
                                   (Result.Node, Decl.As_Basic_Decl,
                                    Subprogram)
                  then
                     Report_Rule_Violation
                       (Unit, Result.Node, Uninitialized_Read,
                        "variable is read before it is ever assigned a " &
                        "value");
                  end if;
               end;
            end if;
         end;
      end if;
   end Analyze_Object_Declaration;

   procedure Analyze_Subprogram_Declaration
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Decl : Libadalang.Analysis.Classic_Subp_Decl'Class) is
   begin
      if Rule_States (Missing_Overriding_Indicator) = Enabled then
         Check_Overriding_Indicator
           (Unit, Decl, Decl.F_Subp_Spec, Decl.F_Overriding);
      end if;
   end Analyze_Subprogram_Declaration;

end Adalang_Analyzer.Checks.Declarations;
