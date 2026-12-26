--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Containers.Vectors;
with Ada.Exceptions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

with GNATCOLL.GMP.Integers;
with Langkit_Support.Slocs;
with Langkit_Support.Text;
with Libadalang.Common;

with Adalang_Analyzer.Ada_Text;    use Adalang_Analyzer.Ada_Text;
with Adalang_Analyzer.Config;      use Adalang_Analyzer.Config;
with Adalang_Analyzer.Flow_Contracts;
with Adalang_Analyzer.Flow_Domain; use Adalang_Analyzer.Flow_Domain;
with Adalang_Analyzer.Flow_Eval;   use Adalang_Analyzer.Flow_Eval;
with Adalang_Analyzer.Flow_Interp;
with Adalang_Analyzer.Proof_Obligations;
with Adalang_Analyzer.Report;      use Adalang_Analyzer.Report;
with Adalang_Analyzer.Rules;       use Adalang_Analyzer.Rules;
with Adalang_Analyzer.Subprogram_Summaries;
with Adalang_Analyzer.Text_Utils;  use Adalang_Analyzer.Text_Utils;

package body Adalang_Analyzer.SPARK_Readiness is

   use type Ada.Containers.Count_Type;
   use type Libadalang.Analysis.Ada_Node;
   use type Libadalang.Analysis.Basic_Decl;
   use type Libadalang.Common.Ada_Node_Kind_Type;
   use type Libadalang.Common.Call_Expr_Kind;

   type Access_Info is record
      Key        : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node;
      Name       : Unbounded_String;
      Site       : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node;
      Is_Read    : Boolean := False;
      Is_Written : Boolean := False;
   end record;

   package Access_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Access_Info);

   --  An object declared over the out parameter Set_On_Every_Return is
   --  looking at, "X : T with Import, Address => Param'Address;" or with
   --  "for X'Address use Param'Address;": writing X writes Param
   --  (FP-194). Set by Set_On_Every_Return for the time it runs, so that
   --  Same_Parameter, deep in its interpretation, sees them; empty
   --  otherwise.
   type Overlay_Item is record
      Name : Unbounded_String;
      Decl : Libadalang.Analysis.Basic_Decl;
   end record;

   package Overlay_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Overlay_Item);

   Current_Overlays : Overlay_Vectors.Vector;

   procedure Use_Overlays (Items : Overlay_Vectors.Vector) is
   begin
      Current_Overlays := Items;
   end Use_Overlays;

   function Contract_Expression
     (Decl : Libadalang.Analysis.Basic_Decl'Class;
      Name : String) return Libadalang.Analysis.Expr
   is
      Result : Libadalang.Analysis.Expr;
   begin
      Result := Decl.P_Get_Aspect_Spec_Expr
        (Langkit_Support.Text.To_Unbounded_Text
           (Langkit_Support.Text.To_Text (Name)));
      if Libadalang.Analysis.Is_Null (Result)
        and then Decl.Kind = Libadalang.Common.Ada_Subp_Body
      then
         declare
            Decl_Part : constant Libadalang.Analysis.Basic_Decl :=
              Decl.As_Subp_Body.P_Decl_Part
                (Imprecise_Fallback => True);
            --  The declaration of this body, not another subprogram of
            --  its name (libgfxinit's two Panel.Setup_PP_Sequencer;
            --  FP-182).
            Own : constant Libadalang.Analysis.Basic_Decl :=
              Flow_Contracts.Own_Declaration (Decl, Decl_Part);
         begin
            if not Libadalang.Analysis.Is_Null (Own) then
               Result := Own.P_Get_Aspect_Spec_Expr
                 (Langkit_Support.Text.To_Unbounded_Text
                    (Langkit_Support.Text.To_Text (Name)));
            end if;
         end;
      end if;
      return Result;
   exception
      when others =>
         return Libadalang.Analysis.No_Expr;
   end Contract_Expression;

   type SPARK_Mode_State is record
      Has_Mode : Boolean := False;
      Is_Off   : Boolean := False;
   end record;

   function Own_SPARK_Mode
     (Decl : Libadalang.Analysis.Basic_Decl'Class) return SPARK_Mode_State
   is
   begin
      declare
         Aspect : constant Libadalang.Analysis.Aspect :=
           Decl.P_Get_Aspect
             (Langkit_Support.Text.To_Unbounded_Text
                (Langkit_Support.Text.To_Text ("SPARK_Mode")));
      begin
         if not Libadalang.Analysis.Exists (Aspect) then
            return (Has_Mode => False, Is_Off => False);
         end if;
         return
           (Has_Mode => True,
            Is_Off   =>
              not Libadalang.Analysis.Is_Null
                (Libadalang.Analysis.Value (Aspect))
              and then Normalize_Rule_Name
                (Node_Text (Libadalang.Analysis.Value (Aspect))) = "off");
      end;
   exception
      when others =>
         return (Has_Mode => False, Is_Off => False);
   end Own_SPARK_Mode;

   function Effective_SPARK_Enabled
     (Decl : Libadalang.Analysis.Basic_Decl'Class) return Boolean
   is
      Mode     : SPARK_Mode_State;
      Ancestor : Libadalang.Analysis.Ada_Node;
   begin
      if Libadalang.Analysis.Is_Null (Decl) then
         return True;
      end if;

      Mode := Own_SPARK_Mode (Decl);
      if Mode.Has_Mode then
         return not Mode.Is_Off;
      end if;

      --  SPARK_Mode was not set directly on Decl: per the SPARK RM it is
      --  inherited from the nearest enclosing package/subprogram/task/
      --  protected body or spec. Libadalang's own aspect lookup only
      --  follows type derivation for inheritance, not lexical scoping,
      --  so the enclosing bodies/specs are walked by hand here.
      Ancestor := Libadalang.Analysis.Ada_Node (Decl).Parent;
      while not Libadalang.Analysis.Is_Null (Ancestor) loop
         case Ancestor.Kind is
            when Libadalang.Common.Ada_Package_Body
               | Libadalang.Common.Ada_Package_Decl
               | Libadalang.Common.Ada_Generic_Package_Decl
               | Libadalang.Common.Ada_Subp_Body
               | Libadalang.Common.Ada_Task_Body
               | Libadalang.Common.Ada_Protected_Body
            =>
               Mode := Own_SPARK_Mode (Ancestor.As_Basic_Decl);
               if Mode.Has_Mode then
                  return not Mode.Is_Off;
               end if;
            when others =>
               null;
         end case;
         Ancestor := Ancestor.Parent;
      end loop;

      return True;
   exception
      when others =>
         return True;
   end Effective_SPARK_Enabled;

   function Is_Within
     (Decl : Libadalang.Analysis.Basic_Decl;
      Root : Libadalang.Analysis.Subp_Body) return Boolean
   is
      Current : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Decl);
   begin
      while not Libadalang.Analysis.Is_Null (Current) loop
         if Current = Libadalang.Analysis.Ada_Node (Root) then
            return True;
         end if;
         Current := Current.Parent;
      end loop;
      return False;
   end Is_Within;

   function Referenced_Object_Key
     (Node : Libadalang.Analysis.Ada_Node'Class;
      Root : Libadalang.Analysis.Subp_Body)
      return Libadalang.Analysis.Ada_Node
   is
      Decl : Libadalang.Analysis.Basic_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind /= Libadalang.Common.Ada_Identifier
      then
         return Libadalang.Analysis.No_Ada_Node;
      end if;

      Decl := Node.As_Name.P_Referenced_Decl (Imprecise_Fallback => True);
      if Libadalang.Analysis.Is_Null (Decl)
        or else Decl.Kind /= Libadalang.Common.Ada_Object_Decl
        or else Is_Within (Decl, Root)
      then
         return Libadalang.Analysis.No_Ada_Node;
      end if;

      --  A renaming declared outside Root stands for the object it renames
      --  ("Raw_Clock : Frequency_Type renames Variable.Raw_Clock",
      --  libgfxinit; FP-181).
      if not Libadalang.Analysis.Is_Null
               (Decl.As_Object_Decl.F_Renaming_Clause)
      then
         declare
            Renamed : constant Libadalang.Analysis.Defining_Name :=
              Flow_Contracts.Object_Of
                (Decl.As_Object_Decl.F_Renaming_Clause.F_Renamed_Object);
         begin
            if Libadalang.Analysis.Is_Null (Renamed)
              or else Renamed.P_Basic_Decl.Kind /=
                Libadalang.Common.Ada_Object_Decl
              or else Is_Within (Renamed.P_Basic_Decl, Root)
            then
               return Libadalang.Analysis.No_Ada_Node;
            end if;
            return Libadalang.Analysis.Ada_Node (Renamed);
         end;
      end if;

      return Libadalang.Analysis.Ada_Node
        (Node.As_Name.P_Referenced_Defining_Name);
   exception
      when others =>
         return Libadalang.Analysis.No_Ada_Node;
   end Referenced_Object_Key;

   function Is_Parameter_Key
     (Key : Libadalang.Analysis.Ada_Node) return Boolean
   is
      Current : Libadalang.Analysis.Ada_Node := Key;
   begin
      while not Libadalang.Analysis.Is_Null (Current) loop
         if Current.Kind = Libadalang.Common.Ada_Param_Spec then
            return True;
         elsif Current.Kind = Libadalang.Common.Ada_Object_Decl then
            return False;
         end if;
         Current := Current.Parent;
      end loop;
      return False;
   end Is_Parameter_Key;

   --  True when Left and Right are written at the same place. By place,
   --  not by "=", which compares entities: a name reached through an
   --  instance or a Part_Of is not the entity its declaration gives.
   function Same_Place
     (Left, Right : Libadalang.Analysis.Ada_Node) return Boolean
   is
      use type Langkit_Support.Slocs.Source_Location;
   begin
      return not Libadalang.Analysis.Is_Null (Left)
        and then not Libadalang.Analysis.Is_Null (Right)
        and then Left.Unit.Get_Filename = Right.Unit.Get_Filename
        and then Langkit_Support.Slocs.Start_Sloc (Left.Sloc_Range) =
          Langkit_Support.Slocs.Start_Sloc (Right.Sloc_Range);
   exception
      when others =>
         return False;
   end Same_Place;

   --  True when Left and Right are reached through the same instances,
   --  told apart by where each instantiation is: the states of two
   --  instances of a generic are two states, though both are declared at
   --  its State (FP-182, libgfxinit's Registers.Regs and GTT_32).
   function Same_Instances
     (Left, Right : Libadalang.Analysis.Ada_Node) return Boolean
   is
      A : constant Libadalang.Analysis.Generic_Instantiation_Array :=
        Left.P_Generic_Instantiations;
      B : constant Libadalang.Analysis.Generic_Instantiation_Array :=
        Right.P_Generic_Instantiations;
   begin
      if A'Length /= B'Length then
         return False;
      end if;
      for Offset in 0 .. A'Length - 1 loop
         if not Same_Place
                  (Libadalang.Analysis.Ada_Node (A (A'First + Offset)),
                   Libadalang.Analysis.Ada_Node (B (B'First + Offset)))
         then
            return False;
         end if;
      end loop;
      return True;
   exception
      when others =>
         return True;
   end Same_Instances;

   function Equivalent_Keys
     (Left, Right : Libadalang.Analysis.Ada_Node) return Boolean is
     (((Left = Right or else Same_Place (Left, Right))
       and then Same_Instances (Left, Right))
      or else
        (Is_Parameter_Key (Left)
         and then Is_Parameter_Key (Right)
         and then Normalize_Rule_Name (Node_Text (Left)) =
           Normalize_Rule_Name (Node_Text (Right))));

   function Find
     (Items : Access_Vectors.Vector;
      Key   : Libadalang.Analysis.Ada_Node) return Natural
   is
   begin
      for I in Items.First_Index .. Items.Last_Index loop
         if Equivalent_Keys (Items (I).Key, Key) then
            return I;
         end if;
      end loop;
      return 0;
   exception
      when Constraint_Error =>
         return 0;
   end Find;

   procedure Include
     (Items      : in out Access_Vectors.Vector;
      Key        : Libadalang.Analysis.Ada_Node;
      Name       : String;
      Site       : Libadalang.Analysis.Ada_Node'Class;
      Is_Read    : Boolean;
      Is_Written : Boolean)
   is
      Index : constant Natural := Find (Items, Key);
   begin
      if Libadalang.Analysis.Is_Null (Key) then
         return;
      elsif Index = 0 then
         Items.Append
           ((Key        => Key,
             Name       => To_Unbounded_String (Name),
             Site       => Libadalang.Analysis.Ada_Node (Site),
             Is_Read    => Is_Read,
             Is_Written => Is_Written));
      else
         Items (Index).Is_Read := Items (Index).Is_Read or else Is_Read;
         Items (Index).Is_Written :=
           Items (Index).Is_Written or else Is_Written;
      end if;
   end Include;

   --  True when Key, an object, is a global of no subprogram: a constant
   --  whose value depends on no variable, which SPARK lists in no Global
   --  aspect ("ClassStringLookUp", tokeneer; FP-181).
   function Is_Not_A_Global (Key : Libadalang.Analysis.Ada_Node) return Boolean
   is
   begin
      return not Libadalang.Analysis.Is_Null (Key)
        and then Key.Kind = Libadalang.Common.Ada_Defining_Name
        and then Flow_Contracts.Is_Not_A_Global
                   (Key.As_Defining_Name, Through_Calls => True);
   exception
      when others =>
         return False;
   end Is_Not_A_Global;

   --  The key of what Node, a name in a Global aspect, denotes: an object
   --  as Referenced_Object_Key gives it, or a state abstraction (FP-181:
   --  a state was no key, so a Global aspect naming states allowed
   --  nothing).
   function Referenced_Global_Key
     (Node : Libadalang.Analysis.Ada_Node'Class;
      Root : Libadalang.Analysis.Subp_Body)
      return Libadalang.Analysis.Ada_Node
   is
      Decl : Libadalang.Analysis.Basic_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind /= Libadalang.Common.Ada_Identifier
      then
         return Libadalang.Analysis.No_Ada_Node;
      end if;

      Decl := Node.As_Name.P_Referenced_Decl (Imprecise_Fallback => True);
      if not Libadalang.Analysis.Is_Null (Decl)
        and then Decl.Kind = Libadalang.Common.Ada_Abstract_State_Decl
      then
         return Libadalang.Analysis.Ada_Node
           (Node.As_Name.P_Referenced_Defining_Name);
      end if;
      return Referenced_Object_Key (Node, Root);
   exception
      when others =>
         return Libadalang.Analysis.No_Ada_Node;
   end Referenced_Global_Key;

   --  True when Key denotes a state abstraction.
   function Is_State_Key (Key : Libadalang.Analysis.Ada_Node) return Boolean
   is
   begin
      return not Libadalang.Analysis.Is_Null (Key)
        and then Key.Kind = Libadalang.Common.Ada_Defining_Name
        and then Key.As_Defining_Name.P_Basic_Decl.Kind =
          Libadalang.Common.Ada_Abstract_State_Decl;
   exception
      when others =>
         return False;
   end Is_State_Key;

   procedure Include_Identifier
     (Items      : in out Access_Vectors.Vector;
      Node       : Libadalang.Analysis.Ada_Node'Class;
      Root       : Libadalang.Analysis.Subp_Body;
      Is_Read    : Boolean;
      Is_Written : Boolean)
   is
      Key : constant Libadalang.Analysis.Ada_Node :=
        Referenced_Object_Key (Node, Root);
   begin
      if not Libadalang.Analysis.Is_Null (Key)
        and then not Is_Not_A_Global (Key)
      then
         Include
           (Items, Key, Node_Text (Node), Node, Is_Read, Is_Written);
      end if;
   end Include_Identifier;

   procedure Collect_Contract_Objects
     (Expr       : Libadalang.Analysis.Ada_Node'Class;
      Root       : Libadalang.Analysis.Subp_Body;
      Site       : Libadalang.Analysis.Ada_Node'Class;
      Is_Read    : Boolean;
      Is_Written : Boolean;
      Items      : in out Access_Vectors.Vector)
   is
   begin
      if Libadalang.Analysis.Is_Null (Expr) then
         return;
      elsif Expr.Kind = Libadalang.Common.Ada_Identifier then
         declare
            Key : constant Libadalang.Analysis.Ada_Node :=
              Referenced_Global_Key (Expr, Root);
         begin
            if not Libadalang.Analysis.Is_Null (Key) then
               Include
                 (Items, Key, Node_Text (Expr), Site, Is_Read, Is_Written);
            end if;
         end;
         return;
      end if;

      for I in 1 .. Expr.Children_Count loop
         Collect_Contract_Objects
           (Expr.Child (I), Root, Site, Is_Read, Is_Written, Items);
      end loop;
   end Collect_Contract_Objects;

   procedure Parse_Global
     (Expr  : Libadalang.Analysis.Expr;
      Root  : Libadalang.Analysis.Subp_Body;
      Site  : Libadalang.Analysis.Ada_Node'Class;
      Items : in out Access_Vectors.Vector)
   is
   begin
      if Libadalang.Analysis.Is_Null (Expr)
        or else Expr.Kind = Libadalang.Common.Ada_Null_Literal
      then
         return;
      elsif Expr.Kind not in Libadalang.Common.Ada_Base_Aggregate then
         Collect_Contract_Objects
           (Expr, Root, Site, Is_Read => True, Is_Written => False,
            Items => Items);
         return;
      end if;

      for Item of Expr.As_Base_Aggregate.F_Assocs loop
         if Item.Kind = Libadalang.Common.Ada_Aggregate_Assoc then
            declare
               Assoc : constant Libadalang.Analysis.Aggregate_Assoc :=
                 Item.As_Aggregate_Assoc;
               Mode  : constant String :=
                 (if Assoc.F_Designators.Children_Count = 0 then "input"
                  else Normalize_Rule_Name
                    (Node_Text (Assoc.F_Designators.Child (1))));
               Reads : constant Boolean :=
                 Mode = "input" or else Mode = "in-out"
                   or else Mode = "proof-in";
               Writes : constant Boolean :=
                 Mode = "output" or else Mode = "in-out";
            begin
               Collect_Contract_Objects
                 (Assoc.F_R_Expr, Root, Site, Reads, Writes, Items);
            end;
         end if;
      end loop;
   end Parse_Global;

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

   procedure Collect_Accesses
     (Unit  : Libadalang.Analysis.Analysis_Unit;
      Node  : Libadalang.Analysis.Ada_Node'Class;
      Root  : Libadalang.Analysis.Subp_Body;
      Items : in out Access_Vectors.Vector;
      As_Write : Boolean := False);

   --  One actual's canonical text and whether the formal it feeds is
   --  written, tracked so Collect_Call can flag a later actual that aliases
   --  an earlier one when at least one side is written. Backs
   --  Aliasing_Between_Parameters.
   type Actual_Alias_Info is record
      Text            : Unbounded_String;
      Node            : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node;
      Is_Written_Side : Boolean := False;
   end record;

   package Actual_Alias_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Actual_Alias_Info);

   procedure Check_Actual_Aliasing
     (Unit    : Libadalang.Analysis.Analysis_Unit;
      Actual  : Libadalang.Analysis.Expr'Class;
      Written : Boolean;
      Seen    : in out Actual_Alias_Vectors.Vector)
   is
      Text : constant String := Canonical_Text (Actual);

      --  An object of a scalar type is passed by copy (RM 6.2): passed to
      --  an in parameter too, that formal is a copy taken at the call, and
      --  SPARK allows it (SPARK RM 6.4.2: at least one formal immutable
      --  and of a by-copy type that is not an access type).
      --  "To_Hour_Minute_Seconds (Seconds, Hour, Minute, Seconds)",
      --  stephes_ada_library; gade, openglada.
      function Scalar return Boolean is
      begin
         --  An actual with no type known raises here: not taken as scalar.
         return Actual.P_Expression_Type.P_Is_Scalar_Type;
      exception
         when others =>
            return False;
      end Scalar;

      Is_Scalar : constant Boolean := Scalar;
   begin
      if Text = ""
        or else Actual.Kind not in Libadalang.Common.Ada_Identifier
          | Libadalang.Common.Ada_Dotted_Name
      then
         return;
      end if;

      for Prior of Seen loop
         if To_String (Prior.Text) = Text
           and then (Prior.Is_Written_Side or else Written)
           and then not
             (Is_Scalar
              and then not (Prior.Is_Written_Side and then Written))
         then
            Report_Rule_Violation
              (Unit, Actual, Aliasing_Between_Parameters,
               "actual parameter aliases an earlier actual in the same " &
                 "call, and at least one of them is written");
         end if;
      end loop;

      Seen.Append
        ((Text            => To_Unbounded_String (Text),
          Node            => Libadalang.Analysis.Ada_Node (Actual),
          Is_Written_Side => Written));
   end Check_Actual_Aliasing;

   procedure Collect_Call
     (Unit  : Libadalang.Analysis.Analysis_Unit;
      Call  : Libadalang.Analysis.Name'Class;
      Root  : Libadalang.Analysis.Subp_Body;
      Items : in out Access_Vectors.Vector)
   is
      Target : constant Libadalang.Analysis.Name :=
        (if Call.Kind = Libadalang.Common.Ada_Call_Expr
         then Call.As_Call_Expr.F_Name
         else Libadalang.Analysis.Name (Call));
      Decl   : Libadalang.Analysis.Basic_Decl;
      Seen   : Actual_Alias_Vectors.Vector;
      Check_Aliasing : constant Boolean :=
        Rule_States (Aliasing_Between_Parameters) = Enabled;
   begin
      --  P_Call_Params applies to a Call_Expr. A call statement may instead
      --  contain a bare name for a parameterless call.
      if Call.Kind = Libadalang.Common.Ada_Call_Expr then
         for Pair of Call.P_Call_Params loop
            declare
               Mode : constant Libadalang.Common.Ada_Node_Kind_Type :=
                 Formal_Mode (Libadalang.Analysis.Param (Pair));
            begin
               if Check_Aliasing then
                  Check_Actual_Aliasing
                    (Unit, Libadalang.Analysis.Actual (Pair),
                     Mode in Libadalang.Common.Ada_Mode_Out
                       | Libadalang.Common.Ada_Mode_In_Out,
                     Seen);
               end if;

               if Mode = Libadalang.Common.Ada_Mode_Out then
                  Collect_Accesses
                    (Unit, Libadalang.Analysis.Actual (Pair), Root, Items,
                     As_Write => True);
               elsif Mode = Libadalang.Common.Ada_Mode_In_Out then
                  Collect_Accesses
                    (Unit, Libadalang.Analysis.Actual (Pair), Root, Items);
                  Collect_Accesses
                    (Unit, Libadalang.Analysis.Actual (Pair), Root, Items,
                     As_Write => True);
               else
                  Collect_Accesses
                    (Unit, Libadalang.Analysis.Actual (Pair), Root, Items);
               end if;
            end;
         end loop;
      end if;

      begin
         Decl := Target.P_Referenced_Decl;
         if not Libadalang.Analysis.Is_Null (Decl) then
            declare
               --  Inside the package body that holds the callee's body,
               --  the call is held to its Refined_Global, as GNATprove
               --  holds it (tokeneer's AdminToken.Init calling Clear,
               --  "Global => (In_Out => State)", refined as Output of
               --  every constituent; FP-189).
               Global : constant Libadalang.Analysis.Expr :=
                 Flow_Contracts.Caller_Global (Decl, Root);
            begin
               Parse_Global (Global, Root, Call, Items);
            end;
         end if;
      exception
         when Exc : others =>
            Log_Verbose_Once
              ("skipping Global contract collection: " &
               Ada.Exceptions.Exception_Message (Exc));
      end;
   exception
      when Exc : others =>
         --  Resolution failure loses precision but must never turn into a
         --  guessed contract violation.
         Log_Verbose_Once
           ("skipping call-access collection: " &
            Ada.Exceptions.Exception_Message (Exc));
   end Collect_Call;

   procedure Collect_Accesses
     (Unit  : Libadalang.Analysis.Analysis_Unit;
      Node  : Libadalang.Analysis.Ada_Node'Class;
      Root  : Libadalang.Analysis.Subp_Body;
      Items : in out Access_Vectors.Vector;
      As_Write : Boolean := False)
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return;
      elsif Node.Kind = Libadalang.Common.Ada_Subp_Body
        --  GNATprove takes no data dependency from pragma Debug, which
        --  may call code that is not SPARK (libgfxinit; FP-182).
        or else (Node.Kind = Libadalang.Common.Ada_Pragma_Node
                 and then Normalize_Rule_Name
                            (Node_Text (Node.As_Pragma_Node.F_Id)) = "debug")
      then
         return;
      elsif Node.Kind = Libadalang.Common.Ada_Assign_Stmt then
         Collect_Accesses
           (Unit, Node.As_Assign_Stmt.F_Dest, Root, Items, As_Write => True);
         Collect_Accesses (Unit, Node.As_Assign_Stmt.F_Expr, Root, Items);
         return;
      elsif Node.Kind = Libadalang.Common.Ada_Call_Expr then
         declare
            Call : constant Libadalang.Analysis.Call_Expr :=
              Node.As_Call_Expr;
         begin
            if Call.P_Kind = Libadalang.Common.Call then
               Collect_Call (Unit, Call, Root, Items);
               return;
            end if;
         exception
            when Exc : others =>
               Log_Verbose_Once
                 ("skipping call classification at " & Node.Image & ": " &
                  Ada.Exceptions.Exception_Message (Exc));
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Call_Stmt then
         Collect_Call (Unit, Node.As_Call_Stmt.F_Call, Root, Items);
         return;
      elsif Node.Kind = Libadalang.Common.Ada_Identifier then
         Include_Identifier
           (Items, Node, Root,
            Is_Read => not As_Write, Is_Written => As_Write);
         return;
      end if;

      for I in 1 .. Node.Children_Count loop
         Collect_Accesses (Unit, Node.Child (I), Root, Items, As_Write);
      end loop;
   end Collect_Accesses;

   --  The nearest enclosing Subp_Body or Entry_Body containing Node, i.e.
   --  the declaration whose own defining name a nested statement can use
   --  to prefix-qualify one of its own formal parameters (Ada's general
   --  unit-name qualification, RM 8.3), typically to reach a parameter
   --  that a same-named component of an enclosing protected or task
   --  object would otherwise shadow for simple-name visibility.
   --  No_Basic_Decl if Node isn't nested in either.
   function Enclosing_Subprogram_Or_Entry
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Basic_Decl
   is
      Current : Libadalang.Analysis.Ada_Node := Libadalang.Analysis.Ada_Node
        (Node);
   begin
      loop
         if Libadalang.Analysis.Is_Null (Current) then
            return Libadalang.Analysis.No_Basic_Decl;
         elsif Current.Kind in Libadalang.Common.Ada_Subp_Body
           | Libadalang.Common.Ada_Entry_Body
         then
            return Current.As_Basic_Decl;
         end if;
         Current := Current.Parent;
      end loop;
   exception
      when others =>
         return Libadalang.Analysis.No_Basic_Decl;
   end Enclosing_Subprogram_Or_Entry;

   --  True when Node is a type conversion "T (X)": a call whose name
   --  denotes a type and that has one actual, given without a designator.
   --  As an out or in out actual, or as the target of an assignment, it is
   --  a view conversion, and what is written through it is X, all of it
   --  ("Get_PGID (Proc, Unsigned_32 (Returned))", Ironclad; FP-195).
   function Is_Type_Conversion
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Suffix : Libadalang.Analysis.Ada_Node;
      Decl   : Libadalang.Analysis.Basic_Decl;
   begin
      if Node.Kind /= Libadalang.Common.Ada_Call_Expr then
         return False;
      end if;
      Suffix := Node.As_Call_Expr.F_Suffix;
      if Suffix.Kind /= Libadalang.Common.Ada_Assoc_List
        or else Suffix.Children_Count /= 1
        or else Suffix.Child (1).Kind /= Libadalang.Common.Ada_Param_Assoc
        or else not Libadalang.Analysis.Is_Null
                      (Suffix.Child (1).As_Param_Assoc.F_Designator)
      then
         return False;
      end if;
      Decl := Node.As_Call_Expr.F_Name.P_Referenced_Decl;
      return not Libadalang.Analysis.Is_Null (Decl)
        and then Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl;
   exception
      when others =>
         return False;
   end Is_Type_Conversion;

   --  Node with the type conversions around it taken off: the object a
   --  view conversion names.
   function Without_Conversions
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Ada_Node
   is
      Current : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Node);
   begin
      while not Libadalang.Analysis.Is_Null (Current)
        and then Is_Type_Conversion (Current)
      loop
         Current := Libadalang.Analysis.Ada_Node
           (Current.As_Call_Expr.F_Suffix.Child (1).As_Param_Assoc
              .F_R_Expr);
      end loop;
      return Current;
   end Without_Conversions;

   --  True when Node is a call with one actual, given without a
   --  designator, whose object is named Name or the name of one of
   --  Current_Overlays: a text test, so that Same_Parameter resolves a
   --  call's name, to see whether it is a type conversion, only where that
   --  could matter.
   function Converts_Named
     (Node : Libadalang.Analysis.Ada_Node'Class;
      Name : String) return Boolean
   is
      Suffix : Libadalang.Analysis.Ada_Node;
      Root   : Libadalang.Analysis.Ada_Node;
   begin
      if Node.Kind /= Libadalang.Common.Ada_Call_Expr then
         return False;
      end if;
      Suffix := Node.As_Call_Expr.F_Suffix;
      if Suffix.Kind /= Libadalang.Common.Ada_Assoc_List
        or else Suffix.Children_Count /= 1
        or else Suffix.Child (1).Kind /= Libadalang.Common.Ada_Param_Assoc
      then
         return False;
      end if;
      Root := Libadalang.Analysis.Ada_Node
        (Suffix.Child (1).As_Param_Assoc.F_R_Expr);
      for Unused in 1 .. 16 loop
         exit when Libadalang.Analysis.Is_Null (Root);
         if Root.Kind = Libadalang.Common.Ada_Dotted_Name then
            Root := Libadalang.Analysis.Ada_Node
              (Root.As_Dotted_Name.F_Prefix);
         elsif Root.Kind = Libadalang.Common.Ada_Call_Expr then
            Root := Libadalang.Analysis.Ada_Node (Root.As_Call_Expr.F_Name);
         else
            exit;
         end if;
      end loop;
      if Libadalang.Analysis.Is_Null (Root)
        or else Root.Kind /= Libadalang.Common.Ada_Identifier
      then
         return False;
      end if;
      declare
         Text : constant String := Normalize_Rule_Name (Node_Text (Root));
      begin
         if Text = Name then
            return True;
         end if;
         for Item of Current_Overlays loop
            if Text = To_String (Item.Name) then
               return True;
            end if;
         end loop;
      end;
      return False;
   exception
      when others =>
         return False;
   end Converts_Named;

   function Same_Parameter
     (Node   : Libadalang.Analysis.Ada_Node'Class;
      Param  : Libadalang.Analysis.Param_Spec;
      Name   : String) return Boolean
   is
      --  A write to a field of Param (Param.Field := ...), an element or
      --  slice of it (Param (I) := ..., Param (Lo .. Hi) := ...), any
      --  nested combination of those, or passing such a fragment as an
      --  out actual elsewhere, still counts as writing Param at this
      --  analysis's granularity: it has no per-field or per-element
      --  tracking, so it cannot verify that every field or index was
      --  covered, only that the object is being written at all. Walk down
      --  through nested selected components and indexed/sliced names
      --  (indexing and slicing share Call_Expr's syntax with an ordinary
      --  call, disambiguated only by semantic resolution this analysis
      --  does not need here) to the innermost prefix identifier before
      --  comparing it against Param -- the same coarse, whole-object
      --  treatment of composites already documented for Uninitialized_Read
      --  (see the precision corpus).
      Current : Libadalang.Analysis.Ada_Node := Libadalang.Analysis.Ada_Node
        (Node);
      Decl    : Libadalang.Analysis.Basic_Decl;
   begin
      --  "Subp_Name.Param := ...;" inside "procedure Subp_Name (Param :
      --  out ...)" writes Param via the subprogram's own name used as a
      --  qualifier, not a field access on some other object named
      --  Subp_Name -- there is none. Recognized before the prefix-unwrap
      --  loop below, which would otherwise inspect "Subp_Name" (the
      --  qualifier) instead of "Param" (the actual target, in the
      --  suffix) and wrongly conclude the parameter was never written.
      if Current.Kind = Libadalang.Common.Ada_Dotted_Name
        and then Normalize_Rule_Name
          (Node_Text (Current.As_Dotted_Name.F_Suffix)) = Name
      then
         declare
            Prefix_Decl : constant Libadalang.Analysis.Basic_Decl :=
              Current.As_Dotted_Name.F_Prefix.P_Referenced_Decl
                (Imprecise_Fallback => True);
            Enclosing   : constant Libadalang.Analysis.Basic_Decl :=
              Enclosing_Subprogram_Or_Entry (Node);
         begin
            if not Libadalang.Analysis.Is_Null (Enclosing)
              and then Prefix_Decl = Enclosing
            then
               return True;
            end if;
         end;
      end if;

      loop
         if Libadalang.Analysis.Is_Null (Current) then
            exit;
         elsif Current.Kind = Libadalang.Common.Ada_Dotted_Name then
            Current := Libadalang.Analysis.Ada_Node
              (Current.As_Dotted_Name.F_Prefix);
         elsif Converts_Named (Current, Name)
           and then Is_Type_Conversion (Current)
         then
            Current := Without_Conversions (Current);
         elsif Current.Kind = Libadalang.Common.Ada_Call_Expr then
            Current := Libadalang.Analysis.Ada_Node
              (Current.As_Call_Expr.F_Name);
         else
            exit;
         end if;
      end loop;

      if Libadalang.Analysis.Is_Null (Current)
        or else Current.Kind /= Libadalang.Common.Ada_Identifier
      then
         return False;
      elsif Normalize_Rule_Name (Node_Text (Current)) /= Name then
         --  An object overlaid on Param (Current_Overlays).
         for Item of Current_Overlays loop
            if Normalize_Rule_Name (Node_Text (Current)) =
              To_String (Item.Name)
            then
               Decl := Current.As_Name.P_Referenced_Decl
                 (Imprecise_Fallback => True);
               return not Libadalang.Analysis.Is_Null (Decl)
                 and then Decl = Item.Decl;
            end if;
         end loop;
         return False;
      end if;
      Decl := Current.As_Name.P_Referenced_Decl (Imprecise_Fallback => True);
      return Libadalang.Analysis.Is_Null (Decl)
        or else Decl = Libadalang.Analysis.Basic_Decl (Param);
   exception
      when others =>
         return True;
   end Same_Parameter;

   --  True when a declaration in Subprogram renames the formal Name of
   --  Param, or a part of it: writes through the renaming ("Result :
   --  Half_Word renames Borrow; ... Result := ...", simple_components'
   --  Unbounded_Unsigneds) are not followed to the formal, so whether it
   --  is given a value is not known here.
   function Renamed_In
     (Subprogram : Libadalang.Analysis.Subp_Body;
      Param      : Libadalang.Analysis.Param_Spec;
      Name       : String) return Boolean
   is
      function Renames_Formal (Node : Libadalang.Analysis.Ada_Node'Class)
        return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif Node.Kind = Libadalang.Common.Ada_Renaming_Clause
           and then Same_Parameter
             (Node.As_Renaming_Clause.F_Renamed_Object, Param, Name)
         then
            return True;
         end if;
         for Index in 1 .. Node.Children_Count loop
            if Renames_Formal (Node.Child (Index)) then
               return True;
            end if;
         end loop;
         return False;
      end Renames_Formal;
   begin
      return Renames_Formal (Subprogram);
   exception
      when others =>
         return True;
   end Renamed_In;

   --  True when a subprogram declared in Subprogram assigns Param, as an
   --  up-level object, or passes it as an actual: Subprogram may give
   --  Param its value by calling it, which this rule does not follow
   --  (apdf's Image_ref and its recursive Insert, Excel_Writer's
   --  Write_as_Formula and the nested functions it calls in its
   --  declarations, FP-168).
   function Written_In_Nested
     (Subprogram : Libadalang.Analysis.Subp_Body;
      Param      : Libadalang.Analysis.Param_Spec;
      Name       : String) return Boolean
   is
      function Writes (Node : Libadalang.Analysis.Ada_Node'Class)
        return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif (Node.Kind = Libadalang.Common.Ada_Assign_Stmt
                and then Same_Parameter
                  (Node.As_Assign_Stmt.F_Dest, Param, Name))
           or else
             (Node.Kind = Libadalang.Common.Ada_Param_Assoc
              and then Same_Parameter
                (Node.As_Param_Assoc.F_R_Expr, Param, Name))
         then
            return True;
         end if;
         for Index in 1 .. Node.Children_Count loop
            if Writes (Node.Child (Index)) then
               return True;
            end if;
         end loop;
         return False;
      end Writes;

      function In_Nested_Body
        (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif Node.Kind in Libadalang.Common.Ada_Base_Subp_Body then
            return Writes (Node);
         end if;
         for Index in 1 .. Node.Children_Count loop
            if In_Nested_Body (Node.Child (Index)) then
               return True;
            end if;
         end loop;
         return False;
      end In_Nested_Body;
   begin
      return In_Nested_Body (Subprogram.F_Decls);
   exception
      when others =>
         return True;
   end Written_In_Nested;

   function Call_Declaration
     (Call : Libadalang.Analysis.Name'Class)
      return Libadalang.Analysis.Basic_Decl
   is
   begin
      if Call.Kind = Libadalang.Common.Ada_Call_Expr then
         return Call.As_Call_Expr.F_Name.P_Referenced_Decl
           (Imprecise_Fallback => True);
      else
         return Call.P_Referenced_Decl (Imprecise_Fallback => True);
      end if;
   exception
      when others =>
         return Libadalang.Analysis.No_Basic_Decl;
   end Call_Declaration;

   --  True when Expr (a Global contract's right-hand side, or one leaf of
   --  one) mentions Param/Name anywhere in it. Used to see whether a
   --  called subprogram's own Global contract already declares that it
   --  writes Param as an up-level global -- the case a direct actual-
   --  parameter scan in Statement_Writes_Parameter cannot see, because the
   --  variable is never passed as an argument at the call site at all.
   function Mentions_Parameter
     (Expr  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Expr) then
         return False;
      elsif Expr.Kind = Libadalang.Common.Ada_Identifier then
         return Same_Parameter (Expr, Param, Name);
      end if;
      for I in 1 .. Expr.Children_Count loop
         if Mentions_Parameter (Expr.Child (I), Param, Name) then
            return True;
         end if;
      end loop;
      return False;
   end Mentions_Parameter;

   --  True when Call's own Global contract declares Param/Name as an
   --  Output or In_Out global, i.e. the callee writes it directly as an
   --  up-level reference rather than receiving it as an actual parameter.
   function Callee_Writes_Global
     (Call  : Libadalang.Analysis.Name'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
      Decl   : constant Libadalang.Analysis.Basic_Decl :=
        Call_Declaration (Call);
      Global : Libadalang.Analysis.Expr;
   begin
      if Libadalang.Analysis.Is_Null (Decl) then
         return False;
      end if;

      Global := Contract_Expression (Decl, "Global");
      if Libadalang.Analysis.Is_Null (Global)
        or else Global.Kind not in Libadalang.Common.Ada_Base_Aggregate
      then
         return False;
      end if;

      for Item of Global.As_Base_Aggregate.F_Assocs loop
         if Item.Kind = Libadalang.Common.Ada_Aggregate_Assoc then
            declare
               Assoc : constant Libadalang.Analysis.Aggregate_Assoc :=
                 Item.As_Aggregate_Assoc;
               Mode  : constant String :=
                 (if Assoc.F_Designators.Children_Count = 0 then "input"
                  else Normalize_Rule_Name
                    (Node_Text (Assoc.F_Designators.Child (1))));
            begin
               if (Mode = "output" or else Mode = "in-out")
                 and then Mentions_Parameter (Assoc.F_R_Expr, Param, Name)
               then
                  return True;
               end if;
            end;
         end if;
      end loop;
      return False;
   exception
      when others =>
         return False;
   end Callee_Writes_Global;

   --  Every candidate subprogram sharing Call's callee name that has the
   --  same total (flattened) formal count as Call has actuals, used only
   --  when Call.F_Name.P_Referenced_Decl (Imprecise_Fallback => True)
   --  itself returns nothing usable -- observed for a family of same-named
   --  overloads where one profile carries a System.Address-typed formal
   --  and the actuals are purely positional: enough on its own to make
   --  Libadalang's own ad-hoc imprecise-fallback resolution resolve the
   --  call right back to the (unrelated, differently-shaped) enclosing
   --  subprogram itself rather than the sibling overload actually called.
   --  A further instance of the same general resolution fragility already
   --  worked around for FP-008/FP-012/FP-018. Resolved by arity alone,
   --  exactly like the functions below already do once a single callee is
   --  in hand: if more than one candidate shares the same arity, that is a
   --  genuine ambiguity this cannot resolve, and it returns nothing rather
   --  than guessing.
   --
   --  P_All_Env_Elements returns both the spec and the body of every
   --  matching subprogram as separate nodes, which would otherwise be
   --  double-counted as two same-arity candidates for one real
   --  subprogram. Rather than cross-reference which body belongs to which
   --  spec (P_Canonical_Part/P_Decl_Part are themselves not reliable for
   --  this exact same-name-overload shape -- the same resolution fragility
   --  this function exists to route around), the two kinds are simply
   --  never compared against each other: specs are tried first among
   --  themselves, and bodies are only considered at all when no spec
   --  anywhere in scope has a matching arity (i.e. every visible candidate
   --  is a body acting as its own declaration).
   --
   --  P_All_Env_Elements is called with Seq => False. With the default
   --  Seq => True, Libadalang filters out elements lexically declared
   --  after the call, relative to the call's own position -- but a call
   --  made from inside one overload's body to a sibling overload declared
   --  later in the same package spec is exactly this shape, and the
   --  sibling is fully visible there regardless of declaration order (the
   --  whole spec is visible to every one of its own bodies). Confirmed via
   --  FP-044: with Seq => True (the previous behavior), this returns only
   --  the single, wrong (enclosing) candidate for such a call, silently
   --  starving this whole fallback of the one candidate it exists to find.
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
                        --  More than one same-arity candidate of this
                        --  kind: really ambiguous.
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

   --  Return the callable profile when Callee denotes an object whose type is
   --  access-to-subprogram.  Indirect calls through record components and
   --  discriminants resolve to the Component_Decl/Discriminant_Spec, not to
   --  a subprogram declaration, so P_Subp_Spec_Or_Null cannot expose their
   --  formals.  Resolve the object's type declaration instead and recover the
   --  Subp_Spec embedded in its Access_To_Subp_Def.  This handles both named
   --  and anonymous access-to-subprogram types.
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
   --  not which exact overload was selected when several share the same
   --  parameter count and modes. Valid only for a purely positional
   --  actual at that position, since an imprecisely chosen overload need
   --  not have the same formal names as the one actually selected -- only
   --  the same shape, which is what a positional actual relies on anyway.
   --
   --  When Call.F_Name.P_Referenced_Decl resolves to a same-named sibling
   --  that turns out not to have a formal at Position at all -- observed
   --  for a same-name, same-scope recursive-looking call where Libadalang
   --  resolves back to the (unrelated, fewer-formal) enclosing overload
   --  itself rather than the differently-shaped sibling actually being
   --  called, triggered by a System.Address-typed formal on one of the
   --  overloads -- Formal_At silently returns nothing for that (wrong)
   --  candidate, and Callee_Candidate_By_Arity is retried instead. A
   --  further instance of the general resolution fragility already worked
   --  around for FP-008/FP-012/FP-018.
   --
   --  The same wrong-overload resolution can also land on a candidate
   --  that DOES have a formal at Position, purely because that candidate
   --  happens to have at least Position formals of its own -- Formal_At
   --  then returns a plausible-looking but wrong-identity Defining_Name
   --  instead of Null, silently skipping the Callee_Candidate_By_Arity
   --  retry that exists precisely to catch this (FP-044). Guarded by
   --  rejecting the primary resolution when the call has more actuals
   --  than it has formals -- impossible for a legal call, and therefore
   --  proof Callee is the wrong same-named overload. Deliberately not the
   --  stricter "formal counts must match exactly": a correctly-resolved
   --  callee can legally have more formals than the call has actuals
   --  when trailing ones default, an ordinary and common shape (observed
   --  live on GNATCOLL's own Full_Parse calls) that an exact-equality
   --  gate would otherwise wrongly distrust.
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
         --  enough formals to legally accept this call -- Actual_Count
         --  formals with defaults omitted is fine (a call with fewer
         --  actuals than a correctly-resolved callee's own formal count
         --  is ordinary and common; requiring exact equality here broke
         --  it, observed live on GNATCOLL's own Full_Parse calls, which
         --  omit trailing defaulted actuals), but Actual_Count exceeding
         --  the resolved spec's own formal count is impossible for a
         --  legal call and proves Callee is the wrong same-named
         --  overload (see FP-044).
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
   --  Callee_Formal_At_Position: only the callee name itself needs to
   --  resolve. The named-actual counterpart to that position-based
   --  lookup, needed because Libadalang's own full per-actual resolution
   --  (Assoc.P_Get_Params) can fail to classify a named actual in cases
   --  Callee_Formal_At_Position cannot help with either, since that one
   --  only applies to purely positional actuals. Falls back to
   --  Callee_Candidate_By_Arity on the same "resolved to a same-named
   --  sibling with no such formal" condition as Callee_Formal_At_Position,
   --  and guarded by the same arity check against a wrong-identity formal
   --  that happens to share Designator_Name's spelling (FP-044).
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
               if Normalize_Rule_Name (Node_Text (Id)) = Designator_Name then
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
         --  the same reason (FP-044): reject the primary resolution only
         --  when it provably cannot accept this call, not merely when its
         --  formal count differs (defaulted trailing actuals are normal).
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

   --  True when Name is the attribute Read ("T'Read"), whose second
   --  argument is its out parameter (RM 13.13.2).
   function Is_Read_Attribute
     (Name : Libadalang.Analysis.Ada_Node'Class) return Boolean is
     (Name.Kind = Libadalang.Common.Ada_Attribute_Ref
      and then Normalize_Rule_Name
        (Node_Text (Name.As_Attribute_Ref.F_Attribute)) = "read");

   function Statement_Writes_Parameter
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Node.Kind = Libadalang.Common.Ada_Assign_Stmt then
         return Same_Parameter (Node.As_Assign_Stmt.F_Dest, Param, Name);
      elsif Node.Kind = Libadalang.Common.Ada_Call_Stmt then
         declare
            Call : constant Libadalang.Analysis.Name :=
              Node.As_Call_Stmt.F_Call;
         begin
            if Call.Kind = Libadalang.Common.Ada_Call_Expr then
               declare
                  Position : Natural := 0;
               begin
                  for I in 1 .. Call.As_Call_Expr.F_Suffix.Children_Count
                  loop
                     declare
                        Child : constant Libadalang.Analysis.Ada_Node :=
                          Call.As_Call_Expr.F_Suffix.Child (I);
                     begin
                        if Child.Kind = Libadalang.Common.Ada_Param_Assoc
                        then
                           Position := Position + 1;
                           declare
                              Assoc : constant
                                Libadalang.Analysis.Param_Assoc :=
                                  Child.As_Param_Assoc;
                           begin
                              if Same_Parameter
                                (Assoc.F_R_Expr, Param, Name)
                                and then Position = 2
                                and then Is_Read_Attribute
                                  (Call.As_Call_Expr.F_Name)
                              then
                                 --  "T'Read (Stream, Item)" writes Item
                                 --  (FP-123).
                                 return True;
                              elsif Same_Parameter
                                (Assoc.F_R_Expr, Param, Name)
                              then
                                 --  P_Get_Params demands a single, fully
                                 --  precise resolution of which overload
                                 --  this call selects and can itself raise
                                 --  even with Imprecise_Fallback set. This
                                 --  happens easily when several overloads
                                 --  share the same parameter count and
                                 --  modes (a common shape for a family of
                                 --  Encode/Decode procedures differing
                                 --  only in one parameter's type), but also
                                 --  for at least one otherwise-unambiguous
                                 --  protected-operation call observed in
                                 --  the wild (a formal typed Ada.Calendar.
                                 --  Time seems to be enough on its own to
                                 --  trip it). Either way, fall back to
                                 --  resolving just the callee name -- a
                                 --  more lenient resolution that succeeds
                                 --  even then -- and pairing the actual to
                                 --  a formal by literal position (no
                                 --  designator) or by matching designator
                                 --  name instead.
                                 begin
                                    for Formal_Name of
                                      Assoc.P_Get_Params
                                        (Imprecise_Fallback => True)
                                    loop
                                       if Formal_Mode (Formal_Name) =
                                         Libadalang.Common.Ada_Mode_Out
                                       then
                                          return True;
                                       end if;
                                    end loop;
                                 exception
                                    when Exc : others =>
                                       Log_Verbose_Once
                                         ("skipping P_Get_Params " &
                                          "resolution: " &
                                          Ada.Exceptions.Exception_Message
                                            (Exc));
                                 end;

                                 declare
                                    Formal_Name : constant
                                      Libadalang.Analysis.Defining_Name :=
                                      (if Libadalang.Analysis.Is_Null
                                         (Assoc.F_Designator)
                                       then
                                          Callee_Formal_At_Position
                                            (Call.As_Call_Expr, Position)
                                       else
                                          Callee_Formal_By_Name
                                            (Call.As_Call_Expr,
                                             Normalize_Rule_Name
                                               (Node_Text
                                                  (Assoc.F_Designator))));
                                 begin
                                    if not Libadalang.Analysis.Is_Null
                                      (Formal_Name)
                                      and then Formal_Mode (Formal_Name) =
                                        Libadalang.Common.Ada_Mode_Out
                                    then
                                       return True;
                                    end if;
                                 end;
                              end if;
                           exception
                              when Exc : others =>
                                 Log_Verbose_Once
                                   ("skipping call-actual resolution: " &
                                    Ada.Exceptions.Exception_Message (Exc));
                           end;
                        end if;
                     end;
                  end loop;
               end;
            elsif (Call.Kind = Libadalang.Common.Ada_Dotted_Name
                   and then Same_Parameter (Call, Param, Name))
              or else
                (Is_Read_Attribute (Call)
                 and then not Libadalang.Analysis.Is_Null
                   (Call.As_Attribute_Ref.F_Args)
                 and then Call.As_Attribute_Ref.F_Args.Children_Count = 2
                 and then Call.As_Attribute_Ref.F_Args.Child (2).Kind =
                   Libadalang.Common.Ada_Param_Assoc
                 and then Same_Parameter
                   (Call.As_Attribute_Ref.F_Args.Child (2).As_Param_Assoc
                      .F_R_Expr,
                    Param, Name))
            then
               --  "T'Read (Stream, Item)" with its arguments on the
               --  attribute reference writes Item (FP-123).
               --  A parameterless prefixed procedure call has no Call_Expr
               --  node: Libadalang represents "Queue.Clear;" as a bare
               --  Dotted_Name, consistently with the same shape already
               --  handled for Wrong_Parameter_Mode and Dead_Store in
               --  Adalang_Analyzer.Checks.Declarations.Parameter_Is_Written.
               --  Same_Parameter's own prefix-unwrap loop already reaches
               --  past the Dotted_Name's suffix (the method name) to its
               --  prefix, so it can be reused directly on the whole call.
               --  Like every other call-based write recognized above, this
               --  is unconditional: the callee's own body is not verified
               --  to actually initialize Param, only that Param is used as
               --  the controlling actual of a mutator-shaped call.
               return True;
            end if;
            if Callee_Writes_Global (Call, Param, Name) then
               return True;
            end if;
         end;
      end if;
      return False;
   exception
      when others =>
         return False;
   end Statement_Writes_Parameter;

   --  True when evaluating Node, an expression, always calls a subprogram
   --  with Param as an out actual: not in an operand that a short circuit
   --  or a conditional expression can leave out.
   function Evaluation_Writes_Parameter
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Is_Attribute_Out_Argument (Node)
        and then Same_Parameter (Node, Param, Name)
      then
         --  Wherever it is written: "Asm ("...", Outputs =>
         --  Unsigned_64'Asm_Output ("=r", Flags));" stores into Flags,
         --  and Asm has no formal to tell it by (FP-225).
         return True;
      elsif Node.Kind in Libadalang.Common.Ada_Bin_Op_Range
        and then Node.As_Bin_Op.F_Op in Libadalang.Common.Ada_Op_And_Then
                                      | Libadalang.Common.Ada_Op_Or_Else
      then
         return Evaluation_Writes_Parameter
           (Node.As_Bin_Op.F_Left, Param, Name);
      elsif Node.Kind = Libadalang.Common.Ada_If_Expr then
         return Evaluation_Writes_Parameter
           (Node.As_If_Expr.F_Cond_Expr, Param, Name);
      elsif Node.Kind = Libadalang.Common.Ada_Case_Expr then
         return Evaluation_Writes_Parameter
           (Node.As_Case_Expr.F_Expr, Param, Name);
      elsif Node.Kind = Libadalang.Common.Ada_Quantified_Expr then
         return False;
      elsif Node.Kind = Libadalang.Common.Ada_Call_Expr
        and then Node.As_Call_Expr.F_Suffix.Kind =
          Libadalang.Common.Ada_Assoc_List
      then
         declare
            Call     : constant Libadalang.Analysis.Call_Expr :=
              Node.As_Call_Expr;
            Position : Natural := 0;
         begin
            for Child of Call.F_Suffix.Children loop
               if Child.Kind = Libadalang.Common.Ada_Param_Assoc then
                  Position := Position + 1;
                  if Same_Parameter
                       (Child.As_Param_Assoc.F_R_Expr, Param, Name)
                  then
                     declare
                        Assoc  : constant Libadalang.Analysis.Param_Assoc
                          := Child.As_Param_Assoc;
                        Formal : constant Libadalang.Analysis.Defining_Name
                          :=
                          (if Libadalang.Analysis.Is_Null
                                (Assoc.F_Designator)
                           then Callee_Formal_At_Position (Call, Position)
                           else Callee_Formal_By_Name
                                  (Call,
                                   Normalize_Rule_Name
                                     (Node_Text (Assoc.F_Designator))));
                     begin
                        if not Libadalang.Analysis.Is_Null (Formal)
                          and then Formal_Mode (Formal) =
                            Libadalang.Common.Ada_Mode_Out
                        then
                           return True;
                        end if;
                     end;
                  end if;
               end if;
            end loop;
         end;
      end if;
      for Index in 1 .. Node.Children_Count loop
         if Evaluation_Writes_Parameter (Node.Child (Index), Param, Name) then
            return True;
         end if;
      end loop;
      return False;
   exception
      when others =>
         return False;
   end Evaluation_Writes_Parameter;

   --  True when a call in the initial value of an object declared in Decls
   --  passes Param as an out actual: the call runs before the statements
   --  ("Ret : constant int := c_map (addr => Addr, ...)", libhwbase's
   --  HW.File.Map; FP-185).
   function Declarations_Write_Parameter
     (Decls : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Decls) then
         return False;
      end if;
      for Item of Decls.Children loop
         if Item.Kind = Libadalang.Common.Ada_Object_Decl
           and then Evaluation_Writes_Parameter
                     (Item.As_Object_Decl.F_Default_Expr, Param, Name)
         then
            return True;
         end if;
      end loop;
      return False;
   exception
      when others =>
         return False;
   end Declarations_Write_Parameter;

   function Contains_Loop_Escape
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Exit_Stmt
            | Libadalang.Common.Ada_Return_Stmt
            | Libadalang.Common.Ada_Extended_Return_Stmt
            | Libadalang.Common.Ada_Raise_Stmt
            | Libadalang.Common.Ada_Goto_Stmt =>
            return True;

         when others =>
            for Index in 1 .. Node.Children_Count loop
               if Contains_Loop_Escape (Node.Child (Index)) then
                  return True;
               end if;
            end loop;
            return False;
      end case;
   exception
      when others =>
         return True;
   end Contains_Loop_Escape;

   --  Param's array index type (dimension 0) when Param's own type is an
   --  array type; No_Base_Type_Decl otherwise (including scalars, records,
   --  and anything this analysis fails to resolve). Used to decide whether
   --  a for-loop's iteration domain necessarily visits every index Param
   --  has.
   function Array_Index_Type
     (Param : Libadalang.Analysis.Param_Spec)
      return Libadalang.Analysis.Base_Type_Decl
   is
      Elem_Type : Libadalang.Analysis.Base_Type_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Param.F_Type_Expr) then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      Elem_Type := Param.F_Type_Expr.P_Designated_Type_Decl;
      if Libadalang.Analysis.Is_Null (Elem_Type)
        or else not Elem_Type.P_Is_Array_Type
      then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      return Elem_Type.P_Index_Type (Dim => 0);
   exception
      when others =>
         return Libadalang.Analysis.No_Base_Type_Decl;
   end Array_Index_Type;

   --  True when a for-loop's iteration expression necessarily visits every
   --  value of Index_Type, recognized in exactly two shapes: a bare
   --  subtype mark naming that same index subtype ("for I in Index_Type
   --  loop", the common shape for an array declared "array (Index_Type)
   --  of ..."), or "for I in Param'Range loop", whose coverage holds by
   --  definition regardless of what the bounds actually are. Anything
   --  else (an explicit "Low .. High" range, a constrained subtype
   --  indication, a container iterator, ...) is left unrecognized rather
   --  than risking a wrong match.
   function Loop_Covers_Index_Range
     (Spec       : Libadalang.Analysis.For_Loop_Spec;
      Index_Type : Libadalang.Analysis.Base_Type_Decl;
      Param      : Libadalang.Analysis.Param_Spec;
      Name       : String) return Boolean
   is
      Iter : constant Libadalang.Analysis.Ada_Node := Spec.F_Iter_Expr;
   begin
      if Libadalang.Analysis.Is_Null (Iter) then
         return False;
      end if;

      case Iter.Kind is
         when Libadalang.Common.Ada_Identifier
            | Libadalang.Common.Ada_Dotted_Name =>
            declare
               Domain : constant Libadalang.Analysis.Basic_Decl :=
                 Iter.As_Name.P_Referenced_Decl (Imprecise_Fallback => True);
            begin
               return not Libadalang.Analysis.Is_Null (Domain)
                 and then Domain.Kind in Libadalang.Common.Ada_Base_Type_Decl
                 and then Libadalang.Analysis.Basic_Decl
                   (Domain.As_Base_Type_Decl.P_Canonical_Type) =
                     Libadalang.Analysis.Basic_Decl
                       (Index_Type.P_Canonical_Type);
            end;

         when Libadalang.Common.Ada_Attribute_Ref =>
            declare
               Attr : constant Libadalang.Analysis.Attribute_Ref :=
                 Iter.As_Attribute_Ref;
            begin
               return
                 Normalize_Rule_Name (Node_Text (Attr.F_Attribute)) =
                   "range"
                 and then Same_Parameter (Attr.F_Prefix, Param, Name);
            end;

         when others =>
            return False;
      end case;
   exception
      when others =>
         return False;
   end Loop_Covers_Index_Range;

   --  The single index expression of a Call_Expr's suffix, e.g. the "I" in
   --  "Arr (I)". No_Expr for anything but exactly one positional or named
   --  actual (in particular, a multi-dimensional index list is left
   --  unrecognized rather than guessed at).
   function Single_Index_Expression
     (Suffix : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Expr
   is
   begin
      if Libadalang.Analysis.Is_Null (Suffix) then
         return Libadalang.Analysis.No_Expr;
      elsif Suffix.Kind in Libadalang.Common.Ada_Expr then
         return Suffix.As_Expr;
      elsif Suffix.Kind = Libadalang.Common.Ada_Assoc_List
        and then Suffix.Children_Count = 1
        and then Suffix.Child (1).Kind = Libadalang.Common.Ada_Param_Assoc
      then
         return Suffix.Child (1).As_Param_Assoc.F_R_Expr;
      else
         return Libadalang.Analysis.No_Expr;
      end if;
   exception
      when others =>
         return Libadalang.Analysis.No_Expr;
   end Single_Index_Expression;

   function List_Always_Writes_Loop_Index
     (List     : Libadalang.Analysis.Ada_Node'Class;
      Object   : Libadalang.Analysis.Basic_Decl'Class;
      Name     : String;
      Loop_Var : Libadalang.Analysis.Basic_Decl;
      Element_Write : Boolean := False) return Boolean;

   --  True when Node -- a statement reached along every path through an
   --  already-escape-free loop body (Contains_Loop_Escape has ruled out
   --  exit/return/raise/goto anywhere in it) -- unconditionally writes
   --  Param indexed by exactly the loop's own control variable, e.g.
   --  "Param (I) := ...;" where I is that variable. If/case statements
   --  recurse into every alternative (an "if" with no "else" can never be
   --  unconditional here); anything else (nested loops, calls, ...) is
   --  conservatively not recognized as a qualifying write. With
   --  Element_Write, the write looked for is "C := ...;" instead, C being
   --  Loop_Var, the loop parameter of an element iterator over Param.
   function Statement_Always_Writes_Loop_Index
     (Node     : Libadalang.Analysis.Ada_Node'Class;
      Object   : Libadalang.Analysis.Basic_Decl'Class;
      Name     : String;
      Loop_Var : Libadalang.Analysis.Basic_Decl;
      Element_Write : Boolean := False) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Assign_Stmt =>
            declare
               Dest : constant Libadalang.Analysis.Name :=
                 Node.As_Assign_Stmt.F_Dest;
            begin
               if Element_Write then
                  --  "C := ...;", C the loop parameter of an element
                  --  iterator (FP-193).
                  return Dest.Kind = Libadalang.Common.Ada_Identifier
                    and then Dest.P_Referenced_Decl
                      (Imprecise_Fallback => True) = Loop_Var;
               elsif Dest.Kind /= Libadalang.Common.Ada_Call_Expr then
                  return False;
               end if;
               declare
                  Call        : constant Libadalang.Analysis.Call_Expr :=
                    Dest.As_Call_Expr;
                  Prefix_Decl : constant Libadalang.Analysis.Basic_Decl :=
                    Call.F_Name.P_Referenced_Decl
                      (Imprecise_Fallback => True);
                  Index       : constant Libadalang.Analysis.Expr :=
                    Single_Index_Expression (Call.F_Suffix);
               begin
                  return
                    Normalize_Rule_Name (Node_Text (Call.F_Name)) = Name
                    and then (Libadalang.Analysis.Is_Null (Prefix_Decl)
                      or else Prefix_Decl =
                        Libadalang.Analysis.Basic_Decl (Object))
                    and then not Libadalang.Analysis.Is_Null (Index)
                    and then Index.Kind = Libadalang.Common.Ada_Identifier
                    and then Index.As_Name.P_Referenced_Decl
                      (Imprecise_Fallback => True) = Loop_Var;
               end;
            end;

         when Libadalang.Common.Ada_If_Stmt =>
            declare
               Stmt : constant Libadalang.Analysis.If_Stmt :=
                 Node.As_If_Stmt;
            begin
               if Libadalang.Analysis.Is_Null (Stmt.F_Else_Part)
                 or else not List_Always_Writes_Loop_Index
                   (Stmt.F_Then_Stmts, Object, Name, Loop_Var, Element_Write)
                 or else not List_Always_Writes_Loop_Index
                   (Stmt.F_Else_Part.F_Stmts, Object, Name, Loop_Var, Element_Write)
               then
                  return False;
               end if;
               for Alt of Stmt.F_Alternatives loop
                  if not List_Always_Writes_Loop_Index
                    (Alt.F_Stmts, Object, Name, Loop_Var, Element_Write)
                  then
                     return False;
                  end if;
               end loop;
               return True;
            end;

         when Libadalang.Common.Ada_Case_Stmt =>
            declare
               Stmt : constant Libadalang.Analysis.Case_Stmt :=
                 Node.As_Case_Stmt;
            begin
               if Stmt.F_Alternatives.Children_Count = 0 then
                  return False;
               end if;
               for Alt of Stmt.F_Alternatives loop
                  if not List_Always_Writes_Loop_Index
                    (Alt.F_Stmts, Object, Name, Loop_Var, Element_Write)
                  then
                     return False;
                  end if;
               end loop;
               return True;
            end;

         when Libadalang.Common.Ada_Decl_Block =>
            return List_Always_Writes_Loop_Index
              (Node.As_Decl_Block.F_Stmts.F_Stmts, Object, Name, Loop_Var, Element_Write);

         when others =>
            --  Ada's own exhaustiveness rules make every other statement
            --  kind (nested loops, calls, null statements, ...) either
            --  irrelevant to this particular write shape or too involved
            --  to reason about here; not recognized as a qualifying write.
            return False;
      end case;
   exception
      when others =>
         return False;
   end Statement_Always_Writes_Loop_Index;

   function List_Always_Writes_Loop_Index
     (List     : Libadalang.Analysis.Ada_Node'Class;
      Object   : Libadalang.Analysis.Basic_Decl'Class;
      Name     : String;
      Loop_Var : Libadalang.Analysis.Basic_Decl;
      Element_Write : Boolean := False) return Boolean
   is
   begin
      for Index in 1 .. List.Children_Count loop
         if Statement_Always_Writes_Loop_Index
           (List.Child (Index), Object, Name, Loop_Var, Element_Write)
         then
            return True;
         end if;
      end loop;
      return False;
   end List_Always_Writes_Loop_Index;

   procedure For_Each_Filled_Array
     (Stmt  : Libadalang.Analysis.For_Loop_Stmt;
      Visit : not null access procedure
        (Target : Libadalang.Analysis.Name))
   is
      Spec     : constant Libadalang.Analysis.For_Loop_Spec :=
        Stmt.F_Spec.As_For_Loop_Spec;
      Loop_Var : constant Libadalang.Analysis.Basic_Decl :=
        Libadalang.Analysis.Basic_Decl (Spec.F_Var_Decl);
      Iter     : constant Libadalang.Analysis.Ada_Node := Spec.F_Iter_Expr;

      --  True when Spec visits every index of Target, of the array type
      --  Typ. The subtype is compared as it is declared, not by its
      --  canonical type: a subtype of the type's index subtype covers
      --  only part of an array of that type. Any array of the type has
      --  its indices in the subtype the type is indexed by.
      function Visits_Every_Index
        (Target : Libadalang.Analysis.Name;
         Typ    : Libadalang.Analysis.Base_Type_Decl) return Boolean is
      begin
         case Iter.Kind is
            when Libadalang.Common.Ada_Attribute_Ref =>
               return
                 Normalize_Rule_Name
                   (Node_Text (Iter.As_Attribute_Ref.F_Attribute)) = "range"
                 and then Normalize_Rule_Name
                   (Node_Text (Iter.As_Attribute_Ref.F_Prefix)) =
                     Normalize_Rule_Name (Node_Text (Target));

            when Libadalang.Common.Ada_Identifier
               | Libadalang.Common.Ada_Dotted_Name =>
               declare
                  Domain : constant Libadalang.Analysis.Basic_Decl :=
                    Iter.As_Name.P_Referenced_Decl;
               begin
                  return not Libadalang.Analysis.Is_Null (Domain)
                    and then Domain.Kind in
                      Libadalang.Common.Ada_Base_Type_Decl
                    and then Domain =
                      Libadalang.Analysis.Basic_Decl
                        (Typ.P_Index_Type (Dim => 0));
               end;

            when others =>
               return False;
         end case;
      end Visits_Every_Index;

      procedure Consider (Target : Libadalang.Analysis.Name) is
         Typ : constant Libadalang.Analysis.Base_Type_Decl :=
           Target.P_Expression_Type;
      begin
         if not Libadalang.Analysis.Is_Null (Typ)
           and then Typ.P_Is_Array_Type
           and then Visits_Every_Index (Target, Typ)
           and then List_Always_Writes_Loop_Index
             (Stmt.F_Stmts, Target.P_Referenced_Decl,
              Normalize_Rule_Name (Node_Text (Target)), Loop_Var)
         then
            Visit (Target);
         end if;
      end Consider;

      --  Each assignment to an element at the loop parameter, anywhere in
      --  the body; a target assigned twice is visited twice.
      procedure Find (Node : Libadalang.Analysis.Ada_Node'Class) is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return;
         elsif Node.Kind = Libadalang.Common.Ada_Assign_Stmt then
            declare
               Dest : constant Libadalang.Analysis.Name :=
                 Node.As_Assign_Stmt.F_Dest;
            begin
               if Dest.Kind = Libadalang.Common.Ada_Call_Expr then
                  declare
                     Index : constant Libadalang.Analysis.Expr :=
                       Single_Index_Expression (Dest.As_Call_Expr.F_Suffix);
                  begin
                     if not Libadalang.Analysis.Is_Null (Index)
                       and then Index.Kind = Libadalang.Common.Ada_Identifier
                       and then Index.As_Name.P_Referenced_Decl = Loop_Var
                     then
                        Consider (Dest.As_Call_Expr.F_Name);
                     end if;
                  end;
               end if;
            end;
         elsif Node.Kind not in Libadalang.Common.Ada_Expr
           and then Node.Kind not in Libadalang.Common.Ada_Basic_Decl
         then
            for Index in 1 .. Node.Children_Count loop
               Find (Node.Child (Index));
            end loop;
         end if;
      end Find;
   begin
      if Spec.F_Loop_Type.Kind = Libadalang.Common.Ada_Iter_Type_In
        and then not Libadalang.Analysis.Is_Null (Iter)
        and then not Contains_Loop_Escape (Stmt.F_Stmts)
      then
         Find (Stmt.F_Stmts);
      end if;
   end For_Each_Filled_Array;

   type Init_Result is record
      Can_Fall_Through : Boolean := True;
      Initialized      : Boolean := False;
   end record;

   function Merge (Left, Right : Init_Result) return Init_Result is
   begin
      if not Left.Can_Fall_Through then
         return Right;
      elsif not Right.Can_Fall_Through then
         return Left;
      else
         return
           (Can_Fall_Through => True,
            Initialized => Left.Initialized and then Right.Initialized);
      end if;
   end Merge;

   --  The exits that leave the loop whose body is being interpreted,
   --  gathered over its first pass (FP-183). Initialization only ever
   --  goes from unset to set, so a later pass reaches each exit with at
   --  least what the first one had: what holds at every exit of the first
   --  pass holds wherever the loop is left by an exit.
   type Exit_State is record
      Active      : Boolean := False;
      --  An exit here leaves Loop_Node.
      Loop_Node   : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node;
      Has_Exit    : Boolean := False;
      --  Param is set at every exit met so far.
      Initialized : Boolean := True;
      --  A goto, or an exit that names another loop: where the loop is
      --  left from is not known.
      Unsupported : Boolean := False;
   end record;

   --  True when the for loop Spec goes round at least once: "for I in"
   --  a range, a subtype mark or "S range L .. H" whose bounds are static
   --  and not empty, or a whole enumeration type, which has a literal at
   --  least ("for D in Delays_Enum", "for P in DPLLs", "for Try in
   --  Positive range 1 .. 32"; libgfxinit, FP-183).
   function Runs_At_Least_Once
     (Spec : Libadalang.Analysis.For_Loop_Spec) return Boolean
   is
      Iter : constant Libadalang.Analysis.Ada_Node := Spec.F_Iter_Expr;

      --  The static position of the enumeration literal Bound names.
      function Position
        (Bound : Libadalang.Analysis.Ada_Node'Class;
         Known : out Boolean) return Long_Long_Integer
      is
         Decl : Libadalang.Analysis.Basic_Decl;
      begin
         Known := False;
         if Bound.Kind not in Libadalang.Common.Ada_Identifier
                | Libadalang.Common.Ada_Dotted_Name
         then
            return 0;
         end if;
         Decl := Bound.As_Name.P_Referenced_Decl;
         if Libadalang.Analysis.Is_Null (Decl)
           or else Decl.Kind /= Libadalang.Common.Ada_Enum_Literal_Decl
         then
            return 0;
         end if;
         --  Representation values go up with the positions (RM 13.4).
         Known := True;
         return Long_Long_Integer'Value
           (GNATCOLL.GMP.Integers.Image
              (Decl.As_Enum_Literal_Decl.P_Enum_Rep));
      exception
         when others =>
            Known := False;
            return 0;
      end Position;

      --  True when Bounds, a "L .. H" of enumeration literals, is not
      --  empty.
      function Enumeration_Range_Not_Empty
        (Bounds : Libadalang.Analysis.Ada_Node'Class) return Boolean
      is
         Low_Known, High_Known : Boolean;
         Low, High             : Long_Long_Integer;
      begin
         if Bounds.Kind /= Libadalang.Common.Ada_Bin_Op
           or else Bounds.As_Bin_Op.F_Op /=
             Libadalang.Common.Ada_Op_Double_Dot
         then
            return False;
         end if;
         Low := Position (Bounds.As_Bin_Op.F_Left, Low_Known);
         High := Position (Bounds.As_Bin_Op.F_Right, High_Known);
         return Low_Known and then High_Known and then Low <= High;
      end Enumeration_Range_Not_Empty;

      --  True when Name denotes an enumeration subtype that is not empty.
      function Enumeration_Subtype_Not_Empty
        (Name  : Libadalang.Analysis.Ada_Node'Class;
         Depth : Natural := 0) return Boolean
      is
         Decl : Libadalang.Analysis.Basic_Decl;
      begin
         if Depth > 8
           or else Name.Kind not in Libadalang.Common.Ada_Identifier
                     | Libadalang.Common.Ada_Dotted_Name
         then
            return False;
         end if;
         Decl := Name.As_Name.P_Referenced_Decl;
         if Libadalang.Analysis.Is_Null (Decl) then
            return False;
         elsif Decl.Kind = Libadalang.Common.Ada_Concrete_Type_Decl then
            return Decl.As_Concrete_Type_Decl.F_Type_Def.Kind =
              Libadalang.Common.Ada_Enum_Type_Def;
         elsif Decl.Kind = Libadalang.Common.Ada_Subtype_Decl then
            declare
               Indication : constant Libadalang.Analysis.Subtype_Indication
                 := Decl.As_Subtype_Decl.F_Subtype;
            begin
               if Libadalang.Analysis.Is_Null (Indication.F_Constraint) then
                  return Enumeration_Subtype_Not_Empty
                    (Indication.F_Name, Depth + 1);
               elsif Indication.F_Constraint.Kind =
                 Libadalang.Common.Ada_Range_Constraint
               then
                  return Enumeration_Range_Not_Empty
                    (Indication.F_Constraint.As_Range_Constraint.F_Range
                       .F_Range);
               end if;
            end;
         end if;
         return False;
      exception
         when others =>
            return False;
      end Enumeration_Subtype_Not_Empty;
   begin
      if Spec.F_Loop_Type.Kind /= Libadalang.Common.Ada_Iter_Type_In then
         return False;
      end if;

      declare
         Bounds : constant Abstract_Range :=
           Discrete_Definition_Range (Iter, Empty_Flow_State);
      begin
         if Bounds.Has_Low and then Bounds.Has_High then
            return Bounds.Low <= Bounds.High;
         end if;
      end;

      if Iter.Kind = Libadalang.Common.Ada_Subtype_Indication then
         declare
            Indication : constant Libadalang.Analysis.Subtype_Indication :=
              Iter.As_Subtype_Indication;
         begin
            if not Libadalang.Analysis.Is_Null (Indication.F_Constraint)
              and then Indication.F_Constraint.Kind =
                Libadalang.Common.Ada_Range_Constraint
            then
               return Enumeration_Range_Not_Empty
                 (Indication.F_Constraint.As_Range_Constraint.F_Range
                    .F_Range);
            end if;
            return Enumeration_Subtype_Not_Empty (Indication.F_Name);
         end;
      end if;
      return Enumeration_Range_Not_Empty (Iter)
        or else Enumeration_Subtype_Not_Empty (Iter);
   exception
      when others =>
         return False;
   end Runs_At_Least_Once;

   --  True when the exit statement Stmt leaves Loop_Node: it names no loop,
   --  or names that one.
   function Exits_Loop
     (Stmt      : Libadalang.Analysis.Exit_Stmt;
      Loop_Node : Libadalang.Analysis.Ada_Node) return Boolean is
   begin
      if Libadalang.Analysis.Is_Null (Stmt.F_Loop_Name) then
         return True;
      elsif Libadalang.Analysis.Is_Null (Loop_Node)
        or else Libadalang.Analysis.Is_Null (Loop_Node.Parent)
        or else Loop_Node.Parent.Kind /= Libadalang.Common.Ada_Named_Stmt
      then
         return False;
      end if;
      return Normalize_Rule_Name (Node_Text (Stmt.F_Loop_Name)) =
        Normalize_Rule_Name
          (Node_Text (Loop_Node.Parent.As_Named_Stmt.F_Decl.F_Name));
   exception
      when others =>
         return False;
   end Exits_Loop;

   --  True when Stmt, "for I in" all the indices of Param, an array, with
   --  nothing in its body that leaves it, assigns Param (I) on every pass:
   --  all of Param is set after it.
   function Fills_Array
     (Stmt  : Libadalang.Analysis.For_Loop_Stmt;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
      Spec       : constant Libadalang.Analysis.For_Loop_Spec :=
        Stmt.F_Spec.As_For_Loop_Spec;
      Index_Type : constant Libadalang.Analysis.Base_Type_Decl :=
        Array_Index_Type (Param);
   begin
      return Spec.F_Loop_Type.Kind = Libadalang.Common.Ada_Iter_Type_In
        and then not Libadalang.Analysis.Is_Null (Index_Type)
        and then not Contains_Loop_Escape (Stmt.F_Stmts)
        and then Loop_Covers_Index_Range (Spec, Index_Type, Param, Name)
        and then List_Always_Writes_Loop_Index
                   (Stmt.F_Stmts, Libadalang.Analysis.Basic_Decl (Param),
                    Name, Libadalang.Analysis.Basic_Decl (Spec.F_Var_Decl));
   end Fills_Array;

   --  True when something in Node writes a part of Param, not all of it: a
   --  component, an element or a slice, as the target of an assignment or
   --  as an actual. Such a write counts as setting Param here (see
   --  Same_Parameter), which a pass of a loop does not make true of the
   --  whole of an array (FP-183).
   function Writes_Part_Of
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean
   is
      --  A view conversion of Param writes all of it (FP-195).
      function Partial (Target : Libadalang.Analysis.Ada_Node'Class)
        return Boolean
      is (Without_Conversions (Target).Kind /= Libadalang.Common.Ada_Identifier
          and then Same_Parameter (Target, Param, Name));
   begin
      --  A loop can set all of Param, element by element: "loop for I in
      --  Levels'Range loop Levels (I) := 0; ... end loop; ... exit when
      --  ...; end loop;" (aclida's Classify_Levels, FP-218).
      if Libadalang.Analysis.Is_Null (Node)
        or else (Node.Kind = Libadalang.Common.Ada_For_Loop_Stmt
                 and then Fills_Array (Node.As_For_Loop_Stmt, Param, Name))
      then
         return False;
      elsif (Node.Kind = Libadalang.Common.Ada_Assign_Stmt
             and then Partial (Node.As_Assign_Stmt.F_Dest))
        or else (Node.Kind = Libadalang.Common.Ada_Param_Assoc
                 and then Partial (Node.As_Param_Assoc.F_R_Expr))
      then
         return True;
      end if;
      for Index in 1 .. Node.Children_Count loop
         if Writes_Part_Of (Node.Child (Index), Param, Name) then
            return True;
         end if;
      end loop;
      return False;
   exception
      when others =>
         return True;
   end Writes_Part_Of;

   --  True when the statements of List set Param before the first one that
   --  can raise an exception (Flow_Eval.Statement_Cannot_Raise): "Count :=
   --  0;" first, then a loop that can raise (Ironclad's IPC.Futex.Wake and
   --  Sound.Get_Audio_Device_Limits, FP-192). A handler of List's
   --  statements starts from there.
   function Set_Before_Any_Raise
     (List  : Libadalang.Analysis.Ada_Node'Class;
      Param : Libadalang.Analysis.Param_Spec;
      Name  : String) return Boolean is
   begin
      for Stmt of List.Children loop
         if not Statement_Cannot_Raise (Stmt) then
            return False;
         elsif Statement_Writes_Parameter (Stmt, Param, Name) then
            return True;
         end if;
      end loop;
      return False;
   end Set_Before_Any_Raise;

   function Interpret_Initialization
     (Node        : Libadalang.Analysis.Ada_Node'Class;
      Param       : Libadalang.Analysis.Param_Spec;
      Name        : String;
      Initial     : Boolean;
      Bad_Return  : in out Boolean;
      Exits       : in out Exit_State) return Init_Result;

   function Interpret_List
     (List        : Libadalang.Analysis.Ada_Node'Class;
      Param       : Libadalang.Analysis.Param_Spec;
      Name        : String;
      Initial     : Boolean;
      Bad_Return  --  adalang-analyzer: ignore Wrong_Parameter_Mode
        : in out Boolean;
      Exits       --  adalang-analyzer: ignore Wrong_Parameter_Mode
        : in out Exit_State)
      return Init_Result
   is
      Result : Init_Result :=
        (Can_Fall_Through => True, Initialized => Initial);
   begin
      for I in 1 .. List.Children_Count loop
         exit when not Result.Can_Fall_Through;
         Result := Interpret_Initialization
           (List.Child (I), Param, Name, Result.Initialized, Bad_Return,
            Exits);
      end loop;
      return Result;
   end Interpret_List;

   --  A statement list outside any loop.
   function Interpret_List
     (List        : Libadalang.Analysis.Ada_Node'Class;
      Param       : Libadalang.Analysis.Param_Spec;
      Name        : String;
      Initial     : Boolean;
      Bad_Return  --  adalang-analyzer: ignore Wrong_Parameter_Mode
        : in out Boolean)
      return Init_Result
   is
      Exits : Exit_State;
   begin
      return Interpret_List (List, Param, Name, Initial, Bad_Return, Exits);
   end Interpret_List;

   --  The expression the statement Node evaluates before anything else,
   --  every time it is run. Null for a statement with none.
   function First_Evaluated
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Ada_Node
   is
     (case Node.Kind is
         when Libadalang.Common.Ada_Assign_Stmt =>
            Libadalang.Analysis.Ada_Node (Node.As_Assign_Stmt.F_Expr),
         when Libadalang.Common.Ada_Call_Stmt =>
            Libadalang.Analysis.Ada_Node (Node.As_Call_Stmt.F_Call),
         when Libadalang.Common.Ada_Return_Stmt =>
            Libadalang.Analysis.Ada_Node (Node.As_Return_Stmt.F_Return_Expr),
         when Libadalang.Common.Ada_If_Stmt =>
            Libadalang.Analysis.Ada_Node (Node.As_If_Stmt.F_Cond_Expr),
         when Libadalang.Common.Ada_Case_Stmt =>
            Libadalang.Analysis.Ada_Node (Node.As_Case_Stmt.F_Expr),
         when Libadalang.Common.Ada_Exit_Stmt =>
            Libadalang.Analysis.Ada_Node (Node.As_Exit_Stmt.F_Cond_Expr),
         when others => Libadalang.Analysis.No_Ada_Node);

   function Interpret_Initialization
     (Node        : Libadalang.Analysis.Ada_Node'Class;
      Param       : Libadalang.Analysis.Param_Spec;
      Name        : String;
      Initial     : Boolean;
      Bad_Return  : in out Boolean;
      Exits       : in out Exit_State) return Init_Result
   is
      --  The body of the loop Node, interpreted with the exits that leave
      --  it gathered into Inner; an exit or a goto that leaves for
      --  further out makes the enclosing loop's exits unknown too.
      function Loop_Body
        (Inner : in out Exit_State) return Init_Result
      is
         Result : Init_Result;
      begin
         Inner := (Active => True, Loop_Node => Node.As_Ada_Node,
                   others => <>);
         Result := Interpret_List
           (Node.As_Base_Loop_Stmt.F_Stmts, Param, Name, Initial,
            Bad_Return, Inner);
         if Inner.Unsupported and then Exits.Active then
            Exits.Unsupported := True;
         end if;
         return Result;
      end Loop_Body;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return (True, Initial);
      elsif Statement_Writes_Parameter (Node, Param, Name) then
         return (True, True);
      elsif not Initial
        and then Evaluation_Writes_Parameter
                   (First_Evaluated (Node), Param, Name)
      then
         --  "return Evaluate (R, Is_Present, Blocking);", "if not Parse
         --  (Text, Value) then ...", calls of a function with an out
         --  parameter (aclida's Evaluate_With_Blocking, FP-218).
         return Interpret_Initialization
           (Node, Param, Name, True, Bad_Return, Exits);
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Return_Stmt
            | Libadalang.Common.Ada_Extended_Return_Stmt =>
            Bad_Return := Bad_Return or else not Initial;
            return (False, Initial);

         when Libadalang.Common.Ada_Raise_Stmt =>
            return (False, Initial);

         when Libadalang.Common.Ada_Goto_Stmt =>
            if Exits.Active then
               Exits.Unsupported := True;
            end if;
            return (False, Initial);

         when Libadalang.Common.Ada_Exit_Stmt =>
            if not Exits.Active then
               return (True, Initial);
            elsif not Exits_Loop (Node.As_Exit_Stmt, Exits.Loop_Node) then
               Exits.Unsupported := True;
            end if;
            Exits.Has_Exit := True;
            Exits.Initialized := Exits.Initialized and then Initial;
            return
              (Can_Fall_Through =>
                 not Libadalang.Analysis.Is_Null
                       (Node.As_Exit_Stmt.F_Cond_Expr),
               Initialized => Initial);

         when Libadalang.Common.Ada_If_Stmt =>
            declare
               Stmt   : constant Libadalang.Analysis.If_Stmt :=
                 Node.As_If_Stmt;
               Result : Init_Result := Interpret_List
                 (Stmt.F_Then_Stmts, Param, Name, Initial, Bad_Return,
                  Exits);
            begin
               for Alt of Stmt.F_Alternatives loop
                  Result := Merge
                    (Result,
                     Interpret_List
                       (Alt.F_Stmts, Param, Name, Initial, Bad_Return,
                        Exits));
               end loop;
               if Libadalang.Analysis.Is_Null (Stmt.F_Else_Part) then
                  Result := Merge (Result, (True, Initial));
               else
                  Result := Merge
                    (Result,
                     Interpret_List
                       (Stmt.F_Else_Part.F_Stmts, Param, Name, Initial,
                        Bad_Return, Exits));
               end if;
               return Result;
            end;

         when Libadalang.Common.Ada_Case_Stmt =>
            declare
               First  : Boolean := True;
               Result : Init_Result := (False, Initial);
            begin
               for Alt of Node.As_Case_Stmt.F_Alternatives loop
                  declare
                     Branch : constant Init_Result := Interpret_List
                       (Alt.F_Stmts, Param, Name, Initial, Bad_Return,
                        Exits);
                  begin
                     if First then
                        Result := Branch;
                        First := False;
                     else
                        Result := Merge (Result, Branch);
                     end if;
                  end;
               end loop;
               return Result;
            end;

         when Libadalang.Common.Ada_Decl_Block
            | Libadalang.Common.Ada_Begin_Block =>
            --  A block, with or without declarations: its statements, and
            --  each of its handlers, which runs for an exception the
            --  statements raise and starts from what is set before
            --  anything in them can raise. The block completes by either.
            --  "begin Skip_Line (F); Close (F); Success := True; exception
            --  when others => Close (F); Success := False; end;" sets
            --  Success (adacovex's Parse_And_Cache_HLR, acx-B); a handler
            --  that returns or falls through without setting Param leaves
            --  it unset. An exception of the declarations is not handled
            --  here.
            declare
               Handled       : constant Libadalang.Analysis.Handled_Stmts :=
                 (if Node.Kind = Libadalang.Common.Ada_Decl_Block
                  then Node.As_Decl_Block.F_Stmts
                  else Node.As_Begin_Block.F_Stmts);
               Start         : constant Boolean :=
                 Initial
                 or else
                   (Node.Kind = Libadalang.Common.Ada_Decl_Block
                    and then Declarations_Write_Parameter
                               (Node.As_Decl_Block.F_Decls.F_Decls, Param,
                                Name));
               Result        : Init_Result := Interpret_List
                 (Handled.F_Stmts, Param, Name, Start, Bad_Return, Exits);
               Handler_Start : constant Boolean :=
                 Start
                 or else Set_Before_Any_Raise (Handled.F_Stmts, Param, Name);
            begin
               for Handler of Handled.F_Exceptions loop
                  if Handler.Kind = Libadalang.Common.Ada_Exception_Handler
                  then
                     Result := Merge
                       (Result,
                        Interpret_List
                          (Handler.As_Exception_Handler.F_Stmts, Param, Name,
                           Handler_Start, Bad_Return, Exits));
                  end if;
               end loop;
               return Result;
            end;

         when Libadalang.Common.Ada_For_Loop_Stmt =>
            --  Two distinct, narrow proofs that a for-loop unconditionally
            --  initializes Param, neither of which generalizes to the
            --  other:
            --
            --  Scalar: "for I in Low .. High loop" with a statically
            --  non-empty range is guaranteed to run its body at least
            --  once. If that body has no exit/return/raise/goto anywhere
            --  (so nothing can leave before finishing a pass) and
            --  unconditionally writes Param by the end of one pass, the
            --  write is not contingent on how many iterations actually
            --  run. This alone says nothing about whether a loop covers
            --  every index of an array: Same_Parameter's coarse,
            --  whole-object treatment of composites would let a write to
            --  just one element of a partial-range loop through here too,
            --  which is why this path is only trusted when Param is not
            --  itself an array (see the coverage proof below for that
            --  case).
            --
            --  Array coverage: "for I in Index_Type loop" or "for I in
            --  Param'Range loop" whose iteration domain is provably
            --  Param's own full index range, combined with an
            --  unconditional "Param (I) := ...;" indexed by exactly that
            --  control variable, proves every index gets written -- with
            --  no need to reason about the range's bounds at all.
            --
            --  The scalar proof also holds with exits (FP-183): when the
            --  loop goes round at least once, Param is set after it if it
            --  is set at every exit of the first pass and, where a pass
            --  can end, at the end of the first pass ("for Try in 1 .. 32
            --  loop Aux_Request (..., Success); exit when Success; ...",
            --  libgfxinit).
            declare
               Spec        : constant Libadalang.Analysis.For_Loop_Spec :=
                 Node.As_For_Loop_Stmt.F_Spec.As_For_Loop_Spec;
               Inner       : Exit_State;
               Body_Result : constant Init_Result := Loop_Body (Inner);
               Index_Type  : constant Libadalang.Analysis.Base_Type_Decl :=
                 Array_Index_Type (Param);
            begin
               --  "for C of Param loop ... C := ...; ... end loop;" with
               --  Param an array: every pass assigns its element, so all of
               --  Param is set after it, even when it is empty ("for C of
               --  Buffer loop C := ' '; end loop;", Ironclad; FP-193).
               if Spec.F_Loop_Type.Kind = Libadalang.Common.Ada_Iter_Type_Of
                 and then not Libadalang.Analysis.Is_Null (Index_Type)
                 and then Spec.F_Iter_Expr.Kind =
                   Libadalang.Common.Ada_Identifier
                 and then Same_Parameter (Spec.F_Iter_Expr, Param, Name)
                 and then not Contains_Loop_Escape
                   (Node.As_Base_Loop_Stmt.F_Stmts)
                 and then List_Always_Writes_Loop_Index
                   (Node.As_Base_Loop_Stmt.F_Stmts,
                    Libadalang.Analysis.Basic_Decl (Param), Name,
                    Libadalang.Analysis.Basic_Decl (Spec.F_Var_Decl),
                    Element_Write => True)
               then
                  return (True, True);
               end if;

               if Spec.F_Loop_Type.Kind /= Libadalang.Common.Ada_Iter_Type_In
                 or else Inner.Unsupported
               then
                  return (True, Initial);
               end if;

               if not Libadalang.Analysis.Is_Null (Index_Type) then
                  if Fills_Array (Node.As_For_Loop_Stmt, Param, Name) then
                     return (True, True);
                  end if;
                  if Writes_Part_Of
                       (Node.As_Base_Loop_Stmt.F_Stmts, Param, Name)
                  then
                     return (True, Initial);
                  end if;
               end if;

               if Runs_At_Least_Once (Spec) then
                  return
                    (Can_Fall_Through =>
                       Inner.Has_Exit or else Body_Result.Can_Fall_Through,
                     Initialized      =>
                       Inner.Initialized
                       and then (Body_Result.Initialized
                                 or else not Body_Result.Can_Fall_Through));
               end if;
               return (True, Initial);
            end;

         when Libadalang.Common.Ada_Loop_Stmt =>
            --  A plain loop goes round at least once and is left only by
            --  an exit (or a return, a raise): Param is set after it if it
            --  is set at every exit of the first pass (FP-183; FDI training
            --  in libgfxinit). With no exit, nothing follows it.
            declare
               Inner       : Exit_State;
               Body_Result : constant Init_Result := Loop_Body (Inner);
               pragma Unreferenced (Body_Result);
            begin
               if Inner.Unsupported
                 or else
                   (not Libadalang.Analysis.Is_Null (Array_Index_Type (Param))
                    and then Writes_Part_Of
                               (Node.As_Base_Loop_Stmt.F_Stmts, Param, Name))
               then
                  return (True, Initial);
               elsif not Inner.Has_Exit then
                  return (False, Initial);
               end if;
               return (True, Inner.Initialized);
            end;

         when Libadalang.Common.Ada_While_Loop_Stmt =>
            --  Inspect returns inside the body, but do not assume that the
            --  loop initializes an output: its condition may be false at
            --  once.
            declare
               Inner   : Exit_State;
               Ignored : constant Init_Result := Loop_Body (Inner);
               pragma Unreferenced (Ignored);
            begin
               return (True, Initial);
            end;

         when others =>
            return (True, Initial);
      end case;
   end Interpret_Initialization;

   procedure Collect_Depends_Outputs
     (Expr    : Libadalang.Analysis.Expr;
      Outputs : in out Access_Vectors.Vector)
   is
      --  A combined-output designator such as "(A, B) => C" is not a
      --  discrete choice list in Ada's own aggregate grammar (that needs
      --  "|", not ","), so Libadalang parses the parenthesized "A, B" as a
      --  nested positional aggregate: one designator of kind Ada_Aggregate
      --  wrapping two Aggregate_Assoc children "A" and "B", rather than as
      --  two separate identifier designators. Include_Output expands that
      --  nested aggregate below so each of its identifiers is still
      --  collected as its own output.
      procedure Include_Output
        (Name_Node : Libadalang.Analysis.Ada_Node'Class;
         Site_Node : Libadalang.Analysis.Ada_Node'Class)
      is
      begin
         if Name_Node.Kind /= Libadalang.Common.Ada_Identifier then
            return;
         end if;
         declare
            Key : constant Libadalang.Analysis.Ada_Node :=
              Libadalang.Analysis.Ada_Node
                (Name_Node.As_Name.P_Referenced_Defining_Name);
         begin
            if not Libadalang.Analysis.Is_Null (Key) then
               Include
                 (Outputs, Key, Node_Text (Name_Node), Site_Node,
                  Is_Read => False, Is_Written => True);
            end if;
         exception
            when Exc : others =>
               Log_Verbose_Once
                 ("skipping output designator resolution: " &
                  Ada.Exceptions.Exception_Message (Exc));
         end;
      end Include_Output;
   begin
      if Libadalang.Analysis.Is_Null (Expr)
        or else Expr.Kind not in Libadalang.Common.Ada_Base_Aggregate
      then
         return;
      end if;

      for Item of Expr.As_Base_Aggregate.F_Assocs loop
         if Item.Kind = Libadalang.Common.Ada_Aggregate_Assoc then
            for Designator of Item.As_Aggregate_Assoc.F_Designators loop
               if Designator.Kind = Libadalang.Common.Ada_Aggregate then
                  for Nested of Designator.As_Base_Aggregate.F_Assocs loop
                     if Nested.Kind =
                       Libadalang.Common.Ada_Aggregate_Assoc
                     then
                        Include_Output
                          (Nested.As_Aggregate_Assoc.F_R_Expr, Nested);
                     end if;
                  end loop;
               else
                  Include_Output (Designator, Designator);
               end if;
            end loop;
         end if;
      end loop;
   end Collect_Depends_Outputs;

   --  True when Subprogram is declared directly in a protected body's
   --  declarative part, i.e. it is itself a protected operation. Stops at
   --  the first enclosing body of any kind, so a subprogram nested inside
   --  another subprogram that happens to live in a protected body is not
   --  treated as a protected operation itself -- the same conservative,
   --  direct-syntax-only scoping used elsewhere in this analyzer (compare
   --  No_Recursion, which only recognizes an explicit call syntax).
   function Is_Protected_Operation_Body
     (Subprogram : Libadalang.Analysis.Subp_Body) return Boolean
   is
      Current : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Subprogram).Parent;
   begin
      while not Libadalang.Analysis.Is_Null (Current) loop
         case Current.Kind is
            when Libadalang.Common.Ada_Protected_Body =>
               return True;
            when Libadalang.Common.Ada_Subp_Body
               | Libadalang.Common.Ada_Package_Body
               | Libadalang.Common.Ada_Task_Body =>
               return False;
            when others =>
               Current := Current.Parent;
         end case;
      end loop;
      return False;
   end Is_Protected_Operation_Body;

   --  True when Node's name resolves to an entry declaration, i.e. Node
   --  denotes an entry call.
   function Is_Entry_Call (Node : Libadalang.Analysis.Name'Class)
     return Boolean
   is
   begin
      declare
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Node.P_Referenced_Decl (Imprecise_Fallback => True);
      begin
         return not Libadalang.Analysis.Is_Null (Decl)
           and then Decl.Kind = Libadalang.Common.Ada_Entry_Decl;
      end;
   exception
      when others =>
         return False;
   end Is_Entry_Call;

   --  Reports Potentially_Blocking_Operation for every delay statement or
   --  entry call directly under Node, not descending into a nested
   --  subprogram body (its own blocking constructs, if any, are only
   --  reachable through a call this analyzer does not trace -- the same
   --  intraprocedural limit documented for the rest of this package).
   procedure Scan_For_Blocking_Operations
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class)
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return;
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Subp_Body =>
            return;

         when Libadalang.Common.Ada_Delay_Stmt =>
            Report_Rule_Violation
              (Unit, Node, Potentially_Blocking_Operation,
               "delay statement used inside a protected operation");
            return;

         when Libadalang.Common.Ada_Call_Expr =>
            if Is_Entry_Call (Node.As_Call_Expr.F_Name) then
               Report_Rule_Violation
                 (Unit, Node, Potentially_Blocking_Operation,
                  "entry call used inside a protected operation");
            elsif Adalang_Analyzer.Subprogram_Summaries.Callee_May_Block
              (Node)
            then
               Report_Rule_Violation
                 (Unit, Node, Potentially_Blocking_Operation,
                  "call may reach a blocking operation from inside a " &
                    "protected operation");
            end if;

         when Libadalang.Common.Ada_Call_Stmt =>
            if Is_Entry_Call (Node.As_Call_Stmt.F_Call) then
               Report_Rule_Violation
                 (Unit, Node, Potentially_Blocking_Operation,
                  "entry call used inside a protected operation");
            elsif Adalang_Analyzer.Subprogram_Summaries.Callee_May_Block
              (Node)
            then
               Report_Rule_Violation
                 (Unit, Node, Potentially_Blocking_Operation,
                  "call may reach a blocking operation from inside a " &
                    "protected operation");
            end if;

         when others =>
            null;
      end case;

      for I in 1 .. Node.Children_Count loop
         Scan_For_Blocking_Operations (Unit, Node.Child (I));
      end loop;
   end Scan_For_Blocking_Operations;

   procedure Check_Potentially_Blocking
     (Unit       : Libadalang.Analysis.Analysis_Unit;
      Subprogram : Libadalang.Analysis.Subp_Body)
   is
   begin
      if Is_Protected_Operation_Body (Subprogram) then
         Scan_For_Blocking_Operations (Unit, Subprogram.F_Stmts);
      end if;
   exception
      when Exc : others =>
         Log_Verbose_Once
           ("skipping blocking-operation check: " &
            Ada.Exceptions.Exception_Message (Exc));
   end Check_Potentially_Blocking;

   --  True when Field is declared as a component directly in List (the
   --  fixed part, or one variant's own component list). Does not descend
   --  into a nested variant part inside List -- this check only models one
   --  level of variant nesting.
   function Component_Declared_In
     (List  : Libadalang.Analysis.Component_List;
      Field : String) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (List) then
         return False;
      end if;
      for Item of List.F_Components loop
         if Item.Kind = Libadalang.Common.Ada_Component_Decl then
            for Id of Item.As_Component_Decl.F_Ids loop
               if Normalize_Rule_Name (Node_Text (Id)) = Field then
                  return True;
               end if;
            end loop;
         end if;
      end loop;
      return False;
   exception
      when others =>
         return False;
   end Component_Declared_In;

   --  The variant in Part whose own component list declares Field, or
   --  No_Variant when Field belongs to the fixed part or cannot be found.
   function Owning_Variant
     (Part  : Libadalang.Analysis.Variant_Part;
      Field : String) return Libadalang.Analysis.Variant
   is
   begin
      for V of Part.F_Variant loop
         if Component_Declared_In (V.F_Components, Field) then
            return Libadalang.Analysis.Variant (V);
         end if;
      end loop;
      return Libadalang.Analysis.No_Variant;
   exception
      when others =>
         return Libadalang.Analysis.No_Variant;
   end Owning_Variant;

   --  Whether Choice provably matches a known discriminant value (Match),
   --  provably doesn't (No_Match), or can't be resolved by this pass
   --  (Unknown_Match, e.g. a named constant choice, or a discriminant value
   --  that is neither a resolved integer nor a plain identifier).
   type Discriminant_Match_Result is (Match, No_Match, Unknown_Match);

   --  Whether Node is an identifier that resolves to an enumeration literal.
   --  Only such identifiers can be compared by spelling: a constant, a
   --  variable, or a subtype name spells differently from the literal(s) it
   --  denotes, so a text mismatch would not prove a mismatch.
   function Is_Enum_Literal
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
   begin
      if Node.Kind /= Libadalang.Common.Ada_Identifier then
         return False;
      end if;
      declare
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Node.As_Name.P_Referenced_Decl;
      begin
         return not Libadalang.Analysis.Is_Null (Decl)
           and then Decl.Kind = Libadalang.Common.Ada_Enum_Literal_Decl;
      end;
   exception
      when others =>
         return False;
   end Is_Enum_Literal;

   function Choice_Match_Result
     (Choice     : Libadalang.Analysis.Ada_Node'Class;
      Value_Text : String;
      Value_Int  : Abstract_Int) return Discriminant_Match_Result
   is
   begin
      if Value_Int.Known then
         declare
            Interval : constant Static_Interval := Choice_Interval (Choice);
         begin
            if not Interval.Known then
               return Unknown_Match;
            elsif Value_Int.Value >= Interval.Low
              and then Value_Int.Value <= Interval.High
            then
               return Match;
            else
               return No_Match;
            end if;
         end;
      end if;

      --  The discriminant's own value didn't resolve to an integer, so only
      --  an identifier-shaped (enumeration literal) choice can be compared
      --  by text; a choice of any other shape (e.g. a numeric literal)
      --  can't be related to an unresolved value by spelling alone.
      if Value_Text = "" or else not Is_Enum_Literal (Choice) then
         return Unknown_Match;
      elsif Canonical_Text (Choice) = Value_Text then
         return Match;
      else
         return No_Match;
      end if;
   end Choice_Match_Result;

   --  The variant Part selects for a known discriminant value, or No_Variant
   --  when no alternative can be proven to match. A non-"others" match
   --  always wins; "others" is only used as a fallback when no sibling
   --  alternative matches, mirroring how a case statement resolves choices.
   --  A choice this pass can't resolve might itself be the true match, so
   --  hitting one before a proven Match abandons the search and returns
   --  No_Variant immediately instead of risking a wrong guess (e.g. falling
   --  through to "others" when the unresolved choice would really have
   --  matched).
   function Selected_Variant
     (Part       : Libadalang.Analysis.Variant_Part;
      Value_Text : String;
      Value_Int  : Abstract_Int) return Libadalang.Analysis.Variant
   is
      Fallback : Libadalang.Analysis.Variant := Libadalang.Analysis.No_Variant;
   begin
      for V of Part.F_Variant loop
         for Choice of V.F_Choices loop
            if Choice.Kind = Libadalang.Common.Ada_Others_Designator then
               Fallback := Libadalang.Analysis.Variant (V);
            else
               case Choice_Match_Result (Choice, Value_Text, Value_Int) is
                  when Match =>
                     return Libadalang.Analysis.Variant (V);
                  when No_Match =>  --  adalang-analyzer: ignore Null_Case_Alternative
                     null;  --  adalang-analyzer: ignore Null_Statement
                  when Unknown_Match =>
                     return Libadalang.Analysis.No_Variant;
               end case;
            end if;
         end loop;
      end loop;
      return Fallback;
   exception
      when others =>
         return Libadalang.Analysis.No_Variant;
   end Selected_Variant;

   --  How a component selection Prefix.Component relates to the variant
   --  the prefix object's own discriminant constraint selects:
   --  Not_Applicable when the shape is outside this pass (not a
   --  variant-part component of a directly constrained object), Unresolved
   --  when the selected variant can't be determined, Excluded when it
   --  provably isn't the component's variant, and Selected when it provably
   --  is. Precise_Only refuses Libadalang's imprecise name-resolution
   --  fallback, as a proved-safe result must not rest on a guessed object.
   type Discriminant_Access_Class is
     (Not_Applicable, Unresolved, Excluded, Selected);

   function Classify_Discriminant_Access  --  adalang-analyzer: ignore Cyclomatic_Complexity
     (Node         : Libadalang.Analysis.Dotted_Name'Class;
      Precise_Only : Boolean := False) return Discriminant_Access_Class
   is
      Suffix : constant Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Node.F_Suffix);
      Prefix : constant Libadalang.Analysis.Expr :=
        Libadalang.Analysis.Expr (Node.F_Prefix);
   begin
      if Libadalang.Analysis.Is_Null (Suffix)
        or else Suffix.Kind /= Libadalang.Common.Ada_Identifier
        or else Libadalang.Analysis.Is_Null (Prefix)
        or else Prefix.Kind /= Libadalang.Common.Ada_Identifier
      then
         return Not_Applicable;
      end if;

      declare
         Field_Name     : constant String :=
           Normalize_Rule_Name (Node_Text (Suffix));
         Prefix_Type    : constant Libadalang.Analysis.Base_Type_Decl :=
           Prefix.P_Expression_Type;
         Part           : Libadalang.Analysis.Variant_Part :=
           Libadalang.Analysis.No_Variant_Part;
         Actual_Variant : Libadalang.Analysis.Variant :=
           Libadalang.Analysis.No_Variant;
         Decl           : Libadalang.Analysis.Basic_Decl;
         Constraint     : Libadalang.Analysis.Constraint :=
           Libadalang.Analysis.No_Constraint;
         Value          : Libadalang.Analysis.Expr :=
           Libadalang.Analysis.No_Expr;
      begin
         if Libadalang.Analysis.Is_Null (Prefix_Type)
           or else Prefix_Type.Kind not in Libadalang.Common.Ada_Type_Decl
           or else Prefix_Type.As_Type_Decl.F_Type_Def.Kind /=
             Libadalang.Common.Ada_Record_Type_Def
           or else Prefix_Type.As_Type_Decl.F_Type_Def.As_Record_Type_Def
             .F_Record_Def.Kind /= Libadalang.Common.Ada_Record_Def
         then
            return Not_Applicable;
         end if;

         declare
            Components : constant Libadalang.Analysis.Component_List :=
              Prefix_Type.As_Type_Decl.F_Type_Def.As_Record_Type_Def
                .F_Record_Def.As_Record_Def.F_Components;
         begin
            if Libadalang.Analysis.Is_Null (Components) then
               return Not_Applicable;
            end if;
            Part := Components.F_Variant_Part;
         end;

         if Libadalang.Analysis.Is_Null (Part) then
            return Not_Applicable;
         end if;

         Actual_Variant := Owning_Variant (Part, Field_Name);
         if Libadalang.Analysis.Is_Null (Actual_Variant) then
            --  The fixed part or an unresolved shape: nothing provably
            --  wrong.
            return Not_Applicable;
         end if;

         Decl :=
           Prefix.As_Name.P_Referenced_Decl
             (Imprecise_Fallback => not Precise_Only);
         if Libadalang.Analysis.Is_Null (Decl)
           or else Decl.Kind /= Libadalang.Common.Ada_Object_Decl
           or else Libadalang.Analysis.Is_Null
             (Decl.As_Object_Decl.F_Type_Expr)
           or else Decl.As_Object_Decl.F_Type_Expr.Kind /=
             Libadalang.Common.Ada_Subtype_Indication
         then
            return Not_Applicable;
         end if;

         Constraint :=
           Decl.As_Object_Decl.F_Type_Expr.As_Subtype_Indication
             .F_Constraint;
         if Libadalang.Analysis.Is_Null (Constraint)
           or else Constraint.Kind /=
             Libadalang.Common.Ada_Composite_Constraint
           or else not Constraint.As_Composite_Constraint
             .P_Is_Discriminant_Constraint
         then
            return Not_Applicable;
         end if;

         declare
            Discr_Text : constant String :=
              Normalize_Rule_Name (Node_Text (Part.F_Discr_Name));
         begin
            for Pair of
              Constraint.As_Composite_Constraint.P_Discriminant_Params
            loop
               if Normalize_Rule_Name
                    (Node_Text (Libadalang.Analysis.Param (Pair))) =
                  Discr_Text
               then
                  Value := Libadalang.Analysis.Expr
                    (Libadalang.Analysis.Actual (Pair));
                  exit;  --  adalang-analyzer: ignore No_Exit
               end if;
            end loop;
         end;

         if Libadalang.Analysis.Is_Null (Value) then
            return Not_Applicable;
         end if;

         declare
            Value_Int  : constant Abstract_Int := Integer_Value (Value);
            Value_Text : constant String :=
              (if Is_Enum_Literal (Value)
               then Canonical_Text (Value)
               else "");
            Chosen     : constant Libadalang.Analysis.Variant :=
              Selected_Variant (Part, Value_Text, Value_Int);
         begin
            if Libadalang.Analysis.Is_Null (Chosen) then
               return Unresolved;
            elsif Libadalang.Analysis.Ada_Node (Chosen) /=
              Libadalang.Analysis.Ada_Node (Actual_Variant)
            then
               return Excluded;
            else
               return Selected;
            end if;
         end;
      end;
   end Classify_Discriminant_Access;

   function Discriminant_Access_Proved
     (Node : Libadalang.Analysis.Dotted_Name'Class) return Boolean is
   begin
      return Classify_Discriminant_Access (Node, Precise_Only => True) =
        Selected;
   exception
      when others =>
         return False;
   end Discriminant_Access_Proved;

   function Discriminant_Access_Decided
     (Node : Libadalang.Analysis.Dotted_Name'Class) return Boolean is
   begin
      return Discriminant_Access_Proved (Node)
        or else Classify_Discriminant_Access (Node) = Excluded;
   exception
      when others =>
         return False;
   end Discriminant_Access_Decided;

   procedure Check_Discriminant_Access
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Dotted_Name'Class) is
   begin
      case Classify_Discriminant_Access (Node) is
         when Not_Applicable =>  --  adalang-analyzer: ignore Null_Case_Alternative
            null;  --  adalang-analyzer: ignore Null_Statement
         when Unresolved =>
            Adalang_Analyzer.Proof_Obligations.Register_At
              (Unit               => Unit,
               Node               => Node,
               Kind               =>
                 Adalang_Analyzer.Proof_Obligations.Discriminant_Check,
               Status             =>
                 Adalang_Analyzer.Proof_Obligations.Unproved,
               Method             =>
                 Adalang_Analyzer.Proof_Obligations.Static_Evaluation,
               Explanation        =>
                 "discriminant failure is not established, but the " &
                 "component access is not proved safe",
               Imprecision_Source =>
                 "the selected variant could not be resolved",
               Configuration_Id   => Assurance_Profile_Name);
         when Excluded =>
            Adalang_Analyzer.Proof_Obligations.Register_At
              (Unit             => Unit,
               Node             => Node,
               Kind             =>
                 Adalang_Analyzer.Proof_Obligations.Discriminant_Check,
               Status           =>
                 Adalang_Analyzer.Proof_Obligations.Definite_Error,
               Method           =>
                 Adalang_Analyzer.Proof_Obligations.Static_Evaluation,
               Abstract_State   =>
                 "selected variant excludes the referenced component",
               Explanation      =>
                 "component belongs to a variant excluded by the " &
                 "object's discriminant constraint",
               Configuration_Id => Assurance_Profile_Name);
            Report_Rule_Violation
              (Unit, Node, Known_Discriminant_Check_Failure,
               "component '" & Node_Text (Node.F_Suffix) &
                 "' belongs to a variant excluded by the object's " &
                 "discriminant constraint");
         when Selected =>
            --  --verify may upgrade this to Proved_Safe through
            --  Flow_Interp's discriminant proof path.
            Adalang_Analyzer.Proof_Obligations.Register_At
              (Unit               => Unit,
               Node               => Node,
               Kind               =>
                 Adalang_Analyzer.Proof_Obligations.Discriminant_Check,
               Status             =>
                 Adalang_Analyzer.Proof_Obligations.Unproved,
               Method             =>
                 Adalang_Analyzer.Proof_Obligations.Static_Evaluation,
               Explanation        =>
                 "discriminant failure is not established, but the " &
                 "component access is not yet a proved-safe result",
               Imprecision_Source =>
                 "proved-safe discriminant outcomes require --verify",
               Configuration_Id   => Assurance_Profile_Name);
      end case;
   exception
      when Exc : others =>
         Log_Verbose_Once
           ("skipping discriminant check: " &
            Ada.Exceptions.Exception_Message (Exc));
   end Check_Discriminant_Access;

   --  True when SPARK_Mode is given, and not Off, on Decl or on the nearest
   --  enclosing unit that gives it: code that is in SPARK by its own say,
   --  not merely not out of it (Effective_SPARK_Enabled).
   function In_Declared_SPARK
     (Decl : Libadalang.Analysis.Basic_Decl'Class) return Boolean
   is
      Mode     : SPARK_Mode_State := Own_SPARK_Mode (Decl);
      Ancestor : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Decl).Parent;
   begin
      while not Mode.Has_Mode
        and then not Libadalang.Analysis.Is_Null (Ancestor)
      loop
         if Ancestor.Kind in Libadalang.Common.Ada_Package_Body
                           | Libadalang.Common.Ada_Package_Decl
                           | Libadalang.Common.Ada_Generic_Package_Decl
                           | Libadalang.Common.Ada_Subp_Body
                           | Libadalang.Common.Ada_Task_Body
                           | Libadalang.Common.Ada_Protected_Body
         then
            Mode := Own_SPARK_Mode (Ancestor.As_Basic_Decl);
         end if;
         Ancestor := Ancestor.Parent;
      end loop;
      return Mode.Has_Mode and then not Mode.Is_Off;
   exception
      when others =>
         return True;
   end In_Declared_SPARK;

   --  FP-149: True when a formal of mode out of type Typ has a value
   --  however the subprogram returns, as Ada gives it one (RM 6.4.1(12-15),
   --  6.2): a type passed by reference -- tagged, limited, or with such a
   --  part -- whose formal is the actual; an access type, a scalar type with
   --  a Default_Value, a composite type with discriminants or with a part
   --  that has an implicit initial value, whose formal is given the value
   --  of the actual. Alire's "Value : out TOML_Value" (controlled), set only
   --  when the function returns True, is not an output left without a
   --  value. False where the type is not resolved.
   function Formal_Keeps_A_Value
     (Typ   : Libadalang.Analysis.Base_Type_Decl;
      Depth : Natural := 0) return Boolean
   is
      Full : Libadalang.Analysis.Base_Type_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Typ) or else Depth > 8 then
         return False;
      end if;
      Full := Typ.P_Base_Subtype.P_Full_View;
      if Libadalang.Analysis.Is_Null (Full) then
         return False;
      elsif Full.P_Is_Tagged_Type
        or else Full.P_Is_Access_Type
        or else Full.P_Is_Limited_Type
      then
         return True;
      elsif Full.P_Is_Scalar_Type then
         return Full.P_Has_Aspect
                  (Langkit_Support.Text.To_Unbounded_Text
                     (Langkit_Support.Text.To_Text ("Default_Value")))
           or else Typ.P_Has_Aspect
                     (Langkit_Support.Text.To_Unbounded_Text
                        (Langkit_Support.Text.To_Text ("Default_Value")));
      elsif Full.P_Is_Array_Type then
         return Formal_Keeps_A_Value (Full.P_Comp_Type, Depth + 1);
      elsif Full.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl then
         return False;
      end if;

      declare
         Decl : constant Libadalang.Analysis.Concrete_Type_Decl :=
           Full.As_Concrete_Type_Decl;
         Definition : constant Libadalang.Analysis.Type_Def :=
           Decl.F_Type_Def;

         --  A component of Node with a default, or of a type that keeps a
         --  value.
         function Has_Valued_Component
           (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
         begin
            if Libadalang.Analysis.Is_Null (Node) then
               return False;
            elsif Node.Kind = Libadalang.Common.Ada_Component_Decl then
               return not Libadalang.Analysis.Is_Null
                            (Node.As_Component_Decl.F_Default_Expr)
                 or else Formal_Keeps_A_Value
                           (Node.As_Component_Decl.F_Component_Def
                              .F_Type_Expr.P_Designated_Type_Decl,
                            Depth + 1);
            end if;
            for Index in 1 .. Node.Children_Count loop
               if Has_Valued_Component (Node.Child (Index)) then
                  return True;
               end if;
            end loop;
            return False;
         end Has_Valued_Component;
      begin
         if not Libadalang.Analysis.Is_Null (Decl.F_Discriminants) then
            return True;
         elsif Definition.Kind = Libadalang.Common.Ada_Derived_Type_Def then
            return Formal_Keeps_A_Value
                     (Definition.As_Derived_Type_Def.F_Subtype_Indication
                        .P_Designated_Type_Decl,
                      Depth + 1)
              or else Has_Valued_Component
                        (Definition.As_Derived_Type_Def.F_Record_Extension);
         elsif Definition.Kind = Libadalang.Common.Ada_Record_Type_Def then
            return Has_Valued_Component (Definition);
         end if;
      end;
      return False;
   exception
      when others =>
         return False;
   end Formal_Keeps_A_Value;

   --  Set_On_Every_Return, with Current_Overlays already set for Param.
   function Set_On_Every_Return_Here
     (Subprogram : Libadalang.Analysis.Subp_Body;
      Param      : Libadalang.Analysis.Param_Spec;
      Id         : Libadalang.Analysis.Defining_Name'Class) return Boolean
   is
      Name       : constant String := Normalize_Rule_Name (Node_Text (Id));
      Bad_Return : Boolean := False;
      By_Declarations : constant Boolean :=
        Declarations_Write_Parameter
          (Subprogram.F_Decls.F_Decls, Param, Name);
      Result     : constant Init_Result := Interpret_List
        (Subprogram.F_Stmts.F_Stmts, Param, Name, By_Declarations,
         Bad_Return);

      --  What a handler starts from: the handler runs only for an exception
      --  raised by the statements, after the declarations are done, so
      --  Param is set there if the declarations set it or the statements
      --  do before anything can raise (FP-192).
      Handler_Start : constant Boolean :=
        Subprogram.F_Stmts.F_Exceptions.Children_Count > 0
        and then (By_Declarations
                  or else Set_Before_Any_Raise
                            (Subprogram.F_Stmts.F_Stmts, Param, Name));
   begin
      for Handler of Subprogram.F_Stmts.F_Exceptions loop
         declare
            Handler_Result : constant Init_Result :=
              Interpret_List
                (Handler.As_Exception_Handler.F_Stmts, Param, Name,
                 Handler_Start, Bad_Return);
         begin
            if Handler_Result.Can_Fall_Through
              and then not Handler_Result.Initialized
            then
               Bad_Return := True;
            end if;
         end;
      end loop;
      return not Bad_Return
        and then (Result.Initialized or else not Result.Can_Fall_Through);
   end Set_On_Every_Return_Here;

   --  The objects the declarative part of Subprogram declares over Param,
   --  named Name, all of it: with the aspect "Address => Param'Address",
   --  or with "for X'Address use Param'Address;". Found by their text, as
   --  resolving an address clause can raise a property error.
   function Overlays_Of
     (Subprogram : Libadalang.Analysis.Subp_Body;
      Param      : Libadalang.Analysis.Param_Spec;
      Name       : String) return Overlay_Vectors.Vector
   is
      Decls  : constant Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Subprogram.F_Decls.F_Decls);
      Result : Overlay_Vectors.Vector;
      Named  : Unbounded_String;

      --  True when Value is "Param'Address", Param named whole.
      function Is_Address_Of_Param
        (Value : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         return not Libadalang.Analysis.Is_Null (Value)
           and then Value.Kind = Libadalang.Common.Ada_Attribute_Ref
           and then Normalize_Rule_Name
             (Node_Text (Value.As_Attribute_Ref.F_Attribute)) = "address"
           and then Value.As_Attribute_Ref.F_Prefix.Kind =
             Libadalang.Common.Ada_Identifier
           and then Normalize_Rule_Name
             (Node_Text (Value.As_Attribute_Ref.F_Prefix)) = Name
           and then Same_Parameter
             (Value.As_Attribute_Ref.F_Prefix, Param, Name);
      end Is_Address_Of_Param;

      --  Adds the objects Item declares, or those named Only.
      procedure Add
        (Item : Libadalang.Analysis.Object_Decl; Only : String := "") is
      begin
         for Id of Item.F_Ids loop
            if Only = ""
              or else Normalize_Rule_Name (Node_Text (Id)) = Only
            then
               Result.Append
                 ((Name => To_Unbounded_String
                             (Normalize_Rule_Name (Node_Text (Id))),
                   Decl => Item.As_Basic_Decl));
            end if;
         end loop;
      end Add;
   begin
      for Item of Decls.Children loop
         if Item.Kind = Libadalang.Common.Ada_Object_Decl
           and then not Libadalang.Analysis.Is_Null
                          (Item.As_Object_Decl.F_Aspects)
         then
            for Assoc of Item.As_Object_Decl.F_Aspects.F_Aspect_Assocs loop
               if Normalize_Rule_Name (Node_Text (Assoc.F_Id)) = "address"
                 and then Is_Address_Of_Param (Assoc.F_Expr)
               then
                  Add (Item.As_Object_Decl);
               end if;
            end loop;
         elsif Item.Kind = Libadalang.Common.Ada_Attribute_Def_Clause
           and then Item.As_Attribute_Def_Clause.F_Attribute_Expr.Kind =
             Libadalang.Common.Ada_Attribute_Ref
           and then Normalize_Rule_Name
             (Node_Text (Item.As_Attribute_Def_Clause.F_Attribute_Expr
                .As_Attribute_Ref.F_Attribute)) = "address"
           and then Is_Address_Of_Param (Item.As_Attribute_Def_Clause.F_Expr)
         then
            Named := To_Unbounded_String
              (Normalize_Rule_Name
                 (Node_Text (Item.As_Attribute_Def_Clause.F_Attribute_Expr
                    .As_Attribute_Ref.F_Prefix)));
            for Other of Decls.Children loop
               if Other.Kind = Libadalang.Common.Ada_Object_Decl then
                  Add (Other.As_Object_Decl, To_String (Named));
               end if;
            end loop;
         end if;
      end loop;
      return Result;
   exception
      when others =>
         return Result;
   end Overlays_Of;

   --  True when Subprogram returns normally only after Param, one of its
   --  parameters, named Id, is set: by its declarations, its statements
   --  or, where one is left by, the exception handler. A write of an
   --  object overlaid on Param counts (Overlays_Of, FP-194).
   function Set_On_Every_Return
     (Subprogram : Libadalang.Analysis.Subp_Body;
      Param      : Libadalang.Analysis.Param_Spec;
      Id         : Libadalang.Analysis.Defining_Name'Class) return Boolean
   is
      Saved  : constant Overlay_Vectors.Vector := Current_Overlays;
      Result : Boolean;
   begin
      --  Set for the time Set_On_Every_Return_Here runs, which reads it,
      --  and given back its value after, however it ends.
      Use_Overlays
        (Overlays_Of (Subprogram, Param, Normalize_Rule_Name (Node_Text (Id))));
      Result := Set_On_Every_Return_Here (Subprogram, Param, Id);
      Use_Overlays (Saved);
      return Result;
   exception
      when others =>
         Use_Overlays (Saved);
         raise;
   end Set_On_Every_Return;

   function Written_On_Every_Return
     (Subprogram : Libadalang.Analysis.Subp_Body;
      Param      : Libadalang.Analysis.Param_Spec;
      Id         : Libadalang.Analysis.Defining_Name'Class) return Boolean
   is
      Name : constant String := Normalize_Rule_Name (Node_Text (Id));
   begin
      return Renamed_In (Subprogram, Param, Name)
        or else Written_In_Nested (Subprogram, Param, Name)
        or else Set_On_Every_Return (Subprogram, Param, Id);
   exception
      when others =>
         return True;
   end Written_On_Every_Return;

   procedure Analyze_Subprogram
     (Unit       : Libadalang.Analysis.Analysis_Unit;
      Subprogram : Libadalang.Analysis.Subp_Body)
   is
      Needs_Analysis : constant Boolean :=
        Rule_States (Missing_Global_Contract) = Enabled
        or else Rule_States (Global_Contract_Mismatch) = Enabled
        or else Rule_States (Missing_Depends_Contract) = Enabled
        or else Rule_States (Incomplete_Depends_Contract) = Enabled
        or else Rule_States (Uninitialized_Output) = Enabled
        or else Rule_States (Aliasing_Between_Parameters) = Enabled
        or else Rule_States (Potentially_Blocking_Operation) = Enabled;
      Actual_Global   : Access_Vectors.Vector;
      Declared_Global : Access_Vectors.Vector;
      Allowed_Global  : Access_Vectors.Vector;
      Outputs         : Access_Vectors.Vector;
      Depends_Outputs : Access_Vectors.Vector;
      Global          : Libadalang.Analysis.Expr;
      Depends         : Libadalang.Analysis.Expr;
      Name_Node       : constant Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Subprogram.F_Subp_Spec.P_Name);
   begin
      if not Needs_Analysis or else not Effective_SPARK_Enabled (Subprogram)
      then
         return;
      end if;

      Global := Contract_Expression (Subprogram, "Global");
      Depends := Contract_Expression (Subprogram, "Depends");
      Collect_Accesses (Unit, Subprogram.F_Stmts, Subprogram, Actual_Global);

      if Rule_States (Potentially_Blocking_Operation) = Enabled then
         Check_Potentially_Blocking (Unit, Subprogram);
      end if;
      Parse_Global (Global, Subprogram, Name_Node, Declared_Global);

      if Rule_States (Missing_Global_Contract) = Enabled
        and then Actual_Global.Length > 0
        and then Libadalang.Analysis.Is_Null (Global)
      then
         Report_Rule_Violation
           (Unit, Name_Node, Missing_Global_Contract,
            "subprogram accesses global state but has no Global contract");
      end if;

      if Rule_States (Global_Contract_Mismatch) = Enabled
        and then not Libadalang.Analysis.Is_Null (Global)
      then
         --  The body is held to its Refined_Global when it has one, and
         --  to the Global otherwise (FP-181).
         declare
            Refined : constant Libadalang.Analysis.Expr :=
              Contract_Expression (Subprogram, "Refined_Global");
         begin
            if Libadalang.Analysis.Is_Null (Refined) then
               Allowed_Global := Declared_Global;
            else
               Parse_Global (Refined, Subprogram, Name_Node, Allowed_Global);
            end if;
         end;

         for Actual of Actual_Global loop
            declare
               Found, Can_Read, Can_Write : Boolean := False;
               Missing_Read, Missing_Write : Boolean := False;

               --  The state abstraction Key is a constituent of, as seen
               --  from Subprogram: by its Part_Of or by a Refined_State
               --  around Subprogram.
               function Enclosing_State
                 (Key : Libadalang.Analysis.Ada_Node)
                  return Libadalang.Analysis.Ada_Node is
               begin
                  if Libadalang.Analysis.Is_Null (Key)
                    or else Key.Kind /= Libadalang.Common.Ada_Defining_Name
                  then
                     return Libadalang.Analysis.No_Ada_Node;
                  end if;
                  return Libadalang.Analysis.Ada_Node
                    (Flow_Contracts.Encapsulating_State
                       (Key.As_Defining_Name, Subprogram));
               end Enclosing_State;

               procedure Allow (Index : Positive) is
               begin
                  Found := True;
                  Can_Read := Can_Read or else Allowed_Global (Index).Is_Read;
                  Can_Write :=
                    Can_Write or else Allowed_Global (Index).Is_Written;
               end Allow;

               Max_Depth : constant := 8;
               State     : Libadalang.Analysis.Ada_Node := Actual.Key;
               Index     : Natural := Find (Allowed_Global, Actual.Key);
            begin
               --  What the contract allows of the object or state the
               --  body touches (FP-181): the entry that names it; else the
               --  entry naming a state it is a constituent of, directly or
               --  through further states; else, for a state, the entries
               --  naming its constituents, as a Refined_Global lists them.
               if Index /= 0 then
                  Allow (Index);
               else
                  for Depth in 1 .. Max_Depth loop
                     State := Enclosing_State (State);
                     exit when Libadalang.Analysis.Is_Null (State);
                     Index := Find (Allowed_Global, State);
                     if Index /= 0 then
                        Allow (Index);
                        exit;
                     end if;
                  end loop;
               end if;

               if not Found and then Is_State_Key (Actual.Key) then
                  for Item in Allowed_Global.First_Index ..
                    Allowed_Global.Last_Index
                  loop
                     State := Allowed_Global (Item).Key;
                     for Depth in 1 .. Max_Depth loop
                        State := Enclosing_State (State);
                        exit when Libadalang.Analysis.Is_Null (State);
                        if Equivalent_Keys (State, Actual.Key) then
                           Allow (Item);
                           exit;
                        end if;
                     end loop;
                  end loop;
               end if;

               Missing_Read := Actual.Is_Read and then not Can_Read;
               Missing_Write := Actual.Is_Written and then not Can_Write;

               --  An Output global may be read once the body has given it
               --  a value, on every path, before any read (Static_Init,
               --  libgfxinit's hw-gfx-gma-panel.adb; FP-181); a read that
               --  may come first takes the value it had on entry, which
               --  Output does not allow (Ada-Lisp's decrement_exit_block).
               --  The value may be given by a call of a subprogram with no
               --  Global aspect, which writes the global but is not among
               --  what the body itself writes (FP-196): Written_First tells
               --  of every write before the reads, so it is asked whether
               --  or not the body writes the global itself.
               if Missing_Read
                 and then Found
                 and then Can_Write
                 and then Actual.Key.Kind = Libadalang.Common.Ada_Defining_Name
                 and then Flow_Contracts.Written_First
                   (Subprogram, Actual.Key.As_Defining_Name,
                    As_GNATprove => True)
               then
                  Missing_Read := False;
               end if;

               if Missing_Read or else Missing_Write then
                  Report_Rule_Violation
                    (Unit, Actual.Site, Global_Contract_Mismatch,
                     "global '" & To_String (Actual.Name) & "' is " &
                       (if Missing_Read and then Missing_Write then
                           "read and written"
                        elsif Missing_Write then "written"
                        else "read") &
                       " but its Global contract mode does not allow it");
               end if;
            end;
         end loop;
      end if;

      --  Every out/in out formal is an output for Depends. In out values are
      --  already initialized on entry, so only mode out participates in the
      --  definite-initialization check below.
      for Param of Subprogram.F_Subp_Spec.P_Params loop
         if Param.F_Mode.Kind in Libadalang.Common.Ada_Mode_Out
           | Libadalang.Common.Ada_Mode_In_Out
         then
            for Id of Param.F_Ids loop
               Include
                 (Outputs, Libadalang.Analysis.Ada_Node (Id),
                  Node_Text (Id), Id, Is_Read => False, Is_Written => True);

               --  Outside code declared SPARK, an output Ada itself gives a
               --  value is not one left without one (FP-149); GNATprove
               --  takes every output as without a value on entry.
               if Rule_States (Uninitialized_Output) = Enabled
                 and then Param.F_Mode.Kind = Libadalang.Common.Ada_Mode_Out
                 and then
                   (In_Declared_SPARK (Subprogram)
                    or else not Formal_Keeps_A_Value
                                  (Param.F_Type_Expr.P_Designated_Type_Decl))
                 and then not Renamed_In (Subprogram, Param,
                                          Normalize_Rule_Name (Node_Text (Id)))
                 and then not Written_In_Nested
                   (Subprogram, Param, Normalize_Rule_Name (Node_Text (Id)))
                 --  SPARK code may leave such a parameter without a value
                 --  (Read_EDID's Raw_EDID, libgfxinit; FP-184): its Post
                 --  says when it has one, which is for proof.
                 and then not Flow_Interp.Has_Relaxed_Initialization
                                (Libadalang.Analysis.Ada_Node (Id))
               then
                  if not Set_On_Every_Return (Subprogram, Param, Id) then
                     Report_Rule_Violation
                       (Unit, Id, Uninitialized_Output,
                        "out parameter '" & Node_Text (Id) &
                          "' is not initialized on every normal return " &
                          "path");
                  end if;
               end if;
            end loop;
         end if;
      end loop;

      --  A state abstraction is left out, as before states were keys: the
      --  Depends checks here go by objects.
      for Item of Declared_Global loop
         if Item.Is_Written and then not Is_State_Key (Item.Key) then
            Include
              (Outputs, Item.Key, To_String (Item.Name), Item.Site,
               Is_Read => False, Is_Written => True);
         end if;
      end loop;

      if Rule_States (Missing_Depends_Contract) = Enabled
        and then Outputs.Length > 0
        and then Libadalang.Analysis.Is_Null (Depends)
      then
         Report_Rule_Violation
           (Unit, Name_Node, Missing_Depends_Contract,
            "subprogram has outputs but no Depends contract");
      elsif Rule_States (Incomplete_Depends_Contract) = Enabled
        and then not Libadalang.Analysis.Is_Null (Depends)
      then
         Collect_Depends_Outputs (Depends, Depends_Outputs);
         for Output of Outputs loop
            if Find (Depends_Outputs, Output.Key) = 0 then
               Report_Rule_Violation
                 (Unit, Output.Site, Incomplete_Depends_Contract,
                  "output '" & To_String (Output.Name) &
                    "' has no association in the Depends contract");
            end if;
         end loop;
      end if;
   exception
      when Exc : others =>
         --  Readiness checks are deliberately best effort: incomplete name
         --  resolution must not prevent the ordinary analyzer from running.
         Log_Verbose_Once
           ("skipping readiness analysis for subprogram: " &
            Ada.Exceptions.Exception_Message (Exc));
   end Analyze_Subprogram;

end Adalang_Analyzer.SPARK_Readiness;
