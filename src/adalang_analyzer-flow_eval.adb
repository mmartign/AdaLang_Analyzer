--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Characters.Handling;
with Ada.Containers.Hashed_Maps;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Indefinite_Hashed_Sets;
with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Strings.Hash;
with Ada.Exceptions;

with Langkit_Support.Slocs;
with Langkit_Support.Text;

with Adalang_Analyzer.Ada_Text;
with Adalang_Analyzer.Config; use Adalang_Analyzer.Config;
with Adalang_Analyzer.Numeric_Literals;
with Adalang_Analyzer.Text_Utils;

package body Adalang_Analyzer.Flow_Eval is

   use type Libadalang.Common.Ada_Node_Kind_Type;

   function Safe_Add
     (Left : Long_Long_Integer; Right : Long_Long_Integer) return Abstract_Int
   is
   begin
      return Known_Int (Left + Right);
   exception
      when Constraint_Error =>
         return Unknown_Int;
   end Safe_Add;

   function Safe_Sub
     (Left : Long_Long_Integer; Right : Long_Long_Integer) return Abstract_Int
   is
   begin
      return Known_Int (Left - Right);
   exception
      when Constraint_Error =>
         return Unknown_Int;
   end Safe_Sub;

   function Safe_Mul
     (Left : Long_Long_Integer; Right : Long_Long_Integer) return Abstract_Int
   is
   begin
      return Known_Int (Left * Right);
   exception
      when Constraint_Error =>
         return Unknown_Int;
   end Safe_Mul;

   function Safe_Pow
     (Left : Long_Long_Integer; Right : Long_Long_Integer) return Abstract_Int
   is
      Result : Long_Long_Integer := 1;
   begin
      --  A 64-bit magnitude can't hold 2**64 or higher, and Ada's "**"
      --  disallows a negative exponent for an integer base.
      if Right < 0
        or else Right >
          Long_Long_Integer (Numeric_Literals.Maximum_Integer_Exponent)
      then
         return Unknown_Int;
      end if;

      for Count in 1 .. Right loop
         Result := Result * Left;
      end loop;

      return Known_Int (Result);
   exception
      when Constraint_Error =>
         return Unknown_Int;
   end Safe_Pow;

   --  Whether an operator node computes in a modular type, and with which
   --  modulus when that is known. Modular "+", "-", "*", "**" and unary "-"
   --  wrap instead of overflowing, so their mathematical result is the
   --  Ada result only after reduction: 255 + 1 is 0 for a "mod 256" type
   --  (FP-091).
   type Modular_Info is record
      Is_Modular : Boolean := False;
      Modulus    : Abstract_Int := Unknown_Int;
   end record;

   function Modular_Type_Of
     (Node : Libadalang.Analysis.Ada_Node'Class) return Modular_Info;

   --  The same for a type, of whatever expression or declaration.
   function Modular_Type
     (Typ : Libadalang.Analysis.Base_Type_Decl) return Modular_Info;

   function Expanded_Name_Target
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Ada_Node
   is
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind /= Libadalang.Common.Ada_Dotted_Name
        or else Node.As_Dotted_Name.F_Suffix.Kind /=
          Libadalang.Common.Ada_Identifier
      then
         return Libadalang.Analysis.No_Ada_Node;
      end if;

      --  A selected component resolves to a component or discriminant; an
      --  expanded name resolves to the entity itself.
      declare
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Node.As_Dotted_Name.F_Suffix.P_Referenced_Decl;
      begin
         if not Libadalang.Analysis.Is_Null (Decl)
           and then Decl.Kind in Libadalang.Common.Ada_Object_Decl_Range
                               | Libadalang.Common.Ada_Param_Spec
                               | Libadalang.Common.Ada_For_Loop_Var_Decl
                               | Libadalang.Common.Ada_Enum_Literal_Decl
                               | Libadalang.Common.Ada_Number_Decl
         then
            return Libadalang.Analysis.Ada_Node
              (Node.As_Dotted_Name.F_Suffix);
         end if;
      end;
      return Libadalang.Analysis.No_Ada_Node;
   exception
      when others =>
         return Libadalang.Analysis.No_Ada_Node;
   end Expanded_Name_Target;

   --  Expanded_Name_Target for a name that is only going to be looked up
   --  in State: resolving a name is costly, and a lookup can only find an
   --  object State holds a binding for, so the name is resolved only when
   --  State has a binding spelled like its last identifier.
   function Tracked_Expanded_Name
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State) return Libadalang.Analysis.Ada_Node
   is
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind /= Libadalang.Common.Ada_Dotted_Name
        or else Binding_Count (State) = 0
      then
         return Libadalang.Analysis.No_Ada_Node;
      end if;

      declare
         Name : constant String :=
           Text_Utils.Normalize_Rule_Name
             (Ada_Text.Node_Text (Node.As_Dotted_Name.F_Suffix));
      begin
         for Index in 1 .. Binding_Count (State) loop
            if Text_Utils.Normalize_Rule_Name
                 (Ada_Text.Node_Text (Binding_At (State, Index).Decl)) = Name
            then
               return Expanded_Name_Target (Node);
            end if;
         end loop;
      end;
      return Libadalang.Analysis.No_Ada_Node;
   exception
      when others =>
         return Libadalang.Analysis.No_Ada_Node;
   end Tracked_Expanded_Name;

   --  The identifier Node stands for when it names an object directly or
   --  by an expanded name; No_Ada_Node otherwise.
   function Object_Identifier
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Ada_Node is
     (if Libadalang.Analysis.Is_Null (Node)
        then Libadalang.Analysis.No_Ada_Node
      elsif Node.Kind = Libadalang.Common.Ada_Identifier
        then Libadalang.Analysis.Ada_Node (Node)
      else Expanded_Name_Target (Node));

   function Declared_Bound_Value
     (Bound : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State) return Abstract_Int;

   function Is_Two_To_The_63
     (Expr  : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State) return Boolean;

   --  The static integer expression of a number declaration. Libadalang
   --  gives every operator in such an expression as universal_integer,
   --  whatever its operands are: in "Wrapped : constant := Byte'(200) +
   --  Byte'(100)" the "+" is that of Byte and the number is 44, and
   --  "Byte'Last + 1" is 0. The types of the operands that are not
   --  operators themselves are given right, so the type of each operator
   --  is worked out from them here (FP-113).
   type Static_Kind is (Not_Static, Universal, Signed, Modular);

   type Static_Integer is record
      Kind    : Static_Kind := Not_Static;
      Value   : Long_Long_Integer := 0;
      Modulus : Long_Long_Integer := 0;
   end record;

   No_Static_Integer  : constant Static_Integer := (others => <>);
   Universal_Expected : constant Static_Integer :=
     (Kind => Universal, others => <>);
   Max_Static_Depth   : constant := 64;

   --  The kind of the type Decl declares or, for an object, is of. The
   --  operands that have a type of their own -- a constant, T'First and
   --  T'Last, a qualified expression -- get their kind from the
   --  declaration they name and not from the type Libadalang gives their
   --  node, which is universal_integer for one that is the whole
   --  expression of a number declaration.
   function Declared_Kind
     (Decl : Libadalang.Analysis.Basic_Decl'Class) return Static_Integer
   is
      Typ  : Libadalang.Analysis.Base_Type_Decl;
      Info : Modular_Info;
   begin
      if Libadalang.Analysis.Is_Null (Decl) then
         return No_Static_Integer;
      elsif Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl then
         Typ := Decl.As_Base_Type_Decl;
      elsif Decl.Kind in Libadalang.Common.Ada_Object_Decl_Range then
         Typ := Decl.As_Object_Decl.F_Type_Expr.P_Designated_Type_Decl;
      else
         return No_Static_Integer;
      end if;

      if Libadalang.Analysis.Is_Null (Typ) then
         return No_Static_Integer;
      end if;

      Info := Modular_Type (Typ);
      if Info.Is_Modular then
         if Info.Modulus.Known then
            return (Kind => Modular, Value => 0,
                    Modulus => Info.Modulus.Value);
         end if;
         return No_Static_Integer;
      elsif Typ.P_Is_Int_Type then
         return (Kind => Signed, others => <>);
      end if;
      return No_Static_Integer;
   exception
      when others =>
         return No_Static_Integer;
   end Declared_Kind;

   --  Value as a result of kind Kind: reduced by the modulus for a modular
   --  type, as it is for any other.
   function Of_Kind
     (Kind : Static_Integer; Value : Abstract_Int) return Static_Integer
   is
   begin
      if not Value.Known or else Kind.Kind = Not_Static then
         return No_Static_Integer;
      elsif Kind.Kind = Modular then
         return (Kind => Modular, Value => Value.Value mod Kind.Modulus,
                 Modulus => Kind.Modulus);
      end if;
      return (Kind => Kind.Kind, Value => Value.Value, Modulus => 0);
   end Of_Kind;

   --  The kind of an operator whose operands are Left and Right, either
   --  way round. Universal when both are: the context then says what the
   --  operator is.
   function Common_Kind
     (Left  : Static_Integer;
      Right : Static_Integer)  --  adalang-analyzer: ignore Swappable_Parameters
      return Static_Integer
   is
   begin
      if Left.Kind = Not_Static or else Right.Kind = Not_Static then
         return No_Static_Integer;
      elsif Left.Kind = Universal then
         return Right;
      elsif Right.Kind = Universal
        or else (Left.Kind = Right.Kind
                 and then Left.Modulus = Right.Modulus)
      then
         return Left;
      end if;
      return No_Static_Integer;
   end Common_Kind;

   --  What an instance pass gives the formals of the generic unit it
   --  analyses (see Bind_Formal_Object): by the place of the formal's
   --  defining name, which is the same seen from the generic unit and from
   --  an instance of it. A formal given two values in one pass has none.
   package Formal_Value_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Long_Long_Integer,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");
   package Formal_Package_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Libadalang.Analysis.Generic_Instantiation,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=",
      "="             => Libadalang.Analysis."=");
   package Key_Sets is new Ada.Containers.Indefinite_Hashed_Sets
     (Element_Type        => String,
      Hash                => Ada.Strings.Hash,
      Equivalent_Elements => "=");

   package Formal_Type_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Libadalang.Analysis.Base_Type_Decl,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=",
      "="             => Libadalang.Analysis."=");

   package Formal_Subprogram_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Libadalang.Analysis.Basic_Decl,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=",
      "="             => Libadalang.Analysis."=");

   Formal_Values      : Formal_Value_Maps.Map;
   Formal_Packages    : Formal_Package_Maps.Map;
   Formal_Types       : Formal_Type_Maps.Map;
   Formal_Subprograms : Formal_Subprogram_Maps.Map;
   Ambiguous          : Key_Sets.Set;

   function Formal_Key (Name : Libadalang.Analysis.Ada_Node'Class) return String
   is (Name.Unit.Get_Filename & ":"
       & Name.Sloc_Range.Start_Line'Image
       & Name.Sloc_Range.Start_Column'Image);

   procedure Bind_Formal_Object
     (Formal : Libadalang.Analysis.Defining_Name'Class;
      Value  : Long_Long_Integer)
   is
      Key : constant String := Formal_Key (Formal);
   begin
      if Ambiguous.Contains (Key) then
         return;
      elsif Formal_Values.Contains (Key) then
         if Formal_Values.Element (Key) /= Value then
            Formal_Values.Delete (Key);
            Ambiguous.Insert (Key);
         end if;
         return;
      end if;
      Formal_Values.Insert (Key, Value);
   end Bind_Formal_Object;

   procedure Bind_Formal_Package
     (Formal : Libadalang.Analysis.Defining_Name'Class;
      Actual : Libadalang.Analysis.Generic_Instantiation'Class)
   is
      Key : constant String := Formal_Key (Formal);
   begin
      if Ambiguous.Contains (Key) then
         return;
      elsif Formal_Packages.Contains (Key) then
         if Formal_Key (Formal_Packages.Element (Key)) /= Formal_Key (Actual)
         then
            Formal_Packages.Delete (Key);
            Ambiguous.Insert (Key);
         end if;
         return;
      end if;
      Formal_Packages.Insert
        (Key, Libadalang.Analysis.Generic_Instantiation (Actual));
   end Bind_Formal_Package;

   procedure Bind_Formal_Type
     (Formal : Libadalang.Analysis.Defining_Name'Class;
      Actual : Libadalang.Analysis.Base_Type_Decl'Class)
   is
      Key : constant String := Formal_Key (Formal);
   begin
      if Ambiguous.Contains (Key) then
         return;
      elsif Formal_Types.Contains (Key) then
         if Formal_Key (Formal_Types.Element (Key)) /= Formal_Key (Actual) then
            Formal_Types.Delete (Key);
            Ambiguous.Insert (Key);
         end if;
         return;
      end if;
      Formal_Types.Insert (Key, Libadalang.Analysis.Base_Type_Decl (Actual));
   end Bind_Formal_Type;

   --  What tells the subprogram Actual from any other: its place, which two
   --  instances of one generic unit share, and the instances it is seen
   --  through.
   function Subprogram_Key
     (Actual : Libadalang.Analysis.Basic_Decl'Class) return String
   is
      Result : Ada.Strings.Unbounded.Unbounded_String;
   begin
      if Libadalang.Analysis.Is_Null (Actual) then
         return "?";
      end if;
      Ada.Strings.Unbounded.Append (Result, Formal_Key (Actual));
      for Instance of Actual.P_Generic_Instantiations loop
         Ada.Strings.Unbounded.Append (Result, " in " & Formal_Key (Instance));
      end loop;
      return Ada.Strings.Unbounded.To_String (Result);
   end Subprogram_Key;

   procedure Bind_Formal_Subprogram
     (Formal : Libadalang.Analysis.Defining_Name'Class;
      Actual : Libadalang.Analysis.Basic_Decl'Class)
   is
      Key : constant String := Formal_Key (Formal);
   begin
      if Ambiguous.Contains (Key) then
         return;
      elsif Formal_Subprograms.Contains (Key) then
         if Subprogram_Key (Formal_Subprograms.Element (Key)) /=
           Subprogram_Key (Actual)
         then
            Formal_Subprograms.Delete (Key);
            Ambiguous.Insert (Key);
         end if;
         return;
      end if;
      Formal_Subprograms.Insert
        (Key, Libadalang.Analysis.Basic_Decl (Actual));
   end Bind_Formal_Subprogram;

   function Bound_Subprogram
     (Formal : Libadalang.Analysis.Basic_Decl'Class)
      return Libadalang.Analysis.Basic_Decl
   is
      Key : constant String := Formal_Key (Formal.P_Defining_Name);
   begin
      if Formal_Subprograms.Contains (Key) then
         return Formal_Subprograms.Element (Key);
      end if;
      return Libadalang.Analysis.No_Basic_Decl;
   end Bound_Subprogram;

   procedure Clear_Formal_Bindings is
   begin
      Formal_Values.Clear;
      Formal_Packages.Clear;
      Formal_Types.Clear;
      Formal_Subprograms.Clear;
      Ambiguous.Clear;
   end Clear_Formal_Bindings;

   --  The actual subtype an instance pass gives the formal type Typ, seen
   --  from its generic unit, directly or through subtypes of it that add
   --  no constraint; No_Base_Type_Decl if none.
   function Bound_Type
     (Typ : Libadalang.Analysis.Base_Type_Decl'Class)
      return Libadalang.Analysis.Base_Type_Decl
   is
      Max_Depth : constant := 16;
      Current   : Libadalang.Analysis.Base_Type_Decl :=
        Libadalang.Analysis.Base_Type_Decl (Typ);
   begin
      if Formal_Types.Is_Empty then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      for Depth in 1 .. Max_Depth loop
         if Libadalang.Analysis.Is_Null (Current) then
            return Libadalang.Analysis.No_Base_Type_Decl;
         elsif Current.Kind = Libadalang.Common.Ada_Formal_Type_Decl then
            if Current.P_Generic_Instantiations'Length = 0
              and then Formal_Types.Contains
                (Formal_Key (Current.P_Defining_Name))
            then
               return Formal_Types.Element
                 (Formal_Key (Current.P_Defining_Name));
            end if;
            return Libadalang.Analysis.No_Base_Type_Decl;
         elsif Current.Kind = Libadalang.Common.Ada_Subtype_Decl
           and then Libadalang.Analysis.Is_Null
             (Current.As_Subtype_Decl.F_Subtype.F_Constraint)
         then
            Current :=
              Current.As_Subtype_Decl.F_Subtype.P_Designated_Type_Decl;
         else
            return Libadalang.Analysis.No_Base_Type_Decl;
         end if;
      end loop;
      return Libadalang.Analysis.No_Base_Type_Decl;
   exception
      when others =>
         return Libadalang.Analysis.No_Base_Type_Decl;
   end Bound_Type;

   function Formal_Bindings_Image return String is
      package Sorting is new Ada.Containers.Indefinite_Vectors
        (Index_Type => Positive, Element_Type => String);
      package Sort is new Sorting.Generic_Sorting;
      Items  : Sorting.Vector;
      Result : Ada.Strings.Unbounded.Unbounded_String;
   begin
      for Position in Formal_Values.Iterate loop
         Items.Append
           (Formal_Value_Maps.Key (Position) & "="
            & Formal_Value_Maps.Element (Position)'Image);
      end loop;
      for Position in Formal_Packages.Iterate loop
         Items.Append
           (Formal_Package_Maps.Key (Position) & "=>"
            & Formal_Key (Formal_Package_Maps.Element (Position)));
      end loop;
      for Position in Formal_Types.Iterate loop
         Items.Append
           (Formal_Type_Maps.Key (Position) & ":="
            & Formal_Key (Formal_Type_Maps.Element (Position)));
      end loop;
      for Position in Formal_Subprograms.Iterate loop
         Items.Append
           (Formal_Subprogram_Maps.Key (Position) & "->"
            & Subprogram_Key (Formal_Subprogram_Maps.Element (Position)));
      end loop;
      Sort.Sort (Items);
      for Item of Items loop
         Ada.Strings.Unbounded.Append (Result, Item & ";");
      end loop;
      return Ada.Strings.Unbounded.To_String (Result);
   end Formal_Bindings_Image;

   --  The formal object of mode in that Decl declares and Name names, when
   --  Decl is one.
   function Is_Formal_In_Object
     (Decl : Libadalang.Analysis.Basic_Decl'Class) return Boolean
   is (not Libadalang.Analysis.Is_Null (Decl)
       and then Decl.Kind = Libadalang.Common.Ada_Object_Decl
       and then not Libadalang.Analysis.Is_Null (Decl.Parent)
       and then Decl.Parent.Kind = Libadalang.Common.Ada_Generic_Formal_Obj_Decl
       and then Decl.As_Object_Decl.F_Mode.Kind in
         Libadalang.Common.Ada_Mode_In | Libadalang.Common.Ada_Mode_Default);

   function Static_Number
     (Expr     : Libadalang.Analysis.Ada_Node'Class;
      Expected : Static_Integer;
      Depth    : Natural) return Static_Integer;

   --  The actual of the formal whose defining name is at Key in Instance:
   --  in the instance an instance pass gives a formal package "is new G
   --  (<>)", which has no actuals of its own. No_Expr when there is none.
   function Actual_In
     (Instance : Libadalang.Analysis.Generic_Instantiation'Class;
      Key      : String) return Libadalang.Analysis.Expr
   is
      Given : Libadalang.Analysis.Generic_Instantiation :=
        Libadalang.Analysis.Generic_Instantiation (Instance);
   begin
      if not Libadalang.Analysis.Is_Null (Given.Parent)
        and then Given.Parent.Kind = Libadalang.Common.Ada_Generic_Formal_Package
      then
         if Given.Kind /= Libadalang.Common.Ada_Generic_Package_Instantiation
           or else not Formal_Packages.Contains
             (Formal_Key (Given.As_Generic_Package_Instantiation.F_Name))
         then
            return Libadalang.Analysis.No_Expr;
         end if;
         Given := Formal_Packages.Element
           (Formal_Key (Given.As_Generic_Package_Instantiation.F_Name));
      end if;
      for Pair of Given.P_Inst_Params loop
         if Formal_Key (Libadalang.Analysis.Param (Pair)) = Key then
            return Libadalang.Analysis.Actual (Pair).As_Expr;
         end if;
      end loop;
      return Libadalang.Analysis.No_Expr;
   exception
      when others =>
         return Libadalang.Analysis.No_Expr;
   end Actual_In;

   --  The value of the formal object of mode in that Decl declares and Name
   --  names. Seen through instances (Libadalang gives Decl the
   --  instantiations it was reached through), it is its actual in the one
   --  of them that is an instance of its generic unit; seen from the
   --  generic unit itself, the value an instance pass gives it.
   function Bound_Formal
     (Name  : Libadalang.Analysis.Ada_Node'Class;
      Decl  : Libadalang.Analysis.Basic_Decl'Class;
      Depth : Natural) return Static_Integer
   is
      Key   : constant String :=
        Formal_Key (Name.As_Name.P_Referenced_Defining_Name);
      Kind  : constant Static_Integer := Declared_Kind (Decl);
      Chain : constant Libadalang.Analysis.Generic_Instantiation_Array :=
        Decl.P_Generic_Instantiations;
   begin
      if Kind.Kind = Not_Static then
         return No_Static_Integer;
      elsif Chain'Length = 0 then
         if Formal_Values.Contains (Key) then
            return Of_Kind (Kind, Known_Int (Formal_Values.Element (Key)));
         end if;
         return No_Static_Integer;
      end if;

      for Instance of Chain loop
         declare
            Actual : constant Libadalang.Analysis.Expr :=
              Actual_In (Instance, Key);
         begin
            if not Libadalang.Analysis.Is_Null (Actual) then
               declare
                  Inner : constant Static_Integer :=
                    Static_Number (Actual, Kind, Depth + 1);
               begin
                  if Inner.Kind = Not_Static then
                     return No_Static_Integer;
                  end if;
                  return Of_Kind (Kind, Known_Int (Inner.Value));
               end;
            end if;
         end;
      end loop;
      return No_Static_Integer;
   exception
      when others =>
         return No_Static_Integer;
   end Bound_Formal;

   --  The actual, in the instance a name is seen through, of the formal
   --  object Decl stands for: Libadalang resolves a formal object so
   --  reached to an anonymous declaration of its actual. That of a formal
   --  package "is new G (<>)" has no actual of its own: it is that of the
   --  instance an instance pass gives the formal package, if any.
   function Static_Actual
     (Decl  : Libadalang.Analysis.Basic_Decl'Class;
      Depth : Natural) return Static_Integer
   is
      Formal : constant Libadalang.Analysis.Defining_Name :=
        Decl.As_Anonymous_Expr_Decl.P_Get_Formal;
      Object : Libadalang.Analysis.Basic_Decl := Formal.P_Basic_Decl;
      Actual : Libadalang.Analysis.Expr :=
        Decl.As_Anonymous_Expr_Decl.F_Expr;
      Kind   : Static_Integer;
   begin
      if not Libadalang.Analysis.Is_Null (Object)
        and then Object.Kind = Libadalang.Common.Ada_Generic_Formal_Obj_Decl
      then
         Object := Object.As_Generic_Formal_Obj_Decl.F_Decl;
      end if;
      if not Is_Formal_In_Object (Object) then
         return No_Static_Integer;
      end if;
      Kind := Declared_Kind (Object);
      if Kind.Kind = Not_Static then
         return No_Static_Integer;
      end if;

      if Libadalang.Analysis.Is_Null (Actual)
        or else Actual.Kind = Libadalang.Common.Ada_Box_Expr
      then
         Actual := Libadalang.Analysis.No_Expr;
         if Decl.Parent.Kind in Libadalang.Common.Ada_Generic_Instantiation
         then
            Actual := Actual_In
              (Decl.Parent.As_Generic_Instantiation, Formal_Key (Formal));
         end if;
         if Libadalang.Analysis.Is_Null (Actual) then
            return No_Static_Integer;
         end if;
      end if;

      declare
         Inner : constant Static_Integer :=
           Static_Number (Actual, Kind, Depth + 1);
      begin
         if Inner.Kind = Not_Static then
            return No_Static_Integer;
         end if;
         return Of_Kind (Kind, Known_Int (Inner.Value));
      end;
   exception
      when others =>
         return No_Static_Integer;
   end Static_Actual;

   --  The value of the constant Decl declares when its initializer is
   --  static: such a constant is no more variable than a named number. The
   --  initializer is taken in the constant's own type, each operator
   --  wrapping as that type does. A constant whose value can change behind
   --  its name (an address clause, an import, a volatile object) has none.
   function Static_Constant
     (Decl  : Libadalang.Analysis.Basic_Decl'Class;
      Depth : Natural) return Static_Integer
   is
      Kind : Static_Integer;
   begin
      if Libadalang.Analysis.Is_Null (Decl)
        or else Decl.Kind /= Libadalang.Common.Ada_Object_Decl
        or else not Decl.As_Object_Decl.F_Has_Constant
        or else not Libadalang.Analysis.Is_Null
          (Decl.As_Object_Decl.F_Renaming_Clause)
        or else Libadalang.Analysis.Is_Null
          (Decl.As_Object_Decl.F_Default_Expr)
      then
         return No_Static_Integer;
      end if;

      for Name of Decl.As_Object_Decl.F_Ids loop
         if Classify (Libadalang.Analysis.Ada_Node (Name)) /= Tracked then
            return No_Static_Integer;
         end if;
      end loop;

      Kind := Declared_Kind (Decl);
      if Kind.Kind = Not_Static then
         return No_Static_Integer;
      end if;

      declare
         Inner : constant Static_Integer :=
           Static_Number
             (Decl.As_Object_Decl.F_Default_Expr, Kind, Depth + 1);
      begin
         if Inner.Kind = Not_Static then
            return No_Static_Integer;
         end if;
         return Of_Kind (Kind, Known_Int (Inner.Value));
      end;
   exception
      when others =>
         return No_Static_Integer;
   end Static_Constant;

   function Static_Number
     (Expr     : Libadalang.Analysis.Ada_Node'Class;
      Expected : Static_Integer;
      Depth    : Natural) return Static_Integer
   is
      --  Kind or, for an operator of universal operands, the kind this
      --  context expects.
      function Here (Kind : Static_Integer) return Static_Integer
      is (if Kind.Kind = Universal then Expected else Kind);
   begin
      if Libadalang.Analysis.Is_Null (Expr) or else Depth > Max_Static_Depth
      then
         return No_Static_Integer;
      end if;

      case Expr.Kind is
         when Libadalang.Common.Ada_Paren_Expr =>
            return Static_Number
              (Expr.As_Paren_Expr.F_Expr, Expected, Depth + 1);

         when Libadalang.Common.Ada_Int_Literal =>
            declare
               Parsed : Long_Long_Integer := 0;
            begin
               if Numeric_Literals.Parse_Integer_Text
                    (Ada_Text.Node_Text (Expr), Parsed)
               then
                  return (Kind => Universal, Value => Parsed, Modulus => 0);
               end if;
               return No_Static_Integer;
            end;

         when Libadalang.Common.Ada_Identifier
            | Libadalang.Common.Ada_Dotted_Name =>
            declare
               Decl : constant Libadalang.Analysis.Basic_Decl :=
                 Expr.As_Name.P_Referenced_Decl;
            begin
               if Libadalang.Analysis.Is_Null (Decl) then
                  return No_Static_Integer;
               elsif Decl.Kind = Libadalang.Common.Ada_Number_Decl then
                  --  A named number is of no type, whatever the type of
                  --  the expression it is declared with.
                  declare
                     Inner : constant Static_Integer :=
                       Static_Number
                         (Decl.As_Number_Decl.F_Expr,
                          Universal_Expected, Depth + 1);
                  begin
                     if Inner.Kind = Not_Static then
                        return No_Static_Integer;
                     end if;
                     return Of_Kind
                       (Universal_Expected, Known_Int (Inner.Value));
                  end;
               elsif Is_Formal_In_Object (Decl) then
                  return Bound_Formal (Expr, Decl, Depth + 1);
               elsif Decl.Kind = Libadalang.Common.Ada_Anonymous_Expr_Decl
               then
                  return Static_Actual (Decl, Depth + 1);
               elsif Decl.Kind in Libadalang.Common.Ada_Object_Decl_Range
               then
                  --  A constant, whose initializer is typed as it is
                  --  written.
                  declare
                     Folded : constant Static_Integer :=
                       Static_Constant (Decl, Depth + 1);
                  begin
                     if Folded.Kind /= Not_Static then
                        return Folded;
                     end if;
                  end;
                  return Of_Kind
                    (Declared_Kind (Decl),
                     Declared_Bound_Value (Expr, Empty_Flow_State));
               end if;
               return No_Static_Integer;
            end;

         when Libadalang.Common.Ada_Attribute_Ref =>
            --  T'First and T'Last: Declared_Bound_Value knows no other.
            return Of_Kind
              (Declared_Kind
                 (Expr.As_Attribute_Ref.F_Prefix.P_Referenced_Decl),
               Declared_Bound_Value (Expr, Empty_Flow_State));

         when Libadalang.Common.Ada_Qual_Expr =>
            declare
               Target : constant Static_Integer :=
                 Declared_Kind
                   (Expr.As_Qual_Expr.F_Prefix.P_Referenced_Decl);
               Inner  : constant Static_Integer :=
                 (if Target.Kind = Not_Static then No_Static_Integer
                  else Static_Number
                         (Expr.As_Qual_Expr.F_Suffix, Target, Depth + 1));
            begin
               if Inner.Kind = Not_Static
                 or else
                   (Inner.Kind /= Universal
                    and then (Inner.Kind /= Target.Kind
                              or else Inner.Modulus /= Target.Modulus))
               then
                  return No_Static_Integer;
               end if;
               return Of_Kind (Target, Known_Int (Inner.Value));
            end;

         when Libadalang.Common.Ada_Un_Op =>
            declare
               Operand : constant Static_Integer :=
                 Static_Number (Expr.As_Un_Op.F_Expr, Expected, Depth + 1);
               Kind    : constant Static_Integer := Here (Operand);
            begin
               if Kind.Kind = Not_Static then
                  --  "-(2 ** 63)", the first value of a 64-bit type: its
                  --  operand alone is one past Long_Long_Integer'Last.
                  if Expected.Kind /= Modular
                    and then Expr.As_Un_Op.F_Op =
                      Libadalang.Common.Ada_Op_Minus
                    and then Is_Two_To_The_63
                      (Expr.As_Un_Op.F_Expr, Empty_Flow_State)
                  then
                     return Of_Kind
                       (Expected, Known_Int (Long_Long_Integer'First));
                  end if;
                  return No_Static_Integer;
               end if;

               case Expr.As_Un_Op.F_Op is
                  when Libadalang.Common.Ada_Op_Plus =>
                     return Of_Kind (Kind, Known_Int (Operand.Value));
                  when Libadalang.Common.Ada_Op_Minus =>
                     return Of_Kind (Kind, Safe_Sub (0, Operand.Value));
                  when Libadalang.Common.Ada_Op_Abs =>
                     if Operand.Value >= 0 then
                        return Of_Kind (Kind, Known_Int (Operand.Value));
                     end if;
                     return Of_Kind (Kind, Safe_Sub (0, Operand.Value));
                  when others =>
                     return No_Static_Integer;
               end case;
            end;

         when Libadalang.Common.Ada_Bin_Op_Range =>
            declare
               Op    : constant Libadalang.Common.Ada_Node_Kind_Type :=
                 Expr.As_Bin_Op.F_Op;
               Left  : constant Static_Integer :=
                 Static_Number (Expr.As_Bin_Op.F_Left, Expected, Depth + 1);
               --  The exponent is an Integer whatever the base is.
               Right : constant Static_Integer :=
                 Static_Number
                   (Expr.As_Bin_Op.F_Right,
                    (if Op in Libadalang.Common.Ada_Op_Pow
                     then Universal_Expected else Expected),
                    Depth + 1);
               Kind  : constant Static_Integer :=
                 (if Op in Libadalang.Common.Ada_Op_Pow
                  then
                    (if Right.Kind in Universal | Signed
                     then Here (Left)
                     else No_Static_Integer)
                  else Here (Common_Kind (Left, Right)));
            begin
               if Kind.Kind = Not_Static then
                  --  "2 ** 63 - 1", the last value of a 64-bit type.
                  if Expected.Kind /= Modular
                    and then Op in Libadalang.Common.Ada_Op_Minus
                    and then Right.Kind in Universal | Signed
                    and then Right.Value >= 1
                    and then Is_Two_To_The_63
                      (Expr.As_Bin_Op.F_Left, Empty_Flow_State)
                  then
                     return Of_Kind
                       (Expected,
                        Known_Int
                          (Long_Long_Integer'Last - (Right.Value - 1)));
                  end if;
                  return No_Static_Integer;
               end if;

               case Op is
                  when Libadalang.Common.Ada_Op_Plus =>
                     return Of_Kind
                       (Kind, Safe_Add (Left.Value, Right.Value));
                  when Libadalang.Common.Ada_Op_Minus =>
                     return Of_Kind
                       (Kind, Safe_Sub (Left.Value, Right.Value));
                  when Libadalang.Common.Ada_Op_Mult =>
                     return Of_Kind
                       (Kind, Safe_Mul (Left.Value, Right.Value));
                  when Libadalang.Common.Ada_Op_Pow =>
                     return Of_Kind
                       (Kind, Safe_Pow (Left.Value, Right.Value));
                  when Libadalang.Common.Ada_Op_Div =>
                     if Right.Value = 0 then
                        return No_Static_Integer;
                     end if;
                     return Of_Kind
                       (Kind, Known_Int (Left.Value / Right.Value));
                  when Libadalang.Common.Ada_Op_Mod =>
                     if Right.Value = 0 then
                        return No_Static_Integer;
                     end if;
                     return Of_Kind
                       (Kind, Known_Int (Left.Value mod Right.Value));
                  when Libadalang.Common.Ada_Op_Rem =>
                     if Right.Value = 0 then
                        return No_Static_Integer;
                     end if;
                     return Of_Kind
                       (Kind, Known_Int (Left.Value rem Right.Value));
                  when others =>
                     return No_Static_Integer;
               end case;
            end;

         when others =>
            return No_Static_Integer;
      end case;
   exception
      when others =>
         return No_Static_Integer;
   end Static_Number;

   function Named_Number_Value
     (Node : Libadalang.Analysis.Ada_Node'Class) return Abstract_Int
   is
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind not in Libadalang.Common.Ada_Identifier
                               | Libadalang.Common.Ada_Dotted_Name
      then
         return Unknown_Int;
      end if;

      declare
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Node.As_Name.P_Referenced_Decl;
      begin
         if Libadalang.Analysis.Is_Null (Decl) then
            return Unknown_Int;
         elsif Is_Formal_In_Object (Decl) then
            declare
               Folded : constant Static_Integer := Bound_Formal (Node, Decl, 0);
            begin
               if Folded.Kind = Not_Static then
                  return Unknown_Int;
               end if;
               return Known_Int (Folded.Value);
            end;
         elsif Decl.Kind = Libadalang.Common.Ada_Anonymous_Expr_Decl then
            declare
               Folded : constant Static_Integer := Static_Actual (Decl, 0);
            begin
               if Folded.Kind = Not_Static then
                  return Unknown_Int;
               end if;
               return Known_Int (Folded.Value);
            end;
         elsif Decl.Kind = Libadalang.Common.Ada_Object_Decl then
            declare
               Folded : constant Static_Integer := Static_Constant (Decl, 0);
            begin
               if Folded.Kind = Not_Static then
                  return Unknown_Int;
               end if;
               return Known_Int (Folded.Value);
            end;
         elsif Decl.Kind /= Libadalang.Common.Ada_Number_Decl then
            return Unknown_Int;
         end if;

         declare
            Result : constant Static_Integer :=
              Static_Number
                (Decl.As_Number_Decl.F_Expr, Universal_Expected, 0);
         begin
            if Result.Kind = Not_Static then
               return Unknown_Int;
            end if;
            return Known_Int (Result.Value);
         end;
      end;
   exception
      when others =>
         return Unknown_Int;
   end Named_Number_Value;

   function Integer_Value_Unwrapped  --  adalang-analyzer: ignore Cyclomatic_Complexity
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State := Empty_Flow_State) return Abstract_Int
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return Unknown_Int;
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Int_Literal =>
            declare
               Parsed : Long_Long_Integer := 0;
            begin
               if Numeric_Literals.Parse_Integer_Text
                    (Ada_Text.Node_Text (Node), Parsed)
               then
                  return Known_Int (Parsed);
               else
                  return Unknown_Int;
               end if;
            end;

         when Libadalang.Common.Ada_Identifier =>
            declare
               Held : constant Abstract_Int :=
                 Flow_Lookup
                   (State,
                    Libadalang.Analysis.Ada_Node
                      (Node.As_Name.P_Referenced_Defining_Name));
            begin
               if Held.Known then
                  return Held;
               end if;
               --  State holds no named number.
               return Named_Number_Value (Node);
            end;

         when Libadalang.Common.Ada_Dotted_Name =>
            --  "Pkg.Number"; an object so named was looked up before.
            return Named_Number_Value (Node);

         when Libadalang.Common.Ada_Attribute_Ref =>
            --  T'Size, where T is named outright: T'Base is another
            --  subtype, and the size of an object is the target's affair.
            declare
               Attr : constant Libadalang.Analysis.Attribute_Ref :=
                 Node.As_Attribute_Ref;
               Decl : Libadalang.Analysis.Basic_Decl;
            begin
               if Text_Utils.Normalize_Rule_Name
                    (Ada_Text.Node_Text (Attr.F_Attribute)) /= "size"
                 or else Attr.F_Prefix.Kind not in
                   Libadalang.Common.Ada_Identifier
                     | Libadalang.Common.Ada_Dotted_Name
                 or else
                   (not Libadalang.Analysis.Is_Null (Attr.F_Args)
                    and then Attr.F_Args.Children_Count > 0)
               then
                  return Unknown_Int;
               end if;

               Decl := Attr.F_Prefix.P_Referenced_Decl;
               if Libadalang.Analysis.Is_Null (Decl)
                 or else Decl.Kind not in Libadalang.Common.Ada_Base_Type_Decl
               then
                  return Unknown_Int;
               end if;
               return Type_Size (Decl.As_Base_Type_Decl);
            end;

         when Libadalang.Common.Ada_Paren_Expr =>
            return Integer_Value (Node.As_Paren_Expr.F_Expr, State);

         when Libadalang.Common.Ada_Qual_Expr =>
            return Integer_Value (Node.As_Qual_Expr.F_Suffix, State);

         when Libadalang.Common.Ada_Un_Op =>
            declare
               Expr  : constant Libadalang.Analysis.Un_Op := Node.As_Un_Op;
               Value : constant Abstract_Int :=
                 Integer_Value (Expr.F_Expr, State);
            begin
               if not Value.Known then
                  return Unknown_Int;
               end if;

               case Expr.F_Op is
                  when Libadalang.Common.Ada_Op_Plus =>
                     return Value;
                  when Libadalang.Common.Ada_Op_Minus =>
                     if Value.Value = Long_Long_Integer'First then
                        return Unknown_Int;
                     else
                        return Known_Int (-Value.Value);
                     end if;
                  when Libadalang.Common.Ada_Op_Abs =>
                     if Value.Value = Long_Long_Integer'First then
                        return Unknown_Int;
                     elsif Value.Value < 0 then
                        return Known_Int (-Value.Value);
                     else
                        return Value;
                     end if;
                  when others =>
                     return Unknown_Int;
               end case;
            end;

         when Libadalang.Common.Ada_Bin_Op_Range =>
            declare
               Expr  : constant Libadalang.Analysis.Bin_Op := Node.As_Bin_Op;
               Left  : constant Abstract_Int :=
                 Integer_Value (Expr.F_Left, State);
               Right : constant Abstract_Int :=
                 Integer_Value (Expr.F_Right, State);
            begin
               if not Left.Known or else not Right.Known then
                  return Unknown_Int;
               end if;

               case Expr.F_Op is
                  when Libadalang.Common.Ada_Op_Plus =>
                     return Safe_Add (Left.Value, Right.Value);
                  when Libadalang.Common.Ada_Op_Minus =>
                     return Safe_Sub (Left.Value, Right.Value);
                  when Libadalang.Common.Ada_Op_Mult =>
                     return Safe_Mul (Left.Value, Right.Value);
                  when Libadalang.Common.Ada_Op_Div =>
                     if Right.Value = 0 then
                        return Unknown_Int;
                     else
                        return Known_Int (Left.Value / Right.Value);
                     end if;
                  when Libadalang.Common.Ada_Op_Mod =>
                     if Right.Value = 0 then
                        return Unknown_Int;
                     else
                        return Known_Int (Left.Value mod Right.Value);
                     end if;
                  when Libadalang.Common.Ada_Op_Rem =>
                     if Right.Value = 0 then
                        return Unknown_Int;
                     else
                        return Known_Int (Left.Value rem Right.Value);
                     end if;
                  when Libadalang.Common.Ada_Op_Pow =>
                     return Safe_Pow (Left.Value, Right.Value);
                  when others =>
                     return Unknown_Int;
               end case;
            end;

         when Libadalang.Common.Ada_If_Expr =>
            declare
               If_Node : constant Libadalang.Analysis.If_Expr :=
                 Node.As_If_Expr;

               --  Evaluates the elsif/else chain starting at Index, mirroring
               --  Interpret_Else_Chain's statement-level logic for the
               --  expression form of if/elsif/else.
               function Elsif_Value (Index : Positive) return Abstract_Int is
               begin
                  if Index > If_Node.F_Alternatives.Children_Count then
                     return Integer_Value (If_Node.F_Else_Expr, State);
                  end if;

                  declare
                     Alt  : constant Libadalang.Analysis.Elsif_Expr_Part :=
                       If_Node.F_Alternatives.Child (Index)
                         .As_Elsif_Expr_Part;
                     Cond : constant Abstract_Bool :=
                       Boolean_Value (Alt.F_Cond_Expr, State);
                  begin
                     if Cond = Bool_True then
                        return Integer_Value (Alt.F_Then_Expr, State);
                     elsif Cond = Bool_False then
                        return Elsif_Value (Index + 1);
                     else
                        return Unknown_Int;
                     end if;
                  end;
               end Elsif_Value;

               Cond : constant Abstract_Bool :=
                 Boolean_Value (If_Node.F_Cond_Expr, State);
            begin
               if Cond = Bool_True then
                  return Integer_Value (If_Node.F_Then_Expr, State);
               elsif Cond = Bool_False then
                  return Elsif_Value (1);
               else
                  return Unknown_Int;
               end if;
            end;

         when others =>
            return Unknown_Int;
      end case;
   exception
      when others =>
         return Unknown_Int;
   end Integer_Value_Unwrapped;

   Component_Subtypes_Hold : Boolean := False;

   procedure Assume_Component_Subtypes (Enabled : Boolean) is
   begin
      Component_Subtypes_Hold := Enabled;
   end Assume_Component_Subtypes;

   function Origin_Of_Operator
     (Node : Libadalang.Analysis.Ada_Node'Class) return Operator_Origin
   is
      Operator : Libadalang.Analysis.Op;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return Predefined;
      elsif Node.Kind = Libadalang.Common.Ada_Un_Op then
         Operator := Node.As_Un_Op.F_Op;
      elsif Node.Kind in Libadalang.Common.Ada_Bin_Op_Range then
         Operator := Node.As_Bin_Op.F_Op;
      else
         return Predefined;
      end if;

      if Operator.Kind in Libadalang.Common.Ada_Op_And_Then
           | Libadalang.Common.Ada_Op_Or_Else
           | Libadalang.Common.Ada_Op_Double_Dot
           | Libadalang.Common.Ada_Op_In
           | Libadalang.Common.Ada_Op_Not_In
      then
         return Predefined;
      end if;

      --  A predefined operator of a declared type resolves to no
      --  declaration, one of a universal type to a synthetic one. An
      --  abstract function is not what is called: the declaration that
      --  hides a predefined operator in this way was taken for the
      --  function that is.
      declare
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Operator.P_Referenced_Decl;
      begin
         if Libadalang.Analysis.Is_Null (Decl)
           or else Decl.P_Is_Predefined_Operator
         then
            return Predefined;
         elsif Decl.Kind = Libadalang.Common.Ada_Abstract_Subp_Decl then
            return Unresolved;
         end if;
         return Declared;
      end;
   exception
      when others =>
         return Unresolved;
   end Origin_Of_Operator;

   --  The same declaration, whatever instance it is seen through: two
   --  operators are told apart by the types of their operands, and an
   --  operand and a formal of one generic name its types in the same words.
   function Same_Type
     (Left, Right : Libadalang.Analysis.Base_Type_Decl) return Boolean
   is
      use type Libadalang.Analysis.Analysis_Unit;
      use type Langkit_Support.Slocs.Source_Location;
   begin
      if Libadalang.Analysis.Is_Null (Left)
        or else Libadalang.Analysis.Is_Null (Right)
      then
         return False;
      end if;
      declare
         Left_Type  : constant Libadalang.Analysis.Base_Type_Decl :=
           Left.P_Canonical_Type;
         Right_Type : constant Libadalang.Analysis.Base_Type_Decl :=
           Right.P_Canonical_Type;
      begin
         return Left_Type.Unit = Right_Type.Unit
           and then Langkit_Support.Slocs.Start_Sloc (Left_Type.Sloc_Range)
                    = Langkit_Support.Slocs.Start_Sloc
                        (Right_Type.Sloc_Range);
      end;
   end Same_Type;

   function Callee_Of
     (Node       : Libadalang.Analysis.Ada_Node'Class;
      In_Context : Boolean) return Libadalang.Analysis.Basic_Decl;

   function Return_Type
     (Decl : Libadalang.Analysis.Basic_Decl)
      return Libadalang.Analysis.Base_Type_Decl
   is
     (if Libadalang.Analysis.Is_Null (Decl)
        or else Libadalang.Analysis.Is_Null (Decl.P_Subp_Spec_Or_Null)
      then Libadalang.Analysis.No_Base_Type_Decl
      else Decl.P_Subp_Spec_Or_Null.P_Return_Type);

   function Bare (Operand : Libadalang.Analysis.Expr)
      return Libadalang.Analysis.Expr
   is
      Result : Libadalang.Analysis.Expr := Operand;
   begin
      while not Libadalang.Analysis.Is_Null (Result)
        and then Result.Kind = Libadalang.Common.Ada_Paren_Expr
      loop
         Result := Result.As_Paren_Expr.F_Expr;
      end loop;
      return Result;
   end Bare;

   --  A literal or a named number has every integer type.
   function Universal (Operand : Libadalang.Analysis.Expr) return Boolean is
      Item : constant Libadalang.Analysis.Expr := Bare (Operand);
   begin
      if Item.Kind = Libadalang.Common.Ada_Int_Literal then
         return True;
      elsif Item.Kind in Libadalang.Common.Ada_Name then
         declare
            Decl : constant Libadalang.Analysis.Basic_Decl :=
              Item.As_Name.P_Referenced_Decl;
         begin
            return not Libadalang.Analysis.Is_Null (Decl)
              and then Decl.Kind = Libadalang.Common.Ada_Number_Decl;
         end;
      end if;
      return False;
   end Universal;

   --  The type of Operand: where it is an operation whose function
   --  Libadalang does not settle, the result type of the function it calls
   --  (Libadalang's type is that of the function it settles on instead).
   function Operand_Type (Operand : Libadalang.Analysis.Expr)
      return Libadalang.Analysis.Base_Type_Decl
   is
      Item : constant Libadalang.Analysis.Expr := Bare (Operand);
   begin
      if Item.Kind in Libadalang.Common.Ada_Un_Op
                    | Libadalang.Common.Ada_Bin_Op_Range
        and then Origin_Of_Operator (Item) = Unresolved
      then
         return Return_Type (Callee_Of (Item, In_Context => False));
      end if;
      return Item.P_Expression_Type;
   end Operand_Type;

   Max_Operator_Formals : constant := 2;
   type Formal_Type_Array is array (Positive range <>)
     of Libadalang.Analysis.Base_Type_Decl;

   --  The type of each formal of the subprogram Spec specifies, one for
   --  each name ("Left, Right : T" is two); empty for none, or for more
   --  than an operator takes.
   function Operator_Formal_Types
     (Spec : Libadalang.Analysis.Base_Subp_Spec)
     return Formal_Type_Array
   is
      Result : Formal_Type_Array (1 .. Max_Operator_Formals);
      Count  : Natural := 0;
   begin
      for Formal of Spec.P_Abstract_Formal_Params loop
         for Name of Formal.P_Defining_Names loop
            pragma Unreferenced (Name);
            if Count = Max_Operator_Formals then
               return Result (1 .. 0);
            end if;
            Count := Count + 1;
            Result (Count) := Formal.P_Formal_Type;
         end loop;
      end loop;
      return Result (1 .. Count);
   end Operator_Formal_Types;

   function Callee_Of
     (Node       : Libadalang.Analysis.Ada_Node'Class;
      In_Context : Boolean) return Libadalang.Analysis.Basic_Decl
   is
      use type Libadalang.Analysis.Analysis_Unit;
      use type Langkit_Support.Slocs.Source_Location;

      Max_Candidates : constant := 8;

      Operator   : Libadalang.Analysis.Op;
      Operands   : array (1 .. 2) of Libadalang.Analysis.Expr;
      Types      : array (1 .. 2) of Libadalang.Analysis.Base_Type_Decl;
      Count      : Natural;
      Candidates : array (1 .. Max_Candidates)
        of Libadalang.Analysis.Basic_Decl;
      Found      : Natural := 0;

      --  Whether Decl is a function whose formals take the operands.
      function Takes_Operands
        (Decl : Libadalang.Analysis.Basic_Decl) return Boolean
      is
         Spec : constant Libadalang.Analysis.Base_Subp_Spec :=
           Decl.P_Subp_Spec_Or_Null;
      begin
         if Libadalang.Analysis.Is_Null (Spec)
           or else Libadalang.Analysis.Is_Null (Spec.P_Return_Type)
         then
            return False;
         end if;
         declare
            Formals : constant Formal_Type_Array :=
              Operator_Formal_Types (Spec);
         begin
            if Formals'Length /= Count then
               return False;
            end if;
            for Position in 1 .. Count loop
               declare
                  Formal_Type : constant Libadalang.Analysis.Base_Type_Decl :=
                    Formals (Position);
               begin
                  if Libadalang.Analysis.Is_Null (Formal_Type) then
                     return False;
                  elsif Universal (Operands (Position)) then
                     if not Formal_Type.P_Is_Int_Type then
                        return False;
                     end if;
                  elsif not Same_Type (Types (Position), Formal_Type) then
                     return False;
                  end if;
               end;
            end loop;
            return True;
         end;
      end Takes_Operands;

      --  Whether Left and Right have the same formal and result types:
      --  then one hides the other.
      function Homographs
        (Left, Right : Libadalang.Analysis.Basic_Decl) return Boolean
      is
         Left_Spec  : constant Libadalang.Analysis.Base_Subp_Spec :=
           Left.P_Subp_Spec_Or_Null;
         Right_Spec : constant Libadalang.Analysis.Base_Subp_Spec :=
           Right.P_Subp_Spec_Or_Null;
      begin
         if Libadalang.Analysis.Is_Null (Left_Spec)
           or else Libadalang.Analysis.Is_Null (Right_Spec)
           or else not Same_Type
             (Left_Spec.P_Return_Type, Right_Spec.P_Return_Type)
         then
            return False;
         end if;
         declare
            Left_Formals  : constant Formal_Type_Array :=
              Operator_Formal_Types (Left_Spec);
            Right_Formals : constant Formal_Type_Array :=
              Operator_Formal_Types (Right_Spec);
         begin
            if Left_Formals'Length = 0
              or else Left_Formals'Length /= Right_Formals'Length
            then
               return False;
            end if;
            for Position in Left_Formals'Range loop
               if not Same_Type
                 (Left_Formals (Position), Right_Formals (Position))
               then
                  return False;
               end if;
            end loop;
            return True;
         end;
      end Homographs;

      function Same_Decl (Left, Right : Libadalang.Analysis.Ada_Node'Class)
         return Boolean
      is
        (Left.Unit = Right.Unit
         and then Langkit_Support.Slocs.Start_Sloc (Left.Sloc_Range)
                  = Langkit_Support.Slocs.Start_Sloc (Right.Sloc_Range));

      --  The type the operation is expected to have, where it is an
      --  operand of another whose other operand has a type of its own, or
      --  a bound of a range, whose other bound has its type;
      --  No_Base_Type_Decl elsewhere.
      function Expected return Libadalang.Analysis.Base_Type_Decl is
         Parent : Libadalang.Analysis.Ada_Node := Node.Parent;
         Child  : Libadalang.Analysis.Ada_Node := Node.As_Ada_Node;
      begin
         while not Libadalang.Analysis.Is_Null (Parent)
           and then Parent.Kind = Libadalang.Common.Ada_Paren_Expr
         loop
            Child := Parent;
            Parent := Parent.Parent;
         end loop;
         if Libadalang.Analysis.Is_Null (Parent)
           or else Parent.Kind not in Libadalang.Common.Ada_Bin_Op_Range
           or else Parent.As_Bin_Op.F_Op.Kind in
             Libadalang.Common.Ada_Op_And_Then
             | Libadalang.Common.Ada_Op_Or_Else
             | Libadalang.Common.Ada_Op_And
             | Libadalang.Common.Ada_Op_Or
             | Libadalang.Common.Ada_Op_Xor
             | Libadalang.Common.Ada_Op_In
             | Libadalang.Common.Ada_Op_Not_In
         then
            return Libadalang.Analysis.No_Base_Type_Decl;
         end if;
         declare
            Other : constant Libadalang.Analysis.Expr :=
              (if Libadalang.Analysis."="
                    (Child, Parent.As_Bin_Op.F_Left.As_Ada_Node)
               then Parent.As_Bin_Op.F_Right
               else Parent.As_Bin_Op.F_Left);
         begin
            if Universal (Other) then
               return Libadalang.Analysis.No_Base_Type_Decl;
            end if;
            return Operand_Type (Other);
         end;
      end Expected;
   begin
      if Origin_Of_Operator (Node) = Predefined then
         return Libadalang.Analysis.No_Basic_Decl;
      elsif Origin_Of_Operator (Node) = Declared then
         return Libadalang.Analysis.Op'
           (if Node.Kind = Libadalang.Common.Ada_Un_Op
            then Node.As_Un_Op.F_Op
            else Node.As_Bin_Op.F_Op).P_Referenced_Decl;
      end if;

      if Node.Kind = Libadalang.Common.Ada_Un_Op then
         Operator := Node.As_Un_Op.F_Op;
         Operands (1) := Node.As_Un_Op.F_Expr;
         Count := 1;
      elsif Node.Kind in Libadalang.Common.Ada_Bin_Op_Range then
         Operator := Node.As_Bin_Op.F_Op;
         Operands (1) := Node.As_Bin_Op.F_Left;
         Operands (2) := Node.As_Bin_Op.F_Right;
         Count := 2;
      else
         return Libadalang.Analysis.No_Basic_Decl;
      end if;
      for Position in 1 .. Count loop
         if not Universal (Operands (Position)) then
            Types (Position) := Operand_Type (Operands (Position));
            if Libadalang.Analysis.Is_Null (Types (Position)) then
               return Libadalang.Analysis.No_Basic_Decl;
            end if;
         end if;
      end loop;

      --  Libadalang resolves an operator to the abstract function that
      --  hides a predefined one even where another function of the symbol
      --  takes the operands, and an abstract subprogram is never what a
      --  call calls (RM 3.9.3(7)). What is called is then the function of
      --  the symbol in scope that takes the operands, neither abstract nor
      --  hidden by an abstract one -- of the type the context expects,
      --  where more than one does -- and none is known where that does not
      --  leave exactly one.
      declare
         Elements : constant Libadalang.Analysis.Ada_Node_Array :=
           Operator.P_All_Env_Elements (Seq => False);
      begin
         for Element of Elements loop
            if Element.Kind in Libadalang.Common.Ada_Basic_Decl
              and then Element.Kind /= Libadalang.Common.Ada_Abstract_Subp_Decl
              and then Takes_Operands (Element.As_Basic_Decl)
            then
               declare
                  Hidden : Boolean := False;
               begin
                  for Other of Elements loop
                     if Other.Kind = Libadalang.Common.Ada_Abstract_Subp_Decl
                       and then Homographs
                         (Element.As_Basic_Decl, Other.As_Basic_Decl)
                     then
                        Hidden := True;
                     end if;
                  end loop;
                  for Index in 1 .. Found loop
                     Hidden := Hidden
                       or else Same_Decl (Candidates (Index), Element);
                  end loop;
                  if not Hidden then
                     if Found = Max_Candidates then
                        return Libadalang.Analysis.No_Basic_Decl;
                     end if;
                     Found := Found + 1;
                     Candidates (Found) := Element.As_Basic_Decl;
                  end if;
               end;
            end if;
         end loop;
      end;

      if Found > 1 and then In_Context then
         declare
            Wanted : constant Libadalang.Analysis.Base_Type_Decl := Expected;
            Kept   : Natural := 0;
         begin
            if not Libadalang.Analysis.Is_Null (Wanted) then
               for Index in 1 .. Found loop
                  if Same_Type (Return_Type (Candidates (Index)), Wanted) then
                     Kept := Kept + 1;
                     Candidates (Kept) := Candidates (Index);
                  end if;
               end loop;
               Found := Kept;
            end if;
         end;
      end if;

      return
        (if Found = 1 then Candidates (1)
         else Libadalang.Analysis.No_Basic_Decl);
   exception
      when others =>
         return Libadalang.Analysis.No_Basic_Decl;
   end Callee_Of;

   function Operator_Callee
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Basic_Decl
   is (Callee_Of (Node, In_Context => True));

   --  GNAT analyzes again, in each instance, an operation that is the
   --  operand of a type conversion and whose two operands are of one generic
   --  formal type: there it calls the predefined operator of the actual,
   --  which the generic hides behind an abstract function ("Natural (I - L)"
   --  in the RecordFlux operations, where "R - L > 0" calls the function
   --  that takes two Index and returns a Length).
   function Predefined_In_Instances
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      use type Libadalang.Common.Call_Expr_Kind;
      Parent : Libadalang.Analysis.Ada_Node := Node.Parent;
   begin
      if Node.Kind not in Libadalang.Common.Ada_Bin_Op_Range then
         return False;
      end if;
      while not Libadalang.Analysis.Is_Null (Parent)
        and then Parent.Kind = Libadalang.Common.Ada_Paren_Expr
      loop
         Parent := Parent.Parent;
      end loop;
      if Libadalang.Analysis.Is_Null (Parent)
        or else Parent.Kind /= Libadalang.Common.Ada_Param_Assoc
        or else Libadalang.Analysis.Is_Null (Parent.Parent)
        or else Libadalang.Analysis.Is_Null (Parent.Parent.Parent)
        or else Parent.Parent.Parent.Kind /= Libadalang.Common.Ada_Call_Expr
        or else Parent.Parent.Parent.As_Call_Expr.P_Kind /=
                  Libadalang.Common.Type_Conversion
      then
         return False;
      end if;
      declare
         Left  : constant Libadalang.Analysis.Expr :=
           Bare (Node.As_Bin_Op.F_Left);
         Right : constant Libadalang.Analysis.Expr :=
           Bare (Node.As_Bin_Op.F_Right);
         Left_Type : Libadalang.Analysis.Base_Type_Decl;
      begin
         if Universal (Left) or else Universal (Right) then
            return False;
         end if;
         Left_Type := Left.P_Expression_Type;
         return Same_Type (Left_Type, Right.P_Expression_Type)
           and then Left_Type.P_Canonical_Type.Parent.Kind =
                      Libadalang.Common.Ada_Generic_Formal_Type_Decl;
      end;
   exception
      when others =>
         return False;
   end Predefined_In_Instances;

   function Calls_Declared_Function
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Origin : constant Operator_Origin := Origin_Of_Operator (Node);
   begin
      if Origin /= Unresolved then
         return Origin = Declared;
      elsif Predefined_In_Instances (Node) then
         return False;
      end if;
      declare
         Callee : constant Libadalang.Analysis.Basic_Decl :=
           Operator_Callee (Node);
      begin
         return not Libadalang.Analysis.Is_Null (Callee)
           and then not Callee.P_Is_Predefined_Operator;
      end;
   exception
      when others =>
         return False;
   end Calls_Declared_Function;

   function Integer_Value
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State := Empty_Flow_State) return Abstract_Int
   is
      Target : constant Libadalang.Analysis.Ada_Node :=
        Tracked_Expanded_Name (Node, State);
      Result : constant Abstract_Int :=
        (if Is_User_Operator (Node) then Unknown_Int
         elsif Libadalang.Analysis.Is_Null (Target)
         then Integer_Value_Unwrapped (Node, State)
         else Integer_Value_Unwrapped (Target, State));
   begin
      if not Result.Known
        or else Node.Kind not in Libadalang.Common.Ada_Un_Op
                               | Libadalang.Common.Ada_Bin_Op_Range
      then
         return Result;
      end if;

      declare
         Modular : constant Modular_Info := Modular_Type_Of (Node);
      begin
         if not Modular.Is_Modular then
            return Result;
         elsif Modular.Modulus.Known then
            return Known_Int (Result.Value mod Modular.Modulus.Value);
         end if;
         return Unknown_Int;
      end;
   end Integer_Value;

   --  True when Text, a real literal, is exactly Value, 0 or 1. Told from
   --  its digits: the value a floating-point type holds is 0.0 for
   --  "1.0E-400" and 1.0 for "1.000_000_000_000_000_000_1", and neither is
   --  ("X / 1.0e-20" is no division by zero, "X + 1.0E-161" no identity;
   --  FP-215). "10.0E-1" is not taken for one.
   function Is_Exact_Real (Text : String; Value : Character) return Boolean
   is
      Digit_Text : constant String :=
        Ada.Characters.Handling.To_Lower
          (Numeric_Literals.Strip_Underscores (Text));
      Open  : constant Natural := Ada.Strings.Fixed.Index (Digit_Text, "#");
      Close : constant Natural :=
        (if Open = 0 then 0
         else Ada.Strings.Fixed.Index
                (Digit_Text (Open + 1 .. Digit_Text'Last), "#"));
      --  The digits are between the number signs of a based literal, and
      --  before the exponent of a decimal one.
      First : constant Positive :=
        (if Open = 0 then Digit_Text'First else Open + 1);
      After : constant Natural :=
        (if Open = 0 then Ada.Strings.Fixed.Index (Digit_Text, "e")
         else Close);
      Last  : constant Natural :=
        (if After = 0 then Digit_Text'Last else After - 1);
      Point : constant Natural :=
        Ada.Strings.Fixed.Index (Digit_Text (First .. Last), ".");
   begin
      if Point <= First or else (Open /= 0 and then Close = 0) then
         return False;
      end if;
      return Digit_Text (Point - 1) = Value
        and then (for all Char of Digit_Text (First .. Point - 2) =>
                    Char = '0')
        and then (for all Char of Digit_Text (Point + 1 .. Last) =>
                    Char = '0')
        and then
          (Value = '0'
           or else After = 0
           or else (for all Char of
                      Digit_Text (After + 1 .. Digit_Text'Last) =>
                        Char not in '1' .. '9'));
   end Is_Exact_Real;

   function Is_Static_Zero
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Int_Value : constant Abstract_Int := Integer_Value (Node);
   begin
      if Int_Value.Known then
         return Int_Value.Value = 0;
      end if;

      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Real_Literal =>
            return Is_Exact_Real (Ada_Text.Node_Text (Node), '0');

         when Libadalang.Common.Ada_Paren_Expr =>
            return Is_Static_Zero (Node.As_Paren_Expr.F_Expr);

         when Libadalang.Common.Ada_Qual_Expr =>
            return Is_Static_Zero (Node.As_Qual_Expr.F_Suffix);

         when Libadalang.Common.Ada_Un_Op =>
            return Is_Static_Zero (Node.As_Un_Op.F_Expr);

         when others =>
            return False;
      end case;
   end Is_Static_Zero;

   function Is_Static_One
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Value : constant Abstract_Int := Integer_Value (Node);
   begin
      if Value.Known then
         return Value.Value = 1;
      end if;

      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind /= Libadalang.Common.Ada_Real_Literal
      then
         return False;
      end if;

      return Is_Exact_Real (Ada_Text.Node_Text (Node), '1');
   end Is_Static_One;

   function Is_Null_Literal
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Null_Literal =>
            return True;
         when Libadalang.Common.Ada_Paren_Expr =>
            return Is_Null_Literal (Node.As_Paren_Expr.F_Expr);
         when Libadalang.Common.Ada_Qual_Expr =>
            return Is_Null_Literal (Node.As_Qual_Expr.F_Suffix);
         when others =>
            return False;
      end case;
   end Is_Null_Literal;

   function Is_Boolean_Literal
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind /= Libadalang.Common.Ada_Identifier
      then
         return False;
      end if;

      declare
         Text : constant String :=
           Text_Utils.Normalize_Rule_Name (Ada_Text.Node_Text (Node));
      begin
         if Text /= "true" and then Text /= "false" then
            return False;
         end if;
      end;

      --  The name is the literal unless it is seen to be something else.
      --  Where the expression does not resolve, the first declaration of
      --  that name in sight is taken, which is the one that hides the
      --  literal when one does.
      declare
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Node.As_Name.P_Referenced_Decl (Imprecise_Fallback => True);
      begin
         return Libadalang.Analysis.Is_Null (Decl)
           or else Decl.Kind in Libadalang.Common.Ada_Enum_Literal_Decl
                              | Libadalang.Common.Ada_Synthetic_Char_Enum_Lit;
      end;
   exception
      when others =>
         --  Nothing says what it names.
         return False;
   end Is_Boolean_Literal;

   function Compare_Integers
     (Op   : Libadalang.Common.Ada_Node_Kind_Type;
      Left : Abstract_Int; Right : Abstract_Int) return Abstract_Bool
   is
   begin
      if not Left.Known or else not Right.Known then
         return Bool_Unknown;
      end if;

      case Op is
         when Libadalang.Common.Ada_Op_Eq =>
            return Bool_From (Left.Value = Right.Value);
         when Libadalang.Common.Ada_Op_Neq =>
            return Bool_From (Left.Value /= Right.Value);
         when Libadalang.Common.Ada_Op_Lt =>
            return Bool_From (Left.Value < Right.Value);
         when Libadalang.Common.Ada_Op_Lte =>
            return Bool_From (Left.Value <= Right.Value);
         when Libadalang.Common.Ada_Op_Gt =>
            return Bool_From (Left.Value > Right.Value);
         when Libadalang.Common.Ada_Op_Gte =>
            return Bool_From (Left.Value >= Right.Value);
         when others =>
            return Bool_Unknown;
      end case;
   end Compare_Integers;

   function Range_Value_Unwrapped
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State) return Abstract_Range
   is
      function From_Endpoints
        (Low, High : Abstract_Int) return Abstract_Range
      is
      begin
         if Low.Known and then High.Known and then Low.Value <= High.Value then
            return
              (Has_Low => True, Low => Low.Value,
               Has_High => True, High => High.Value);
         end if;
         return Unknown_Range;
      end From_Endpoints;

      function Safe_Divide
        (Left, Right : Long_Long_Integer) return Abstract_Int
      is
      begin
         if Right = 0
           or else
             (Left = Long_Long_Integer'First and then Right = -1)
         then
            return Unknown_Int;
         end if;
         return Known_Int (Left / Right);
      end Safe_Divide;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return Unknown_Range;
      end if;

      if Node.Kind = Libadalang.Common.Ada_Identifier then
         declare
            Held : constant Abstract_Range :=
              Flow_Range_Lookup
                (State,
                 Libadalang.Analysis.Ada_Node
                   (Node.As_Name.P_Referenced_Defining_Name));
         begin
            if Held.Has_Low and then Held.Has_High then
               return Held;
            end if;

            --  A name whose value is known lies nowhere else: a named
            --  number is no object, and no state has a range for it.
            declare
               Value : constant Abstract_Int := Integer_Value (Node, State);
            begin
               return (if Value.Known then Range_From_Int (Value) else Held);
            end;
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Paren_Expr then
         return Range_Value (Node.As_Paren_Expr.F_Expr, State);
      elsif Node.Kind = Libadalang.Common.Ada_Qual_Expr then
         return Range_Value (Node.As_Qual_Expr.F_Suffix, State);
      elsif Component_Subtypes_Hold
        and then Node.Kind = Libadalang.Common.Ada_Call_Expr
        and then Libadalang.Common."="
                   (Node.As_Call_Expr.P_Kind, Libadalang.Common.Array_Index)
      then
         --  An element of an array, at whatever index, is a value of the
         --  subtype of the array's components.
         declare
            Value : constant Abstract_Int := Integer_Value (Node, State);
         begin
            return
              (if Value.Known then Range_From_Int (Value)
               else Type_Range (Node.As_Expr.P_Expression_Type, State));
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Un_Op then
         declare
            Expr  : constant Libadalang.Analysis.Un_Op := Node.As_Un_Op;
            Value : constant Abstract_Range :=
              Range_Value (Expr.F_Expr, State);
         begin
            if Expr.F_Op = Libadalang.Common.Ada_Op_Plus then
               return Value;
            elsif Expr.F_Op = Libadalang.Common.Ada_Op_Minus
              and then Value.Has_Low
              and then Value.Has_High
              and then Value.Low /= Long_Long_Integer'First
              and then Value.High /= Long_Long_Integer'First
            then
               return
                 (Has_Low => True, Low => -Value.High,
                  Has_High => True, High => -Value.Low);
            end if;
            return Unknown_Range;
         end;
      elsif Node.Kind in Libadalang.Common.Ada_Bin_Op_Range then
         declare
            Expr  : constant Libadalang.Analysis.Bin_Op := Node.As_Bin_Op;
            Left  : constant Abstract_Range :=
              Range_Value (Expr.F_Left, State);
            Right : constant Abstract_Range :=
              Range_Value (Expr.F_Right, State);
         begin
            if not Left.Has_Low
              or else not Left.Has_High
              or else not Right.Has_Low
              or else not Right.Has_High
            then
               return Range_From_Int (Integer_Value (Node, State));
            end if;

            case Expr.F_Op is
               when Libadalang.Common.Ada_Op_Plus =>
                  return From_Endpoints
                    (Safe_Add (Left.Low, Right.Low),
                     Safe_Add (Left.High, Right.High));

               when Libadalang.Common.Ada_Op_Minus =>
                  return From_Endpoints
                    (Safe_Sub (Left.Low, Right.High),
                     Safe_Sub (Left.High, Right.Low));

               when Libadalang.Common.Ada_Op_Mult =>
                  declare
                     P1 : constant Abstract_Int :=
                       Safe_Mul (Left.Low, Right.Low);
                     P2 : constant Abstract_Int :=
                       Safe_Mul (Left.Low, Right.High);
                     P3 : constant Abstract_Int :=
                       Safe_Mul (Left.High, Right.Low);
                     P4 : constant Abstract_Int :=
                       Safe_Mul (Left.High, Right.High);
                  begin
                     if not P1.Known
                       or else not P2.Known
                       or else not P3.Known
                       or else not P4.Known
                     then
                        return Unknown_Range;
                     end if;
                     return
                       (Has_Low => True,
                        Low => Long_Long_Integer'Min
                          (Long_Long_Integer'Min (P1.Value, P2.Value),
                           Long_Long_Integer'Min (P3.Value, P4.Value)),
                        Has_High => True,
                        High => Long_Long_Integer'Max
                          (Long_Long_Integer'Max (P1.Value, P2.Value),
                           Long_Long_Integer'Max (P3.Value, P4.Value)));
                  end;

               when Libadalang.Common.Ada_Op_Div =>
                  if Right.Low <= 0 and then Right.High >= 0 then
                     return Unknown_Range;
                  end if;
                  declare
                     Q1 : constant Abstract_Int :=
                       Safe_Divide (Left.Low, Right.Low);
                     Q2 : constant Abstract_Int :=
                       Safe_Divide (Left.Low, Right.High);
                     Q3 : constant Abstract_Int :=
                       Safe_Divide (Left.High, Right.Low);
                     Q4 : constant Abstract_Int :=
                       Safe_Divide (Left.High, Right.High);
                  begin
                     if not Q1.Known
                       or else not Q2.Known
                       or else not Q3.Known
                       or else not Q4.Known
                     then
                        return Unknown_Range;
                     end if;
                     return
                       (Has_Low => True,
                        Low => Long_Long_Integer'Min
                          (Long_Long_Integer'Min (Q1.Value, Q2.Value),
                           Long_Long_Integer'Min (Q3.Value, Q4.Value)),
                        Has_High => True,
                        High => Long_Long_Integer'Max
                          (Long_Long_Integer'Max (Q1.Value, Q2.Value),
                           Long_Long_Integer'Max (Q3.Value, Q4.Value)));
                  end;

               when others =>
                  return Range_From_Int (Integer_Value (Node, State));
            end case;
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Attribute_Ref then
         declare
            Folded : constant Abstract_Int := Integer_Value (Node, State);
         begin
            --  Of a length that has no known value, what its type tells.
            return
              (if Folded.Known then Range_From_Int (Folded)
               else Length_Limits (Node.As_Attribute_Ref));
         end;
      else
         return Range_From_Int (Integer_Value (Node, State));
      end if;
   end Range_Value_Unwrapped;

   function Range_Value
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State) return Abstract_Range
   is
      Target : constant Libadalang.Analysis.Ada_Node :=
        Tracked_Expanded_Name (Node, State);
      Result : constant Abstract_Range :=
        (if Is_User_Operator (Node) then Unknown_Range
         elsif Libadalang.Analysis.Is_Null (Target)
         then Range_Value_Unwrapped (Node, State)
         else Range_Value_Unwrapped (Target, State));
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind not in Libadalang.Common.Ada_Un_Op
                               | Libadalang.Common.Ada_Bin_Op_Range
        or else Is_User_Operator (Node)
      then
         return Result;
      end if;

      declare
         Modular : constant Modular_Info := Modular_Type_Of (Node);
      begin
         if not Modular.Is_Modular
           or else
             (Result.Has_Low and then Result.Has_High
              and then Result.Low >= 0
              and then Modular.Modulus.Known
              and then Result.High < Modular.Modulus.Value)
         then
            return Result;
         elsif Modular.Modulus.Known then
            --  Somewhere in the computed interval the operation wraps, so
            --  only the type's own range is left.
            return
              (Has_Low => True, Low => 0,
               Has_High => True, High => Modular.Modulus.Value - 1);
         end if;
         return Unknown_Range;
      end;
   end Range_Value;

   function Compare_Range
     (Op   : Libadalang.Common.Ada_Node_Kind_Type;
      Left : Abstract_Range; Right : Abstract_Range) return Abstract_Bool
   is
   begin
      case Op is
         when Libadalang.Common.Ada_Op_Gt =>
            if Left.Has_Low and then Right.Has_High
              and then Left.Low > Right.High
            then
               return Bool_True;
            elsif Left.Has_High and then Right.Has_Low
              and then Left.High <= Right.Low
            then
               return Bool_False;
            else
               return Bool_Unknown;
            end if;

         when Libadalang.Common.Ada_Op_Gte =>
            if Left.Has_Low and then Right.Has_High
              and then Left.Low >= Right.High
            then
               return Bool_True;
            elsif Left.Has_High and then Right.Has_Low
              and then Left.High < Right.Low
            then
               return Bool_False;
            else
               return Bool_Unknown;
            end if;

         when Libadalang.Common.Ada_Op_Lt =>
            return Compare_Range (Libadalang.Common.Ada_Op_Gt, Right, Left);

         when Libadalang.Common.Ada_Op_Lte =>
            return Compare_Range (Libadalang.Common.Ada_Op_Gte, Right, Left);

         when Libadalang.Common.Ada_Op_Eq =>
            if (Left.Has_High and then Right.Has_Low
                and then Left.High < Right.Low)
              or else (Right.Has_High and then Left.Has_Low
                       and then Right.High < Left.Low)
            then
               return Bool_False;
            elsif Left.Has_Low and then Left.Has_High
              and then Right.Has_Low and then Right.Has_High
              and then Left.Low = Left.High
              and then Right.Low = Right.High
              and then Left.Low = Right.Low
            then
               --  Each side has one value, the same one.
               return Bool_True;
            else
               return Bool_Unknown;
            end if;

         when Libadalang.Common.Ada_Op_Neq =>
            return Not_Bool
              (Compare_Range (Libadalang.Common.Ada_Op_Eq, Left, Right));

         when others =>
            return Bool_Unknown;
      end case;
   end Compare_Range;

   function Initialized_Prefix_Object
     (Prefix : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Ada_Node
   is
      use Libadalang.Common;
      Current : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Prefix);
   begin
      loop
         if Libadalang.Analysis.Is_Null (Current) then
            return Libadalang.Analysis.No_Ada_Node;
         end if;
         case Current.Kind is
            when Ada_Call_Expr =>
               declare
                  Call : constant Libadalang.Analysis.Call_Expr :=
                    Current.As_Call_Expr;
                  Typ  : constant Libadalang.Analysis.Base_Type_Decl :=
                    Call.F_Name.P_Expression_Type;
               begin
                  if Call.P_Kind not in Array_Index | Array_Slice
                    or else Libadalang.Analysis.Is_Null (Typ)
                    or else Typ.P_Is_Access_Type
                  then
                     return Libadalang.Analysis.No_Ada_Node;
                  end if;
                  Current := Libadalang.Analysis.Ada_Node (Call.F_Name);
               end;
            when Ada_Dotted_Name =>
               if not Libadalang.Analysis.Is_Null
                        (Expanded_Name_Target (Current))
               then
                  Current := Expanded_Name_Target (Current);
               else
                  declare
                     Dotted : constant Libadalang.Analysis.Dotted_Name :=
                       Current.As_Dotted_Name;
                     Field  : constant Libadalang.Analysis.Basic_Decl :=
                       Dotted.F_Suffix.P_Referenced_Decl;
                     Typ    : constant Libadalang.Analysis.Base_Type_Decl :=
                       Dotted.F_Prefix.P_Expression_Type;
                  begin
                     if Libadalang.Analysis.Is_Null (Field)
                       or else Field.Kind not in
                         Ada_Component_Decl | Ada_Discriminant_Spec
                       or else Libadalang.Analysis.Is_Null (Typ)
                       or else Typ.P_Is_Access_Type
                     then
                        return Libadalang.Analysis.No_Ada_Node;
                     end if;
                     Current := Libadalang.Analysis.Ada_Node (Dotted.F_Prefix);
                  end;
               end if;
            when Ada_Identifier =>
               declare
                  Decl : constant Libadalang.Analysis.Basic_Decl :=
                    Current.As_Identifier.P_Referenced_Decl;
               begin
                  if not Libadalang.Analysis.Is_Null (Decl)
                    and then
                      (Decl.Kind = Ada_Param_Spec
                       or else
                         (Decl.Kind = Ada_Object_Decl
                          and then Libadalang.Analysis.Is_Null
                            (Decl.As_Object_Decl.F_Renaming_Clause)))
                  then
                     return Current;
                  end if;
                  return Libadalang.Analysis.No_Ada_Node;
               end;
            when others =>
               return Libadalang.Analysis.No_Ada_Node;
         end case;
      end loop;
   exception
      when others =>
         return Libadalang.Analysis.No_Ada_Node;
   end Initialized_Prefix_Object;

   function Boolean_Value  --  adalang-analyzer: ignore Cyclomatic_Complexity
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State := Empty_Flow_State) return Abstract_Bool
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) or else Is_User_Operator (Node)
      then
         return Bool_Unknown;
      elsif not Libadalang.Analysis.Is_Null
                  (Tracked_Expanded_Name (Node, State))
      then
         return Boolean_Value (Tracked_Expanded_Name (Node, State), State);
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Identifier =>
            declare
               Text : constant String :=
                 Text_Utils.Normalize_Rule_Name
                   (Langkit_Support.Text.To_UTF8
                      (Libadalang.Analysis.Text (Node)));
            begin
               if Text = "true" and then Is_Boolean_Literal (Node) then
                  return Bool_True;
               elsif Text = "false" and then Is_Boolean_Literal (Node) then
                  return Bool_False;
               else
                  return Flow_Bool_Lookup
                    (State,
                     Libadalang.Analysis.Ada_Node
                       (Node.As_Name.P_Referenced_Defining_Name));
               end if;
            end;

         when Libadalang.Common.Ada_Paren_Expr =>
            return Boolean_Value (Node.As_Paren_Expr.F_Expr, State);

         when Libadalang.Common.Ada_Attribute_Ref =>
            --  X'Initialized where the object X is a part of has a value
            --  in every part, as the state itself holds it.
            declare
               Ref    : constant Libadalang.Analysis.Attribute_Ref :=
                 Node.As_Attribute_Ref;
               Object : constant Libadalang.Analysis.Ada_Node :=
                 (if Text_Utils.Normalize_Rule_Name
                       (Ada_Text.Node_Text (Ref.F_Attribute)) = "initialized"
                    and then (Libadalang.Analysis.Is_Null (Ref.F_Args)
                              or else Ref.F_Args.Children_Count = 0)
                  then Initialized_Prefix_Object (Ref.F_Prefix)
                  else Libadalang.Analysis.No_Ada_Node);
            begin
               if not Libadalang.Analysis.Is_Null (Object)
                 and then Stored_Initialization
                   (State,
                    Libadalang.Analysis.Ada_Node
                      (Object.As_Name.P_Referenced_Defining_Name)) =
                   Bool_True
               then
                  return Bool_True;
               end if;
               return Bool_Unknown;
            end;

         when Libadalang.Common.Ada_Un_Op =>
            declare
               Expr : constant Libadalang.Analysis.Un_Op := Node.As_Un_Op;
            begin
               if Expr.F_Op = Libadalang.Common.Ada_Op_Not then
                  return Not_Bool (Boolean_Value (Expr.F_Expr, State));
               else
                  return Bool_Unknown;
               end if;
            end;

         when Libadalang.Common.Ada_Bin_Op_Range =>
            declare
               Expr  : constant Libadalang.Analysis.Bin_Op := Node.As_Bin_Op;
               Left  : constant Abstract_Bool :=
                 Boolean_Value (Expr.F_Left, State);
               Right : constant Abstract_Bool :=
                 Boolean_Value (Expr.F_Right, State);
               Op    : constant Libadalang.Common.Ada_Node_Kind_Type :=
                 Expr.F_Op;
            begin
               case Op is
                  when Libadalang.Common.Ada_Op_And
                     | Libadalang.Common.Ada_Op_And_Then =>
                     return And_Bool (Left, Right);
                  when Libadalang.Common.Ada_Op_Or
                     | Libadalang.Common.Ada_Op_Or_Else =>
                     return Or_Bool (Left, Right);
                  when Libadalang.Common.Ada_Op_Eq =>
                     declare
                        Bool_Result  : constant Abstract_Bool :=
                          Eq_Bool (Left, Right);
                        Int_Result   : constant Abstract_Bool :=
                          Compare_Integers
                            (Op, Integer_Value (Expr.F_Left, State),
                             Integer_Value (Expr.F_Right, State));
                        Range_Result : constant Abstract_Bool :=
                          Compare_Range
                            (Op, Range_Value (Expr.F_Left, State),
                             Range_Value (Expr.F_Right, State));
                     begin
                        if Bool_Result /= Bool_Unknown then
                           return Bool_Result;
                        elsif Int_Result /= Bool_Unknown then
                           return Int_Result;
                        elsif Range_Result /= Bool_Unknown then
                           return Range_Result;
                        elsif Is_Null_Literal (Expr.F_Left)
                          and then Is_Null_Literal (Expr.F_Right)
                        then
                           return Bool_True;
                        else
                           return Bool_Unknown;
                        end if;
                     end;
                  when Libadalang.Common.Ada_Op_Neq =>
                     declare
                        Bool_Result  : constant Abstract_Bool :=
                          Not_Bool (Eq_Bool (Left, Right));
                        Int_Result   : constant Abstract_Bool :=
                          Compare_Integers
                            (Op, Integer_Value (Expr.F_Left, State),
                             Integer_Value (Expr.F_Right, State));
                        Range_Result : constant Abstract_Bool :=
                          Compare_Range
                            (Op, Range_Value (Expr.F_Left, State),
                             Range_Value (Expr.F_Right, State));
                     begin
                        if Bool_Result /= Bool_Unknown then
                           return Bool_Result;
                        elsif Int_Result /= Bool_Unknown then
                           return Int_Result;
                        elsif Range_Result /= Bool_Unknown then
                           return Range_Result;
                        elsif Is_Null_Literal (Expr.F_Left)
                          and then Is_Null_Literal (Expr.F_Right)
                        then
                           return Bool_False;
                        else
                           return Bool_Unknown;
                        end if;
                     end;
                  when Libadalang.Common.Ada_Op_Xor =>
                     return Not_Bool (Eq_Bool (Left, Right));
                  when Libadalang.Common.Ada_Op_Lt
                     | Libadalang.Common.Ada_Op_Lte
                     | Libadalang.Common.Ada_Op_Gt
                     | Libadalang.Common.Ada_Op_Gte =>
                     declare
                        Int_Result : constant Abstract_Bool :=
                          Compare_Integers
                            (Op, Integer_Value (Expr.F_Left, State),
                             Integer_Value (Expr.F_Right, State));
                     begin
                        if Int_Result /= Bool_Unknown then
                           return Int_Result;
                        else
                           return Compare_Range
                             (Op, Range_Value (Expr.F_Left, State),
                              Range_Value (Expr.F_Right, State));
                        end if;
                     end;
                  when others =>
                     return Bool_Unknown;
               end case;
            end;

         when Libadalang.Common.Ada_Membership_Expr =>
            declare
               Expr      : constant Libadalang.Analysis.Membership_Expr :=
                 Node.As_Membership_Expr;
               Subject   : constant Abstract_Int :=
                 Integer_Value (Expr.F_Expr, State);
               Known_All : Boolean := True;
               Matches   : Boolean := False;
            begin
               if not Subject.Known then
                  return Bool_Unknown;
               end if;

               for I in 1 .. Expr.F_Membership_Exprs.Children_Count loop
                  declare
                     Alternative : constant Libadalang.Analysis.Ada_Node :=
                       Expr.F_Membership_Exprs.Child (I);
                  begin
                     if Alternative.Kind in Libadalang.Common.Ada_Bin_Op_Range
                       and then Alternative.As_Bin_Op.F_Op =
                         Libadalang.Common.Ada_Op_Double_Dot
                     then
                        declare
                           Left_Bound  : constant Abstract_Int :=
                             Integer_Value
                               (Alternative.As_Bin_Op.F_Left, State);
                           Right_Bound : constant Abstract_Int :=
                             Integer_Value
                               (Alternative.As_Bin_Op.F_Right, State);
                        begin
                           if Left_Bound.Known and then Right_Bound.Known then
                              Matches := Matches or else
                                (Subject.Value >= Left_Bound.Value
                                 and then Subject.Value <= Right_Bound.Value);
                           else
                              Known_All := False;
                           end if;
                        end;
                     else
                        declare
                           Value : constant Abstract_Int :=
                             Integer_Value (Alternative, State);
                        begin
                           if Value.Known then
                              Matches := Matches or else
                                Subject.Value = Value.Value;
                           else
                              Known_All := False;
                           end if;
                        end;
                     end if;
                  end;
               end loop;

               if not Known_All then
                  return Bool_Unknown;
               elsif Expr.F_Op = Libadalang.Common.Ada_Op_In then
                  return Bool_From (Matches);
               else
                  return Bool_From (not Matches);
               end if;
            end;

         when Libadalang.Common.Ada_If_Expr =>
            declare
               If_Node : constant Libadalang.Analysis.If_Expr :=
                 Node.As_If_Expr;

               --  Mirrors Integer_Value's Elsif_Value for the boolean case.
               function Elsif_Value (Index : Positive) return Abstract_Bool is
               begin
                  if Index > If_Node.F_Alternatives.Children_Count then
                     return Boolean_Value (If_Node.F_Else_Expr, State);
                  end if;

                  declare
                     Alt  : constant Libadalang.Analysis.Elsif_Expr_Part :=
                       If_Node.F_Alternatives.Child (Index)
                         .As_Elsif_Expr_Part;
                     Cond : constant Abstract_Bool :=
                       Boolean_Value (Alt.F_Cond_Expr, State);
                  begin
                     if Cond = Bool_True then
                        return Boolean_Value (Alt.F_Then_Expr, State);
                     elsif Cond = Bool_False then
                        return Elsif_Value (Index + 1);
                     else
                        return Bool_Unknown;
                     end if;
                  end;
               end Elsif_Value;

               Cond : constant Abstract_Bool :=
                 Boolean_Value (If_Node.F_Cond_Expr, State);
            begin
               if Cond = Bool_True then
                  return Boolean_Value (If_Node.F_Then_Expr, State);
               elsif Cond = Bool_False then
                  return Elsif_Value (1);
               else
                  return Bool_Unknown;
               end if;
            end;

         when others =>
            return Bool_Unknown;
      end case;
   exception
      when others =>
         return Bool_Unknown;
   end Boolean_Value;

   --  True when the name Node denotes a named number.
   function Is_Named_Number
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Decl : constant Libadalang.Analysis.Basic_Decl :=
        Node.As_Name.P_Referenced_Decl;
   begin
      return not Libadalang.Analysis.Is_Null (Decl)
        and then Decl.Kind = Libadalang.Common.Ada_Number_Decl;
   exception
      when others =>
         return False;
   end Is_Named_Number;

   --  True when a name in Node denotes a named number.
   function Names_Named_Number
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif Node.Kind in Libadalang.Common.Ada_Identifier
                       | Libadalang.Common.Ada_Dotted_Name
        and then Is_Named_Number (Node)
      then
         return True;
      end if;

      for Index in 1 .. Node.Children_Count loop
         if Names_Named_Number (Node.Child (Index)) then
            return True;
         end if;
      end loop;
      return False;
   end Names_Named_Number;

   function Static_Condition_Value
     (Node : Libadalang.Analysis.Ada_Node'Class) return Abstract_Bool
   is
      Value : constant Abstract_Bool := Boolean_Value (Node);
   begin
      if Value /= Bool_Unknown and then Names_Named_Number (Node) then
         return Bool_Unknown;
      end if;
      return Value;
   end Static_Condition_Value;

   function Mirror_Comparison
     (Op : Libadalang.Common.Ada_Node_Kind_Type)
      return Libadalang.Common.Ada_Node_Kind_Type
   is
   begin
      case Op is
         when Libadalang.Common.Ada_Op_Lt =>
            return Libadalang.Common.Ada_Op_Gt;
         when Libadalang.Common.Ada_Op_Lte =>
            return Libadalang.Common.Ada_Op_Gte;
         when Libadalang.Common.Ada_Op_Gt =>
            return Libadalang.Common.Ada_Op_Lt;
         when Libadalang.Common.Ada_Op_Gte =>
            return Libadalang.Common.Ada_Op_Lte;
         when others =>
            return Op;
      end case;
   end Mirror_Comparison;

   procedure Narrow_Identifier_By_Comparison
     (Key         : Libadalang.Analysis.Ada_Node;
      Op          : Libadalang.Common.Ada_Node_Kind_Type;
      Bound       : Abstract_Int;
      True_State  : in out Flow_State;
      False_State : in out Flow_State)
   is
      Existing    : constant Abstract_Range :=
        Flow_Range_Lookup (True_State, Key);
      True_Range  : Abstract_Range := Existing;
      False_Range : Abstract_Range := Existing;
   begin
      if not Bound.Known or else Libadalang.Analysis.Is_Null (Key) then
         return;
      end if;

      case Op is
         when Libadalang.Common.Ada_Op_Gt =>
            --  Key > Bound: true narrows Key's low bound up to Bound + 1;
            --  false narrows its high bound down to Bound.
            if not True_Range.Has_Low or else True_Range.Low < Bound.Value + 1
            then
               True_Range := (Has_Low => True, Low => Bound.Value + 1,
                               Has_High => True_Range.Has_High,
                               High => True_Range.High);
            end if;
            if not False_Range.Has_High or else False_Range.High > Bound.Value
            then
               False_Range := (Has_High => True, High => Bound.Value,
                                Has_Low => False_Range.Has_Low,
                                Low => False_Range.Low);
            end if;

         when Libadalang.Common.Ada_Op_Gte =>
            if not True_Range.Has_Low or else True_Range.Low < Bound.Value then
               True_Range := (Has_Low => True, Low => Bound.Value,
                               Has_High => True_Range.Has_High,
                               High => True_Range.High);
            end if;
            if not False_Range.Has_High
              or else False_Range.High > Bound.Value - 1
            then
               False_Range := (Has_High => True, High => Bound.Value - 1,
                                Has_Low => False_Range.Has_Low,
                                Low => False_Range.Low);
            end if;

         when Libadalang.Common.Ada_Op_Lt =>
            if not True_Range.Has_High
              or else True_Range.High > Bound.Value - 1
            then
               True_Range := (Has_High => True, High => Bound.Value - 1,
                               Has_Low => True_Range.Has_Low,
                               Low => True_Range.Low);
            end if;
            if not False_Range.Has_Low or else False_Range.Low < Bound.Value
            then
               False_Range := (Has_Low => True, Low => Bound.Value,
                                Has_High => False_Range.Has_High,
                                High => False_Range.High);
            end if;

         when Libadalang.Common.Ada_Op_Lte =>
            if not True_Range.Has_High or else True_Range.High > Bound.Value
            then
               True_Range := (Has_High => True, High => Bound.Value,
                               Has_Low => True_Range.Has_Low,
                               Low => True_Range.Low);
            end if;
            if not False_Range.Has_Low
              or else False_Range.Low < Bound.Value + 1
            then
               False_Range := (Has_Low => True, Low => Bound.Value + 1,
                                Has_High => False_Range.Has_High,
                                High => False_Range.High);
            end if;

         when Libadalang.Common.Ada_Op_Eq =>
            --  Key = Bound: true pins Key to the single value Bound; false
            --  doesn't imply a bound in either direction, so False_Range
            --  is left as Existing.
            True_Range :=
              (Has_Low => True, Low => Bound.Value,
               Has_High => True, High => Bound.Value);

         when others =>
            return;
      end case;

      Flow_Range_Set (True_State, Key, True_Range);
      Flow_Range_Set (False_State, Key, False_Range);
   exception
      when Exc : others =>
         Log_Verbose_Once
           ("skipping comparison narrowing: " &
            Ada.Exceptions.Exception_Message (Exc));
   end Narrow_Identifier_By_Comparison;

   --  State narrowed by the two outcomes of a membership test taken as
   --  "in", whatever its own operator: Member is the state in which the
   --  tested identifier belongs to one of the alternatives, Other the one
   --  in which it belongs to none.
   type Membership_States is record
      Member : Flow_State;
      Other  : Flow_State;
   end record;

   --  Narrows the tracked range of the identifier tested by Expr. As with
   --  a comparison, an outcome the tracked range already rules out gets an
   --  empty range (Low > High), which marks that state as infeasible and
   --  adds nothing to a later join.
   function Narrow_Identifier_By_Membership
     (Expr  : Libadalang.Analysis.Membership_Expr;
      State : Flow_State) return Membership_States
   is
      --  Bounds holds every member of one alternative; Exact says that
      --  every value within Bounds is a member too, which is what excluding
      --  the alternative on the "not a member" side needs.
      type Alternative_Set is record
         Bounds : Abstract_Range := Unknown_Range;
         Exact  : Boolean := False;
      end record;

      function Is_Empty (Bounds : Abstract_Range) return Boolean is
        (Bounds.Has_Low and then Bounds.Has_High
         and then Bounds.Low > Bounds.High);

      function Set_Of
        (Alternative : Libadalang.Analysis.Ada_Node) return Alternative_Set
      is
         Result : Alternative_Set;
      begin
         if Alternative.Kind in Libadalang.Common.Ada_Bin_Op_Range
           and then Alternative.As_Bin_Op.F_Op =
             Libadalang.Common.Ada_Op_Double_Dot
         then
            declare
               Low  : constant Abstract_Int :=
                 Integer_Value (Alternative.As_Bin_Op.F_Left, State);
               High : constant Abstract_Int :=
                 Integer_Value (Alternative.As_Bin_Op.F_Right, State);
            begin
               Result.Bounds :=
                 (Has_Low => Low.Known, Low => Low.Value,
                  Has_High => High.Known, High => High.Value);
               Result.Exact := Low.Known and then High.Known;
            end;
            return Result;
         end if;

         if Alternative.Kind in Libadalang.Common.Ada_Name then
            declare
               Decl : constant Libadalang.Analysis.Basic_Decl :=
                 Alternative.As_Name.P_Referenced_Decl;
            begin
               if not Libadalang.Analysis.Is_Null (Decl)
                 and then Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
               then
                  --  A subtype mark: Type_Range resolves only the bounds
                  --  that still hold their elaboration-time value.
                  Result.Bounds := Type_Range (Decl.As_Base_Type_Decl, State);
                  Result.Exact :=
                    Result.Bounds.Has_Low and then Result.Bounds.Has_High
                    and then not Has_Subtype_Predicate
                      (Decl.As_Base_Type_Decl);
                  return Result;
               end if;
            end;
         end if;

         declare
            Value : constant Abstract_Int :=
              Integer_Value (Alternative, State);
         begin
            if Value.Known then
               Result := (Bounds => Range_From_Int (Value), Exact => True);
            end if;
         end;
         return Result;
      end Set_Of;

      Result : Membership_States := (Member => State, Other => State);
      Count  : constant Natural := Expr.F_Membership_Exprs.Children_Count;
      Sets   : array (1 .. Count) of Alternative_Set;
      Key    : Libadalang.Analysis.Ada_Node;
   begin
      if Libadalang.Analysis.Is_Null (Object_Identifier (Expr.F_Expr)) then
         return Result;
      end if;
      Key := Libadalang.Analysis.Ada_Node
        (Object_Identifier (Expr.F_Expr).As_Name
           .P_Referenced_Defining_Name);
      if Libadalang.Analysis.Is_Null (Key) then
         return Result;
      end if;

      for I in Sets'Range loop
         Sets (I) := Set_Of (Expr.F_Membership_Exprs.Child (I));
      end loop;

      --  A member lies within the hull of the alternatives that can hold
      --  anything at all.
      declare
         Existing : constant Abstract_Range := Flow_Range_Lookup (State, Key);
         Hull     : Abstract_Range := Unknown_Range;
         Seen     : Boolean := False;
         Narrowed : Abstract_Range := Existing;
      begin
         for Set of Sets loop
            if not Is_Empty (Set.Bounds) then
               if Seen then
                  Hull := Range_Union (Hull, Set.Bounds);
               else
                  Hull := Set.Bounds;
                  Seen := True;
               end if;
            end if;
         end loop;

         if Seen then
            if Hull.Has_Low
              and then (not Narrowed.Has_Low or else Narrowed.Low < Hull.Low)
            then
               Narrowed.Has_Low := True;
               Narrowed.Low := Hull.Low;
            end if;
            if Hull.Has_High
              and then
                (not Narrowed.Has_High or else Narrowed.High > Hull.High)
            then
               Narrowed.Has_High := True;
               Narrowed.High := Hull.High;
            end if;
            if Narrowed /= Existing then
               Flow_Range_Set (Result.Member, Key, Narrowed);
            end if;
         end if;
      end;

      --  A non-member is outside every alternative, but an interval can
      --  only drop an alternative that covers one of its own ends. Repeat
      --  until stable, so that trimming one end past an alternative lets
      --  the next alternative trim it further.
      declare
         Existing : constant Abstract_Range := Flow_Range_Lookup (State, Key);
         Narrowed : Abstract_Range := Existing;
         Changed  : Boolean := True;
      begin
         while Changed and then not Is_Empty (Narrowed) loop
            Changed := False;
            for Set of Sets loop
               if Set.Exact and then not Is_Empty (Set.Bounds)
                 and then not Is_Empty (Narrowed)
               then
                  declare
                     Trimmed : Abstract_Range := Narrowed;
                  begin
                     if Trimmed.Has_Low
                       and then Trimmed.Low in
                         Set.Bounds.Low .. Set.Bounds.High
                       and then Set.Bounds.High < Long_Long_Integer'Last
                     then
                        Trimmed.Low := Set.Bounds.High + 1;
                     end if;
                     if Trimmed.Has_High
                       and then Trimmed.High in
                         Set.Bounds.Low .. Set.Bounds.High
                       and then Set.Bounds.Low > Long_Long_Integer'First
                     then
                        Trimmed.High := Set.Bounds.Low - 1;
                     end if;
                     if Trimmed /= Narrowed then
                        Narrowed := Trimmed;
                        Changed := True;
                     end if;
                  end;
               end if;
            end loop;
         end loop;

         if Narrowed /= Existing then
            Flow_Range_Set (Result.Other, Key, Narrowed);
         end if;
      end;

      return Result;
   exception
      when Exc : others =>
         Log_Verbose_Once
           ("skipping membership narrowing: " &
            Ada.Exceptions.Exception_Message (Exc));
         return (Member => State, Other => State);
   end Narrow_Identifier_By_Membership;

   procedure Narrow_By_Condition  --  adalang-analyzer: ignore Cyclomatic_Complexity
     (Cond        : Libadalang.Analysis.Ada_Node'Class;
      State       : Flow_State;
      True_State  : out Flow_State;
      False_State : out Flow_State)
   is
   begin
      True_State := State;
      False_State := State;

      --  What a function a declaration defines returns says nothing of
      --  its operands, whatever its symbol.
      if Libadalang.Analysis.Is_Null (Cond) or else Is_User_Operator (Cond)
      then
         return;
      end if;

      if Cond.Kind = Libadalang.Common.Ada_Paren_Expr then
         Narrow_By_Condition
           (Cond.As_Paren_Expr.F_Expr, State, True_State, False_State);
         return;
      end if;

      if Cond.Kind = Libadalang.Common.Ada_Un_Op
        and then Cond.As_Un_Op.F_Op = Libadalang.Common.Ada_Op_Not
      then
         --  "not Inner" is true exactly when Inner is false, so its
         --  narrowed states are Inner's swapped.
         Narrow_By_Condition
           (Cond.As_Un_Op.F_Expr, State, False_State, True_State);
         return;
      end if;

      if Cond.Kind = Libadalang.Common.Ada_Membership_Expr then
         declare
            Narrowed : constant Membership_States :=
              Narrow_Identifier_By_Membership
                (Cond.As_Membership_Expr, State);
         begin
            --  "not in" is true exactly when "in" is false, as for "not".
            if Cond.As_Membership_Expr.F_Op = Libadalang.Common.Ada_Op_In
            then
               True_State := Narrowed.Member;
               False_State := Narrowed.Other;
            else
               True_State := Narrowed.Other;
               False_State := Narrowed.Member;
            end if;
         end;
         return;
      end if;

      if Cond.Kind not in Libadalang.Common.Ada_Bin_Op_Range then
         return;
      end if;

      declare
         Expr : constant Libadalang.Analysis.Bin_Op := Cond.As_Bin_Op;
         Op   : constant Libadalang.Common.Ada_Node_Kind_Type := Expr.F_Op;
      begin
         case Op is
            when Libadalang.Common.Ada_Op_And
               | Libadalang.Common.Ada_Op_And_Then =>
               --  Both operands must hold for Cond to be true, so True_State
               --  narrows by each in turn; the false side of a conjunction
               --  can't be narrowed (only one operand need be false).
               declare
                  Left_True, Left_False   : Flow_State;
                  Right_True, Right_False : Flow_State;
               begin
                  Narrow_By_Condition (Expr.F_Left, State, Left_True, Left_False);
                  Narrow_By_Condition
                    (Expr.F_Right, Left_True, Right_True, Right_False);
                  True_State := Right_True;
               end;

            when Libadalang.Common.Ada_Op_Or
               | Libadalang.Common.Ada_Op_Or_Else =>
               --  Symmetric to the conjunction case (De Morgan): neither
               --  operand can hold for Cond to be false.
               declare
                  Left_True, Left_False   : Flow_State;
                  Right_True, Right_False : Flow_State;
               begin
                  Narrow_By_Condition (Expr.F_Left, State, Left_True, Left_False);
                  Narrow_By_Condition
                    (Expr.F_Right, Left_False, Right_True, Right_False);
                  False_State := Right_False;
               end;

            when Libadalang.Common.Ada_Op_Lt | Libadalang.Common.Ada_Op_Lte
               | Libadalang.Common.Ada_Op_Gt | Libadalang.Common.Ada_Op_Gte
               | Libadalang.Common.Ada_Op_Eq =>
               declare
                  Left_Id     : constant Libadalang.Analysis.Ada_Node :=
                    Object_Identifier (Expr.F_Left);
                  Right_Id    : constant Libadalang.Analysis.Ada_Node :=
                    Object_Identifier (Expr.F_Right);
                  Left_Is_Id  : constant Boolean :=
                    not Libadalang.Analysis.Is_Null (Left_Id);
                  Right_Is_Id : constant Boolean :=
                    not Libadalang.Analysis.Is_Null (Right_Id);
               begin
                  if Left_Is_Id and then not Right_Is_Id then
                     Narrow_Identifier_By_Comparison
                       (Libadalang.Analysis.Ada_Node
                          (Left_Id.As_Name.P_Referenced_Defining_Name),
                        Op, Integer_Value (Expr.F_Right, State),
                        True_State, False_State);
                  elsif Right_Is_Id and then not Left_Is_Id then
                     Narrow_Identifier_By_Comparison
                       (Libadalang.Analysis.Ada_Node
                          (Right_Id.As_Name.P_Referenced_Defining_Name),
                        Mirror_Comparison (Op), Integer_Value (Expr.F_Left, State),
                        True_State, False_State);
                  end if;
               end;

            when others =>
               null;  --  adalang-analyzer: ignore Null_Statement
         end case;
      end;
   end Narrow_By_Condition;

   function Choice_Interval
     (Choice : Libadalang.Analysis.Ada_Node'Class;
      State  : Flow_State := Empty_Flow_State) return Static_Interval
   is
      Value : constant Abstract_Int := Integer_Value (Choice, State);
   begin
      if Value.Known then
         return (Known => True, Low => Value.Value, High => Value.Value);
      elsif Choice.Kind = Libadalang.Common.Ada_Bin_Op
        and then Choice.As_Bin_Op.F_Op =
          Libadalang.Common.Ada_Op_Double_Dot
      then
         declare
            Low  : constant Abstract_Int :=
              Integer_Value (Choice.As_Bin_Op.F_Left, State);
            High : constant Abstract_Int :=
              Integer_Value (Choice.As_Bin_Op.F_Right, State);
         begin
            if Low.Known and then High.Known then
               return (Known => True, Low => Low.Value, High => High.Value);
            end if;
         end;
      end if;

      return (Known => False, Low => 0, High => 0);
   end Choice_Interval;

   --  True when Expr still has the value it had when the declaration it
   --  belongs to was elaborated: every name in it denotes a constant, a
   --  named number, an "in" parameter, a loop parameter, an enumeration
   --  literal, a subtype or a package. A subtype or array bound that reads a
   --  variable was fixed at elaboration, so the variable's value in a later
   --  state says nothing about it (FP-087).
   function Is_Elaboration_Stable
     (Expr : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      function Is_Stable_Name
        (Name : Libadalang.Analysis.Name) return Boolean
      is
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Name.P_Referenced_Decl;
      begin
         if Libadalang.Analysis.Is_Null (Decl) then
            return False;
         end if;

         case Decl.Kind is
            when Libadalang.Common.Ada_Number_Decl
               | Libadalang.Common.Ada_For_Loop_Var_Decl
               | Libadalang.Common.Ada_Enum_Literal_Decl
               | Libadalang.Common.Ada_Base_Type_Decl
               | Libadalang.Common.Ada_Base_Package_Decl
               | Libadalang.Common.Ada_Package_Renaming_Decl
               | Libadalang.Common.Ada_Generic_Package_Instantiation =>
               return True;
            when Libadalang.Common.Ada_Object_Decl_Range =>
               --  A formal object of mode in is a constant of an instance:
               --  of one an instance pass gives it the value of.
               return
                 (Decl.As_Object_Decl.F_Has_Constant
                  and then Libadalang.Analysis.Is_Null
                    (Decl.As_Object_Decl.F_Renaming_Clause))
                 or else (Is_Formal_In_Object (Decl)
                          and then Bound_Formal (Name, Decl, 0).Kind /=
                            Not_Static);
            when Libadalang.Common.Ada_Anonymous_Expr_Decl =>
               return Static_Actual (Decl, 0).Kind /= Not_Static;
            when Libadalang.Common.Ada_Param_Spec =>
               return Decl.As_Param_Spec.F_Mode.Kind in
                 Libadalang.Common.Ada_Mode_In
                   | Libadalang.Common.Ada_Mode_Default;
            when others =>
               return False;
         end case;
      end Is_Stable_Name;
   begin
      if Libadalang.Analysis.Is_Null (Expr) then
         return False;
      end if;

      case Expr.Kind is
         when Libadalang.Common.Ada_Identifier =>
            return Is_Stable_Name (Expr.As_Name);
         when Libadalang.Common.Ada_Attribute_Ref =>
            --  The attribute designator is an identifier node too, but
            --  names nothing.
            return Is_Elaboration_Stable (Expr.As_Attribute_Ref.F_Prefix)
              and then
                (Libadalang.Analysis.Is_Null (Expr.As_Attribute_Ref.F_Args)
                 or else Is_Elaboration_Stable
                   (Expr.As_Attribute_Ref.F_Args));
         when others =>
            for I in 1 .. Expr.Children_Count loop
               if not Libadalang.Analysis.Is_Null (Expr.Child (I))
                 and then not Is_Elaboration_Stable (Expr.Child (I))
               then
                  return False;
               end if;
            end loop;
            return True;
      end case;
   exception
      when others =>
         return False;
   end Is_Elaboration_Stable;

   --  True when Expr is 2 ** 63, written as that power or as a literal,
   --  parenthesized or not: the magnitude a 64-bit type's first value is
   --  written with, which Long_Long_Integer cannot hold, so the ordinary
   --  evaluation reports it unknown.
   function Is_Two_To_The_63
     (Expr  : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Expr) then
         return False;
      elsif Expr.Kind = Libadalang.Common.Ada_Paren_Expr then
         return Is_Two_To_The_63 (Expr.As_Paren_Expr.F_Expr, State);
      elsif Expr.Kind = Libadalang.Common.Ada_Int_Literal then
         declare
            Image  : constant String := Ada_Text.Node_Text (Expr);
            Digit  : String (1 .. Image'Length);
            Length : Natural := 0;
         begin
            for Item of Image loop
               if Item /= '_' then
                  Length := Length + 1;
                  Digit (Length) := Item;
               end if;
            end loop;
            return Digit (1 .. Length) in
              "9223372036854775808" | "16#8000000000000000#";
         end;
      elsif Expr.Kind not in Libadalang.Common.Ada_Bin_Op_Range
        or else Expr.As_Bin_Op.F_Op /= Libadalang.Common.Ada_Op_Pow
      then
         return False;
      end if;

      declare
         Base     : constant Abstract_Int :=
           Declared_Bound_Value (Expr.As_Bin_Op.F_Left, State);
         Exponent : constant Abstract_Int :=
           Declared_Bound_Value (Expr.As_Bin_Op.F_Right, State);
      begin
         return Base.Known and then Base.Value = 2
           and then Exponent.Known and then Exponent.Value = 63;
      end;
   end Is_Two_To_The_63;

   --  The value a bound written in a declaration had when that declaration
   --  was elaborated: "T'First" / "T'Last" of an integer subtype, or any
   --  elaboration-stable expression Integer_Value can fold in State.
   function Declared_Bound_Value
     (Bound : Libadalang.Analysis.Ada_Node'Class;
      State : Flow_State) return Abstract_Int
   is
      --  Value, the mathematical result of the operator Bound, as the
      --  operator gives it: reduced by the modulus when Bound is of a
      --  modular type, whose arithmetic wraps (FP-113).
      function Wrapped (Value : Abstract_Int) return Abstract_Int is
      begin
         if not Value.Known then
            return Value;
         end if;

         declare
            Modular : constant Modular_Info := Modular_Type_Of (Bound);
         begin
            if not Modular.Is_Modular then
               return Value;
            elsif Modular.Modulus.Known then
               return Known_Int (Value.Value mod Modular.Modulus.Value);
            end if;
            return Unknown_Int;
         end;
      end Wrapped;
   begin
      if Libadalang.Analysis.Is_Null (Bound) or else Is_User_Operator (Bound)
      then
         return Unknown_Int;
      end if;

      if Bound.Kind = Libadalang.Common.Ada_Paren_Expr then
         return Declared_Bound_Value (Bound.As_Paren_Expr.F_Expr, State);
      end if;

      if Bound.Kind = Libadalang.Common.Ada_Attribute_Ref then
         declare
            Attr : constant Libadalang.Analysis.Attribute_Ref :=
              Bound.As_Attribute_Ref;
            Name : constant String :=
              Text_Utils.Normalize_Rule_Name
                (Ada_Text.Node_Text (Attr.F_Attribute));
            Decl : Libadalang.Analysis.Basic_Decl :=
              Libadalang.Analysis.No_Basic_Decl;
         begin
            if Name in "first" | "last"
              and then
                (Libadalang.Analysis.Is_Null (Attr.F_Args)
                 or else Attr.F_Args.Children_Count = 0)
            then
               Decl := Attr.F_Prefix.P_Referenced_Decl;
            end if;

            if not Libadalang.Analysis.Is_Null (Decl)
              and then Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
            then
               declare
                  Prefix_Range : constant Abstract_Range :=
                    Type_Range (Decl.As_Base_Type_Decl, State);
               begin
                  if Name = "first" and then Prefix_Range.Has_Low then
                     return Known_Int (Prefix_Range.Low);
                  elsif Name = "last" and then Prefix_Range.Has_High then
                     return Known_Int (Prefix_Range.High);
                  end if;
               end;
            end if;
            return Unknown_Int;
         end;
      end if;

      if not Is_Elaboration_Stable (Bound) then
         return Unknown_Int;
      end if;

      declare
         Folded : constant Abstract_Int := Integer_Value (Bound, State);
      begin
         if Folded.Known then
            return Folded;
         end if;
      end;

      --  State tracks neither named numbers nor constants declared outside
      --  the subprogram under analysis, so follow those to their own
      --  initializers, through the arithmetic a bound is usually written
      --  with ("Max - 1").
      case Bound.Kind is
         when Libadalang.Common.Ada_Identifier
            | Libadalang.Common.Ada_Dotted_Name =>
            declare
               Decl : constant Libadalang.Analysis.Basic_Decl :=
                 Bound.As_Name.P_Referenced_Decl;
            begin
               if Libadalang.Analysis.Is_Null (Decl) then
                  return Unknown_Int;
               elsif Decl.Kind = Libadalang.Common.Ada_Number_Decl then
                  return Named_Number_Value (Bound);
               elsif Decl.Kind in Libadalang.Common.Ada_Object_Decl_Range then
                  --  Is_Elaboration_Stable has established it is a
                  --  constant.
                  return Declared_Bound_Value
                    (Decl.As_Object_Decl.F_Default_Expr, State);
               end if;
               return Unknown_Int;
            end;

         when Libadalang.Common.Ada_Un_Op =>
            declare
               Operand : constant Abstract_Int :=
                 Declared_Bound_Value (Bound.As_Un_Op.F_Expr, State);
            begin
               if not Operand.Known then
                  --  "-(2 ** 63)", the first value of a 64-bit type: its
                  --  operand alone is one past Long_Long_Integer'Last.
                  if Bound.As_Un_Op.F_Op = Libadalang.Common.Ada_Op_Minus
                    and then Is_Two_To_The_63 (Bound.As_Un_Op.F_Expr, State)
                  then
                     return Known_Int (Long_Long_Integer'First);
                  end if;
                  return Unknown_Int;
               elsif Bound.As_Un_Op.F_Op = Libadalang.Common.Ada_Op_Plus then
                  return Operand;
               elsif Bound.As_Un_Op.F_Op = Libadalang.Common.Ada_Op_Minus then
                  return Wrapped (Safe_Sub (0, Operand.Value));
               end if;
               return Unknown_Int;
            end;

         when Libadalang.Common.Ada_Bin_Op_Range =>
            declare
               Left  : constant Abstract_Int :=
                 Declared_Bound_Value (Bound.As_Bin_Op.F_Left, State);
               Right : constant Abstract_Int :=
                 Declared_Bound_Value (Bound.As_Bin_Op.F_Right, State);
            begin
               --  "2 ** 63 - 1", the last value of a 64-bit type, by the
               --  same token.
               if not Left.Known and then Right.Known
                 and then Right.Value >= 1
                 and then Bound.As_Bin_Op.F_Op =
                   Libadalang.Common.Ada_Op_Minus
                 and then Is_Two_To_The_63 (Bound.As_Bin_Op.F_Left, State)
               then
                  return Known_Int
                    (Long_Long_Integer'Last - (Right.Value - 1));
               end if;

               if not Left.Known or else not Right.Known then
                  return Unknown_Int;
               end if;

               case Libadalang.Common.Ada_Node_Kind_Type'
                 (Bound.As_Bin_Op.F_Op)
               is
                  when Libadalang.Common.Ada_Op_Plus =>
                     return Wrapped (Safe_Add (Left.Value, Right.Value));
                  when Libadalang.Common.Ada_Op_Minus =>
                     return Wrapped (Safe_Sub (Left.Value, Right.Value));
                  when Libadalang.Common.Ada_Op_Mult =>
                     return Wrapped (Safe_Mul (Left.Value, Right.Value));
                  when Libadalang.Common.Ada_Op_Pow =>
                     return Wrapped (Safe_Pow (Left.Value, Right.Value));
                  --  "Positive'Last / 8": Integer_Value folds such an
                  --  operator only where both operands are literals.
                  when Libadalang.Common.Ada_Op_Div =>
                     if Right.Value = 0 then
                        return Unknown_Int;
                     end if;
                     return Wrapped (Known_Int (Left.Value / Right.Value));
                  when Libadalang.Common.Ada_Op_Mod =>
                     if Right.Value = 0 then
                        return Unknown_Int;
                     end if;
                     return Wrapped (Known_Int (Left.Value mod Right.Value));
                  when Libadalang.Common.Ada_Op_Rem =>
                     if Right.Value = 0 then
                        return Unknown_Int;
                     end if;
                     return Wrapped (Known_Int (Left.Value rem Right.Value));
                  when others =>
                     return Unknown_Int;
               end case;
            end;

         when others =>
            return Unknown_Int;
      end case;
   exception
      when others =>
         return Unknown_Int;
   end Declared_Bound_Value;

   --  0 .. Modulus - 1 when Typ is a modular type, or a subtype or derived
   --  type of one that adds no range constraint of its own; Unknown_Range
   --  otherwise, including for a modulus Long_Long_Integer cannot hold.
   function Unconstrained_Modular_Range
     (Typ   : Libadalang.Analysis.Base_Type_Decl;
      State : Flow_State) return Abstract_Range
   is
      Max_Depth : constant := 64;
      Current   : Libadalang.Analysis.Base_Type_Decl := Typ;
      Parent    : Libadalang.Analysis.Subtype_Indication;
   begin
      for Depth in 1 .. Max_Depth loop
         if Libadalang.Analysis.Is_Null (Current) then
            return Unknown_Range;
         elsif Current.Kind = Libadalang.Common.Ada_Subtype_Decl then
            Parent := Current.As_Subtype_Decl.F_Subtype;
         elsif Current.Kind not in Libadalang.Common.Ada_Type_Decl then
            return Unknown_Range;
         elsif Current.As_Type_Decl.F_Type_Def.Kind =
           Libadalang.Common.Ada_Mod_Int_Type_Def
         then
            declare
               Modulus : constant Abstract_Int :=
                 Declared_Bound_Value
                   (Current.As_Type_Decl.F_Type_Def.As_Mod_Int_Type_Def
                      .F_Expr,
                    State);
            begin
               if Modulus.Known and then Modulus.Value >= 1 then
                  return
                    (Has_Low => True, Low => 0,
                     Has_High => True, High => Modulus.Value - 1);
               end if;
               return Unknown_Range;
            end;
         elsif Current.As_Type_Decl.F_Type_Def.Kind =
           Libadalang.Common.Ada_Derived_Type_Def
         then
            Parent :=
              Current.As_Type_Decl.F_Type_Def.As_Derived_Type_Def
                .F_Subtype_Indication;
         else
            return Unknown_Range;
         end if;

         if not Libadalang.Analysis.Is_Null (Parent.F_Constraint) then
            return Unknown_Range;
         end if;
         Current := Parent.P_Designated_Type_Decl;
      end loop;
      return Unknown_Range;
   exception
      when others =>
         return Unknown_Range;
   end Unconstrained_Modular_Range;

   function Is_Universal_Numeric
     (Typ : Libadalang.Analysis.Base_Type_Decl) return Boolean
   is
      Name : constant String :=
        Langkit_Support.Text.To_UTF8 (Typ.P_Canonical_Fully_Qualified_Name);

      function Starts_With (Start : String) return Boolean
      is (Name'Length >= Start'Length
          and then Name (Name'First .. Name'First + Start'Length - 1) =
            Start);
   begin
      return Starts_With ("standard.universal_")
        or else Starts_With ("standard.root_");
   end Is_Universal_Numeric;

   function Modular_Type_Of
     (Node : Libadalang.Analysis.Ada_Node'Class) return Modular_Info
   is
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind not in Libadalang.Common.Ada_Expr
      then
         return (others => <>);
      end if;

      declare
         Typ : constant Libadalang.Analysis.Base_Type_Decl :=
           Node.As_Expr.P_Expression_Type;
      begin
         --  Libadalang gives a unary operator whose operand is of a
         --  universal type -- "-1", "-(1)", "-Character'Pos (C)" -- the
         --  universal type, even where the operator is that of the type
         --  the context expects: against an Unsigned_32, "-1" is the "-"
         --  of Unsigned_32 and is 16#FFFF_FFFF#. The type expected there
         --  is the operator's own (FP-176).
         if Node.Kind = Libadalang.Common.Ada_Un_Op
           and then not Libadalang.Analysis.Is_Null (Typ)
           and then Is_Universal_Numeric (Typ)
         then
            return Modular_Type (Node.As_Expr.P_Expected_Expression_Type);
         end if;
         return Modular_Type (Typ);
      end;
   exception
      when others =>
         --  An operator whose type cannot be resolved is not assumed to be
         --  free of wrap-around.
         return (Is_Modular => True, Modulus => Unknown_Int);
   end Modular_Type_Of;

   function Modular_Type
     (Typ : Libadalang.Analysis.Base_Type_Decl) return Modular_Info
   is
      Max_Depth : constant := 64;
      Current   : Libadalang.Analysis.Base_Type_Decl := Typ;
   begin
      for Depth in 1 .. Max_Depth loop
         if Libadalang.Analysis.Is_Null (Current) then
            return (others => <>);
         elsif Current.Kind = Libadalang.Common.Ada_Formal_Type_Decl
           and then not Libadalang.Analysis.Is_Null (Bound_Type (Current))
         then
            Current := Bound_Type (Current);
         elsif Current.Kind = Libadalang.Common.Ada_Subtype_Decl then
            Current :=
              Current.As_Subtype_Decl.F_Subtype.P_Designated_Type_Decl;
         elsif Current.Kind not in Libadalang.Common.Ada_Type_Decl then
            return (others => <>);
         elsif Current.As_Type_Decl.F_Type_Def.Kind =
           Libadalang.Common.Ada_Mod_Int_Type_Def
         then
            declare
               Modulus : constant Abstract_Int :=
                 Declared_Bound_Value
                   (Current.As_Type_Decl.F_Type_Def.As_Mod_Int_Type_Def
                      .F_Expr,
                    Empty_Flow_State);
            begin
               return
                 (Is_Modular => True,
                  Modulus    =>
                    (if Modulus.Known and then Modulus.Value >= 1
                     then Modulus else Unknown_Int));
            end;
         elsif Current.As_Type_Decl.F_Type_Def.Kind =
           Libadalang.Common.Ada_Derived_Type_Def
         then
            Current :=
              Current.As_Type_Decl.F_Type_Def.As_Derived_Type_Def
                .F_Subtype_Indication.P_Designated_Type_Decl;
         elsif Current.As_Type_Decl.F_Type_Def.Kind =
           Libadalang.Common.Ada_Private_Type_Def
         then
            --  A private type may be completed by a modular one.
            return (Is_Modular => True, Modulus => Unknown_Int);
         else
            return (others => <>);
         end if;
      end loop;
      return (Is_Modular => True, Modulus => Unknown_Int);
   exception
      when others =>
         --  A type that cannot be followed to its definition is not
         --  assumed to be free of wrap-around.
         return (Is_Modular => True, Modulus => Unknown_Int);
   end Modular_Type;

   function Expression_Modulus
     (Node       : Libadalang.Analysis.Ada_Node'Class;
      Is_Modular : out Boolean) return Abstract_Int
   is
      Info : constant Modular_Info := Modular_Type_Of (Node);
   begin
      Is_Modular := Info.Is_Modular;
      return Info.Modulus;
   end Expression_Modulus;

   function Type_Range
     (Typ   : Libadalang.Analysis.Base_Type_Decl;
      State : Flow_State) return Abstract_Range
   is
      Result : Abstract_Range := Unknown_Range;
      Actual : constant Libadalang.Analysis.Base_Type_Decl :=
        (if Libadalang.Analysis.Is_Null (Typ)
         then Libadalang.Analysis.No_Base_Type_Decl
         else Bound_Type (Typ));
   begin
      --  A formal type of an instance pass is its actual subtype.
      if not Libadalang.Analysis.Is_Null (Actual) then
         return Type_Range (Actual, State);
      elsif Libadalang.Analysis.Is_Null (Typ)
        or else not Typ.P_Is_Int_Type
      then
         return Result;
      end if;

      Result := Unconstrained_Modular_Range (Typ, State);
      if Result.Has_Low and then Result.Has_High then
         return Result;
      end if;
      Result := Unknown_Range;

      declare
         Bounds : constant Libadalang.Analysis.Discrete_Range :=
           Typ.P_Discrete_Range;
         Low    : constant Abstract_Int :=
           Declared_Bound_Value
             (Libadalang.Analysis.Low_Bound (Bounds), State);
         High   : constant Abstract_Int :=
           Declared_Bound_Value
             (Libadalang.Analysis.High_Bound (Bounds), State);
      begin
         if Low.Known then
            Result.Has_Low := True;
            Result.Low := Low.Value;
         end if;
         if High.Known then
            Result.Has_High := True;
            Result.High := High.Value;
         end if;
      end;
      return Result;
   exception
      when others =>
         return Unknown_Range;
   end Type_Range;

   --  The number of bits the values of Bounds take: without a sign bit
   --  unless one of them is negative, and none when there is no value.
   function Bits_For (Bounds : Abstract_Range) return Abstract_Int is
      Widest : constant := 64;
   begin
      if not (Bounds.Has_Low and then Bounds.Has_High) then
         return Unknown_Int;
      elsif Bounds.Low > Bounds.High then
         return Known_Int (0);
      elsif Bounds.Low >= 0 then
         for Bits in 0 .. Widest - 2 loop
            if Bounds.High < 2 ** Bits then
               return Known_Int (Long_Long_Integer (Bits));
            end if;
         end loop;
         return Known_Int (Widest - 1);
      end if;

      for Bits in 1 .. Widest - 1 loop
         if Bounds.Low >= -(2 ** (Bits - 1))
           and then Bounds.High <= 2 ** (Bits - 1) - 1
         then
            return Known_Int (Long_Long_Integer (Bits));
         end if;
      end loop;
      return Known_Int (Widest);
   end Bits_For;

   --  N when Expr, the modulus of a modular type, is written "2 ** N":
   --  the type then takes N bits, also where 2 ** N is more than
   --  Long_Long_Integer holds. Unknown_Int otherwise.
   function Power_Of_Two_Bits
     (Expr : Libadalang.Analysis.Ada_Node'Class) return Abstract_Int
   is
      Widest_Modulus : constant := 128;
   begin
      if Libadalang.Analysis.Is_Null (Expr) then
         return Unknown_Int;
      elsif Expr.Kind = Libadalang.Common.Ada_Paren_Expr then
         return Power_Of_Two_Bits (Expr.As_Paren_Expr.F_Expr);
      elsif Expr.Kind not in Libadalang.Common.Ada_Bin_Op_Range
        or else Expr.As_Bin_Op.F_Op /= Libadalang.Common.Ada_Op_Pow
      then
         return Unknown_Int;
      end if;

      declare
         Base     : constant Abstract_Int :=
           Declared_Bound_Value (Expr.As_Bin_Op.F_Left, Empty_Flow_State);
         Exponent : constant Abstract_Int :=
           Declared_Bound_Value (Expr.As_Bin_Op.F_Right, Empty_Flow_State);
      begin
         if Base.Known and then Base.Value = 2
           and then Exponent.Known
           and then Exponent.Value in 0 .. Widest_Modulus
         then
            return Exponent;
         end if;
         return Unknown_Int;
      end;
   end Power_Of_Two_Bits;

   function Type_Size
     (Typ : Libadalang.Analysis.Base_Type_Decl'Class) return Abstract_Int
   is
      Max_Depth : constant := 64;
      Current   : Libadalang.Analysis.Base_Type_Decl :=
        (if Libadalang.Analysis.Is_Null (Typ)
         then Libadalang.Analysis.No_Base_Type_Decl
         else Typ.As_Base_Type_Decl);

      function Aspect_Named
        (Name : Wide_Wide_String) return Libadalang.Analysis.Aspect
      is (Current.P_Get_Aspect
            (Langkit_Support.Text.To_Unbounded_Text (Name)));

      --  The size of Current from the range of its values. Type_Range
      --  gives none for a type that is not an integer type.
      function From_Range return Abstract_Int
      is (Bits_For (Type_Range (Current, Empty_Flow_State)));
   begin
      for Depth in 1 .. Max_Depth loop
         if Libadalang.Analysis.Is_Null (Current) then
            return Unknown_Int;
         elsif Current.Kind = Libadalang.Common.Ada_Formal_Type_Decl
           and then not Libadalang.Analysis.Is_Null (Bound_Type (Current))
         then
            --  A formal type of an instance pass is its actual subtype.
            Current := Bound_Type (Current);
         elsif Current.Kind = Libadalang.Common.Ada_Subtype_Decl then
            --  A subtype that adds a constraint has the size of its own
            --  values; one that adds none is its parent over again.
            declare
               Indication : constant Libadalang.Analysis.Subtype_Indication :=
                 Current.As_Subtype_Decl.F_Subtype;
            begin
               if not Libadalang.Analysis.Is_Null (Indication.F_Constraint)
               then
                  return From_Range;
               end if;
               Current := Indication.P_Designated_Type_Decl;
            end;
         elsif Current.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl then
            --  A generic formal type, an incomplete type, a task type.
            return Unknown_Int;
         else
            declare
               Def       : constant Libadalang.Analysis.Type_Def :=
                 Current.As_Type_Decl.F_Type_Def;
               Specified : constant Libadalang.Analysis.Aspect :=
                 Aspect_Named ("size");
            begin
               --  A Size its parent is given is that of a derived type
               --  only when the derived type adds no constraint, and the
               --  parent is then come to below.
               if Libadalang.Analysis.Exists (Specified)
                 and then not Libadalang.Analysis.Inherited (Specified)
               then
                  return Integer_Value
                    (Libadalang.Analysis.Value (Specified));
               elsif Libadalang.Analysis.Exists (Aspect_Named ("value_size"))
               then
                  return Unknown_Int;
               end if;

               case Def.Kind is
                  when Libadalang.Common.Ada_Signed_Int_Type_Def =>
                     return From_Range;

                  when Libadalang.Common.Ada_Mod_Int_Type_Def =>
                     declare
                        Bits : constant Abstract_Int :=
                          Power_Of_Two_Bits (Def.As_Mod_Int_Type_Def.F_Expr);
                     begin
                        if Bits.Known then
                           return Bits;
                        end if;
                        return From_Range;
                     end;

                  when Libadalang.Common.Ada_Enum_Type_Def =>
                     if Current.P_Is_Char_Type
                       or else not Libadalang.Analysis.Is_Null
                         (Current.P_Get_Enum_Representation_Clause)
                     then
                        return Unknown_Int;
                     end if;
                     return Bits_For
                       ((Has_Low  => True, Low => 0,
                         Has_High => True,
                         High     =>
                           Long_Long_Integer
                             (Def.As_Enum_Type_Def.F_Enum_Literals
                                .Children_Count) - 1));

                  when Libadalang.Common.Ada_Derived_Type_Def =>
                     declare
                        Derived    : constant
                          Libadalang.Analysis.Derived_Type_Def :=
                            Def.As_Derived_Type_Def;
                        Indication : constant
                          Libadalang.Analysis.Subtype_Indication :=
                            Derived.F_Subtype_Indication;
                     begin
                        if not Libadalang.Analysis.Is_Null
                                 (Derived.F_Record_Extension)
                          or else not Libadalang.Analysis.Is_Null
                            (Current.P_Get_Enum_Representation_Clause)
                        then
                           return Unknown_Int;
                        elsif not Libadalang.Analysis.Is_Null
                                    (Indication.F_Constraint)
                        then
                           return From_Range;
                        end if;
                        --  It inherits the Size its parent is given, or
                        --  has the size of the same values.
                        Current := Indication.P_Designated_Type_Decl;
                     end;

                  when others =>
                     return Unknown_Int;
               end case;
            end;
         end if;
      end loop;
      return Unknown_Int;
   exception
      when others =>
         return Unknown_Int;
   end Type_Size;

   function Has_Subtype_Predicate
     (Typ : Libadalang.Analysis.Base_Type_Decl'Class) return Boolean
   is
      Max_Depth : constant := 64;

      function Declares_Predicate
        (Decl : Libadalang.Analysis.Basic_Decl) return Boolean
      is
         function Has_Named_Aspect (Name : String) return Boolean is
           (Libadalang.Analysis.Exists
              (Decl.P_Get_Aspect
                 (Langkit_Support.Text.To_Unbounded_Text
                    (Langkit_Support.Text.To_Text (Name)))));
      begin
         return Has_Named_Aspect ("Predicate")
           or else Has_Named_Aspect ("Static_Predicate")
           or else Has_Named_Aspect ("Dynamic_Predicate");
      end Declares_Predicate;

      Current : Libadalang.Analysis.Base_Type_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Typ) then
         return True;
      end if;
      Current := Typ.As_Base_Type_Decl;

      for Depth in 1 .. Max_Depth loop
         if Libadalang.Analysis.Is_Null (Current) then
            return True;
         end if;

         --  A predicate may sit on either view of a private type.
         for Part of Current.P_All_Parts loop
            if Declares_Predicate (Part) then
               return True;
            end if;
         end loop;

         if Current.P_Is_Private then
            Current := Current.P_Full_View;
            if Libadalang.Analysis.Is_Null (Current) then
               return True;
            end if;
         end if;

         if Current.Kind = Libadalang.Common.Ada_Subtype_Decl then
            Current :=
              Current.As_Subtype_Decl.F_Subtype.P_Designated_Type_Decl;
         elsif Current.Kind in Libadalang.Common.Ada_Type_Decl then
            declare
               Definition : constant Libadalang.Analysis.Type_Def :=
                 Current.As_Type_Decl.F_Type_Def;
            begin
               case Definition.Kind is
                  when Libadalang.Common.Ada_Derived_Type_Def =>
                     Current :=
                       Definition.As_Derived_Type_Def.F_Subtype_Indication
                         .P_Designated_Type_Decl;
                  when Libadalang.Common.Ada_Enum_Type_Def
                     | Libadalang.Common.Ada_Signed_Int_Type_Def
                     | Libadalang.Common.Ada_Mod_Int_Type_Def =>
                     --  A root discrete type: nothing left to inherit from.
                     return False;
                  when others =>
                     --  A formal type's actual may carry a predicate.
                     return True;
               end case;
            end;
         else
            return True;
         end if;
      end loop;

      return True;
   exception
      when others =>
         return True;
   end Has_Subtype_Predicate;

   function Discrete_Definition_Range
     (Definition : Libadalang.Analysis.Ada_Node'Class;
      State      : Flow_State) return Abstract_Range
   is
      function Subtype_Mark_Range
        (Name : Libadalang.Analysis.Name) return Abstract_Range
      is
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Name.P_Referenced_Decl;
      begin
         if not Libadalang.Analysis.Is_Null (Decl)
           and then Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
         then
            return Type_Range (Decl.As_Base_Type_Decl, State);
         end if;
         return Unknown_Range;
      end Subtype_Mark_Range;
   begin
      if Libadalang.Analysis.Is_Null (Definition) then
         return Unknown_Range;
      end if;

      if Definition.Kind in Libadalang.Common.Ada_Bin_Op_Range
        and then Definition.As_Bin_Op.F_Op =
          Libadalang.Common.Ada_Op_Double_Dot
      then
         declare
            Low  : constant Abstract_Int :=
              Declared_Bound_Value (Definition.As_Bin_Op.F_Left, State);
            High : constant Abstract_Int :=
              Declared_Bound_Value (Definition.As_Bin_Op.F_Right, State);
         begin
            return
              (Has_Low => Low.Known, Low => Low.Value,
               Has_High => High.Known, High => High.Value);
         end;
      elsif Definition.Kind in Libadalang.Common.Ada_Subtype_Indication_Range
      then
         declare
            Indication : constant Libadalang.Analysis.Subtype_Indication :=
              Definition.As_Subtype_Indication;
         begin
            if Libadalang.Analysis.Is_Null (Indication.F_Constraint) then
               return Subtype_Mark_Range (Indication.F_Name);
            elsif Indication.F_Constraint.Kind =
              Libadalang.Common.Ada_Range_Constraint
            then
               return Discrete_Definition_Range
                 (Indication.F_Constraint.As_Range_Constraint.F_Range
                    .F_Range,
                  State);
            end if;
            return Unknown_Range;
         end;
      elsif Definition.Kind = Libadalang.Common.Ada_Attribute_Ref then
         if Text_Utils.Normalize_Rule_Name
              (Ada_Text.Node_Text (Definition.As_Attribute_Ref.F_Attribute)) =
              "range"
           and then
             (Libadalang.Analysis.Is_Null (Definition.As_Attribute_Ref.F_Args)
              or else
                Definition.As_Attribute_Ref.F_Args.Children_Count = 0)
         then
            declare
               Decl : constant Libadalang.Analysis.Basic_Decl :=
                 Definition.As_Attribute_Ref.F_Prefix.P_Referenced_Decl;
            begin
               --  "Arr'Range" of a constrained array subtype, as well as
               --  "Index'Range" of an integer one.
               if not Libadalang.Analysis.Is_Null (Decl)
                 and then Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
                 and then Decl.As_Base_Type_Decl.P_Is_Array_Type
               then
                  return Array_Index_Range
                    (Decl.As_Base_Type_Decl, 1, State);
               end if;
            end;
            return Subtype_Mark_Range (Definition.As_Attribute_Ref.F_Prefix);
         end if;
         return Unknown_Range;
      elsif Definition.Kind in Libadalang.Common.Ada_Identifier
                             | Libadalang.Common.Ada_Dotted_Name
      then
         return Subtype_Mark_Range (Definition.As_Name);
      end if;
      return Unknown_Range;
   exception
      when others =>
         return Unknown_Range;
   end Discrete_Definition_Range;

   --  The Dimension-th range of an index constraint such as the
   --  "(1 .. 10)" of "String (1 .. 10)"; Unknown_Range for any other
   --  constraint.
   function Index_Constraint_Range
     (Constraint : Libadalang.Analysis.Constraint;
      Dimension  : Positive;
      State      : Flow_State) return Abstract_Range
   is
   begin
      if Libadalang.Analysis.Is_Null (Constraint)
        or else Constraint.Kind /= Libadalang.Common.Ada_Composite_Constraint
        or else not Constraint.As_Composite_Constraint.P_Is_Index_Constraint
        or else Constraint.As_Composite_Constraint.F_Constraints
          .Children_Count < Dimension
      then
         return Unknown_Range;
      end if;

      return Discrete_Definition_Range
        (Constraint.As_Composite_Constraint.F_Constraints.Child (Dimension)
           .As_Composite_Constraint_Assoc.F_Constraint_Expr,
         State);
   exception
      when others =>
         return Unknown_Range;
   end Index_Constraint_Range;

   function Array_Index_Range
     (Array_Type : Libadalang.Analysis.Base_Type_Decl;
      Dimension  : Positive;
      State      : Flow_State) return Abstract_Range
   is
      Max_Depth : constant := 64;
      Current   : Libadalang.Analysis.Base_Type_Decl := Array_Type;

      --  Follows a subtype or derived type to what it is declared from:
      --  Result is that declaration's own index constraint when it has
      --  one; otherwise Current moves on to the type it names.
      procedure Step
        (Indication : Libadalang.Analysis.Subtype_Indication;
         Result     : out Abstract_Range;
         Done       : out Boolean) is
      begin
         Result := Unknown_Range;
         if Libadalang.Analysis.Is_Null (Indication.F_Constraint) then
            Current := Indication.P_Designated_Type_Decl;
            Done := False;
         else
            Result :=
              Index_Constraint_Range
                (Indication.F_Constraint, Dimension, State);
            Done := True;
         end if;
      end Step;
   begin
      for Depth in 1 .. Max_Depth loop
         if Libadalang.Analysis.Is_Null (Current) then
            return Unknown_Range;
         end if;

         declare
            Result : Abstract_Range;
            Done   : Boolean;
         begin
            if Current.Kind = Libadalang.Common.Ada_Subtype_Decl then
               Step (Current.As_Subtype_Decl.F_Subtype, Result, Done);
            elsif Current.Kind in Libadalang.Common.Ada_Type_Decl then
               declare
                  Definition : constant Libadalang.Analysis.Type_Def :=
                    Current.As_Type_Decl.F_Type_Def;
               begin
                  if Definition.Kind = Libadalang.Common.Ada_Array_Type_Def
                  then
                     declare
                        Indices : constant Libadalang.Analysis.Array_Indices :=
                          Definition.As_Array_Type_Def.F_Indices;
                     begin
                        --  An unconstrained array type has no bounds of
                        --  its own: each object brings its own, and the
                        --  index subtype only limits what those can be
                        --  (FP-088).
                        if Indices.Kind in
                          Libadalang.Common.Ada_Constrained_Array_Indices_Range
                          and then Indices.As_Constrained_Array_Indices
                            .F_List.Children_Count >= Dimension
                        then
                           return Discrete_Definition_Range
                             (Indices.As_Constrained_Array_Indices.F_List
                                .Child (Dimension),
                              State);
                        end if;
                        return Unknown_Range;
                     end;
                  elsif Definition.Kind =
                    Libadalang.Common.Ada_Derived_Type_Def
                  then
                     Step
                       (Definition.As_Derived_Type_Def.F_Subtype_Indication,
                        Result, Done);
                  else
                     return Unknown_Range;
                  end if;
               end;
            else
               return Unknown_Range;
            end if;

            if Done then
               return Result;
            end if;
         end;
      end loop;

      return Unknown_Range;
   exception
      when others =>
         return Unknown_Range;
   end Array_Index_Range;

   function Declared_Index_Range
     (Key       : Libadalang.Analysis.Ada_Node;
      Dimension : Positive;
      State     : Flow_State) return Abstract_Range
   is
      Decl      : Libadalang.Analysis.Basic_Decl;
      Type_Expr : Libadalang.Analysis.Type_Expr;
      Designated : Libadalang.Analysis.Base_Type_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Key)
        or else Key.Kind /= Libadalang.Common.Ada_Defining_Name
      then
         return Unknown_Range;
      end if;

      Decl := Key.As_Defining_Name.P_Basic_Decl;
      if Libadalang.Analysis.Is_Null (Decl) then
         return Unknown_Range;
      elsif Decl.Kind = Libadalang.Common.Ada_Param_Spec then
         Type_Expr := Decl.As_Param_Spec.F_Type_Expr;
      elsif Decl.Kind = Libadalang.Common.Ada_Object_Decl
        and then Libadalang.Analysis.Is_Null
          (Decl.As_Object_Decl.F_Renaming_Clause)
      then
         Type_Expr := Decl.As_Object_Decl.F_Type_Expr;
      else
         return Unknown_Range;
      end if;

      if Libadalang.Analysis.Is_Null (Type_Expr) then
         return Unknown_Range;
      elsif Type_Expr.Kind in Libadalang.Common.Ada_Subtype_Indication_Range
        and then not Libadalang.Analysis.Is_Null
          (Type_Expr.As_Subtype_Indication.F_Constraint)
      then
         return Index_Constraint_Range
           (Type_Expr.As_Subtype_Indication.F_Constraint, Dimension, State);
      end if;

      Designated := Type_Expr.P_Designated_Type_Decl;
      if Libadalang.Analysis.Is_Null (Designated)
        or else not Designated.P_Is_Array_Type
      then
         return Unknown_Range;
      end if;
      return Array_Index_Range (Designated, Dimension, State);
   exception
      when others =>
         return Unknown_Range;
   end Declared_Index_Range;

   function Type_Index_Limits
     (Array_Type : Libadalang.Analysis.Base_Type_Decl;
      Dimension  : Positive;
      Origin     : Libadalang.Analysis.Ada_Node'Class) return Index_Limits
   is
      Index      : Libadalang.Analysis.Base_Type_Decl;
      Root       : Libadalang.Analysis.Base_Type_Decl;
      Result     : Index_Limits;
   begin
      if Libadalang.Analysis.Is_Null (Array_Type)
        or else not Array_Type.P_Is_Array_Type
      then
         return Result;
      end if;

      Index := Array_Type.P_Index_Type (Dimension - 1);
      if Libadalang.Analysis.Is_Null (Index)
        or else not Index.P_Is_Int_Type
      then
         return Result;
      end if;
      Result.Within := Type_Range (Index, Empty_Flow_State);

      Root := Index.P_Root_Type (Origin);
      if Libadalang.Analysis.Is_Null (Root) then
         return Result;
      end if;

      declare
         Name : constant String :=
           Langkit_Support.Text.To_UTF8
             (Root.P_Canonical_Fully_Qualified_Name);
      begin
         if Modular_Type (Root).Is_Modular
           or else
             (Name'Length > 9
              and then Name (Name'First .. Name'First + 8) = "standard.")
         then
            Result.Of_Type := Type_Range (Root, Empty_Flow_State);
         end if;
      end;
      return Result;
   exception
      when others =>
         return (others => <>);
   end Type_Index_Limits;

   function Array_Index_Limits
     (Prefix    : Libadalang.Analysis.Ada_Node'Class;
      Dimension : Positive) return Index_Limits
   is
   begin
      if Libadalang.Analysis.Is_Null (Prefix)
        or else Prefix.Kind not in Libadalang.Common.Ada_Expr
      then
         return (others => <>);
      end if;
      return Type_Index_Limits
        (Prefix.As_Expr.P_Expression_Type, Dimension, Prefix);
   exception
      when others =>
         return (others => <>);
   end Array_Index_Limits;

   procedure Declared_Object_Bounds
     (Decl      : Libadalang.Analysis.Basic_Decl;
      Dimension : Positive;
      State     : Flow_State;
      Bounds    : out Abstract_Range;
      Final     : out Boolean)
   is
      Type_Expr : Libadalang.Analysis.Type_Expr :=
        Libadalang.Analysis.No_Type_Expr;
      Initial   : Libadalang.Analysis.Expr := Libadalang.Analysis.No_Expr;

      --  The bounds an object of an unconstrained array subtype takes from
      --  Initial, its initial value, and keeps: those of a string literal,
      --  which starts at the index subtype's first value, or those of the
      --  array object Initial names. Unknown_Range for any other value.
      function Initial_Value_Range return Abstract_Range is
         Designated : constant Libadalang.Analysis.Base_Type_Decl :=
           Type_Expr.P_Designated_Type_Decl;
         Value      : Libadalang.Analysis.Expr := Initial;
      begin
         if Libadalang.Analysis.Is_Null (Designated)
           or else not Designated.P_Is_Array_Type
           or else Designated.P_Is_Definite_Subtype (Decl)
         then
            return Unknown_Range;
         end if;

         while Value.Kind = Libadalang.Common.Ada_Paren_Expr loop
            Value := Value.As_Paren_Expr.F_Expr;
         end loop;

         if Value.Kind = Libadalang.Common.Ada_String_Literal then
            declare
               Index : constant Abstract_Range :=
                 (if Dimension = 1
                    and then Designated.P_Index_Type (0).P_Is_Int_Type
                  then Type_Range (Designated.P_Index_Type (0), State)
                  else Unknown_Range);
               Count : constant Long_Long_Integer :=
                 Long_Long_Integer
                   (Value.As_String_Literal.P_Denoted_Value'Length);
            begin
               if not Index.Has_Low then
                  return Unknown_Range;
               end if;
               return
                 (Has_Low => True, Low => Index.Low,
                  Has_High => True, High => Index.Low + Count - 1);
            end;
         elsif Value.Kind = Libadalang.Common.Ada_Identifier
           and then not Libadalang.Analysis."="
             (Libadalang.Analysis.Ada_Node (Value.As_Name.P_Referenced_Decl),
              Libadalang.Analysis.Ada_Node (Decl))
         then
            return Array_Object_Index_Range (Value, Dimension, State);
         elsif Dimension = 1
           and then Value.Kind = Libadalang.Common.Ada_Call_Expr
           and then Libadalang.Common."="
             (Value.As_Call_Expr.P_Kind, Libadalang.Common.Array_Slice)
           and then Value.As_Call_Expr.F_Suffix.Kind in
             Libadalang.Common.Ada_Bin_Op_Range
           and then Value.As_Call_Expr.F_Suffix.As_Bin_Op.F_Op =
             Libadalang.Common.Ada_Op_Double_Dot
         then
            --  A slice keeps its bounds: those its range is written with,
            --  where a declaration fixes them.
            declare
               Low  : constant Abstract_Int :=
                 Declared_Bound_Value
                   (Value.As_Call_Expr.F_Suffix.As_Bin_Op.F_Left, State);
               High : constant Abstract_Int :=
                 Declared_Bound_Value
                   (Value.As_Call_Expr.F_Suffix.As_Bin_Op.F_Right, State);
            begin
               return
                 (Has_Low => Low.Known, Low => Low.Value,
                  Has_High => High.Known, High => High.Value);
            end;
         elsif Dimension = 1
           and then Value.Kind = Libadalang.Common.Ada_Concat_Op
         then
            --  A concatenation starts where its left operand does when that
            --  is not null (RM 4.5.3): a string literal that is not empty
            --  or a component, at the first value of the index subtype
            --  (RM 4.2); an 'Image, at 1 (RM 3.5).
            declare
               Left  : Libadalang.Analysis.Expr :=
                 Value.As_Concat_Op.F_First_Operand;
               Index : constant Abstract_Range :=
                 (if Designated.P_Index_Type (0).P_Is_Int_Type
                  then Type_Range (Designated.P_Index_Type (0), State)
                  else Unknown_Range);
               Left_Type : Libadalang.Analysis.Base_Type_Decl;
            begin
               while Left.Kind = Libadalang.Common.Ada_Paren_Expr loop
                  Left := Left.As_Paren_Expr.F_Expr;
               end loop;
               Left_Type := Left.P_Expression_Type;
               --  T'Image (X) is a call of the attribute.
               if Left.Kind = Libadalang.Common.Ada_Call_Expr
                 and then Left.As_Call_Expr.F_Name.Kind =
                   Libadalang.Common.Ada_Attribute_Ref
               then
                  Left := Left.As_Call_Expr.F_Name.As_Expr;
               end if;
               if Left.Kind = Libadalang.Common.Ada_String_Literal
                 and then Left.As_String_Literal.P_Denoted_Value'Length > 0
                 and then Index.Has_Low
               then
                  return (Has_Low => True, Low => Index.Low, others => <>);
               elsif Left.Kind = Libadalang.Common.Ada_Attribute_Ref
                 and then Text_Utils.Normalize_Rule_Name
                   (Ada_Text.Node_Text (Left.As_Attribute_Ref.F_Attribute))
                   in "image" | "img" | "wide-image" | "wide-wide-image"
               then
                  return (Has_Low => True, Low => 1, others => <>);
               elsif not Libadalang.Analysis.Is_Null (Left_Type)
                 and then not Left_Type.P_Is_Array_Type
                 and then Index.Has_Low
               then
                  return (Has_Low => True, Low => Index.Low, others => <>);
               end if;
            end;
         end if;
         return Unknown_Range;
      exception
         when others =>
            return Unknown_Range;
      end Initial_Value_Range;
   begin
      Bounds := Unknown_Range;
      Final := False;
      if not Libadalang.Analysis.Is_Null (Decl) then
         if Decl.Kind in Libadalang.Common.Ada_Object_Decl_Range then
            Type_Expr := Decl.As_Object_Decl.F_Type_Expr;
            if Libadalang.Analysis.Is_Null
                 (Decl.As_Object_Decl.F_Renaming_Clause)
            then
               Initial := Decl.As_Object_Decl.F_Default_Expr;
            end if;
         elsif Decl.Kind = Libadalang.Common.Ada_Component_Decl then
            Type_Expr :=
              Decl.As_Component_Decl.F_Component_Def.F_Type_Expr;
         end if;
      end if;

      if not Libadalang.Analysis.Is_Null (Type_Expr)
        and then Type_Expr.Kind in
          Libadalang.Common.Ada_Subtype_Indication_Range
        and then not Libadalang.Analysis.Is_Null
          (Type_Expr.As_Subtype_Indication.F_Constraint)
      then
         Bounds := Index_Constraint_Range
           (Type_Expr.As_Subtype_Indication.F_Constraint, Dimension, State);
         Final := True;
      elsif not Libadalang.Analysis.Is_Null (Type_Expr)
        and then not Libadalang.Analysis.Is_Null (Initial)
      then
         Bounds := Initial_Value_Range;
      end if;
   exception
      when others =>
         Bounds := Unknown_Range;
         Final := False;
   end Declared_Object_Bounds;

   function Object_Declaration_Range
     (Decl      : Libadalang.Analysis.Basic_Decl;
      Dimension : Positive;
      State     : Flow_State) return Abstract_Range
   is
      Bounds : Abstract_Range;
      Final  : Boolean;
   begin
      Declared_Object_Bounds (Decl, Dimension, State, Bounds, Final);
      if Final or else Bounds.Has_Low or else Bounds.Has_High then
         return Bounds;
      elsif Decl.Kind not in Libadalang.Common.Ada_Object_Decl_Range then
         return Unknown_Range;
      end if;
      declare
         Array_Type : constant Libadalang.Analysis.Base_Type_Decl :=
           Decl.As_Object_Decl.F_Type_Expr.P_Designated_Type_Decl;
      begin
         if Libadalang.Analysis.Is_Null (Array_Type)
           or else not Array_Type.P_Is_Array_Type
         then
            return Unknown_Range;
         end if;
         return Array_Index_Range (Array_Type, Dimension, State);
      end;
   exception
      when others =>
         return Unknown_Range;
   end Object_Declaration_Range;

   function Array_Object_Index_Range
     (Prefix    : Libadalang.Analysis.Ada_Node'Class;
      Dimension : Positive;
      State     : Flow_State) return Abstract_Range
   is
   begin
      if Libadalang.Analysis.Is_Null (Prefix)
        or else Prefix.Kind not in Libadalang.Common.Ada_Expr
      then
         return Unknown_Range;
      end if;

      --  An object or component declared with its own index constraint
      --  ("Buffer : String (1 .. 80)") has the unconstrained type as its
      --  expression type, so the constraint is read off the declaration.
      if Prefix.Kind in Libadalang.Common.Ada_Identifier
                      | Libadalang.Common.Ada_Dotted_Name
      then
         declare
            Bounds : Abstract_Range;
            Final  : Boolean;
         begin
            Declared_Object_Bounds
              (Prefix.As_Name.P_Referenced_Decl, Dimension, State, Bounds,
               Final);
            if Final or else Bounds.Has_Low or else Bounds.Has_High then
               return Bounds;
            end if;
         end;
      end if;

      declare
         Array_Type : constant Libadalang.Analysis.Base_Type_Decl :=
           Prefix.As_Expr.P_Expression_Type;
      begin
         if Libadalang.Analysis.Is_Null (Array_Type)
           or else not Array_Type.P_Is_Array_Type
         then
            return Unknown_Range;
         end if;
         return Array_Index_Range (Array_Type, Dimension, State);
      end;
   exception
      when others =>
         return Unknown_Range;
   end Array_Object_Index_Range;

   function Length_Limits
     (Attribute : Libadalang.Analysis.Attribute_Ref) return Abstract_Range
   is
      Dimension  : Abstract_Int := Known_Int (1);
      Prefix     : Libadalang.Analysis.Basic_Decl :=
        Libadalang.Analysis.No_Basic_Decl;
      Array_Type : Libadalang.Analysis.Base_Type_Decl;
      Index      : Abstract_Range;
      Span       : Abstract_Int;
   begin
      if Libadalang.Analysis.Is_Null (Attribute)
        or else Text_Utils.Normalize_Rule_Name
                  (Ada_Text.Node_Text (Attribute.F_Attribute)) /= "length"
      then
         return Unknown_Range;
      end if;

      if not Libadalang.Analysis.Is_Null (Attribute.F_Args)
        and then Attribute.F_Args.Children_Count > 0
      then
         if Attribute.F_Args.Children_Count /= 1
           or else Attribute.F_Args.Child (1).Kind /=
             Libadalang.Common.Ada_Param_Assoc
         then
            return Unknown_Range;
         end if;
         Dimension :=
           Integer_Value
             (Attribute.F_Args.Child (1).As_Param_Assoc.F_R_Expr,
              Empty_Flow_State);
      end if;
      if not Dimension.Known or else Dimension.Value not in 1 .. 64 then
         return Unknown_Range;
      end if;

      --  The prefix is an array type or subtype, or an array.
      if Attribute.F_Prefix.Kind in Libadalang.Common.Ada_Identifier
                                  | Libadalang.Common.Ada_Dotted_Name
      then
         Prefix := Attribute.F_Prefix.P_Referenced_Decl;
      end if;
      Array_Type :=
        (if not Libadalang.Analysis.Is_Null (Prefix)
           and then Prefix.Kind in Libadalang.Common.Ada_Base_Type_Decl
         then Prefix.As_Base_Type_Decl
         else Attribute.F_Prefix.P_Expression_Type);
      if Libadalang.Analysis.Is_Null (Array_Type)
        or else not Array_Type.P_Is_Array_Type
      then
         return Unknown_Range;
      end if;

      Index :=
        Type_Range
          (Array_Type.P_Index_Type (Natural (Dimension.Value) - 1),
           Empty_Flow_State);
      if not Index.Has_Low or else not Index.Has_High then
         return Unknown_Range;
      elsif Index.Low > Index.High then
         return (Has_Low => True, Low => 0, Has_High => True, High => 0);
      end if;

      Span := Safe_Sub (Index.High, Index.Low);
      if Span.Known then
         Span := Safe_Add (Span.Value, 1);
      end if;
      if not Span.Known then
         return Unknown_Range;
      end if;
      return (Has_Low => True, Low => 0, Has_High => True, High => Span.Value);
   exception
      when others =>
         return Unknown_Range;
   end Length_Limits;

   No_Constraint      : constant Subtype_Constraint :=
     (Present => False, Bounds => Unknown_Range);
   Unknown_Constraint : constant Subtype_Constraint :=
     (Present => True, Bounds => Unknown_Range);

   function Declared_Constraint
     (Indication : Libadalang.Analysis.Ada_Node'Class;
      State      : Flow_State) return Subtype_Constraint
   is
   begin
      if Libadalang.Analysis.Is_Null (Indication) then
         return Unknown_Constraint;
      elsif Indication.Kind not in
        Libadalang.Common.Ada_Subtype_Indication_Range
      then
         --  An anonymous array or access type: no scalar is stored in an
         --  object of it as a whole.
         return No_Constraint;
      end if;

      declare
         Constraint : constant Libadalang.Analysis.Constraint :=
           Indication.As_Subtype_Indication.F_Constraint;
         Designated : constant Libadalang.Analysis.Base_Type_Decl :=
           Indication.As_Subtype_Indication.P_Designated_Type_Decl;
      begin
         if Libadalang.Analysis.Is_Null (Constraint)
           or else Constraint.Kind =
             Libadalang.Common.Ada_Composite_Constraint
         then
            --  An index or discriminant constraint is not about a scalar.
            return No_Constraint;
         elsif Constraint.Kind = Libadalang.Common.Ada_Range_Constraint
           and then not Libadalang.Analysis.Is_Null (Designated)
           and then Designated.P_Is_Int_Type
         then
            return
              (Present => True,
               Bounds  => Discrete_Definition_Range (Indication, State));
         end if;

         --  A digits or delta constraint, or a range of a type whose
         --  values this evaluator does not order.
         return Unknown_Constraint;
      end;
   exception
      when others =>
         return Unknown_Constraint;
   end Declared_Constraint;

   --  The definition Typ takes its structure from: its own, or that of the
   --  type it is a subtype of or derived from, behind any private view.
   --  No_Type_Def when that can't be found.
   function Structural_Definition
     (Typ : Libadalang.Analysis.Base_Type_Decl)
      return Libadalang.Analysis.Type_Def
   is
      Max_Depth : constant := 64;
      Current   : Libadalang.Analysis.Base_Type_Decl := Typ;
   begin
      for Depth in 1 .. Max_Depth loop
         if Libadalang.Analysis.Is_Null (Current) then
            return Libadalang.Analysis.No_Type_Def;
         elsif Current.Kind = Libadalang.Common.Ada_Subtype_Decl then
            Current :=
              Current.As_Subtype_Decl.F_Subtype.P_Designated_Type_Decl;
         elsif Current.Kind not in Libadalang.Common.Ada_Type_Decl then
            return Libadalang.Analysis.No_Type_Def;
         else
            declare
               Definition : constant Libadalang.Analysis.Type_Def :=
                 Current.As_Type_Decl.F_Type_Def;
            begin
               if Libadalang.Analysis.Is_Null (Definition) then
                  return Libadalang.Analysis.No_Type_Def;
               elsif Definition.Kind =
                 Libadalang.Common.Ada_Derived_Type_Def
               then
                  Current :=
                    Definition.As_Derived_Type_Def.F_Subtype_Indication
                      .P_Designated_Type_Decl;
               elsif Definition.Kind =
                 Libadalang.Common.Ada_Private_Type_Def
               then
                  declare
                     Full : constant Libadalang.Analysis.Base_Type_Decl :=
                       Current.P_Full_View;
                  begin
                     if Libadalang.Analysis.Is_Null (Full)
                       or else Libadalang.Analysis."=" (Full, Current)
                     then
                        return Libadalang.Analysis.No_Type_Def;
                     end if;
                     Current := Full;
                  end;
               else
                  return Definition;
               end if;
            end;
         end if;
      end loop;
      return Libadalang.Analysis.No_Type_Def;
   end Structural_Definition;

   --  The constraint an array type puts on each of its components, where
   --  Prefix_Type is the type of the prefix of an indexed component: the
   --  array type, or an access type to it.
   function Component_Constraint
     (Prefix_Type : Libadalang.Analysis.Base_Type_Decl;
      State       : Flow_State) return Subtype_Constraint
   is
      Definition : Libadalang.Analysis.Type_Def :=
        Structural_Definition (Prefix_Type);
   begin
      if not Libadalang.Analysis.Is_Null (Definition)
        and then Definition.Kind = Libadalang.Common.Ada_Type_Access_Def
      then
         Definition :=
           Structural_Definition
             (Definition.As_Type_Access_Def.F_Subtype_Indication
                .P_Designated_Type_Decl);
      end if;

      if Libadalang.Analysis.Is_Null (Definition)
        or else Definition.Kind /= Libadalang.Common.Ada_Array_Type_Def
      then
         return Unknown_Constraint;
      end if;
      return Declared_Constraint
        (Definition.As_Array_Type_Def.F_Component_Type.F_Type_Expr, State);
   end Component_Constraint;

   --  The constraint an access type puts on what its values designate.
   function Designated_Constraint
     (Access_Type : Libadalang.Analysis.Base_Type_Decl;
      State       : Flow_State) return Subtype_Constraint
   is
      Definition : constant Libadalang.Analysis.Type_Def :=
        Structural_Definition (Access_Type);
   begin
      if Libadalang.Analysis.Is_Null (Definition)
        or else Definition.Kind /= Libadalang.Common.Ada_Type_Access_Def
      then
         return Unknown_Constraint;
      end if;
      return Declared_Constraint
        (Definition.As_Type_Access_Def.F_Subtype_Indication, State);
   end Designated_Constraint;

   function Stored_Subtype
     (Dest  : Libadalang.Analysis.Expr'Class;
      State : Flow_State) return Target_Subtype
   is
      Max_Depth : constant := 16;
      Result    : Target_Subtype :=
        (Typ => Dest.P_Expression_Type, Constraint => Unknown_Constraint);
      Current   : Libadalang.Analysis.Expr := Dest.As_Expr;
   begin
      --  Only a scalar is stored under a range: an array or a record is
      --  checked against its type as before.
      if Libadalang.Analysis.Is_Null (Result.Typ)
        or else not Result.Typ.P_Is_Scalar_Type
      then
         Result.Constraint := No_Constraint;
         return Result;
      end if;

      --  Only a renaming goes round again, with the name it renames: what
      --  is stored through "R : Integer renames X" must belong to the
      --  subtype of X, whatever the renaming calls it.
      for Depth in 1 .. Max_Depth loop
         case Current.Kind is
            when Libadalang.Common.Ada_Identifier
               | Libadalang.Common.Ada_Dotted_Name =>
               declare
                  Decl : constant Libadalang.Analysis.Basic_Decl :=
                    Current.As_Name.P_Referenced_Decl;
               begin
                  if Libadalang.Analysis.Is_Null (Decl) then
                     return Result;
                  end if;

                  case Decl.Kind is
                     when Libadalang.Common.Ada_Object_Decl
                        | Libadalang.Common
                            .Ada_Extended_Return_Stmt_Object_Decl =>
                        if Decl.Parent.Kind =
                          Libadalang.Common.Ada_Generic_Formal_Obj_Decl
                        then
                           --  The subtype is that of the actual.
                           return Result;
                        elsif Libadalang.Analysis.Is_Null
                          (Decl.As_Object_Decl.F_Renaming_Clause)
                        then
                           Result.Constraint :=
                             Declared_Constraint
                               (Decl.As_Object_Decl.F_Type_Expr, State);
                           return Result;
                        end if;

                        Current :=
                          Decl.As_Object_Decl.F_Renaming_Clause
                            .F_Renamed_Object.As_Expr;
                        Result :=
                          (Typ        => Current.P_Expression_Type,
                           Constraint => Unknown_Constraint);

                     when Libadalang.Common.Ada_Param_Spec =>
                        --  A formal parameter is declared with a subtype
                        --  mark alone.
                        Result.Constraint := No_Constraint;
                        return Result;

                     when Libadalang.Common.Ada_Component_Decl =>
                        Result.Constraint :=
                          Declared_Constraint
                            (Decl.As_Component_Decl.F_Component_Def
                               .F_Type_Expr,
                             State);
                        return Result;

                     when others =>
                        return Result;
                  end case;
               end;

            when Libadalang.Common.Ada_Call_Expr =>
               if Current.As_Call_Expr.P_Kind in
                 Libadalang.Common.Array_Index
               then
                  Result.Constraint :=
                    Component_Constraint
                      (Current.As_Call_Expr.F_Name.P_Expression_Type, State);
               end if;
               return Result;

            when Libadalang.Common.Ada_Explicit_Deref =>
               Result.Constraint :=
                 Designated_Constraint
                   (Current.As_Explicit_Deref.F_Prefix.P_Expression_Type,
                    State);
               return Result;

            when others =>
               return Result;
         end case;
      end loop;

      Result.Constraint := Unknown_Constraint;
      return Result;
   exception
      when others =>
         Result.Constraint := Unknown_Constraint;
         return Result;
   end Stored_Subtype;

   --  The oracle of Flow_Domain.Set_Standing_Oracle. Under --verify, four
   --  kinds of object hold a value wherever a subprogram reads them, and
   --  no statement changes it:
   --    a constant of a scalar type declared with its value, which the
   --    elaboration of its declaration has converted to its subtype before
   --    any subprogram that can name it runs;
   --    a generic formal object of mode "in" of a scalar type, which is
   --    such a constant in every instance;
   --    a formal parameter of mode "in" of a scalar type, passed by copy;
   --    the parameter of a "for ... in" loop or quantified expression.
   --  The first three are then within the subtype they are declared with.
   --  For a parameter that is what its subprogram is entered with, the
   --  check being the caller's; for a constant it is the same, the check
   --  being that of the elaboration. A constant that can change without
   --  being named, or that another name may denote (Classify), is not one
   --  of them, nor is a deferred constant where its value is not in view.
   --  The answer for an object does not change, and is kept.
   package Standing_Fact_Maps is new Ada.Containers.Hashed_Maps
     (Key_Type        => Libadalang.Analysis.Ada_Node,
      Element_Type    => Standing_Fact,
      Hash            => Libadalang.Analysis.Hash,
      Equivalent_Keys => Libadalang.Analysis."=");
   Standing_Facts : Standing_Fact_Maps.Map;

   Nothing_Standing : constant Standing_Fact := (others => <>);

   --  True when the text of Decl names Relaxed_Initialization anywhere:
   --  where it may, the object is not taken to have a value whole.
   function Mentions_Relaxed
     (Decl : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Text : constant String :=
        Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text (Decl));
      Word : constant String := "relaxed";
   begin
      for Index in Text'First .. Text'Last - Word'Length + 1 loop
         if Text (Index .. Index + Word'Length - 1) = Word then
            return True;
         end if;
      end loop;
      return False;
   end Mentions_Relaxed;

   function Decided_Standing_Fact
     (Key : Libadalang.Analysis.Ada_Node) return Standing_Fact
   is
      Decl : constant Libadalang.Analysis.Basic_Decl :=
        Key.As_Defining_Name.P_Basic_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Decl) then
         return Nothing_Standing;
      elsif Decl.Kind = Libadalang.Common.Ada_For_Loop_Var_Decl then
         --  "for E of A" names a component, which is a variable. The
         --  parameter of "for I in ..." is within what the range is
         --  declared to be, as far as that is fixed whatever the state:
         --  the state a loop is entered in may say more, and then holds
         --  it.
         if Decl.Parent.Kind /= Libadalang.Common.Ada_For_Loop_Spec
           or else Decl.Parent.As_For_Loop_Spec.F_Loop_Type.Kind /=
             Libadalang.Common.Ada_Iter_Type_In
         then
            return Nothing_Standing;
         end if;
         return
           (Holds_A_Value => True,
            Bounds        =>
              Discrete_Definition_Range
                (Decl.Parent.As_For_Loop_Spec.F_Iter_Expr,
                 Empty_Flow_State));
      elsif Decl.Kind = Libadalang.Common.Ada_Param_Spec then
         declare
            Param : constant Libadalang.Analysis.Param_Spec :=
              Decl.As_Param_Spec;
            Typ   : constant Libadalang.Analysis.Base_Type_Decl :=
              Param.F_Type_Expr.P_Designated_Type_Decl;
         begin
            if Param.F_Mode.Kind not in Libadalang.Common.Ada_Mode_In
                 | Libadalang.Common.Ada_Mode_Default
              or else Param.F_Has_Aliased
              or else Libadalang.Analysis.Is_Null (Typ)
              or else not Typ.P_Is_Scalar_Type
            then
               return Nothing_Standing;
            end if;
            return
              (Holds_A_Value => True,
               Bounds        => Type_Range (Typ, Empty_Flow_State));
         end;
      elsif Decl.Kind /= Libadalang.Common.Ada_Object_Decl then
         return Nothing_Standing;
      end if;

      declare
         Object : constant Libadalang.Analysis.Object_Decl :=
           Decl.As_Object_Decl;
         Typ    : Libadalang.Analysis.Base_Type_Decl;
      begin
         if not Libadalang.Analysis.Is_Null (Object.F_Renaming_Clause) then
            return Nothing_Standing;
         elsif Decl.Parent.Kind = Libadalang.Common.Ada_Generic_Formal_Obj_Decl
         then
            if Object.F_Mode.Kind not in Libadalang.Common.Ada_Mode_In
                 | Libadalang.Common.Ada_Mode_Default
            then
               return Nothing_Standing;
            end if;
         elsif not Object.F_Has_Constant
           or else Libadalang.Analysis.Is_Null (Object.F_Default_Expr)
         then
            return Nothing_Standing;
         end if;

         if Classify (Key) /= Tracked then
            return Nothing_Standing;
         end if;

         Typ := Object.F_Type_Expr.P_Designated_Type_Decl;
         if Libadalang.Analysis.Is_Null (Typ) then
            return Nothing_Standing;
         elsif not Typ.P_Is_Scalar_Type then
            --  A constant of a record or an array type, declared with its
            --  value: it has one wherever it can be read, whole (SPARK
            --  has no constant with a part left without a value but where
            --  its object or its type has relaxed initialization). No
            --  range is said of it.
            if Object.F_Has_Constant
              and then not Libadalang.Analysis.Is_Null (Object.F_Default_Expr)
              and then (Typ.P_Is_Record_Type or else Typ.P_Is_Array_Type)
              and then not Typ.P_Is_Access_Type
              and then not Mentions_Relaxed (Decl)
              and then not Mentions_Relaxed (Typ)
            then
               return (Holds_A_Value => True, Bounds => Unknown_Range);
            end if;
            return Nothing_Standing;
         end if;

         declare
            Constraint : constant Subtype_Constraint :=
              Declared_Constraint (Object.F_Type_Expr, Empty_Flow_State);
         begin
            return
              (Holds_A_Value => True,
               Bounds        =>
                 (if Constraint.Present then Constraint.Bounds
                  else Type_Range (Typ, Empty_Flow_State)));
         end;
      end;
   exception
      when others =>
         return Nothing_Standing;
   end Decided_Standing_Fact;

   function Declared_Range
     (Key : Libadalang.Analysis.Ada_Node) return Abstract_Range
   is
      Decl      : Libadalang.Analysis.Basic_Decl;
      Type_Expr : Libadalang.Analysis.Type_Expr;
      Typ       : Libadalang.Analysis.Base_Type_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Key)
        or else Key.Kind /= Libadalang.Common.Ada_Defining_Name
      then
         return Unknown_Range;
      end if;

      Decl := Key.As_Defining_Name.P_Basic_Decl;
      if Libadalang.Analysis.Is_Null (Decl) then
         return Unknown_Range;
      elsif Decl.Kind = Libadalang.Common.Ada_Param_Spec then
         Type_Expr := Decl.As_Param_Spec.F_Type_Expr;
      elsif Decl.Kind = Libadalang.Common.Ada_Component_Decl then
         Type_Expr := Decl.As_Component_Decl.F_Component_Def.F_Type_Expr;
      elsif Decl.Kind = Libadalang.Common.Ada_Discriminant_Spec then
         Type_Expr := Decl.As_Discriminant_Spec.F_Type_Expr;
      elsif Decl.Kind = Libadalang.Common.Ada_Object_Decl
        and then Libadalang.Analysis.Is_Null
          (Decl.As_Object_Decl.F_Renaming_Clause)
      then
         Type_Expr := Decl.As_Object_Decl.F_Type_Expr;
      else
         return Unknown_Range;
      end if;

      Typ := Type_Expr.P_Designated_Type_Decl;
      if Libadalang.Analysis.Is_Null (Typ) or else not Typ.P_Is_Scalar_Type
      then
         return Unknown_Range;
      end if;

      declare
         Constraint : constant Subtype_Constraint :=
           Declared_Constraint (Type_Expr, Empty_Flow_State);
      begin
         return
           (if Constraint.Present then Constraint.Bounds
            else Type_Range (Typ, Empty_Flow_State));
      end;
   exception
      when others =>
         return Unknown_Range;
   end Declared_Range;

   function Standing_Fact_Of
     (Key : Libadalang.Analysis.Ada_Node) return Standing_Fact
   is
      Position : Standing_Fact_Maps.Cursor;
      Fact     : Standing_Fact;
   begin
      if not Config.Verification_Mode
        or else Libadalang.Analysis.Is_Null (Key)
        or else Key.Kind /= Libadalang.Common.Ada_Defining_Name
      then
         return Nothing_Standing;
      end if;

      Position := Standing_Facts.Find (Key);
      if Standing_Fact_Maps.Has_Element (Position) then
         return Standing_Fact_Maps.Element (Position);
      end if;

      --  Working the answer out may ask about the same object again.
      Standing_Facts.Include (Key, Nothing_Standing);
      Fact := Decided_Standing_Fact (Key);
      Standing_Facts.Include (Key, Fact);
      return Fact;
   end Standing_Fact_Of;

   procedure Forget_Standing_Facts is
   begin
      Standing_Facts.Clear;
   end Forget_Standing_Facts;

   function Statement_Cannot_Raise
     (Stmt : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      --  Lower case, underscores kept (Normalize_Rule_Name makes them
      --  hyphens, which no pragma name below has).
      function Lower (Node : Libadalang.Analysis.Ada_Node'Class)
        return String
      is (Ada_Text.Canonical_Text (Node));

      --  True when Type_Expr names an enumeration type's first subtype,
      --  which every literal of the type belongs to.
      function Whole_Enumeration
        (Type_Expr : Libadalang.Analysis.Ada_Node'Class) return Boolean
      is
         Decl : Libadalang.Analysis.Basic_Decl;
      begin
         if Libadalang.Analysis.Is_Null (Type_Expr)
           or else Type_Expr.Kind /= Libadalang.Common.Ada_Subtype_Indication
           or else not Libadalang.Analysis.Is_Null
                         (Type_Expr.As_Subtype_Indication.F_Constraint)
         then
            return False;
         end if;
         Decl := Type_Expr.As_Subtype_Indication.F_Name.P_Referenced_Decl;
         return not Libadalang.Analysis.Is_Null (Decl)
           and then Decl.Kind = Libadalang.Common.Ada_Concrete_Type_Decl
           and then Decl.As_Concrete_Type_Decl.F_Type_Def.Kind =
             Libadalang.Common.Ada_Enum_Type_Def;
      end Whole_Enumeration;

      --  The subtype indication of the components of the array type Typ.
      function Component_Type_Expr
        (Typ : Libadalang.Analysis.Base_Type_Decl)
         return Libadalang.Analysis.Type_Expr
      is
         Current : Libadalang.Analysis.Base_Type_Decl := Typ;
      begin
         for Unused in 1 .. 8 loop
            exit when Libadalang.Analysis.Is_Null (Current);
            if Current.Kind = Libadalang.Common.Ada_Subtype_Decl then
               Current := Current.As_Subtype_Decl.F_Subtype
                 .P_Designated_Type_Decl;
            elsif Current.Kind = Libadalang.Common.Ada_Concrete_Type_Decl
              and then Current.As_Concrete_Type_Decl.F_Type_Def.Kind =
                Libadalang.Common.Ada_Array_Type_Def
            then
               return Current.As_Concrete_Type_Decl.F_Type_Def
                 .As_Array_Type_Def.F_Component_Type.F_Type_Expr;
            else
               exit;
            end if;
         end loop;
         return Libadalang.Analysis.No_Type_Expr;
      end Component_Type_Expr;

      --  True when Typ is an array or a record type, or a subtype of one,
      --  and neither it nor a subtype it goes through declares a
      --  predicate. (Has_Subtype_Predicate answers for discrete types.)
      function Composite_Without_Predicate
        (Typ : Libadalang.Analysis.Base_Type_Decl) return Boolean
      is
         Current : Libadalang.Analysis.Base_Type_Decl := Typ;

         function Declares_Predicate
           (Decl : Libadalang.Analysis.Basic_Decl) return Boolean
         is
            function Has (Name : String) return Boolean is
              (Libadalang.Analysis.Exists
                 (Decl.P_Get_Aspect
                    (Langkit_Support.Text.To_Unbounded_Text
                       (Langkit_Support.Text.To_Text (Name)))));
         begin
            return Has ("Predicate") or else Has ("Static_Predicate")
              or else Has ("Dynamic_Predicate");
         end Declares_Predicate;
      begin
         for Unused in 1 .. 8 loop
            if Libadalang.Analysis.Is_Null (Current) then
               return False;
            end if;
            for Part of Current.P_All_Parts loop
               if Declares_Predicate (Part) then
                  return False;
               end if;
            end loop;
            if Current.Kind = Libadalang.Common.Ada_Subtype_Decl then
               Current := Current.As_Subtype_Decl.F_Subtype
                 .P_Designated_Type_Decl;
            else
               return Current.Kind = Libadalang.Common.Ada_Concrete_Type_Decl
                 and then Current.As_Concrete_Type_Decl.F_Type_Def.Kind in
                   Libadalang.Common.Ada_Array_Type_Def
                   | Libadalang.Common.Ada_Record_Type_Def;
            end if;
         end loop;
         return False;
      exception
         when others =>
            return False;
      end Composite_Without_Predicate;

      --  True when Type_Expr is a subtype mark alone, adding no constraint
      --  to the subtype it names.
      function Plain_Mark
        (Type_Expr : Libadalang.Analysis.Ada_Node'Class) return Boolean
      is (not Libadalang.Analysis.Is_Null (Type_Expr)
          and then Type_Expr.Kind = Libadalang.Common.Ada_Subtype_Indication
          and then Libadalang.Analysis.Is_Null
                     (Type_Expr.As_Subtype_Indication.F_Constraint));

      function Same_Decl
        (Left, Right : Libadalang.Analysis.Base_Type_Decl) return Boolean
      is
         use type Libadalang.Analysis.Analysis_Unit;
         use type Langkit_Support.Slocs.Source_Location;
      begin
         return not Libadalang.Analysis.Is_Null (Left)
           and then not Libadalang.Analysis.Is_Null (Right)
           and then Left.Unit = Right.Unit
           and then Langkit_Support.Slocs.Start_Sloc (Left.Sloc_Range) =
             Langkit_Support.Slocs.Start_Sloc (Right.Sloc_Range);
      end Same_Decl;

      --  True when storing a value of the subtype Typ in an object of
      --  that same subtype checks nothing: a scalar subtype or a private
      --  type without discriminants, with no predicate (and, for the
      --  private type, no invariant) on any of its parts.
      function Checks_Nothing_Within
        (Typ : Libadalang.Analysis.Base_Type_Decl) return Boolean
      is
         function Has
           (Decl : Libadalang.Analysis.Basic_Decl; Name : String)
            return Boolean
         is (Libadalang.Analysis.Exists
               (Decl.P_Get_Aspect
                  (Langkit_Support.Text.To_Unbounded_Text
                     (Langkit_Support.Text.To_Text (Name)))));
      begin
         if Typ.P_Is_Scalar_Type then
            return not Has_Subtype_Predicate (Typ);
         elsif Typ.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl
           or else Typ.As_Concrete_Type_Decl.F_Type_Def.Kind /=
             Libadalang.Common.Ada_Private_Type_Def
           or else not Libadalang.Analysis.Is_Null
                         (Typ.As_Concrete_Type_Decl.F_Discriminants)
         then
            return False;
         end if;
         for Part of Typ.P_All_Parts loop
            if Has (Part, "Predicate") or else Has (Part, "Static_Predicate")
              or else Has (Part, "Dynamic_Predicate")
              or else Has (Part, "Type_Invariant")
              or else Has (Part, "Invariant")
            then
               return False;
            end if;
         end loop;
         return True;
      exception
         when others =>
            return False;
      end Checks_Nothing_Within;

      --  True when Value names a constant (deferred or not) declared with
      --  the subtype mark of Typ alone: its value was checked against Typ
      --  when it was declared, and reading it raises nothing
      --  (System.Null_Address).
      function Same_Subtype_Constant
        (Value : Libadalang.Analysis.Ada_Node'Class;
         Typ   : Libadalang.Analysis.Base_Type_Decl) return Boolean
      is
         Decl : Libadalang.Analysis.Basic_Decl;
      begin
         if Value.Kind not in Libadalang.Common.Ada_Identifier
                            | Libadalang.Common.Ada_Dotted_Name
         then
            return False;
         end if;
         Decl := Value.As_Name.P_Referenced_Decl;
         return not Libadalang.Analysis.Is_Null (Decl)
           and then Decl.Kind = Libadalang.Common.Ada_Object_Decl
           and then Decl.As_Object_Decl.F_Has_Constant
           and then Libadalang.Analysis.Is_Null
                      (Decl.As_Object_Decl.F_Renaming_Clause)
           and then Plain_Mark (Decl.As_Object_Decl.F_Type_Expr)
           and then Same_Decl
                      (Decl.As_Object_Decl.F_Type_Expr.P_Designated_Type_Decl,
                       Typ);
      end Same_Subtype_Constant;

      --  True when 0 belongs to Typ whatever the target: Storage_Offset'Last
      --  is at least Integer'Last or the largest storage offset, and
      --  Storage_Offset'First at most -Storage_Offset'Last (RM 13.7.1(11)),
      --  so 0 is in System.Storage_Elements.Storage_Offset and in
      --  Storage_Count (0 .. Storage_Offset'Last), whose bounds depend on
      --  Standard'Address_Size.
      function Holds_Zero
        (Typ : Libadalang.Analysis.Base_Type_Decl) return Boolean
      is
         Name : constant String := Langkit_Support.Text.To_UTF8
           (Typ.P_Canonical_Fully_Qualified_Name);
      begin
         return Name = "system.storage_elements.storage_offset"
           or else Name = "system.storage_elements.storage_count";
      exception
         when others =>
            return False;
      end Holds_Zero;

      --  True when no check fails when Value is stored in an object of
      --  type Typ, of the scalar range Bounds, of an enumeration first
      --  subtype if Enumeration, for an array with the index range Index,
      --  and of the subtype Typ itself if Whole.
      function Fits
        (Value       : Libadalang.Analysis.Ada_Node'Class;
         Typ         : Libadalang.Analysis.Base_Type_Decl;
         Bounds      : Abstract_Range;
         Enumeration : Boolean;
         Index       : Abstract_Range;
         Whole       : Boolean;
         Depth       : Natural) return Boolean
      is
         Assocs : Libadalang.Analysis.Ada_Node;
      begin
         if Depth > 6 or else Libadalang.Analysis.Is_Null (Value)
           or else Libadalang.Analysis.Is_Null (Typ)
           or else Typ.P_Is_Tagged_Type
           or else Typ.P_Is_Access_Type
         then
            return False;
         elsif Value.Kind = Libadalang.Common.Ada_Paren_Expr then
            return Fits (Value.As_Paren_Expr.F_Expr, Typ, Bounds,
                         Enumeration, Index, Whole, Depth + 1);
         elsif Whole and then Checks_Nothing_Within (Typ)
           and then Same_Subtype_Constant (Value, Typ)
         then
            return True;
         elsif (if Typ.P_Is_Scalar_Type then Has_Subtype_Predicate (Typ)
                else not Composite_Without_Predicate (Typ))
         then
            return False;
         end if;

         if Value.Kind in Libadalang.Common.Ada_Aggregate
                        | Libadalang.Common.Ada_Bracket_Aggregate
         then
            if not Libadalang.Analysis.Is_Null
                     (Value.As_Base_Aggregate.F_Ancestor_Expr)
            then
               return False;
            end if;
            Assocs := Libadalang.Analysis.Ada_Node
              (Value.As_Base_Aggregate.F_Assocs);

            if Typ.P_Is_Array_Type then
               if not Libadalang.Analysis.Is_Null (Typ.P_Index_Type (1)) then
                  return False;  --  more than one dimension
               end if;
               declare
                  Element : constant Libadalang.Analysis.Type_Expr :=
                    Component_Type_Expr (Typ);
                  Element_Type : Libadalang.Analysis.Base_Type_Decl;
                  Constraint   : Subtype_Constraint;
                  Element_Bounds : Abstract_Range;
                  Positional   : Natural := 0;
               begin
                  if Libadalang.Analysis.Is_Null (Element) then
                     return False;
                  end if;
                  Element_Type := Element.P_Designated_Type_Decl;
                  Constraint := Declared_Constraint (Element, Empty_Flow_State);
                  Element_Bounds :=
                    (if Constraint.Present then Constraint.Bounds
                     elsif Libadalang.Analysis.Is_Null (Element_Type)
                       or else not Element_Type.P_Is_Scalar_Type
                     then Unknown_Range
                     else Type_Range (Element_Type, Empty_Flow_State));
                  for Assoc of Assocs.Children loop
                     if Assoc.Kind /= Libadalang.Common.Ada_Aggregate_Assoc
                       or else not Fits
                         (Assoc.As_Aggregate_Assoc.F_R_Expr, Element_Type,
                          Element_Bounds, Whole_Enumeration (Element),
                          Array_Index_Range (Element_Type, 1, Empty_Flow_State),
                          Plain_Mark (Element), Depth + 1)
                     then
                        return False;
                     end if;
                     declare
                        Designators : constant Libadalang.Analysis.Ada_Node :=
                          Libadalang.Analysis.Ada_Node
                            (Assoc.As_Aggregate_Assoc.F_Designators);
                     begin
                        if Designators.Children_Count = 0 then
                           Positional := Positional + 1;
                        elsif Designators.Children_Count /= 1
                          or else Designators.Child (1).Kind /=
                            Libadalang.Common.Ada_Others_Designator
                          or else Assocs.Children_Count /= 1
                        then
                           return False;
                        end if;
                     end;
                  end loop;
                  --  "others" alone takes the bounds of the target; a
                  --  positional aggregate has to have its length, which
                  --  the declaration of the target gives, or else its type.
                  if Positional = 0 then
                     return True;
                  end if;
                  declare
                     Bounds_Of_Target : constant Abstract_Range :=
                       (if Index.Has_Low and then Index.Has_High then Index
                        else Array_Index_Range (Typ, 1, Empty_Flow_State));
                  begin
                     return Bounds_Of_Target.Has_Low
                       and then Bounds_Of_Target.Has_High
                       and then Bounds_Of_Target.High - Bounds_Of_Target.Low
                         + 1 = Long_Long_Integer (Positional);
                  end;
               end;

            elsif Typ.P_Is_Record_Type then
               if Typ.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl
                 or else Typ.As_Concrete_Type_Decl.F_Type_Def.Kind /=
                   Libadalang.Common.Ada_Record_Type_Def
                 or else not Libadalang.Analysis.Is_Null
                               (Typ.As_Concrete_Type_Decl.F_Discriminants)
               then
                  return False;
               end if;
               for Assoc of Assocs.Children loop
                  if Assoc.Kind /= Libadalang.Common.Ada_Aggregate_Assoc then
                     return False;
                  end if;
                  declare
                     Designators : constant Libadalang.Analysis.Ada_Node :=
                       Libadalang.Analysis.Ada_Node
                         (Assoc.As_Aggregate_Assoc.F_Designators);
                     Key       : Libadalang.Analysis.Ada_Node;
                     Component : Libadalang.Analysis.Basic_Decl;
                     Type_Expr : Libadalang.Analysis.Type_Expr;
                  begin
                     if Designators.Children_Count /= 1
                       or else Designators.Child (1).Kind /=
                         Libadalang.Common.Ada_Identifier
                     then
                        return False;
                     end if;
                     Key := Libadalang.Analysis.Ada_Node
                       (Designators.Child (1).As_Name
                          .P_Referenced_Defining_Name);
                     if Libadalang.Analysis.Is_Null (Key) then
                        return False;
                     end if;
                     Component := Key.As_Defining_Name.P_Basic_Decl;
                     if Libadalang.Analysis.Is_Null (Component)
                       or else Component.Kind /=
                         Libadalang.Common.Ada_Component_Decl
                     then
                        return False;
                     end if;
                     Type_Expr :=
                       Component.As_Component_Decl.F_Component_Def.F_Type_Expr;
                     if not Fits
                       (Assoc.As_Aggregate_Assoc.F_R_Expr,
                        Type_Expr.P_Designated_Type_Decl,
                        Declared_Range (Key), Whole_Enumeration (Type_Expr),
                        Declared_Index_Range (Key, 1, Empty_Flow_State),
                        Plain_Mark (Type_Expr), Depth + 1)
                     then
                        return False;
                     end if;
                  end;
               end loop;
               return Assocs.Children_Count > 0;
            end if;
            return False;
         end if;

         if not Typ.P_Is_Scalar_Type then
            return False;
         elsif Value.Kind = Libadalang.Common.Ada_Char_Literal then
            return Enumeration;
         elsif Value.Kind in Libadalang.Common.Ada_Identifier
                           | Libadalang.Common.Ada_Dotted_Name
         then
            declare
               Decl : constant Libadalang.Analysis.Basic_Decl :=
                 Value.As_Name.P_Referenced_Decl;
            begin
               if not Libadalang.Analysis.Is_Null (Decl)
                 and then Decl.Kind = Libadalang.Common.Ada_Enum_Literal_Decl
               then
                  return Enumeration;
               end if;
            end;
         end if;

         declare
            Known : Abstract_Int := Integer_Value (Value, Empty_Flow_State);
         begin
            if not Known.Known then
               Known := Named_Number_Value (Value);
            end if;
            return Known.Known
              and then ((Bounds.Has_Low and then Bounds.Has_High
                         and then Bounds.Low <= Known.Value
                         and then Known.Value <= Bounds.High)
                        or else (Known.Value = 0 and then Whole
                                 and then Holds_Zero (Typ)));
         end;
      end Fits;
   begin
      case Stmt.Kind is
         when Libadalang.Common.Ada_Null_Stmt =>
            return True;

         when Libadalang.Common.Ada_Pragma_Node =>
            declare
               Name : constant String := Lower (Stmt.As_Pragma_Node.F_Id);
            begin
               return Name = "warnings" or else Name = "unreferenced"
                 or else Name = "unmodified" or else Name = "annotate"
                 or else Name = "style_checks"
                 or else Name = "inspection_point";
            end;

         when Libadalang.Common.Ada_Assign_Stmt =>
            declare
               Dest : constant Libadalang.Analysis.Name :=
                 Stmt.As_Assign_Stmt.F_Dest;
               Key  : Libadalang.Analysis.Ada_Node;
               Decl : Libadalang.Analysis.Basic_Decl;
               Type_Expr : Libadalang.Analysis.Type_Expr;
            begin
               if Dest.Kind /= Libadalang.Common.Ada_Identifier then
                  return False;
               end if;
               Key := Libadalang.Analysis.Ada_Node
                 (Dest.P_Referenced_Defining_Name);
               if Libadalang.Analysis.Is_Null (Key) then
                  return False;
               end if;
               Decl := Key.As_Defining_Name.P_Basic_Decl;
               if Libadalang.Analysis.Is_Null (Decl) then
                  return False;
               elsif Decl.Kind = Libadalang.Common.Ada_Param_Spec then
                  Type_Expr := Decl.As_Param_Spec.F_Type_Expr;
               elsif Decl.Kind = Libadalang.Common.Ada_Object_Decl
                 and then Libadalang.Analysis.Is_Null
                            (Decl.As_Object_Decl.F_Renaming_Clause)
               then
                  Type_Expr := Decl.As_Object_Decl.F_Type_Expr;
               else
                  return False;
               end if;
               return Fits
                 (Stmt.As_Assign_Stmt.F_Expr, Type_Expr.P_Designated_Type_Decl,
                  Declared_Range (Key), Whole_Enumeration (Type_Expr),
                  Declared_Index_Range (Key, 1, Empty_Flow_State),
                  Plain_Mark (Type_Expr), 0);
            end;

         when others =>
            return False;
      end case;
   exception
      when others =>
         return False;
   end Statement_Cannot_Raise;

begin
   Set_Standing_Oracle (Standing_Fact_Of'Access);
end Adalang_Analyzer.Flow_Eval;
