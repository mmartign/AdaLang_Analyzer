--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Calendar;
with Ada.Command_Line;
with Ada.Containers.Hashed_Maps;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Indefinite_Hashed_Sets;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Strings.Unbounded.Hash;
with Ada.Text_IO;

with GNAT.MD5;
with GNAT.OS_Lib;

with Langkit_Support.Slocs;
with Langkit_Support.Text;

with Libadalang.Common;

with Adalang_Analyzer.Ada_Text;
with Adalang_Analyzer.Config; use Adalang_Analyzer.Config;
with Adalang_Analyzer.Flow_Eval;
with Adalang_Analyzer.Jobs;
with Adalang_Analyzer.Solver_Processes;
with Adalang_Analyzer.Solver_Spawn;
with Adalang_Analyzer.Text_Utils;

package body Adalang_Analyzer.VC_Prover is

   use type Libadalang.Analysis.Ada_Node;
   use type Libadalang.Common.Ada_Node_Kind_Type;
   use type Libadalang.Common.Call_Expr_Kind;
   use type Adalang_Analyzer.Flow_Domain.Abstract_Bool;
   use type Adalang_Analyzer.Flow_Domain.Object_Class;
   use type Ada.Containers.Count_Type;
   use type GNAT.OS_Lib.File_Descriptor;
   use type GNAT.OS_Lib.String_Access;

   package Domain renames Adalang_Analyzer.Flow_Domain;
   package Eval renames Adalang_Analyzer.Flow_Eval;

   --  Scalar formals are substituted with SMT terms. Composite objects
   --  need a different kind of substitution: record-component symbols are
   --  keyed by the enclosing object's defining name, so retain the actual
   --  object's identity for dotted-name translation in an inlined callee.
   --  Path is the part of Actual the formal stands for, as in a
   --  Symbol_Key, where it is not the whole of it.
   type Object_Binding is record
      Formal : Libadalang.Analysis.Ada_Node;
      Actual : Libadalang.Analysis.Ada_Node;
      Path   : Unbounded_String;
   end record;

   package Object_Binding_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Object_Binding);

   type Translation_Context is record
      State           : Domain.Flow_State;
      Symbols         : Symbolic_State := Empty_Symbolic_State;
      Object_Bindings : Object_Binding_Vectors.Vector;
      Failure_Reason  : Unsupported_Reason := No_Unsupported_Reason;
      Failure_Node    : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node;
      Inlining_Path   : Unbounded_String;
      Supported       : Boolean := True;
      Priming_Old     : Boolean := False;
      --  While Prime_Old reads the prefixes of X'Old in the state they are
      --  to be read in: X'Old is then X.
      Depth           : Natural := 0;
      --  How many expression-function inlinings or quantifier scopes deep
      --  the current translation is, scoped per call-tree branch (see
      --  Inlined_Call_Term and the Ada_Quantified_Expr case in
      --  Boolean_Term) -- never propagated back to a parent context, only
      --  used to bound how deep a single recursive translation may go.
      Expanded        : Natural := 0;
      --  How many quantified expressions taken value by value the current
      --  translation is inside of (Boolean_Term), down through inlined
      --  bodies, whose contexts are copies of their caller's.
   end record;

   --  The state X'Old reads X in, while Set_Old_State has given one: the
   --  state on entry for the postcondition of the subprogram verified, the
   --  state before a call for the postcondition of the callee, Scalars
   --  being the terms the callee's scalar formals had there. A symbol
   --  names one value wherever it is known on a path that goes through no
   --  loop between the two places, so a term of that state is one in the
   --  state where X'Old is read, and so is each fact it holds.
   type Old_Context is record
      Present : Boolean := False;
      Flow    : Domain.Flow_State;
      Symbols : Symbolic_State := Empty_Symbolic_State;
      Scalars : Symbolic_Binding_Vectors.Vector;
   end record;

   Old_View : Old_Context;

   --  A place whose path starts with Old_Mark is the place as it was in
   --  that state (Location of X'Old): its parts are read there.
   Old_Mark : constant Character := ''';

   function Is_Old_Path (Path : Unbounded_String) return Boolean is
     (Length (Path) > 0 and then Element (Path, 1) = Old_Mark);

   --  The place of X'Loop_Entry is the attribute reference itself, with
   --  the path Entry_Path (Location): its value is the root Enter_Loop
   --  gives it on each way into the loop, which no name of the program
   --  reaches and no write renews.
   Entry_Path : constant String := "!entry";

   function Is_Entry_Path (Path : Unbounded_String) return Boolean is
     (Length (Path) >= Entry_Path'Length
      and then Slice (Path, 1, Entry_Path'Length) = Entry_Path);

   --  The paths of the keys, under the key of a function, of the first and
   --  the last bound of its result where that is an array (Assign_Result):
   --  "~" is no part of an Ada name, nor of another path.
   Result_First_Path : constant String := "~rf";
   Result_Last_Path  : constant String := "~rl";

   --  The key of the first (Path Result_First_Path) or the last
   --  (Result_Last_Path) bound of the result of the function whose key is
   --  Function_Key.
   function Result_Bound_Key
     (Function_Key : Libadalang.Analysis.Ada_Node;
      Path         : String) return Symbol_Key is
     (Object    => Function_Key,
      Component => Libadalang.Analysis.No_Ada_Node,
      Path      => To_Unbounded_String (Path));

   function Is_Loop_Entry
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
     (not Libadalang.Analysis.Is_Null (Node)
      and then Node.Kind = Libadalang.Common.Ada_Attribute_Ref
      and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                 (Adalang_Analyzer.Ada_Text.Node_Text
                    (Node.As_Attribute_Ref.F_Attribute)) = "loop-entry");

   --  Generated code reaches a scalar through a chain of expression
   --  functions (RecordFlux: Sufficient_Space, Available_Space,
   --  Field_First, Field_First_Internal, Field_First_X), and a fact and a
   --  goal about one such value meet only if both are read down to it: at
   --  four, one of them was often left a term of its own. Eight leaves
   --  room; twelve gave nothing more on the benchmark corpora.
   Max_Inline_Depth : constant := 8;

   --  An expression function that uses a formal several times repeats the
   --  term of the actual as often, so that a few levels of them multiply:
   --  aclida's UTF-8 walk (Step_Width, Width, Octet_At, ...) reached terms
   --  of gigabytes within Max_Inline_Depth. A term longer than this, in
   --  characters, is given up, and the call that gave it is translated as
   --  a function of its arguments where it can be. The longest term a proof
   --  of the benchmark corpora needs has 248,265 (RecordFlux's
   --  Field_Condition, in CoAP-SPARK's Main_Loop); a limit of 100,000 lost
   --  two preconditions there.
   Max_Term_Length : constant := 1_000_000;

   procedure Mark_Unsupported
     (Context : in out Translation_Context;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Reason  : Unsupported_Reason)
   is
   begin
      Context.Supported := False;
      if Context.Failure_Reason = No_Unsupported_Reason then
         Context.Failure_Reason := Reason;
         if not Libadalang.Analysis.Is_Null (Node) then
            Context.Failure_Node := Libadalang.Analysis.Ada_Node (Node);
         end if;
      end if;
   end Mark_Unsupported;

   --  Term, the translation of Node, or no term when it is longer than
   --  Max_Term_Length.
   function Within_Limit
     (Term    : Unbounded_String;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is
   begin
      if Length (Term) <= Max_Term_Length then
         return Term;
      end if;
      Mark_Unsupported (Context, Node, Term_Too_Large);
      return Null_Unbounded_String;
   end Within_Limit;

   procedure Copy_Failure
     (Target : in out Translation_Context;
      Source : Translation_Context)
   is
   begin
      Target.Supported := Source.Supported;
      if not Source.Supported then
         Target.Failure_Reason := Source.Failure_Reason;
         Target.Failure_Node := Source.Failure_Node;
         Target.Inlining_Path := Source.Inlining_Path;
      end if;
   end Copy_Failure;

   function Unsupported_Provenance_For
     (Context  : Translation_Context;
      Fallback : Libadalang.Analysis.Ada_Node'Class)
      return Unsupported_Provenance
   is
      Node : constant Libadalang.Analysis.Ada_Node :=
        (if Libadalang.Analysis.Is_Null (Context.Failure_Node)
         then Libadalang.Analysis.Ada_Node (Fallback)
         else Context.Failure_Node);
   begin
      return
        (Reason =>
           (if Context.Failure_Reason = No_Unsupported_Reason
            then Unsupported_Expression_Kind
            else Context.Failure_Reason),
         Blocking_Expression =>
           (if Libadalang.Analysis.Is_Null (Node)
            then Null_Unbounded_String
            else To_Unbounded_String
              (Adalang_Analyzer.Ada_Text.Node_Text (Node))),
         Inline_Path => Context.Inlining_Path);
   exception
      when others =>
         return
           (Reason              => Translation_Error,
            Blocking_Expression => Null_Unbounded_String,
            Inline_Path         => Context.Inlining_Path);
   end Unsupported_Provenance_For;

   --  True when Node calls a function without an argument list: "Inv",
   --  "Pkg.Inv". An enumeration literal, which the language takes for a
   --  function too, is not one.
   function Is_Parameterless_Call
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Decl : Libadalang.Analysis.Basic_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind not in
          Libadalang.Common.Ada_Identifier | Libadalang.Common.Ada_Dotted_Name
        or else not Node.As_Name.P_Is_Call
      then
         return False;
      end if;
      Decl := Node.As_Name.P_Referenced_Decl;
      return not Libadalang.Analysis.Is_Null (Decl)
        and then Decl.Kind in
          Libadalang.Common.Ada_Subp_Decl
            | Libadalang.Common.Ada_Expr_Function
            | Libadalang.Common.Ada_Subp_Body
            | Libadalang.Common.Ada_Subp_Renaming_Decl
            | Libadalang.Common.Ada_Generic_Subp_Instantiation
        and then not Libadalang.Analysis.Is_Null (Decl.P_Subp_Spec_Or_Null)
        and then Decl.P_Subp_Spec_Or_Null.As_Subp_Spec.F_Subp_Kind.Kind =
          Libadalang.Common.Ada_Subp_Kind_Function;
   exception
      when others =>
         return False;
   end Is_Parameterless_Call;

   --  The name of the function Call calls: that of a call with arguments,
   --  or Call itself for one without (Is_Parameterless_Call).
   function Called_Name
     (Call : Libadalang.Analysis.Name'Class) return Libadalang.Analysis.Name
   is
     (if Call.Kind = Libadalang.Common.Ada_Call_Expr
      then Call.As_Call_Expr.F_Name
      else Call.As_Name);

   --  The operator of a unary or binary operation, which stands for the
   --  call where a declaration defines the operator.
   function Operator_Name
     (Node : Libadalang.Analysis.Ada_Node'Class) return Libadalang.Analysis.Name
   is
     (if Node.Kind = Libadalang.Common.Ada_Un_Op
      then Node.As_Un_Op.F_Op.As_Name
      else Node.As_Bin_Op.F_Op.As_Name);

   --  The operation an operator stands for as a call.
   function Operation (Call : Libadalang.Analysis.Name'Class)
      return Libadalang.Analysis.Ada_Node
   is
     (if Call.Kind in Libadalang.Common.Ada_Op then Call.Parent
      else Libadalang.Analysis.No_Ada_Node);

   function Appended_Path
     (Path : Unbounded_String;
      Call : Libadalang.Analysis.Name'Class) return Unbounded_String
   is
      Name : constant String :=
        Adalang_Analyzer.Ada_Text.Node_Text (Called_Name (Call));
   begin
      return To_Unbounded_String
        ((if Length (Path) = 0 then Name
          else To_String (Path) & " -> " & Name));
   exception
      when others =>
         return Path;
   end Appended_Path;

   function Trimmed_Image (Value : Long_Long_Integer) return String is
     (Ada.Strings.Fixed.Trim
        (Long_Long_Integer'Image (Value), Ada.Strings.Both));

   function SMT_Integer (Value : Long_Long_Integer) return String is
      Image : constant String := Trimmed_Image (Value);
   begin
      if Image (Image'First) = '-' then
         return "(- " & Image (Image'First + 1 .. Image'Last) & ")";
      else
         return Image;
      end if;
   end SMT_Integer;

   function Natural_Image (Value : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (Value), Ada.Strings.Both));

   --  The numeral of Base ** Exponent, of any size: SMT-LIB integers are
   --  unbounded, so 2 ** 63 and above are numerals as any other. Base is
   --  a small natural number (at most 1_024).
   function Power_Numeral
     (Base : Long_Long_Integer; Exponent : Natural) return String
   is
      --  Decimal digits, the most significant first.
      Number : Unbounded_String := To_Unbounded_String ("1");

      function Digit (Value : Long_Long_Integer) return Character is
        (Character'Val (Character'Pos ('0') + Integer (Value mod 10)));
   begin
      for Step in 1 .. Exponent loop
         declare
            Decimal : constant String := To_String (Number);
            Carry   : Long_Long_Integer := 0;
            Next    : Unbounded_String;
         begin
            for Index in reverse Decimal'Range loop
               Carry := Carry +
                 Long_Long_Integer
                   (Character'Pos (Decimal (Index)) - Character'Pos ('0')) *
                 Base;
               Next := Digit (Carry) & Next;
               Carry := Carry / 10;
            end loop;
            while Carry > 0 loop
               Next := Digit (Carry) & Next;
               Carry := Carry / 10;
            end loop;
            --  0 ** N, N > 0: one zero.
            while Length (Next) > 1 and then Element (Next, 1) = '0' loop
               Delete (Next, 1, 1);
            end loop;
            Number := Next;
         end;
      end loop;
      return To_String (Number);
   end Power_Numeral;

   --  The value of Term where it is a numeral of at most three digits.
   function Small_Numeral
     (Term : String; Value : out Natural) return Boolean
   is
   begin
      Value := 0;
      if Term'Length not in 1 .. 3 then
         return False;
      end if;
      for C of Term loop
         if C not in '0' .. '9' then
            return False;
         end if;
         Value := Value * 10 + (Character'Pos (C) - Character'Pos ('0'));
      end loop;
      return True;
   end Small_Numeral;

   --  A term that is not a symbol or a literal is bound once by a "let":
   --  written out three times, a nest of them grows exponentially.
   function Abs_Of (Term : String) return String is
     (if Ada.Strings.Fixed.Index (Term, "(") = 0
      then "(ite (>= " & Term & " 0) " & Term & " (- " & Term & "))"
      else "(let ((ada!a " & Term & ")) (ite (>= ada!a 0) ada!a (- ada!a)))");

   --  A plain object's name is derived from its own defining name's source
   --  location, as before. A record-component key (Key.Component set)
   --  additionally suffixes the component's own name text, since the
   --  component's declaration -- shared by every object of the record
   --  type -- has no location of its own that would distinguish
   --  "TheAdmin.RolePresent" from "SomeOtherAdmin.RolePresent"; the
   --  object part of the name already does that.
   --
   --  The name also carries a number for the object's file. A subprogram's
   --  declaration and its body are in two files, and objects of the two
   --  can be declared at the same line and column: under one name, what
   --  is known of one would be taken for the other (FP-110).
   package File_Number_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Positive,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");
   File_Numbers : File_Number_Maps.Map;

   procedure Number_File (Filename : String; Number : out Positive) is
      Position : constant File_Number_Maps.Cursor :=
        File_Numbers.Find (Filename);
   begin
      if File_Number_Maps.Has_Element (Position) then
         Number := File_Number_Maps.Element (Position);
      else
         Number := Natural (File_Numbers.Length) + 1;
         File_Numbers.Insert (Filename, Number);
      end if;
   end Number_File;

   --  The number of a file as a symbol carries it. Files are numbered as
   --  the analysis meets them, so the number of one depends on which other
   --  files were analyzed before it. A query must not: a solver's answer
   --  to a formula at the edge of what it decides can change with the
   --  names in it, and the verdict on a subprogram would then depend on
   --  what else the run analyzed. Renumbered gives a query numbers of its
   --  own before it is sent.
   File_Mark_Character : constant Character := '#';

   function File_Mark (File : Positive) return String is
     (File_Mark_Character & Natural_Image (File) & File_Mark_Character);

   package File_Rank_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Positive);

   --  Formula with each file number, as File_Mark wrote it, replaced by
   --  the rank of that file among those Formula names, in the order it
   --  names them. Two files keep two numbers.
   function Renumbered (Formula : String) return String is
      Result : Unbounded_String;
      Seen   : File_Rank_Vectors.Vector;
      Index  : Natural := Formula'First;

      function Rank (File : Positive) return Positive is
      begin
         for Position in 1 .. Natural (Seen.Length) loop
            if Seen.Element (Position) = File then
               return Position;
            end if;
         end loop;
         Seen.Append (File);
         return Positive (Seen.Length);
      end Rank;
   begin
      while Index <= Formula'Last loop
         declare
            Stop : Natural := Index + 1;
         begin
            if Formula (Index) = File_Mark_Character then
               while Stop <= Formula'Last
                 and then Formula (Stop) in '0' .. '9'
               loop
                  Stop := Stop + 1;
               end loop;
            end if;

            if Formula (Index) = File_Mark_Character
              and then Stop > Index + 1
              and then Stop <= Formula'Last
              and then Formula (Stop) = File_Mark_Character
            then
               Append
                 (Result,
                  Natural_Image
                    (Rank (Positive'Value (Formula (Index + 1 .. Stop - 1)))));
               Index := Stop + 1;
            else
               Append (Result, Formula (Index));
               Index := Index + 1;
            end if;
         end;
      end loop;
      return To_String (Result);
   end Renumbered;

   function Root_Name
     (Key    : Symbol_Key;
      Prefix : String := "b") return String
   is
      File : Positive;
   begin
      Number_File (Key.Object.Unit.Get_Filename, File);
      declare
         Object_Name : constant String :=
           Prefix & File_Mark (File) & "_" &
           Natural_Image (Natural (Key.Object.Sloc_Range.Start_Line)) & "_" &
           Natural_Image (Natural (Key.Object.Sloc_Range.Start_Column));
      begin
         if Libadalang.Analysis.Is_Null (Key.Component) then
            return Object_Name & To_String (Key.Path);
         end if;
         --  Neither "." nor "@" can be part of an Ada name, so that a
         --  path is never taken for one, nor can "!": the value of the
         --  object or of the part Path leads to (Value_Key, Part_Key), and
         --  Object'Constrained (Constrained_Key), whose components are the
         --  object and the list of its names, are not named by the text of
         --  those, which is that of a component of the same name (FP-120).
         if Key.Component = Key.Object then
            return Object_Name & To_String (Key.Path) & "!value";
         elsif Key.Component.Kind = Libadalang.Common.Ada_Defining_Name_List
         then
            return Object_Name & To_String (Key.Path) & "!constrained";
         end if;
         return Object_Name & To_String (Key.Path) & "_" &
           Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
             (Adalang_Analyzer.Ada_Text.Node_Text (Key.Component));
      end;
   end Root_Name;

   --  The keys, by name, that the term of an access value has been made
   --  for. A key stands for one object, or one part of one, the type of
   --  which never changes: what is noted holds for the whole run.
   package Key_Name_Sets is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Boolean,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");
   Access_Value_Keys : Key_Name_Sets.Map;

   function Is_Access_Expression
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean is
   begin
      return Node.Kind in Libadalang.Common.Ada_Expr
        and then not Libadalang.Analysis.Is_Null
          (Node.As_Expr.P_Expression_Type)
        and then Node.As_Expr.P_Expression_Type.P_Is_Access_Type;
   exception
      when others =>
         return False;
   end Is_Access_Expression;

   procedure Note_Access_Value
     (Key  : Symbol_Key;
      Node : Libadalang.Analysis.Ada_Node'Class) is
   begin
      if Is_Access_Expression (Node) then
         Access_Value_Keys.Include (Root_Name (Key), True);
      end if;
   end Note_Access_Value;

   --  True for a key of an access value that is not in an element of an
   --  array.
   function Is_Access_Value (Key : Symbol_Key) return Boolean is
     (Ada.Strings.Unbounded.Index (Key.Path, "@") = 0
      and then Access_Value_Keys.Contains (Root_Name (Key)));

   function Binding_Index
     (State : Symbolic_State;
      Key   : Symbol_Key) return Natural
   is
   begin
      for Index in 1 .. Natural (State.Bindings.Length) loop
         if State.Bindings.Element (Index).Key = Key then
            return Index;
         end if;
      end loop;
      return 0;
   end Binding_Index;

   function Alias_Object
     (State    : Symbolic_State;
      From, To : Libadalang.Analysis.Ada_Node) return Symbolic_State
   is
      Result : Symbolic_State := State;

      procedure Bind (Key : Symbol_Key; Sort : Scalar_Sort; Term : String) is
         --  A value key's component is the object itself.
         Target : constant Symbol_Key :=
           (Object    => To,
            Component => (if Key.Component = From then To
                          else Key.Component),
            Path      => Key.Path);
         Index  : constant Natural := Binding_Index (Result, Target);
         Item   : constant Symbolic_Binding :=
           (Key => Target, Sort => Sort, Term => To_Unbounded_String (Term));
      begin
         --  The two keys are of one object, and so of one type.
         if Is_Access_Value (Key) then
            Access_Value_Keys.Include (Root_Name (Target), True);
         end if;
         if Index = 0 then
            Result.Bindings.Append (Item);
         else
            Result.Bindings.Replace_Element (Index, Item);
         end if;
      end Bind;
   begin
      if Libadalang.Analysis.Is_Null (From)
        or else Libadalang.Analysis.Is_Null (To)
      then
         return Result;
      end if;

      --  An unassigned key still denotes its root; an assigned one, its
      --  binding's term. Bindings are applied last so they win.
      for Root of State.Roots loop
         if Root.Key.Object = From
           and then Binding_Index (State, Root.Key) = 0
         then
            Bind (Root.Key, Root.Sort, To_String (Root.Name));
         end if;
      end loop;
      for Binding of State.Bindings loop
         if Binding.Key.Object = From then
            Bind (Binding.Key, Binding.Sort, To_String (Binding.Term));
         end if;
      end loop;
      return Result;
   end Alias_Object;

   function Root_Index
     (State : Symbolic_State;
      Name  : String) return Natural
   is
   begin
      for Index in 1 .. Natural (State.Roots.Length) loop
         if To_String (State.Roots.Element (Index).Name) = Name then
            return Index;
         end if;
      end loop;
      return 0;
   end Root_Index;

   Component_Subtypes_Hold : Boolean := False;

   procedure Assume_Component_Subtypes (Enabled : Boolean) is
   begin
      Component_Subtypes_Hold := Enabled;
      --  So does the range of an element read at an unknown index.
      Eval.Assume_Component_Subtypes (Enabled);
   end Assume_Component_Subtypes;

   --  The bounds of the root for a scalar component of a record object:
   --  where Assume_Component_Subtypes says so, those of the subtype the
   --  component is declared with, as far as they are fixed whatever the
   --  state. A root for the value of a whole object (Value_Key) has none.
   --
   --  The range a declaration gives does not change, and working it out
   --  costs a resolution of the component's type: it is kept.
   package Declared_Range_Maps is new Ada.Containers.Hashed_Maps
     (Key_Type        => Libadalang.Analysis.Ada_Node,
      Element_Type    => Domain.Abstract_Range,
      Hash            => Libadalang.Analysis.Hash,
      Equivalent_Keys => Libadalang.Analysis."=",
      "="             => Domain."=");
   Declared_Ranges : Declared_Range_Maps.Map;

   procedure Find_Declared_Range
     (Component : Libadalang.Analysis.Ada_Node;
      Bounds    : out Domain.Abstract_Range)
   is
      Position : constant Declared_Range_Maps.Cursor :=
        Declared_Ranges.Find (Component);
   begin
      if Declared_Range_Maps.Has_Element (Position) then
         Bounds := Declared_Range_Maps.Element (Position);
         return;
      end if;
      Bounds := Eval.Declared_Range (Component);
      Declared_Ranges.Include (Component, Bounds);
   end Find_Declared_Range;

   function Component_Bounds (Key : Symbol_Key) return Domain.Abstract_Range
   is
      Bounds : Domain.Abstract_Range;
   begin
      if not Component_Subtypes_Hold or else Key.Component = Key.Object then
         return Domain.Unknown_Range;
      end if;
      Find_Declared_Range (Key.Component, Bounds);
      return Bounds;
   end Component_Bounds;

   procedure Add_Root
     (State           : in out Symbolic_State;
      Name            : String;
      Key             : Symbol_Key;
      Sort            : Scalar_Sort;
      Flow            : Domain.Flow_State;
      Enum_Bounds     : Domain.Abstract_Range := Domain.Unknown_Range;
      Explicit_Bounds : Domain.Abstract_Range := Domain.Unknown_Range)
   is
      --  The scalar interval domain (Flow_Range_Lookup) never tracks
      --  enum-typed objects, nor any record component -- Enum_Sort roots
      --  get their bounds from the enum type's own literal count instead
      --  (supplied by the caller), and a record-component root gets no
      --  declared bounds at all (Flow_Range_Lookup has no notion of
      --  "Key.Object.Key.Component" to look up). Explicit_Bounds is the
      --  same idea generalized to a non-enum root the caller already knows
      --  a sound bound for from the language itself rather than from flow
      --  tracking -- e.g. an unconstrained array's 'Length, which is
      --  always >= 0 regardless of what Flow_Range_Lookup could ever infer
      --  about the array object itself.
      Range_Value : constant Domain.Abstract_Range :=
        (if Sort = Enum_Sort then Enum_Bounds
         elsif Explicit_Bounds.Has_Low or else Explicit_Bounds.Has_High
           then Explicit_Bounds
         elsif not Libadalang.Analysis.Is_Null (Key.Component)
           then Component_Bounds (Key)
         else Domain.Flow_Range_Lookup (Flow, Key.Object));
      Has_Low     : constant Boolean :=
        Sort in Integer_Sort | Enum_Sort and then Range_Value.Has_Low;
      Has_High    : constant Boolean :=
        Sort in Integer_Sort | Enum_Sort and then Range_Value.Has_High;
      Existing    : constant Natural := Root_Index (State, Name);
   begin
      if Existing /= 0 then
         --  The fixed-point run reaches a merge point more than once, each
         --  time minting the same root name for the same object from a
         --  flow state that has grown since. The root must cover every
         --  value seen so far: keeping the bounds of the first visit would
         --  leave it confined to an early, narrower interval (FP-090).
         declare
            Current : Symbol_Root := State.Roots.Element (Existing);
         begin
            if Current.Has_Low and then Has_Low then
               Current.Low :=
                 Long_Long_Integer'Min (Current.Low, Range_Value.Low);
            else
               Current.Has_Low := False;
            end if;
            if Current.Has_High and then Has_High then
               Current.High :=
                 Long_Long_Integer'Max (Current.High, Range_Value.High);
            else
               Current.Has_High := False;
            end if;
            State.Roots.Replace_Element (Existing, Current);
         end;
         return;
      end if;

      State.Roots.Append
        ((Name     => To_Unbounded_String (Name),
          Key      => Key,
          Sort     => Sort,
          Has_Low  => Has_Low,
          Low      => Range_Value.Low,
          Has_High => Has_High,
          High     => Range_Value.High));
   end Add_Root;

   procedure Include_Root
     (State : in out Symbolic_State;
      Item  : Symbol_Root);

   --  State with the symbols of the old state and what it knows of them.
   procedure Merge_Old_State (State : in out Symbolic_State) is
   begin
      for Item of Old_View.Symbols.Roots loop
         Include_Root (State, Item);
      end loop;
      for Fact of Old_View.Symbols.Assumptions loop
         if not State.Assumptions.Contains (Fact) then
            State.Assumptions.Append (Fact);
         end if;
      end loop;
   end Merge_Old_State;

   function Symbol_For
     (Context         : in out Translation_Context;
      Key             : Symbol_Key;
      Sort            : Scalar_Sort;
      Enum_Bounds     : Domain.Abstract_Range := Domain.Unknown_Range;
      Explicit_Bounds : Domain.Abstract_Range := Domain.Unknown_Range)
      return String
   is
      Binding : constant Natural := Binding_Index (Context.Symbols, Key);
   begin
      if Libadalang.Analysis.Is_Null (Key.Object) then
         Mark_Unsupported (Context, Key.Object, Null_Expression);
         return "";
      elsif Domain.Classify (Key.Object) /= Domain.Tracked then
         --  Two reads of a volatile, aliased or renamed object need not see
         --  the same value, so no symbol can stand for it (FP-092).
         Mark_Unsupported (Context, Key.Object, Unsupported_Expression_Kind);
         return "";
      elsif Is_Entry_Path (Key.Path) then
         --  X'Loop_Entry: the root Enter_Loop gave it on the way into the
         --  loop, never one made here, which would name a value nothing
         --  links to X's.
         declare
            Name  : constant String := Root_Name (Key);
            Index : constant Natural := Root_Index (Context.Symbols, Name);
         begin
            if To_String (Key.Path) /= Entry_Path or else Index = 0 then
               Mark_Unsupported (Context, Key.Object, Unsupported_Attribute);
               return "";
            elsif (Context.Symbols.Roots.Element (Index).Sort = Opaque_Sort)
                    /= (Sort = Opaque_Sort)
              or else (Context.Symbols.Roots.Element (Index).Sort =
                         Boolean_Sort) /= (Sort = Boolean_Sort)
            then
               Mark_Unsupported (Context, Key.Object, Sort_Mismatch);
               return "";
            end if;
            return Name;
         end;
      elsif Is_Old_Path (Key.Path) then
         --  A part of a place as it was in the old state: its term there,
         --  or the value it had before it was first written, which is what
         --  its root names everywhere.
         if not Old_View.Present then
            Mark_Unsupported (Context, Key.Object, Unsupported_Attribute);
            return "";
         end if;
         declare
            Inner : constant Symbol_Key :=
              (Object    => Key.Object,
               Component => Key.Component,
               Path      =>
                 Unbounded_Slice (Key.Path, 2, Length (Key.Path)));
            Index : constant Natural :=
              Binding_Index (Old_View.Symbols, Inner);
         begin
            Merge_Old_State (Context.Symbols);
            if Index /= 0 then
               if Old_View.Symbols.Bindings.Element (Index).Sort /= Sort then
                  Mark_Unsupported (Context, Key.Object, Sort_Mismatch);
                  return "";
               end if;
               return To_String (Old_View.Symbols.Bindings.Element (Index).Term);
            end if;
            --  A part the old state has no root for may have been written
            --  since without its root being renewed: its value then is
            --  not what the root names where X'Old is read.
            if Root_Index (Old_View.Symbols, Root_Name (Inner)) = 0 then
               Mark_Unsupported (Context, Key.Object, Unsupported_Attribute);
               return "";
            end if;
            return Root_Name (Inner);
         end;
      elsif Binding /= 0 then
         if Context.Symbols.Bindings.Element (Binding).Sort /= Sort then
            Mark_Unsupported (Context, Key.Object, Sort_Mismatch);
            return "";
         end if;
         return To_String (Context.Symbols.Bindings.Element (Binding).Term);
      end if;

      declare
         Name : constant String := Root_Name (Key);
      begin
         Add_Root
           (Context.Symbols, Name, Key, Sort, Context.State, Enum_Bounds,
            Explicit_Bounds);
         return Name;
      end;
   end Symbol_For;

   function Referenced_Key
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Ada_Node
   is
   begin
      return Libadalang.Analysis.Ada_Node
        (Node.As_Name.P_Referenced_Defining_Name);
   exception
      when others =>
         return Libadalang.Analysis.No_Ada_Node;
   end Referenced_Key;

   --  An ordinary (non-component) Symbol_Key for Node, the common case
   --  every plain-identifier/formal/quantifier-bound-variable call site
   --  uses.
   function Plain_Key
     (Node : Libadalang.Analysis.Ada_Node) return Symbol_Key
   is
     (Object => Node, Component => Libadalang.Analysis.No_Ada_Node,
      Path => Null_Unbounded_String);

   --  The discriminant Name (a defining name) as the key of a component:
   --  the full view's, where Name is one of the partial view of a private
   --  type, which the full view repeats. A contract on the partial view
   --  and a body that sees the full view read one discriminant, and the
   --  variant part names the full view's.
   function Canonical_Discriminant
     (Name : Libadalang.Analysis.Ada_Node) return Libadalang.Analysis.Ada_Node
   is
      Typ : Libadalang.Analysis.Ada_Node;
   begin
      if Libadalang.Analysis.Is_Null (Name)
        or else Name.Kind /= Libadalang.Common.Ada_Defining_Name
        or else Name.As_Defining_Name.P_Basic_Decl.Kind /=
          Libadalang.Common.Ada_Discriminant_Spec
      then
         return Name;
      end if;
      Typ := Name.Parent;
      while not Libadalang.Analysis.Is_Null (Typ)
        and then Typ.Kind not in Libadalang.Common.Ada_Base_Type_Decl
      loop
         Typ := Typ.Parent;
      end loop;
      if Libadalang.Analysis.Is_Null (Typ)
        or else not Typ.As_Base_Type_Decl.P_Is_Private
      then
         return Name;
      end if;
      declare
         Full : constant Libadalang.Analysis.Base_Type_Decl :=
           Typ.As_Base_Type_Decl.P_Full_View;
         Text : constant String :=
           Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
             (Adalang_Analyzer.Ada_Text.Node_Text (Name));
      begin
         if Libadalang.Analysis.Is_Null (Full)
           or else Libadalang.Analysis.Ada_Node (Full) = Typ
           or else Full.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl
           or else Libadalang.Analysis.Is_Null
             (Full.As_Concrete_Type_Decl.F_Discriminants)
           or else Full.As_Concrete_Type_Decl.F_Discriminants.Kind /=
             Libadalang.Common.Ada_Known_Discriminant_Part
         then
            return Name;
         end if;
         for Spec of Full.As_Concrete_Type_Decl.F_Discriminants
                       .As_Known_Discriminant_Part.F_Discr_Specs
         loop
            for Id of Spec.As_Discriminant_Spec.F_Ids loop
               if Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                    (Adalang_Analyzer.Ada_Text.Node_Text (Id)) = Text
               then
                  return Libadalang.Analysis.Ada_Node (Id);
               end if;
            end loop;
         end loop;
         return Name;
      end;
   exception
      when others =>
         return Name;
   end Canonical_Discriminant;

   --  True when Key is the value of a discriminant without a default
   --  (RM 3.7(28)): every object of its type is constrained, its
   --  discriminants are those it was created with, and no write changes
   --  them. Not of a generic formal type, whose actual may have defaults.
   function Fixed_Discriminant (Key : Symbol_Key) return Boolean is
   begin
      if Libadalang.Analysis.Is_Null (Key.Component)
        or else Key.Component.Kind /= Libadalang.Common.Ada_Defining_Name
        or else Key.Component.As_Defining_Name.P_Basic_Decl.Kind /=
          Libadalang.Common.Ada_Discriminant_Spec
      then
         return False;
      end if;
      if not Libadalang.Analysis.Is_Null
        (Key.Component.As_Defining_Name.P_Basic_Decl.As_Discriminant_Spec
           .F_Default_Expr)
      then
         return False;
      end if;
      --  An object of a generic formal type may be unconstrained in an
      --  instance whose actual has defaults.
      declare
         Step : Libadalang.Analysis.Ada_Node := Key.Component.Parent;
      begin
         while not Libadalang.Analysis.Is_Null (Step) loop
            if Step.Kind in Libadalang.Common.Ada_Generic_Formal
              or else Step.Kind = Libadalang.Common.Ada_Generic_Formal_Part
            then
               return False;
            end if;
            exit when Step.Kind in Libadalang.Common.Ada_Base_Type_Decl
              and then Step.Parent.Kind not in
                Libadalang.Common.Ada_Generic_Formal;
            Step := Step.Parent;
         end loop;
      end;
      return True;
   exception
      when others =>
         return False;
   end Fixed_Discriminant;

   --  True only when Node can be shown, from this expression alone, never
   --  to be zero: a nonzero integer literal, an identifier whose known
   --  flow range excludes zero, or any expression whose value or interval
   --  in State excludes it ("Byte'Size", "2 * Width + 1"). Anything else
   --  (an unconstrained variable, a range straddling zero) returns False,
   --  the same conservative answer Context.Supported := False already
   --  gives for every other unhandled shape in this file -- division/mod/
   --  rem are only translated to SMT when this holds, so a wrong guess
   --  here can only cost precision (falling back to Unsupported), never
   --  soundness.
   function Divisor_Provably_Nonzero
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      State : Domain.Flow_State) return Boolean
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return False;
      elsif not Libadalang.Analysis.Is_Null (Eval.Expanded_Name_Target (Node))
      then
         return Divisor_Provably_Nonzero
           (Eval.Expanded_Name_Target (Node), State);
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Paren_Expr =>
            return Divisor_Provably_Nonzero
              (Node.As_Paren_Expr.F_Expr, State);

         when Libadalang.Common.Ada_Int_Literal =>
            declare
               Value : constant Domain.Abstract_Int :=
                 Eval.Integer_Value (Node);
            begin
               return Value.Known and then Value.Value /= 0;
            end;

         when Libadalang.Common.Ada_Attribute_Ref
            | Libadalang.Common.Ada_Bin_Op_Range
            | Libadalang.Common.Ada_Un_Op =>
            declare
               Value  : constant Domain.Abstract_Int :=
                 Eval.Integer_Value (Node, State);
               Bounds : constant Domain.Abstract_Range :=
                 Eval.Range_Value (Node, State);
            begin
               return (Value.Known and then Value.Value /= 0)
                 or else (Bounds.Has_Low and then Bounds.Low > 0)
                 or else (Bounds.Has_High and then Bounds.High < 0);
            end;

         when Libadalang.Common.Ada_Identifier =>
            declare
               Key         : constant Libadalang.Analysis.Ada_Node :=
                 Referenced_Key (Node);
               Range_Value : constant Domain.Abstract_Range :=
                 Domain.Flow_Range_Lookup (State, Key);
               --  A named number or a constant has a value and no range
               --  in the state.
               Value       : constant Domain.Abstract_Int :=
                 Eval.Integer_Value (Node, State);
            begin
               return (Value.Known and then Value.Value /= 0)
                 or else (Range_Value.Has_Low and then Range_Value.Low > 0)
                 or else
                   (Range_Value.Has_High and then Range_Value.High < 0);
            end;

         when others =>
            return False;
      end case;
   exception
      when others =>
         return False;
   end Divisor_Provably_Nonzero;

   --  A single positional call/conversion actual is represented directly as
   --  an expression by Libadalang, not wrapped in an association list --
   --  mirrors Adalang_Analyzer.Flow_Interp.Assoc_Expression (private to
   --  that unit's body, so not reusable directly) for the one-actual case
   --  a type conversion always has.
   function Single_Actual_Expr
     (Suffix : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Expr
   is
   begin
      if Libadalang.Analysis.Is_Null (Suffix) then
         return Libadalang.Analysis.No_Expr;
      elsif Suffix.Kind in Libadalang.Common.Ada_Expr then
         return Suffix.As_Expr;
      elsif Suffix.Children_Count < 1 then
         return Libadalang.Analysis.No_Expr;
      elsif Suffix.Child (1).Kind = Libadalang.Common.Ada_Param_Assoc then
         return Suffix.Child (1).As_Param_Assoc.F_R_Expr;
      elsif Suffix.Child (1).Kind in Libadalang.Common.Ada_Base_Assoc then
         return Suffix.Child (1).As_Base_Assoc.P_Assoc_Expr;
      else
         return Libadalang.Analysis.No_Expr;
      end if;
   exception
      when others =>
         return Libadalang.Analysis.No_Expr;
   end Single_Actual_Expr;

   --  True only for a conversion whose target is a plain signed integer
   --  type -- a modular target needs "mod 2**N" wraparound semantics, not
   --  the identity translation this file gives every other conversion, so
   --  it is deliberately excluded rather than translated incorrectly.
   function Signed_Integer_Target
     (Decl : Libadalang.Analysis.Basic_Decl'Class) return Boolean
   is
   begin
      if Decl.Kind not in Libadalang.Common.Ada_Base_Type_Decl then
         return False;
      end if;

      declare
         Typ  : constant Libadalang.Analysis.Base_Type_Decl :=
           Decl.As_Base_Type_Decl;
         Root : Libadalang.Analysis.Base_Type_Decl;
      begin
         if not Typ.P_Is_Int_Type then
            return False;
         end if;

         Root := Typ.P_Root_Type;
         return not
           (Root.Kind in Libadalang.Common.Ada_Type_Decl
            and then Root.As_Type_Decl.F_Type_Def.Kind =
              Libadalang.Common.Ada_Mod_Int_Type_Def);
      end;
   exception
      when others =>
         return False;
   end Signed_Integer_Target;

   --  Resolve the SMT sort from Ada's semantic type identity. In particular,
   --  Boolean is recognized as Standard.Boolean, not by the spelling of an
   --  identifier or by the absence of integer interval facts: ordinary enum
   --  objects have no Flow_Domain value/range either, and the old negative
   --  heuristic consequently mistyped them as Boolean.
   type Sort_Resolution is record
      Supported : Boolean := False;
      Sort      : Scalar_Sort := Integer_Sort;
   end record;

   --  The sort of a type does not change, and finding it asks for the
   --  full name of the type: it is kept for each declaration.
   package Type_Sort_Maps is new Ada.Containers.Hashed_Maps
     (Key_Type        => Libadalang.Analysis.Ada_Node,
      Element_Type    => Sort_Resolution,
      Hash            => Libadalang.Analysis.Hash,
      Equivalent_Keys => Libadalang.Analysis."=");
   Type_Sorts : Type_Sort_Maps.Map;

   procedure Find_Type_Sort
     (Typ    : Libadalang.Analysis.Base_Type_Decl'Class;
      Answer : out Sort_Resolution)
   is
      Key      : constant Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Typ);
      Position : constant Type_Sort_Maps.Cursor := Type_Sorts.Find (Key);
   begin
      if Type_Sort_Maps.Has_Element (Position) then
         Answer := Type_Sort_Maps.Element (Position);
         return;
      end if;

      Answer := (Supported => False, Sort => Integer_Sort);
      begin
         if Langkit_Support.Text.To_UTF8
              (Typ.P_Canonical_Fully_Qualified_Name) = "standard.boolean"
         then
            Answer := (Supported => True, Sort => Boolean_Sort);
         elsif Typ.P_Is_Int_Type then
            Answer := (Supported => True, Sort => Integer_Sort);
         elsif Typ.P_Is_Enum_Type then
            Answer := (Supported => True, Sort => Enum_Sort);
         end if;
      exception
         when others =>
            Answer := (Supported => False, Sort => Integer_Sort);
      end;
      Type_Sorts.Include (Key, Answer);
   end Find_Type_Sort;

   function Type_Sort
     (Typ : Libadalang.Analysis.Base_Type_Decl'Class) return Sort_Resolution
   is
      Answer : Sort_Resolution;
   begin
      if Libadalang.Analysis.Is_Null (Typ) then
         return (Supported => False, Sort => Integer_Sort);
      end if;

      --  In the analysis of an instance a formal type is its actual
      --  subtype (Eval.Bound_Type), for its sort as for its range: the
      --  values of "type Element is (<>)" given Byte are integers.
      declare
         Actual : constant Libadalang.Analysis.Base_Type_Decl :=
           Eval.Bound_Type (Typ);
      begin
         if not Libadalang.Analysis.Is_Null (Actual)
           and then Libadalang.Analysis.Ada_Node (Actual) /=
                    Libadalang.Analysis.Ada_Node (Typ)
         then
            Find_Type_Sort (Actual, Answer);
            if Answer.Supported then
               return Answer;
            end if;
         end if;
      end;
      Find_Type_Sort (Typ, Answer);
      return Answer;
   exception
      when others =>
         return (Supported => False, Sort => Integer_Sort);
   end Type_Sort;

   function Expression_Sort
     (Node : Libadalang.Analysis.Ada_Node'Class) return Sort_Resolution
   is
   begin
      if Node.Kind not in Libadalang.Common.Ada_Expr then
         return (Supported => False, Sort => Integer_Sort);
      end if;
      return Type_Sort (Node.As_Expr.P_Expression_Type);
   exception
      when others =>
         return (Supported => False, Sort => Integer_Sort);
   end Expression_Sort;

   --  As Adalang_Analyzer.Flow_Interp.Formal_Mode (private to that unit's
   --  body): walks up from a formal's own defining name to its enclosing
   --  Param_Spec to read its mode.
   function Enclosing_Param_Spec
     (Formal : Libadalang.Analysis.Defining_Name'Class)
      return Libadalang.Analysis.Param_Spec
   is
      Current : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Formal);
   begin
      while not Libadalang.Analysis.Is_Null (Current) loop
         if Current.Kind = Libadalang.Common.Ada_Param_Spec then
            return Current.As_Param_Spec;
         end if;
         Current := Current.Parent;
      end loop;
      return Libadalang.Analysis.No_Param_Spec;
   exception
      when others =>
         return Libadalang.Analysis.No_Param_Spec;
   end Enclosing_Param_Spec;

   function Formal_Is_Writable
     (Formal : Libadalang.Analysis.Defining_Name'Class) return Boolean
   is
      Spec : constant Libadalang.Analysis.Param_Spec :=
        Enclosing_Param_Spec (Formal);
   begin
      return not Libadalang.Analysis.Is_Null (Spec)
        and then Spec.F_Mode in
          Libadalang.Common.Ada_Mode_Out
            | Libadalang.Common.Ada_Mode_In_Out;
   end Formal_Is_Writable;

   --  What the type of a formal is, seen through a private type to its
   --  full declaration.
   type Formal_Type_Class is (Record_Type, Array_Type, Other_Type);

   function Formal_Class
     (Formal : Libadalang.Analysis.Defining_Name'Class)
      return Formal_Type_Class
   is
      Spec : constant Libadalang.Analysis.Param_Spec :=
        Enclosing_Param_Spec (Formal);
   begin
      if Libadalang.Analysis.Is_Null (Spec)
        or else Libadalang.Analysis.Is_Null (Spec.F_Type_Expr)
      then
         return Other_Type;
      end if;

      declare
         Root : Libadalang.Analysis.Base_Type_Decl :=
           Spec.F_Type_Expr.P_Designated_Type_Decl;
      begin
         --  A private type, then what it is derived from, and so on.
         for Step in 1 .. 4 loop
            exit when Libadalang.Analysis.Is_Null (Root);
            Root := Root.P_Root_Type;
            exit when Libadalang.Analysis.Is_Null (Root)
              or else Root.Kind not in Libadalang.Common.Ada_Type_Decl
              or else Root.As_Type_Decl.F_Type_Def.Kind /=
                Libadalang.Common.Ada_Private_Type_Def;
            Root := Root.P_Full_View;
         end loop;
         if Libadalang.Analysis.Is_Null (Root)
           or else Root.Kind not in Libadalang.Common.Ada_Type_Decl
         then
            return Other_Type;
         end if;
         case Root.As_Type_Decl.F_Type_Def.Kind is
            when Libadalang.Common.Ada_Record_Type_Def =>
               return Record_Type;
            when Libadalang.Common.Ada_Array_Type_Def =>
               return Array_Type;
            when others =>
               return Other_Type;
         end case;
      end;
   exception
      when others =>
         return Other_Type;
   end Formal_Class;

   --  True for a formal of a record or an array type: one whose parts are
   --  read in the object that is the actual.
   function Formal_Is_Composite
     (Formal : Libadalang.Analysis.Defining_Name'Class) return Boolean
   is (Formal_Class (Formal) in Record_Type | Array_Type);

   --  True when an element of the formal may not be the element of Actual
   --  with the same index. A formal of a constrained array subtype has the
   --  bounds of that subtype and the actual slides to them: X (1) is then
   --  the first element of the actual, whatever its index there. Only an
   --  actual of the very subtype keeps its indexes (FP-135).
   function May_Slide
     (Formal : Libadalang.Analysis.Defining_Name'Class;
      Actual : Libadalang.Analysis.Expr'Class) return Boolean
   is
      Typ : Libadalang.Analysis.Base_Type_Decl;
   begin
      if Formal_Class (Formal) /= Array_Type then
         return False;
      end if;
      Typ := Enclosing_Param_Spec (Formal).F_Type_Expr.P_Designated_Type_Decl;
      return Typ.P_Is_Definite_Subtype
        and then Libadalang.Analysis.Ada_Node (Typ) /=
                 Libadalang.Analysis.Ada_Node (Actual.P_Expression_Type);
   exception
      when others =>
         return True;
   end May_Slide;

   --  An object, or the part of it that Path leads to.
   type Located_Object is record
      Object : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node;
      Path   : Unbounded_String;
   end record;

   Nowhere : constant Located_Object :=
     (Object => Libadalang.Analysis.No_Ada_Node,
      Path   => Null_Unbounded_String);

   procedure Set_Object_Binding
     (Context : in out Translation_Context;
      Formal  : Libadalang.Analysis.Ada_Node;
      Actual  : Located_Object)
   is
      Item : constant Object_Binding :=
        (Formal => Formal, Actual => Actual.Object, Path => Actual.Path);
   begin
      for Index in 1 .. Natural (Context.Object_Bindings.Length) loop
         if Context.Object_Bindings.Element (Index).Formal = Formal then
            Context.Object_Bindings.Replace_Element (Index, Item);
            return;
         end if;
      end loop;
      Context.Object_Bindings.Append (Item);
   end Set_Object_Binding;

   --  What Object stands for: itself, or what the formal it is has been
   --  bound to, a part of an object of the caller when that was the
   --  actual.
   function Resolved
     (Context : Translation_Context;
      Object  : Libadalang.Analysis.Ada_Node) return Located_Object
   is
      Result : Located_Object :=
        (Object => Object, Path => Null_Unbounded_String);
   begin
      --  Following the chain matters for F (R) calling G (R): G's formal
      --  must still resolve to the original caller object, not F's formal.
      for Step in 1 .. Natural (Context.Object_Bindings.Length) loop
         for Binding of Context.Object_Bindings loop
            if Binding.Formal = Result.Object then
               Result :=
                 (Object => Binding.Actual,
                  Path   => Binding.Path & Result.Path);
               exit;
            end if;
         end loop;
      end loop;
      return Result;
   end Resolved;

   --  The key under which the value of the part of an object at Place is
   --  kept: that of the value of the whole object (Value_Key) where Place
   --  is one.
   function Part_Key (Place : Located_Object) return Symbol_Key is
     (Object => Place.Object, Component => Place.Object, Path => Place.Path);

   --  As Resolved, for what has to be a whole object: nothing where Object
   --  stands for a part of one.
   function Object_Identity
     (Context : Translation_Context;
      Object  : Libadalang.Analysis.Ada_Node)
      return Libadalang.Analysis.Ada_Node
   is
      Place : constant Located_Object := Resolved (Context, Object);
   begin
      return (if Length (Place.Path) = 0 then Place.Object
              else Libadalang.Analysis.No_Ada_Node);
   end Object_Identity;

   --  Resolve a formal's declared scalar type through its Param_Spec. A
   --  failure is explicit rather than silently defaulting to Integer_Sort.
   function Formal_Sort
     (Formal : Libadalang.Analysis.Defining_Name'Class)
      return Sort_Resolution
   is
   begin
      declare
         Spec : constant Libadalang.Analysis.Param_Spec :=
           Enclosing_Param_Spec (Formal);
      begin
         if Libadalang.Analysis.Is_Null (Spec) then
            return (Supported => False, Sort => Integer_Sort);
         end if;
         return Type_Sort (Spec.F_Type_Expr.P_Designated_Type_Decl);
      end;
   exception
      when others =>
         return (Supported => False, Sort => Integer_Sort);
   end Formal_Sort;

   --  When Node is a reference to an enumeration literal (a bare
   --  identifier like "Mon", or a package-qualified one), returns its
   --  0-based declaration-order position (Ada's 'Pos). Deliberately not
   --  GNAT's 'Enum_Rep/P_Enum_Rep, which an explicit representation clause
   --  can remap away from declaration order -- an "=" or "in" comparison
   --  means 'Pos equality, not storage-representation equality. Returns
   --  Known => False for anything else, the same conservative-Unsupported
   --  fallback as every other unhandled shape in this file.
   function Enum_Literal_Position
     (Node : Libadalang.Analysis.Ada_Node'Class) return Domain.Abstract_Int
   is
      Not_Known : constant Domain.Abstract_Int := Domain.Unknown_Int;
      Decl      : Libadalang.Analysis.Basic_Decl;
   begin
      if Node.Kind not in Libadalang.Common.Ada_Name then
         return Not_Known;
      end if;

      Decl := Node.As_Name.P_Referenced_Decl;
      if Libadalang.Analysis.Is_Null (Decl)
        or else Decl.Kind /= Libadalang.Common.Ada_Enum_Literal_Decl
      then
         return Not_Known;
      end if;

      declare
         Enum_Type : constant Libadalang.Analysis.Type_Decl :=
           Decl.As_Enum_Literal_Decl.P_Enum_Type;
      begin
         if Libadalang.Analysis.Is_Null (Enum_Type)
           or else Enum_Type.F_Type_Def.Kind /=
             Libadalang.Common.Ada_Enum_Type_Def
         then
            return Not_Known;
         end if;

         declare
            Literals : constant Libadalang.Analysis.Enum_Literal_Decl_List :=
              Enum_Type.F_Type_Def.As_Enum_Type_Def.F_Enum_Literals;
         begin
            for Index in 1 .. Literals.Children_Count loop
               if Literals.Child (Index) =
                 Libadalang.Analysis.Ada_Node (Decl)
               then
                  return (Known => True,
                          Value => Long_Long_Integer (Index - 1));
               end if;
            end loop;
            return Not_Known;
         end;
      end;
   exception
      when others =>
         return Not_Known;
   end Enum_Literal_Position;

   --  The position range every value of enum type Typ falls in, 0 ..
   --  Literal_Count - 1 -- used to bound a not-yet-known enum-typed
   --  variable's symbolic root the same way an integer subtype's own
   --  declared range bounds an ordinary Integer_Sort root. Only resolves a
   --  full base type declaration ("type T is (...)"), not a range-narrowed
   --  subtype ("subtype S is T range A .. B") nor a character type:
   --  Domain.Unknown_Range for anything else, the same conservative fallback used throughout this
   --  file (costs precision, never soundness, since the true range is
   --  always a subset of the base type's).
   function Enum_Definition_Positions
     (Definition : Libadalang.Analysis.Ada_Node'Class;
      Depth      : Natural := 0) return Domain.Abstract_Range;

   function Enum_Type_Position_Range
     (Typ : Libadalang.Analysis.Base_Type_Decl'Class)
      return Domain.Abstract_Range
   is
   begin
      --  A subtype of an enumeration type declared with a range of two
      --  literals has the positions of those (Enum_Definition_Positions).
      if not Libadalang.Analysis.Is_Null (Typ)
        and then Typ.Kind = Libadalang.Common.Ada_Subtype_Decl
      then
         return Enum_Definition_Positions (Typ.As_Subtype_Decl.F_Subtype);
      end if;
      if Libadalang.Analysis.Is_Null (Typ)
        or else Typ.Kind not in Libadalang.Common.Ada_Type_Decl
        or else Typ.As_Type_Decl.F_Type_Def.Kind /=
          Libadalang.Common.Ada_Enum_Type_Def
      then
         return Domain.Unknown_Range;
      end if;

      --  Libadalang declares Standard's character types with a single
      --  placeholder literal ("type Character is ('A')"), so counting
      --  literals would confine every Character to position 0 and make any
      --  two of them provably equal (FP-089).
      if Typ.P_Is_Char_Type then
         return Domain.Unknown_Range;
      end if;

      declare
         Count : constant Natural :=
           Typ.As_Type_Decl.F_Type_Def.As_Enum_Type_Def.F_Enum_Literals
             .Children_Count;
      begin
         if Count = 0 then
            return Domain.Unknown_Range;
         end if;
         return
           (Has_Low => True, Low => 0,
            Has_High => True, High => Long_Long_Integer (Count - 1));
      end;
   exception
      when others =>
         return Domain.Unknown_Range;
   end Enum_Type_Position_Range;

   --  As Enum_Type_Position_Range, but starting from a Name node (e.g. an
   --  Ada_Identifier) instead of an already-resolved type declaration --
   --  resolves Node's own expression type first.
   function Enum_Variable_Bounds
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Domain.Abstract_Range
   is
   begin
      if Node.Kind not in Libadalang.Common.Ada_Name then
         return Domain.Unknown_Range;
      end if;
      return Enum_Type_Position_Range (Node.As_Name.P_Expression_Type);
   exception
      when others =>
         return Domain.Unknown_Range;
   end Enum_Variable_Bounds;

   --  The positions of the values of the discrete subtype Definition stands
   --  for, where it is an enumeration subtype whose bounds are literals:
   --  the type itself (Enum_Type_Position_Range), a subtype of it declared
   --  with a range of two literals, or such a range written there.
   --  Domain.Unknown_Range for anything else.
   function Enum_Definition_Positions
     (Definition : Libadalang.Analysis.Ada_Node'Class;
      Depth      : Natural := 0) return Domain.Abstract_Range
   is
      Decl : Libadalang.Analysis.Basic_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Definition) or else Depth > 8 then
         return Domain.Unknown_Range;
      elsif Definition.Kind in Libadalang.Common.Ada_Bin_Op_Range
        and then Definition.As_Bin_Op.F_Op =
          Libadalang.Common.Ada_Op_Double_Dot
      then
         declare
            Low  : constant Domain.Abstract_Int :=
              Enum_Literal_Position (Definition.As_Bin_Op.F_Left);
            High : constant Domain.Abstract_Int :=
              Enum_Literal_Position (Definition.As_Bin_Op.F_Right);
         begin
            if Low.Known and then High.Known then
               return (Has_Low => True, Low => Low.Value,
                       Has_High => True, High => High.Value);
            end if;
            return Domain.Unknown_Range;
         end;
      elsif Definition.Kind in Libadalang.Common.Ada_Subtype_Indication_Range
      then
         declare
            Indication : constant Libadalang.Analysis.Subtype_Indication :=
              Definition.As_Subtype_Indication;
         begin
            if Libadalang.Analysis.Is_Null (Indication.F_Constraint) then
               return Enum_Definition_Positions (Indication.F_Name, Depth + 1);
            elsif Indication.F_Constraint.Kind =
              Libadalang.Common.Ada_Range_Constraint
            then
               return Enum_Definition_Positions
                 (Indication.F_Constraint.As_Range_Constraint.F_Range.F_Range,
                  Depth + 1);
            end if;
            return Domain.Unknown_Range;
         end;
      elsif Definition.Kind in Libadalang.Common.Ada_Name then
         Decl := Definition.As_Name.P_Referenced_Decl;
         if Libadalang.Analysis.Is_Null (Decl) then
            return Domain.Unknown_Range;
         elsif Decl.Kind = Libadalang.Common.Ada_Subtype_Decl then
            return Enum_Definition_Positions
              (Decl.As_Subtype_Decl.F_Subtype, Depth + 1);
         elsif Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl then
            return Enum_Type_Position_Range (Decl.As_Base_Type_Decl);
         end if;
      end if;
      return Domain.Unknown_Range;
   exception
      when others =>
         return Domain.Unknown_Range;
   end Enum_Definition_Positions;

   --  The positions of the bounds of dimension Dimension of the array type
   --  Array_Type, where its declaration constrains that index with an
   --  enumeration subtype whose bounds are literals (Enum_Definition_
   --  Positions); Domain.Unknown_Range for any other array type.
   function Enum_Index_Positions
     (Array_Type : Libadalang.Analysis.Base_Type_Decl;
      Dimension  : Positive) return Domain.Abstract_Range
   is
      Typ : Libadalang.Analysis.Base_Type_Decl := Array_Type;
   begin
      if not Libadalang.Analysis.Is_Null (Typ) and then Typ.P_Is_Private then
         Typ := Typ.P_Full_View;
      end if;
      if Libadalang.Analysis.Is_Null (Typ)
        or else Typ.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl
        or else Typ.As_Type_Decl.F_Type_Def.Kind /=
          Libadalang.Common.Ada_Array_Type_Def
      then
         return Domain.Unknown_Range;
      end if;
      declare
         Indices : constant Libadalang.Analysis.Array_Indices :=
           Typ.As_Type_Decl.F_Type_Def.As_Array_Type_Def.F_Indices;
      begin
         if Indices.Kind not in
           Libadalang.Common.Ada_Constrained_Array_Indices_Range
           or else Indices.As_Constrained_Array_Indices.F_List.Children_Count
             < Dimension
         then
            return Domain.Unknown_Range;
         end if;
         return Enum_Definition_Positions
           (Indices.As_Constrained_Array_Indices.F_List.Child (Dimension));
      end;
   exception
      when others =>
         return Domain.Unknown_Range;
   end Enum_Index_Positions;

   function Integer_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String;

   function Boolean_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String;

   --  The membership of a record or an array object in a type or subtype
   --  (Composite_Membership_Term below); empty, Context untouched, when
   --  Expr is not one.
   function Composite_Membership_Term
     (Expr    : Libadalang.Analysis.Membership_Expr;
      Context : in out Translation_Context) return Unbounded_String;

   function Opaque_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String;

   function Function_Symbol
     (Name    : Libadalang.Analysis.Ada_Node'Class;
      Profile : String) return String;

   --  True where Node is of a modular type, or a subtype of one, declared
   --  "mod 2 ** K", K a static value of 63 or more: RecordFlux's U64. Its
   --  modulus is too large for Eval to know, and any number of at most 18
   --  digits is below it.
   function Wide_Binary_Modulus
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Typ : Libadalang.Analysis.Base_Type_Decl :=
        Node.As_Expr.P_Expression_Type;
   begin
      if not Libadalang.Analysis.Is_Null (Eval.Bound_Type (Typ)) then
         Typ := Eval.Bound_Type (Typ);
      end if;
      Typ := Typ.P_Root_Type;
      if Libadalang.Analysis.Is_Null (Typ)
        or else Typ.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl
        or else Typ.As_Type_Decl.F_Type_Def.Kind /=
          Libadalang.Common.Ada_Mod_Int_Type_Def
      then
         return False;
      end if;
      declare
         Modulus : constant Libadalang.Analysis.Expr :=
           Typ.As_Type_Decl.F_Type_Def.As_Mod_Int_Type_Def.F_Expr;
      begin
         if Modulus.Kind /= Libadalang.Common.Ada_Bin_Op
           or else Modulus.As_Bin_Op.F_Op.Kind /=
             Libadalang.Common.Ada_Op_Pow
         then
            return False;
         end if;
         declare
            Base : constant Domain.Abstract_Int :=
              Eval.Integer_Value (Modulus.As_Bin_Op.F_Left);
            Bits : constant Domain.Abstract_Int :=
              Eval.Integer_Value (Modulus.As_Bin_Op.F_Right);
         begin
            return Base.Known and then Base.Value = 2
              and then Bits.Known and then Bits.Value >= 63;
         end;
      end;
   exception
      when others =>
         return False;
   end Wide_Binary_Modulus;

   --  True where Node is part of a generic unit: its declaration, a formal
   --  of it, or the body of a generic package or subprogram. Also where
   --  that cannot be told.
   function In_Generic_Unit
     (Node : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Current : Libadalang.Analysis.Ada_Node := Node.As_Ada_Node;
   begin
      while not Libadalang.Analysis.Is_Null (Current) loop
         if Current.Kind in Libadalang.Common.Ada_Generic_Decl
                          | Libadalang.Common.Ada_Generic_Formal
         then
            return True;
         elsif Current.Kind in Libadalang.Common.Ada_Package_Body
                             | Libadalang.Common.Ada_Subp_Body
         then
            declare
               Spec : constant Libadalang.Analysis.Ada_Node :=
                 Current.As_Body_Node.P_Decl_Part.As_Ada_Node;
            begin
               if not Libadalang.Analysis.Is_Null (Spec)
                 and then Spec.Kind in Libadalang.Common.Ada_Generic_Decl
                            | Libadalang.Common.Ada_Generic_Package_Internal
                            | Libadalang.Common.Ada_Generic_Subp_Internal
               then
                  return True;
               end if;
            end;
         end if;
         Current := Current.Parent;
      end loop;
      return False;
   exception
      when others =>
         return True;
   end In_Generic_Unit;

   --  A quantified expression over more values than this is not taken
   --  value by value, nor is one inside two that are: an assumption
   --  (Took_Each), or a goal whose quantified expression has no term
   --  with its parameter left free (Boolean_Term).
   Max_Expanded_Values : constant := 64;
   Max_Expanded_Depth  : constant := 2;

   function Is_Opaque_Type
     (Typ : Libadalang.Analysis.Base_Type_Decl'Class) return Boolean;

   procedure Find_Iteration_Domain
     (Definition : Libadalang.Analysis.Ada_Node'Class;
      Bounds     : out Domain.Abstract_Range;
      Sort       : out Scalar_Sort);

   function Constrained_Range
     (Definition : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Bin_Op;

   procedure Set_Binding
     (State : in out Symbolic_State;
      Item  : Symbolic_Binding);

   --  Inlines a call that resolves to a plain Ada expression function (a
   --  single-expression body, "is (...)") by substitution: each scalar
   --  actual is translated once under the caller's own Context and bound as
   --  an SMT term; a record formal with a plain-object actual is instead
   --  bound to that object's identity. The callee's return expression is
   --  then translated under the fresh child context. Anything else (a
   --  statement-bodied subprogram, a dispatching
   --  or unresolved call, an out/in out formal, nesting past
   --  Max_Inline_Depth) falls back to Context.Supported := False -- the
   --  same conservative-fallback philosophy as every other unhandled shape
   --  in this file. This single "callee must be an Expr_Function" gate is
   --  also the purity guard: inlining only ever recurses into further
   --  Expr_Function bodies, and anything else Integer_Term/Boolean_Term
   --  encounter falls to their own exhaustive "others => Unsupported", so
   --  no assignment statement or side-effecting call can ever be reached
   --  through this path.
   function Inlined_Call_Term
     (Call    : Libadalang.Analysis.Name'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String;

   --  The term for a call: its inlined body where Inlined_Call_Term gives
   --  one, and otherwise the application of the function to its
   --  arguments, when the oracle says the callee is a function of them.
   function Call_Term
     (Call    : Libadalang.Analysis.Name'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String;

   function Binary
     (Operator : String;
      Left     : Unbounded_String;
      Right    : Unbounded_String) return Unbounded_String is
     (To_Unbounded_String
        ("(" & Operator & " " & To_String (Left) & " " &
           To_String (Right) & ")"));

   --  A parameter has one defining name in the subprogram's declaration
   --  and another in its body; contracts use the first, the body's own
   --  statements the second. For a body's parameter this is its namesake in
   --  the declaration the body completes, so that both stand for one
   --  object; any other key is returned as it is. Only a precise
   --  resolution is followed.
   function Declaration_Formal
     (Key : Libadalang.Analysis.Ada_Node) return Libadalang.Analysis.Ada_Node
   is
      Current : Libadalang.Analysis.Ada_Node := Key;
   begin
      while not Libadalang.Analysis.Is_Null (Current)
        and then Current.Kind not in Libadalang.Common.Ada_Basic_Decl
      loop
         Current := Current.Parent;
      end loop;
      if Libadalang.Analysis.Is_Null (Current)
        or else Current.Kind /= Libadalang.Common.Ada_Param_Spec
      then
         return Key;
      end if;

      while not Libadalang.Analysis.Is_Null (Current)
        and then Current.Kind not in Libadalang.Common.Ada_Base_Subp_Body
      loop
         exit when Current.Kind in Libadalang.Common.Ada_Basic_Subp_Decl;
         Current := Current.Parent;
      end loop;
      if Libadalang.Analysis.Is_Null (Current)
        or else Current.Kind not in Libadalang.Common.Ada_Base_Subp_Body
      then
         return Key;
      end if;

      declare
         Part : constant Libadalang.Analysis.Basic_Decl :=
           Current.As_Base_Subp_Body.P_Decl_Part;
         Name : constant String :=
           Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
             (Adalang_Analyzer.Ada_Text.Node_Text (Key));
      begin
         if Libadalang.Analysis.Is_Null (Part)
           or else Libadalang.Analysis.Ada_Node (Part) = Current
         then
            return Key;
         end if;
         for Param of Part.P_Subp_Spec_Or_Null.P_Params loop
            for Id of Param.F_Ids loop
               if Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                    (Adalang_Analyzer.Ada_Text.Node_Text (Id)) = Name
               then
                  return Libadalang.Analysis.Ada_Node (Id);
               end if;
            end loop;
         end loop;
      end;
      return Key;
   exception
      when others =>
         return Key;
   end Declaration_Formal;

   --  The defining name of the array object Prefix names, directly or by
   --  an expanded name: a declared object or a parameter of an array type.
   --  Its bounds are fixed for as long as the name is visible, which is
   --  what lets one symbol stand for each of them. No_Ada_Node for a
   --  component, a dereference, a call or a type: a component's defining
   --  name is shared by every object of the record type, and what a
   --  dereference denotes can change.
   function Array_Object_Key
     (Context : Translation_Context;
      Prefix  : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Ada_Node
   is
      Id : constant Libadalang.Analysis.Ada_Node :=
        (if Libadalang.Analysis.Is_Null (Prefix)
           then Libadalang.Analysis.No_Ada_Node
         elsif Prefix.Kind = Libadalang.Common.Ada_Identifier
           then Libadalang.Analysis.Ada_Node (Prefix)
         else Eval.Expanded_Name_Target (Prefix));
   begin
      if Libadalang.Analysis.Is_Null (Id) then
         return Libadalang.Analysis.No_Ada_Node;
      end if;

      declare
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Id.As_Name.P_Referenced_Decl;
         Typ  : constant Libadalang.Analysis.Base_Type_Decl :=
           Id.As_Expr.P_Expression_Type;
      begin
         if Libadalang.Analysis.Is_Null (Decl)
           or else Decl.Kind not in Libadalang.Common.Ada_Object_Decl_Range
                                  | Libadalang.Common.Ada_Param_Spec
           or else Libadalang.Analysis.Is_Null (Typ)
           or else not Typ.P_Is_Array_Type
           or else Typ.P_Is_Access_Type
         then
            return Libadalang.Analysis.No_Ada_Node;
         end if;
      end;
      --  The object a formal stands for may be a parameter of the caller,
      --  named by the caller's body: it is keyed as that parameter is.
      return Declaration_Formal
        (Object_Identity (Context, Declaration_Formal (Referenced_Key (Id))));
   exception
      when others =>
         return Libadalang.Analysis.No_Ada_Node;
   end Array_Object_Key;

   --  The dimension an attribute reference names: 1 without an argument,
   --  the argument's value when it is a plain decimal literal, and 0 for
   --  anything else.
   function Attribute_Dimension
     (Attr : Libadalang.Analysis.Attribute_Ref) return Natural
   is
   begin
      if Attr.F_Args.Children_Count = 0 then
         return 1;
      elsif Attr.F_Args.Children_Count /= 1 then
         return 0;
      end if;

      declare
         Arg  : constant Libadalang.Analysis.Ada_Node := Attr.F_Args.Child (1);
         Expr : constant Libadalang.Analysis.Ada_Node :=
           (if Arg.Kind = Libadalang.Common.Ada_Param_Assoc
            then Libadalang.Analysis.Ada_Node (Arg.As_Param_Assoc.F_R_Expr)
            else Arg);
      begin
         if Expr.Kind /= Libadalang.Common.Ada_Int_Literal then
            return 0;
         end if;
         declare
            Image : constant String :=
              Adalang_Analyzer.Ada_Text.Node_Text (Expr);
         begin
            if Image'Length not in 1 .. 2
              or else (for some Item of Image => Item not in '0' .. '9')
            then
               return 0;
            end if;
            return Natural'Value (Image);
         end;
      end;
   exception
      when others =>
         return 0;
   end Attribute_Dimension;

   --  The term for Prefix'First, Prefix'Last or Prefix'Length (Name, in
   --  normalized form), Prefix an access value that designates a
   --  one-dimensional array: a function of the token of that value, one
   --  function for each attribute and access type. The bounds of the
   --  object an access value designates are fixed when the object is
   --  made, so two values that designate the same object, which are the
   --  same token, give the same bounds; a value the state knows nothing
   --  of is a token nothing is known of either. The length is tied to the
   --  two bounds as for an array object, and where the array is not null
   --  its bounds belong to its index subtype, as those of an array object
   --  do (RM 3.6.1). Empty where Prefix has no token: then Context says
   --  why.
   function Access_Bounds_Term
     (Prefix  : Libadalang.Analysis.Name;
      Name    : String;
      Context : in out Translation_Context) return Unbounded_String
   is
      Token : constant Unbounded_String := Opaque_Term (Prefix, Context);
   begin
      if not Context.Supported or else Length (Token) = 0 then
         return Null_Unbounded_String;
      end if;

      if Libadalang.Analysis.Is_Null
           (Prefix.P_Expression_Type.P_Defining_Name)
      then
         --  An anonymous access type has no name to key the functions on.
         return Null_Unbounded_String;
      end if;

      declare
         Access_Type : constant Libadalang.Analysis.Ada_Node :=
           Libadalang.Analysis.Ada_Node
             (Prefix.P_Expression_Type.P_Defining_Name);

         function Bound (Tag : String) return String is
           ("(" & Function_Symbol (Access_Type, "~" & Tag & "!1O>I") & " " &
            To_String (Token) & ")");

         First  : constant String := Bound ("af");
         Last   : constant String := Bound ("al");
         Size   : constant String := Bound ("an");
         Link   : constant Unbounded_String :=
           To_Unbounded_String
             ("(= " & Size & " (ite (<= " & First & " " & Last &
              ") (+ (- " & Last & " " & First & ") 1) 0))");
      begin
         if not Context.Symbols.Assumptions.Contains (Link) then
            Context.Symbols.Assumptions.Append (Link);
         end if;
         --  Both bounds of a designated array that is not null belong to
         --  its index subtype, as those of any array object do.
         declare
            --  The range of the index subtype of the one-dimensional
            --  integer array type Prefix designates; unknown otherwise.
            function Index_Range return Domain.Abstract_Range is
               Designated : constant Libadalang.Analysis.Base_Type_Decl :=
                 Prefix.P_Expression_Type.P_Accessed_Type;
               Index      : Libadalang.Analysis.Base_Type_Decl;

               --  True when the array type has a second index.
               function Second_Index return Boolean is
               begin
                  return not Libadalang.Analysis.Is_Null
                    (Designated.P_Index_Type (1));
               exception
                  when others =>
                     return False;
               end Second_Index;
            begin
               if Libadalang.Analysis.Is_Null (Designated)
                 or else not Designated.P_Is_Array_Type
                 or else Second_Index
               then
                  return Domain.Unknown_Range;
               end if;
               Index := Designated.P_Index_Type (0);
               if Libadalang.Analysis.Is_Null (Index)
                 or else not Index.P_Is_Int_Type
               then
                  return Domain.Unknown_Range;
               end if;
               return Eval.Type_Range (Index, Domain.Empty_Flow_State);
            exception
               when others =>
                  return Domain.Unknown_Range;
            end Index_Range;

            Within : constant Domain.Abstract_Range := Index_Range;
            Low    : constant Unbounded_String :=
              (if Within.Has_Low
               then To_Unbounded_String
                      ("(=> (<= " & First & " " & Last & ") (<= " &
                       SMT_Integer (Within.Low) & " " & First & "))")
               else Null_Unbounded_String);
            High   : constant Unbounded_String :=
              (if Within.Has_High
               then To_Unbounded_String
                      ("(=> (<= " & First & " " & Last & ") (<= " &
                       Last & " " & SMT_Integer (Within.High) & "))")
               else Null_Unbounded_String);
         begin
            if Length (Low) > 0
              and then not Context.Symbols.Assumptions.Contains (Low)
            then
               Context.Symbols.Assumptions.Append (Low);
            end if;
            if Length (High) > 0
              and then not Context.Symbols.Assumptions.Contains (High)
            then
               Context.Symbols.Assumptions.Append (High);
            end if;
         end;
         return To_Unbounded_String
           (if Name = "first" then First
            elsif Name = "last" then Last
            else Size);
      end;
   end Access_Bounds_Term;

   --  The symbols for the bounds and the length of an index of the array
   --  object whose key is Object_Key (Tag, as Array_Attribute_Term gives
   --  it, says which index), made roots of Context with what is known of
   --  them whatever the bounds are: a bound its declaration fixes (Bounds)
   --  pins its symbol; each bound is a value of the type of the index
   --  subtype (Limits.Of_Type) and, unless the array is null, of the index
   --  subtype (Limits.Within); the length is tied to the two bounds.
   procedure Object_Bound_Symbols
     (Context    : in out Translation_Context;
      Object_Key : Libadalang.Analysis.Ada_Node;
      Bounds     : Domain.Abstract_Range;
      Limits     : Eval.Index_Limits;
      Tag        : String;
      First      : out Unbounded_String;
      Last       : out Unbounded_String;  --  adalang-analyzer: ignore Swappable_Parameters
      Length     : out Unbounded_String)  --  adalang-analyzer: ignore Swappable_Parameters
   is
      Key         : constant Symbol_Key := Plain_Key (Object_Key);
      First_Name  : constant String := Root_Name (Key, "af" & Tag);
      Last_Name   : constant String := Root_Name (Key, "al" & Tag);
      Length_Name : constant String := Root_Name (Key, "an" & Tag);
      Link        : constant Unbounded_String :=
        To_Unbounded_String
          ("(= " & Length_Name & " (ite (<= " & First_Name & " " &
           Last_Name & ") (+ (- " & Last_Name & " " & First_Name &
           ") 1) 0))");
      Within      : constant Domain.Abstract_Range := Limits.Within;
      Of_Type     : constant Domain.Abstract_Range := Limits.Of_Type;

      procedure Assume (Fact : Unbounded_String) is
         Present : Boolean := False;
      begin
         for Item of Context.Symbols.Assumptions loop
            Present := Present or else Item = Fact;
         end loop;
         if not Present then
            Context.Symbols.Assumptions.Append (Fact);
         end if;
      end Assume;
   begin
      --  A bound one declaration does fix pins its symbol, so the literal
      --  and the symbol can never disagree.
      Add_Root
        (Context.Symbols, First_Name, Key, Integer_Sort, Context.State,
         Explicit_Bounds =>
           (if Bounds.Has_Low
            then (Has_Low => True, Low => Bounds.Low,
                  Has_High => True, High => Bounds.Low)
            else Of_Type));
      Add_Root
        (Context.Symbols, Last_Name, Key, Integer_Sort, Context.State,
         Explicit_Bounds =>
           (if Bounds.Has_High
            then (Has_Low => True, Low => Bounds.High,
                  Has_High => True, High => Bounds.High)
            else Of_Type));
      Add_Root
        (Context.Symbols, Length_Name, Key, Integer_Sort, Context.State,
         Explicit_Bounds => (Has_Low => True, Low => 0, others => <>));

      Assume (Link);
      if Within.Has_Low then
         Assume
           (To_Unbounded_String
              ("(=> (<= " & First_Name & " " & Last_Name & ") (<= " &
               SMT_Integer (Within.Low) & " " & First_Name & "))"));
      end if;
      if Within.Has_High then
         Assume
           (To_Unbounded_String
              ("(=> (<= " & First_Name & " " & Last_Name & ") (<= " &
               Last_Name & " " & SMT_Integer (Within.High) & "))"));
      end if;
      First := To_Unbounded_String (First_Name);
      Last := To_Unbounded_String (Last_Name);
      Length := To_Unbounded_String (Length_Name);
   end Object_Bound_Symbols;

   --  The term for the component Field of the record Prefix names (below).
   function Component_Of
     (Prefix     : Libadalang.Analysis.Name;
      Field      : Libadalang.Analysis.Ada_Node;
      Field_Type : Libadalang.Analysis.Base_Type_Decl;
      Node       : Libadalang.Analysis.Ada_Node'Class;
      Context    : in out Translation_Context;
      Sort       : Scalar_Sort) return Unbounded_String;

   --  The term for Dotted'First, 'Last or 'Length (Name), Dotted a
   --  component of a record whose definition constrains its one index with
   --  a range each bound of which is static or a discriminant alone: the
   --  value, or the term of that discriminant of the same record, which
   --  fixes the bounds of the component for as long as it does not change
   --  (RM 3.7(18)). Empty, Context untouched or not supported, where the
   --  component is not one such.
   function Component_Bounds_Term
     (Dotted  : Libadalang.Analysis.Dotted_Name;
      Name    : String;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is
      Field : constant Libadalang.Analysis.Ada_Node :=
        (if Dotted.F_Suffix.Kind = Libadalang.Common.Ada_Identifier
         then Referenced_Key (Dotted.F_Suffix)
         else Libadalang.Analysis.No_Ada_Node);
      Decl       : Libadalang.Analysis.Basic_Decl;
      Type_Expr  : Libadalang.Analysis.Type_Expr;
      Constraint : Libadalang.Analysis.Constraint;
      Item       : Libadalang.Analysis.Ada_Node;

      function Bound_Term
        (Bound : Libadalang.Analysis.Expr) return Unbounded_String
      is
         Inner : Libadalang.Analysis.Expr := Bound;
      begin
         while Inner.Kind = Libadalang.Common.Ada_Paren_Expr loop
            Inner := Inner.As_Paren_Expr.F_Expr;
         end loop;
         if Inner.Kind = Libadalang.Common.Ada_Identifier
           and then not Libadalang.Analysis.Is_Null
                          (Inner.As_Name.P_Referenced_Decl)
           and then Inner.As_Name.P_Referenced_Decl.Kind =
             Libadalang.Common.Ada_Discriminant_Spec
         then
            return Component_Of
              (Dotted.F_Prefix,
               Canonical_Discriminant (Referenced_Key (Inner)),
               Inner.P_Expression_Type, Node, Context, Integer_Sort);
         end if;
         declare
            Value : constant Domain.Abstract_Int :=
              Eval.Integer_Value (Inner, Domain.Empty_Flow_State);
         begin
            if Value.Known and then Inner.P_Is_Static_Expr then
               return To_Unbounded_String (SMT_Integer (Value.Value));
            end if;
         end;
         return Null_Unbounded_String;
      exception
         when others =>
            return Null_Unbounded_String;
      end Bound_Term;
   begin
      if Libadalang.Analysis.Is_Null (Field)
        or else Field.Kind /= Libadalang.Common.Ada_Defining_Name
      then
         return Null_Unbounded_String;
      end if;
      Decl := Field.As_Defining_Name.P_Basic_Decl;
      if Libadalang.Analysis.Is_Null (Decl)
        or else Decl.Kind /= Libadalang.Common.Ada_Component_Decl
      then
         return Null_Unbounded_String;
      end if;
      Type_Expr := Decl.As_Component_Decl.F_Component_Def.F_Type_Expr;
      if Libadalang.Analysis.Is_Null (Type_Expr)
        or else Type_Expr.Kind not in
          Libadalang.Common.Ada_Subtype_Indication_Range
        or else Libadalang.Analysis.Is_Null
                  (Type_Expr.As_Subtype_Indication.F_Constraint)
      then
         return Null_Unbounded_String;
      end if;
      Constraint := Type_Expr.As_Subtype_Indication.F_Constraint;
      if Constraint.Kind /= Libadalang.Common.Ada_Composite_Constraint
        or else Constraint.As_Composite_Constraint.P_Is_Discriminant_Constraint
        or else Constraint.As_Composite_Constraint.F_Constraints
                  .Children_Count /= 1
      then
         return Null_Unbounded_String;
      end if;
      Item := Constraint.As_Composite_Constraint.F_Constraints.Child (1);
      if Item.Kind = Libadalang.Common.Ada_Composite_Constraint_Assoc then
         Item := Item.As_Composite_Constraint_Assoc.F_Constraint_Expr
           .As_Ada_Node;
      end if;
      if Item.Kind /= Libadalang.Common.Ada_Bin_Op
        or else Item.As_Bin_Op.F_Op.Kind /=
          Libadalang.Common.Ada_Op_Double_Dot
      then
         return Null_Unbounded_String;
      end if;
      declare
         First : constant Unbounded_String :=
           Bound_Term (Item.As_Bin_Op.F_Left);
         Last  : constant Unbounded_String :=
           (if Context.Supported and then Length (First) > 0
            then Bound_Term (Item.As_Bin_Op.F_Right)
            else Null_Unbounded_String);
      begin
         if not Context.Supported or else Length (First) = 0
           or else Length (Last) = 0
         then
            return Null_Unbounded_String;
         end if;
         return
           (if Name = "first" then First
            elsif Name = "last" then Last
            else "(ite (<= " & First & " " & Last & ") (+ (- " & Last & " " &
                 First & ") 1) 0)");
      end;
   exception
      when others =>
         return Null_Unbounded_String;
   end Component_Bounds_Term;

   --  The term for Prefix'First, Prefix'Last or Prefix'Length (Name, in
   --  normalized form) of the Dimension-th index. A bound a declaration
   --  fixes is its literal value. Otherwise, for an array object, the
   --  three attributes are symbols of their own -- the bounds of a
   --  declared object or a parameter never change -- tied together by
   --  what the language guarantees: Length is Last - First + 1 when that
   --  is positive, and 0 for an empty array. For an access value that
   --  designates an array, the three are functions of the token of the
   --  value (Access_Bounds_Term), and so are those of X.all, the array X
   --  designates. A local array's symbols are tied to the bounds its
   --  declaration gives where it is elaborated (With_Declared_Bounds). Those
   --  of X'Old and X'Loop_Entry are those of X; those of F'Result, those
   --  the returns gave it (Assign_Result); those of a component, the ones
   --  its definition gives (Component_Bounds_Term).
   function Array_Attribute_Term
     (Prefix    : Libadalang.Analysis.Name;
      Name      : String;
      Node      : Libadalang.Analysis.Ada_Node'Class;
      Context   : in out Translation_Context;
      Dimension : Positive := 1) return Unbounded_String
   is
      --  The first dimension keeps the plain names; a later one carries
      --  its number, which the extra underscore keeps apart from them.
      Tag : constant String :=
        (if Dimension = 1 then "" else Natural_Image (Dimension) & "_");
      Prefix_Decl : Libadalang.Analysis.Basic_Decl :=
        Libadalang.Analysis.No_Basic_Decl;
      Bounds      : Domain.Abstract_Range := Domain.Unknown_Range;
   begin
      --  X'Old and X'Loop_Entry, X an array object or a parameter: the
      --  bounds of X, which do not change while X exists.
      if Prefix.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text
             (Prefix.As_Attribute_Ref.F_Attribute)) in "old" | "loop-entry"
        and then Prefix.As_Attribute_Ref.F_Args.Children_Count = 0
        and then Prefix.As_Attribute_Ref.F_Prefix.Kind in
          Libadalang.Common.Ada_Identifier | Libadalang.Common.Ada_Dotted_Name
        and then not Libadalang.Analysis.Is_Null
          (Array_Object_Key (Context, Prefix.As_Attribute_Ref.F_Prefix))
      then
         return Array_Attribute_Term
           (Prefix.As_Attribute_Ref.F_Prefix, Name, Node, Context, Dimension);
      end if;

      --  F'Result: the bounds the returns gave it (Assign_Result), joined
      --  where the exit is. Nothing where a way to the exit gave none: the
      --  root of a key has no binding to be read in its place, and would be
      --  one value for every call of F.
      if Dimension = 1
        and then Prefix.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text
             (Prefix.As_Attribute_Ref.F_Attribute)) = "result"
        and then Prefix.As_Attribute_Ref.F_Prefix.Kind in
          Libadalang.Common.Ada_Name
      then
         declare
            Decl : constant Libadalang.Analysis.Basic_Decl :=
              Prefix.As_Attribute_Ref.F_Prefix.As_Name.P_Referenced_Decl;
            Key  : constant Libadalang.Analysis.Ada_Node :=
              (if Libadalang.Analysis.Is_Null (Decl)
               then Libadalang.Analysis.No_Ada_Node
               else Result_Key (Decl));
            First_Key : constant Symbol_Key :=
              Result_Bound_Key (Key, Result_First_Path);
            Last_Key  : constant Symbol_Key :=
              Result_Bound_Key (Key, Result_Last_Path);
         begin
            if not Libadalang.Analysis.Is_Null (Key)
              and then Binding_Index (Context.Symbols, First_Key) /= 0
              and then Binding_Index (Context.Symbols, Last_Key) /= 0
            then
               declare
                  First : constant String := To_String
                    (Context.Symbols.Bindings.Element
                       (Binding_Index (Context.Symbols, First_Key)).Term);
                  Last  : constant String := To_String
                    (Context.Symbols.Bindings.Element
                       (Binding_Index (Context.Symbols, Last_Key)).Term);
               begin
                  return To_Unbounded_String
                    (if Name = "first" then First
                     elsif Name = "last" then Last
                     else "(ite (<= " & First & " " & Last & ") (+ (- " &
                          Last & " " & First & ") 1) 0)");
               end;
            end if;
         end;
      end if;

      if Prefix.Kind in Libadalang.Common.Ada_Name then
         Prefix_Decl := Prefix.P_Referenced_Decl;
      end if;

      if not Libadalang.Analysis.Is_Null (Prefix_Decl)
        and then Prefix_Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
      then
         --  X'First/'Last/'Length where X is itself a subtype mark: of a
         --  constrained array subtype, whose bounds are those of all its
         --  objects, or of a discrete subtype (Some_Subtype'Last).
         if Prefix_Decl.As_Base_Type_Decl.P_Is_Array_Type then
            Bounds := Eval.Array_Index_Range
              (Prefix_Decl.As_Base_Type_Decl, Dimension, Context.State);
         elsif Dimension /= 1 then
            Mark_Unsupported (Context, Node, Unsupported_Attribute);
            return Null_Unbounded_String;
         else
            Bounds := Eval.Type_Range
              (Prefix_Decl.As_Base_Type_Decl, Context.State);
            --  An enumeration subtype: the positions of its bounds.
            if not Bounds.Has_Low and then not Bounds.Has_High then
               Bounds := Enum_Definition_Positions (Prefix);
            end if;
         end if;
      else
         --  X'First/'Last/'Length where X is an array object.
         Bounds :=
           Eval.Array_Object_Index_Range (Prefix, Dimension, Context.State);
      end if;

      --  An array whose type fixes an enumeration index: the positions of
      --  its bounds, the values an index of it is read with.
      if not Bounds.Has_Low and then not Bounds.Has_High then
         Bounds := Enum_Index_Positions
           ((if not Libadalang.Analysis.Is_Null (Prefix_Decl)
               and then Prefix_Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
             then Prefix_Decl.As_Base_Type_Decl
             else Prefix.P_Expression_Type),
            Dimension);
      end if;

      if Name = "first" and then Bounds.Has_Low then
         return To_Unbounded_String (SMT_Integer (Bounds.Low));
      elsif Name = "last" and then Bounds.Has_High then
         return To_Unbounded_String (SMT_Integer (Bounds.High));
      elsif Name = "length" and then Bounds.Has_Low and then Bounds.Has_High
      then
         return To_Unbounded_String
           (if Bounds.Low > Bounds.High then "0"
            else SMT_Integer (Bounds.High - Bounds.Low + 1));
      end if;

      --  The bounds of the array an access value designates.
      if Dimension = 1 and then Is_Access_Expression (Prefix) then
         declare
            Trial : Translation_Context := Context;
            Term  : constant Unbounded_String :=
              Access_Bounds_Term (Prefix, Name, Trial);
         begin
            if Trial.Supported and then Length (Term) > 0 then
               Context := Trial;
               return Term;
            end if;
         end;
      end if;

      --  X.all, X an access value: the bounds of what X designates, as
      --  X'First and X'Last give them. A dereference has no object key:
      --  what it denotes changes with X, and the token of X follows it.
      if Dimension = 1
        and then Prefix.Kind = Libadalang.Common.Ada_Explicit_Deref
        and then Is_Access_Expression (Prefix.As_Explicit_Deref.F_Prefix)
      then
         declare
            Trial : Translation_Context := Context;
            Term  : constant Unbounded_String :=
              Access_Bounds_Term
                (Prefix.As_Explicit_Deref.F_Prefix, Name, Trial);
         begin
            if Trial.Supported and then Length (Term) > 0 then
               Context := Trial;
               return Term;
            end if;
         end;
      end if;

      --  A component whose index constraint is static or a discriminant
      --  of its record (Component_Bounds_Term).
      if Dimension = 1
        and then Prefix.Kind = Libadalang.Common.Ada_Dotted_Name
      then
         declare
            Trial : Translation_Context := Context;
            Term  : constant Unbounded_String :=
              Component_Bounds_Term (Prefix.As_Dotted_Name, Name, Node, Trial);
         begin
            if Trial.Supported and then Length (Term) > 0 then
               Context := Trial;
               return Term;
            end if;
         end;
      end if;

      declare
         Object_Key : constant Libadalang.Analysis.Ada_Node :=
           Array_Object_Key (Context, Prefix);
      begin
         if Libadalang.Analysis.Is_Null (Object_Key) then
            Mark_Unsupported (Context, Node, Missing_Static_Bounds);
            return Null_Unbounded_String;
         end if;

         --  A formal that stands for an object has the bounds of that
         --  object, where its own subtype fixes none.
         declare
            Own : constant Domain.Abstract_Range :=
              Eval.Declared_Index_Range (Object_Key, Dimension, Context.State);
         begin
            if not Bounds.Has_Low and then not Bounds.Has_High
              and then Own.Has_Low and then Own.Has_High
            then
               if Name = "first" then
                  return To_Unbounded_String (SMT_Integer (Own.Low));
               elsif Name = "last" then
                  return To_Unbounded_String (SMT_Integer (Own.High));
               else
                  return To_Unbounded_String
                    (if Own.Low > Own.High then "0"
                     else SMT_Integer (Own.High - Own.Low + 1));
               end if;
            end if;
         end;

         declare
            First, Last, Length : Unbounded_String;
         begin
            Object_Bound_Symbols
              (Context, Object_Key, Bounds,
               Eval.Array_Index_Limits (Prefix, Dimension), Tag,
               First, Last, Length);
            return
              (if Name = "first" then First
               elsif Name = "last" then Last
               else Length);
         end;
      end;
   end Array_Attribute_Term;

   --  Text with the two characters a quoted SMT symbol cannot hold
   --  replaced, so that it can be part of the name of one.
   function Unquoted (Text : String) return String is
      Result : String := Text;
   begin
      for Item of Result loop
         if Item in '|' | '\' then
            Item := '!';
         end if;
      end loop;
      return Result;
   end Unquoted;

   --  The term for Node as a value of Sort, Integer_Sort standing for an
   --  enumeration too.
   function Sorted_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
     (if Sort = Boolean_Sort then Boolean_Term (Node, Context)
      else Integer_Term (Node, Context));

   --  False where the type of Node is known and is not of Sort. A
   --  conditional expression has the type its context expects, which is
   --  not always resolved: its dependent expressions answer for it then.
   function Sort_Agrees
     (Node : Libadalang.Analysis.Ada_Node'Class;
      Sort : Scalar_Sort) return Boolean
   is
      Info : constant Sort_Resolution := Expression_Sort (Node);
   begin
      return not Info.Supported
        or else (Info.Sort = Boolean_Sort) = (Sort = Boolean_Sort);
   end Sort_Agrees;

   --  True for the term of a value that is known and not negative.
   function Is_Numeral (Text : String) return Boolean is
     (Text'Length in 1 .. 18
      and then (for all Item of Text => Item in '0' .. '9'));

   --  The value of Index where it is known and not negative -- for an
   --  enumeration, the position -- as Integer_Term would give it: a
   --  literal, what the state holds, or the term a formal of an inlined
   --  function was bound to. "" for any other index.
   function Known_Index
     (Index   : Libadalang.Analysis.Expr'Class;
      Context : Translation_Context) return String
   is
      Position : constant Domain.Abstract_Int := Enum_Literal_Position (Index);
      Value    : Domain.Abstract_Int;
      Id       : Libadalang.Analysis.Ada_Node;
      Bound    : Natural;
   begin
      if Libadalang.Analysis.Is_Null (Index) then
         return "";
      elsif Position.Known then
         return SMT_Integer (Position.Value);
      end if;

      Value := Eval.Integer_Value (Index, Context.State);
      if Value.Known then
         return (if Value.Value >= 0 then SMT_Integer (Value.Value) else "");
      end if;

      Id :=
        (if Index.Kind = Libadalang.Common.Ada_Identifier
           then Libadalang.Analysis.Ada_Node (Index)
         else Eval.Expanded_Name_Target (Index));
      if Libadalang.Analysis.Is_Null (Id) then
         --  Anything else is asked of Integer_Term itself -- a bound an
         --  array's declaration fixes ("A (A'First)") -- on a copy, so
         --  that what the translation adds is not kept.
         declare
            Trial : Translation_Context := Context;
            Term  : constant String :=
              To_String (Integer_Term (Index, Trial));
         begin
            return (if Trial.Supported and then Is_Numeral (Term) then Term
                    else "");
         end;
      end if;
      Bound := Binding_Index (Context.Symbols, Plain_Key (Referenced_Key (Id)));
      if Bound /= 0
        and then Is_Numeral
          (To_String (Context.Symbols.Bindings.Element (Bound).Term))
      then
         return To_String (Context.Symbols.Bindings.Element (Bound).Term);
      end if;
      return "";
   exception
      when others =>
         return "";
   end Known_Index;

   --  True when the object Name names, or names a part of, is a formal
   --  parameter of mode out.
   function Names_Out_Formal
     (Name : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Current : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Name);
      Decl    : Libadalang.Analysis.Basic_Decl;
   begin
      loop
         if Libadalang.Analysis.Is_Null (Current) then
            return False;
         elsif Current.Kind = Libadalang.Common.Ada_Dotted_Name
           and then Libadalang.Analysis.Is_Null
                      (Eval.Expanded_Name_Target (Current))
         then
            Current :=
              Libadalang.Analysis.Ada_Node (Current.As_Dotted_Name.F_Prefix);
         elsif Current.Kind = Libadalang.Common.Ada_Call_Expr then
            Current :=
              Libadalang.Analysis.Ada_Node (Current.As_Call_Expr.F_Name);
         elsif Current.Kind = Libadalang.Common.Ada_Paren_Expr then
            Current :=
              Libadalang.Analysis.Ada_Node (Current.As_Paren_Expr.F_Expr);
         else
            exit;
         end if;
      end loop;
      if Current.Kind not in Libadalang.Common.Ada_Name then
         return False;
      end if;
      Decl := Current.As_Name.P_Referenced_Decl;
      return not Libadalang.Analysis.Is_Null (Decl)
        and then Decl.Kind = Libadalang.Common.Ada_Param_Spec
        and then Decl.As_Param_Spec.F_Mode.Kind = Libadalang.Common.Ada_Mode_Out;
   exception
      when others =>
         return True;
   end Names_Out_Formal;

   --  The array type whose current instance Call indexes in a predicate of
   --  that type ("Normal_GF64 (I)", which Libadalang takes for a type
   --  conversion), where the current instance stands for an object
   --  (Assume_Predicate, which binds it only to an object with the bounds
   --  of the type); null for any other call.
   function Current_Instance_Array
     (Call    : Libadalang.Analysis.Call_Expr'Class;
      Context : Translation_Context) return Libadalang.Analysis.Base_Type_Decl
   is
      Decl : Libadalang.Analysis.Basic_Decl;
      Typ  : Libadalang.Analysis.Base_Type_Decl;
      Id   : Libadalang.Analysis.Ada_Node;
   begin
      if Context.Object_Bindings.Is_Empty
        or else Call.P_Kind /= Libadalang.Common.Type_Conversion
        or else Call.F_Name.Kind /= Libadalang.Common.Ada_Identifier
      then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      Decl := Call.F_Name.P_Referenced_Decl;
      if Libadalang.Analysis.Is_Null (Decl)
        or else Decl.Kind not in Libadalang.Common.Ada_Base_Type_Decl
      then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      Typ := Decl.As_Base_Type_Decl;
      Id := Referenced_Key (Call.F_Name);
      --  A conversion to the type would have an array for its operand,
      --  not an index.
      if not Typ.P_Is_Array_Type
        or else Resolved (Context, Id).Object = Id
        or else not Expression_Sort (Single_Actual_Expr (Call.F_Suffix))
                      .Supported
      then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      return Typ;
   exception
      when others =>
         return Libadalang.Analysis.No_Base_Type_Decl;
   end Current_Instance_Array;

   function Entry_Loop
     (Attribute : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Ada_Node
   is
      Current : Libadalang.Analysis.Ada_Node;
   begin
      if not Is_Loop_Entry (Attribute)
        or else
          (not Libadalang.Analysis.Is_Null (Attribute.As_Attribute_Ref.F_Args)
           and then Attribute.As_Attribute_Ref.F_Args.Children_Count /= 0)
      then
         return Libadalang.Analysis.No_Ada_Node;
      end if;

      --  X'Loop_Entry (L) is of the loop named L, which need not be the
      --  innermost one: not taken.
      if Attribute.Parent.Kind = Libadalang.Common.Ada_Call_Expr
        and then Libadalang.Analysis."="
          (Libadalang.Analysis.Ada_Node (Attribute.Parent.As_Call_Expr.F_Name),
           Libadalang.Analysis.Ada_Node (Attribute))
      then
         declare
            Actual : constant Libadalang.Analysis.Expr :=
              Single_Actual_Expr (Attribute.Parent.As_Call_Expr.F_Suffix);
         begin
            if Libadalang.Analysis.Is_Null (Actual)
              or else
                (Actual.Kind = Libadalang.Common.Ada_Identifier
                 and then not Libadalang.Analysis.Is_Null
                   (Actual.As_Identifier.P_Referenced_Decl)
                 and then Actual.As_Identifier.P_Referenced_Decl.Kind =
                   Libadalang.Common.Ada_Named_Stmt_Decl)
            then
               return Libadalang.Analysis.No_Ada_Node;
            end if;
         end;
      end if;

      Current := Attribute.Parent;
      while not Libadalang.Analysis.Is_Null (Current) loop
         if Current.Kind in Libadalang.Common.Ada_For_Loop_Stmt
                          | Libadalang.Common.Ada_While_Loop_Stmt
                          | Libadalang.Common.Ada_Loop_Stmt
         then
            return Current;
         elsif Current.Kind in Libadalang.Common.Ada_Subp_Body
                             | Libadalang.Common.Ada_Expr_Function
                             | Libadalang.Common.Ada_Package_Body
                             | Libadalang.Common.Ada_Task_Body
                             | Libadalang.Common.Ada_Protected_Body
                             | Libadalang.Common.Ada_Entry_Body
         then
            exit;
         end if;
         Current := Current.Parent;
      end loop;
      return Libadalang.Analysis.No_Ada_Node;
   exception
      when others =>
         return Libadalang.Analysis.No_Ada_Node;
   end Entry_Loop;

   --  Where Name is: the object it names, or the part of an object -- a
   --  component of a record, the element of an array at an index whose
   --  value is known where Name stands, and so on inwards. Nowhere for
   --  any other name: one that goes through an access value, a call, a
   --  conversion, or an index that is not known, where which object is
   --  meant is not settled by the name.
   --  The name of the object that Name, a call of a function with no
   --  parameters completed by an expression function, returns: its
   --  expression is that name, which is no call. A function in SPARK has
   --  no side effects, so the call's value is that object's value where
   --  the call is made. Null otherwise.
   function Returned_Object
     (Name : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Ada_Node
   is
      None : Libadalang.Analysis.Ada_Node renames
        Libadalang.Analysis.No_Ada_Node;
      Decl : Libadalang.Analysis.Basic_Decl;
      Expr : Libadalang.Analysis.Expr;
   begin
      if not Is_Parameterless_Call (Name)
        or else Name.As_Name.P_Is_Dispatching_Call
      then
         return None;
      end if;
      Decl := Name.As_Name.P_Referenced_Decl;
      if Decl.Kind = Libadalang.Common.Ada_Subp_Decl then
         Decl := Libadalang.Analysis.Basic_Decl
           (Decl.As_Subp_Decl.P_Body_Part (Imprecise_Fallback => True));
      end if;
      if Libadalang.Analysis.Is_Null (Decl)
        or else Decl.Kind /= Libadalang.Common.Ada_Expr_Function
        or else Decl.As_Expr_Function.F_Subp_Spec.P_Params'Length /= 0
      then
         return None;
      end if;
      Expr := Decl.As_Expr_Function.F_Expr;
      while not Libadalang.Analysis.Is_Null (Expr)
        and then Expr.Kind = Libadalang.Common.Ada_Paren_Expr
      loop
         Expr := Expr.As_Paren_Expr.F_Expr;
      end loop;
      if Libadalang.Analysis.Is_Null (Expr)
        or else Expr.Kind not in Libadalang.Common.Ada_Identifier
                               | Libadalang.Common.Ada_Dotted_Name
        or else Expr.As_Name.P_Is_Call
        or else Libadalang.Analysis.Is_Null (Expr.As_Name.P_Referenced_Decl)
        or else Expr.As_Name.P_Referenced_Decl.Kind not in
                  Libadalang.Common.Ada_Object_Decl
      then
         return None;
      end if;
      return Libadalang.Analysis.Ada_Node (Expr);
   exception
      when Libadalang.Common.Property_Error =>
         return None;
   end Returned_Object;

   function Location
     (Name    : Libadalang.Analysis.Ada_Node'Class;
      Context : Translation_Context) return Located_Object
   is
      Id : Libadalang.Analysis.Ada_Node;
   begin
      if Libadalang.Analysis.Is_Null (Name) then
         return Nowhere;
      elsif not Libadalang.Analysis.Is_Null (Returned_Object (Name)) then
         return Location (Returned_Object (Name), Context);
      elsif Name.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                   (Adalang_Analyzer.Ada_Text.Node_Text
                      (Name.As_Attribute_Ref.F_Attribute)) = "old"
      then
         --  X'Old is where X is, as it was in the old state. Not of a
         --  formal of mode out, whose value on entry is no value of the
         --  actual's.
         if Context.Priming_Old then
            return Location (Name.As_Attribute_Ref.F_Prefix, Context);
         elsif not Old_View.Present
           or else Names_Out_Formal (Name.As_Attribute_Ref.F_Prefix)
         then
            return Nowhere;
         end if;
         declare
            Base : constant Located_Object :=
              Location (Name.As_Attribute_Ref.F_Prefix, Context);
         begin
            if Libadalang.Analysis.Is_Null (Base.Object)
              or else Is_Old_Path (Base.Path)
            then
               return Nowhere;
            end if;
            return (Object => Base.Object, Path => Old_Mark & Base.Path);
         end;
      elsif Is_Loop_Entry (Name) then
         if Libadalang.Analysis.Is_Null (Entry_Loop (Name)) then
            return Nowhere;
         end if;
         return
           (Object => Libadalang.Analysis.Ada_Node (Name),
            Path   => To_Unbounded_String (Entry_Path));
      end if;

      Id :=
        (if Name.Kind = Libadalang.Common.Ada_Identifier
           then Libadalang.Analysis.Ada_Node (Name)
         else Eval.Expanded_Name_Target (Name));
      if not Libadalang.Analysis.Is_Null (Id) then
         return Resolved (Context, Referenced_Key (Id));
      elsif Name.Kind = Libadalang.Common.Ada_Dotted_Name then
         declare
            Dotted      : constant Libadalang.Analysis.Dotted_Name :=
              Name.As_Dotted_Name;
            Field       : constant Libadalang.Analysis.Ada_Node :=
              (if Dotted.F_Suffix.Kind = Libadalang.Common.Ada_Identifier
               then Referenced_Key (Dotted.F_Suffix)
               else Libadalang.Analysis.No_Ada_Node);
            Prefix_Type : constant Libadalang.Analysis.Base_Type_Decl :=
              Dotted.F_Prefix.P_Expression_Type;
            Base        : Located_Object;
         begin
            if Libadalang.Analysis.Is_Null (Field)
              or else Field.Kind /= Libadalang.Common.Ada_Defining_Name
              or else Field.As_Defining_Name.P_Basic_Decl.Kind not in
                Libadalang.Common.Ada_Component_Decl
                  | Libadalang.Common.Ada_Discriminant_Spec
              or else Libadalang.Analysis.Is_Null (Prefix_Type)
              or else Prefix_Type.P_Is_Access_Type
            then
               return Nowhere;
            end if;
            Base := Location (Dotted.F_Prefix, Context);
            --  A part of X'Loop_Entry has no root of its own.
            if Libadalang.Analysis.Is_Null (Base.Object)
              or else Is_Entry_Path (Base.Path)
            then
               return Nowhere;
            end if;
            return
              (Object => Base.Object,
               Path   =>
                 Base.Path & "." &
                 Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                   (Adalang_Analyzer.Ada_Text.Node_Text (Field)));
         end;
      elsif Name.Kind = Libadalang.Common.Ada_Call_Expr then
         declare
            Call        : constant Libadalang.Analysis.Call_Expr :=
              Name.As_Call_Expr;
            Instance    : constant Libadalang.Analysis.Base_Type_Decl :=
              Current_Instance_Array (Call, Context);
            Prefix_Type : Libadalang.Analysis.Base_Type_Decl;
            Base        : Located_Object;
         begin
            if (Call.P_Kind /= Libadalang.Common.Array_Index
                and then Libadalang.Analysis.Is_Null (Instance))
              or else Call.F_Suffix.Kind /= Libadalang.Common.Ada_Assoc_List
              or else Call.F_Suffix.Children_Count /= 1
            then
               return Nowhere;
            end if;
            Prefix_Type :=
              (if Libadalang.Analysis.Is_Null (Instance)
               then Call.F_Name.P_Expression_Type else Instance);
            if Libadalang.Analysis.Is_Null (Prefix_Type)
              or else Prefix_Type.P_Is_Access_Type
            then
               return Nowhere;
            end if;

            declare
               Index : constant String :=
                 Known_Index (Single_Actual_Expr (Call.F_Suffix), Context);
            begin
               if not Is_Numeral (Index) then
                  return Nowhere;
               end if;
               Base := Location (Call.F_Name, Context);
               --  An element of X'Loop_Entry is read in its contents
               --  (Selected_Element_Term), whatever the index.
               if Libadalang.Analysis.Is_Null (Base.Object)
                 or else Is_Entry_Path (Base.Path)
               then
                  return Nowhere;
               end if;
               return
                 (Object => Base.Object, Path => Base.Path & "@" & Index);
            end;
         end;
      end if;
      return Nowhere;
   exception
      when others =>
         return Nowhere;
   end Location;

   Relaxed : Relaxed_Oracle := null;
   --  Whether a for loop writes what a name in a bound of its range
   --  denotes (Set_Loop_Fixed_Oracle); null: taken to.
   Loop_Fixed : Loop_Fixed_Oracle := null;

   procedure Set_Loop_Fixed_Oracle (Oracle : Loop_Fixed_Oracle) is
   begin
      Loop_Fixed := Oracle;
   end Set_Loop_Fixed_Oracle;

   procedure Set_Relaxed_Oracle (Oracle : Relaxed_Oracle) is
   begin
      Relaxed := Oracle;
   end Set_Relaxed_Oracle;

   --  True when Object, of relaxed initialization, is read in Context
   --  directly: not through a formal bound to it, not in an inlined body.
   function Read_Directly_Relaxed
     (Context : Translation_Context;
      Object  : Libadalang.Analysis.Ada_Node) return Boolean
   is
   begin
      if Relaxed = null
        or else Length (Context.Inlining_Path) > 0
        or else not Relaxed (Object)
      then
         return False;
      end if;
      for Binding of Context.Object_Bindings loop
         if Binding.Actual = Object then
            return False;
         end if;
      end loop;
      return True;
   end Read_Directly_Relaxed;

   --  True when the object at Place is initialized where its parts are
   --  read: in the old state for a place as it was there, on the way into
   --  the loop for X'Loop_Entry, which has a value only where Enter_Loop
   --  gave it one. A part of an object with relaxed initialization read
   --  directly is checked where it is read (Set_Relaxed_Oracle).
   function Initialized_At
     (Context : Translation_Context;
      Place   : Located_Object) return Boolean
   is (if Is_Entry_Path (Place.Path)
       then Root_Index (Context.Symbols, Root_Name (Part_Key (Place))) /= 0
       elsif Is_Old_Path (Place.Path)
       then Old_View.Present
            and then Domain.Flow_Initialization (Old_View.Flow, Place.Object) =
              Domain.Bool_True
       else Domain.Flow_Initialization (Context.State, Place.Object) =
              Domain.Bool_True
            or else Read_Directly_Relaxed (Context, Place.Object));

   --  The term for Prefix'Old, the value Prefix had in the old state:
   --  Prefix translated there, the callee's scalar formals having the terms
   --  they had there and its formals of mode out standing for nothing.
   --  What that adds to the old state is added to Context.
   function Old_Term
     (Prefix  : Libadalang.Analysis.Ada_Node'Class;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Old  : Translation_Context :=
        (State => Old_View.Flow, Symbols => Old_View.Symbols,
         Supported => True,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Context.Inlining_Path, Depth => Context.Depth,
         Priming_Old => False, Expanded => 0);
      Term : Unbounded_String;
   begin
      if Context.Priming_Old then
         return
           (case Sort is
               when Boolean_Sort => Boolean_Term (Prefix, Context),
               when Opaque_Sort  => Opaque_Term (Prefix, Context),
               when others       => Integer_Term (Prefix, Context));
      elsif not Old_View.Present or else Names_Out_Formal (Prefix) then
         Mark_Unsupported (Context, Node, Unsupported_Attribute);
         return Null_Unbounded_String;
      end if;
      for Item of Context.Object_Bindings loop
         if Item.Formal.Kind /= Libadalang.Common.Ada_Defining_Name
           or else Enclosing_Param_Spec (Item.Formal.As_Defining_Name).Is_Null
           or else Enclosing_Param_Spec (Item.Formal.As_Defining_Name).F_Mode
                     .Kind /= Libadalang.Common.Ada_Mode_Out
         then
            Old.Object_Bindings.Append (Item);
         end if;
      end loop;
      for Item of Old_View.Scalars loop
         Set_Binding (Old.Symbols, Item);
         Domain.Flow_Havoc (Old.State, Item.Key.Object);
         Domain.Flow_Set_Initialized
           (Old.State, Item.Key.Object, Domain.Bool_True);
      end loop;
      Term :=
        (case Sort is
            when Boolean_Sort => Boolean_Term (Prefix, Old),
            when Opaque_Sort  => Opaque_Term (Prefix, Old),
            when others       => Integer_Term (Prefix, Old));
      if not Old.Supported or else Length (Term) = 0 then
         Copy_Failure (Context, Old);
         if Context.Supported then
            Mark_Unsupported (Context, Node, Unsupported_Attribute);
         end if;
         return Null_Unbounded_String;
      end if;
      --  A root the old state did not have names the value its part had
      --  before it was first written, which it may no longer have had
      --  there (Symbol_For).
      for Item of Old.Symbols.Roots loop
         if Root_Index (Old_View.Symbols, To_String (Item.Name)) = 0 then
            Mark_Unsupported (Context, Node, Unsupported_Attribute);
            return Null_Unbounded_String;
         end if;
      end loop;
      for Item of Old.Symbols.Roots loop
         Include_Root (Context.Symbols, Item);
      end loop;
      for Fact of Old.Symbols.Assumptions loop
         if not Context.Symbols.Assumptions.Contains (Fact) then
            Context.Symbols.Assumptions.Append (Fact);
         end if;
      end loop;
      return Term;
   end Old_Term;

   --  The term for Node, X'Loop_Entry, as a value of Sort: the root
   --  Enter_Loop gave it on the way into its loop (Symbol_For).
   function Entry_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Place : constant Located_Object := Location (Node, Context);
   begin
      if Libadalang.Analysis.Is_Null (Place.Object) then
         Mark_Unsupported (Context, Node, Unsupported_Attribute);
         return Null_Unbounded_String;
      end if;
      return To_Unbounded_String (Symbol_For (Context, Part_Key (Place), Sort));
   end Entry_Term;

   --  The term for Prefix'Result, the value the function Prefix names
   --  returns, where the state is that of its normal exit: what every return
   --  gave it (Assign_Result), or a value of the result's sort of which
   --  nothing is known. Anywhere the result was not given on every path,
   --  nothing.
   function Result_Term
     (Prefix  : Libadalang.Analysis.Ada_Node'Class;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Decl : constant Libadalang.Analysis.Basic_Decl :=
        (if Prefix.Kind in Libadalang.Common.Ada_Name
         then Prefix.As_Name.P_Referenced_Decl
         else Libadalang.Analysis.No_Basic_Decl);
      Key  : constant Libadalang.Analysis.Ada_Node :=
        (if Libadalang.Analysis.Is_Null (Decl)
         then Libadalang.Analysis.No_Ada_Node
         else Result_Key (Decl));
      Sort_Info : constant Sort_Resolution :=
        Expression_Sort (Node.As_Expr);
   begin
      if Libadalang.Analysis.Is_Null (Key)
        or else not Sort_Info.Supported
        or else (Sort_Info.Sort = Boolean_Sort) /= (Sort = Boolean_Sort)
        or else Sort_Info.Sort = Opaque_Sort
      then
         Mark_Unsupported (Context, Node, Unsupported_Attribute);
         return Null_Unbounded_String;
      elsif Domain.Flow_Initialization (Context.State, Key) /=
        Domain.Bool_True
      then
         Mark_Unsupported (Context, Node, Uninitialized_Object);
         return Null_Unbounded_String;
      end if;
      declare
         Bound : constant Natural :=
           Binding_Index (Context.Symbols, Plain_Key (Key));
      begin
         if Bound /= 0
           and then Context.Symbols.Bindings.Element (Bound).Sort /=
             Sort_Info.Sort
         then
            Mark_Unsupported (Context, Node, Sort_Mismatch);
            return Null_Unbounded_String;
         end if;
      end;
      return To_Unbounded_String
        (Symbol_For (Context, Plain_Key (Key), Sort_Info.Sort));
   end Result_Term;

   --  The contents of the value of an array, the arguments being the token
   --  of that value (Opaque_Term) and the first bound of the array: an SMT
   --  array from the index of an element to the element. One value read
   --  with two first bounds is an array that slides from one to the other:
   --  nothing links the two contents, and an element is known in either
   --  only from what is said of it there. One for integers, an enumeration
   --  by position, and one for Booleans.
   Integer_Contents : constant String := "|a!I|";
   Boolean_Contents : constant String := "|a!B|";

   --  The initialization of the value of an array of an object with
   --  relaxed initialization, with the same arguments as the contents: an
   --  SMT array from the index of an element to whether that element has
   --  a value. Only what gives elements a value is said of it -- a write
   --  of a value of a scalar type (Store_Element), of a slice or of an
   --  actual (Store_Initialized_Range), and a condition that holds which
   --  says X (I)'Initialized -- never that an element has none: a value
   --  of which nothing is said may have parts with no value.
   Init_Contents : constant String := "|a!N|";

   function Init_Contents_Term (Token, First : String) return String is
     ("(" & Init_Contents & " " & Token & " " & First & ")");

   --  The contents of the array whose value has the token Token and whose
   --  first bound is First, as a term.
   function Contents_Term
     (Token, First : String;
      Sort         : Scalar_Sort) return String
   is
     ("(" & (if Sort = Boolean_Sort then Boolean_Contents
             else Integer_Contents) & " " & Token & " " & First & ")");

   --  An array of records has the contents of each scalar component of its
   --  elements apart: those of the array whose value has the token Token
   --  are the contents (Contents_Term) of the token this gives, a function
   --  of Token for each component, whose defining name is Component. No
   --  fact relates the functions of two components, nor any of them to
   --  anything else: a value of the array says what its elements hold only
   --  through what is said of these.
   function Component_Token
     (Component : Libadalang.Analysis.Ada_Node'Class;
      Token     : String) return String
   is
      File : Positive;
   begin
      Number_File (Component.Unit.Get_Filename, File);
      return "(|f!" & File_Mark (File) & "!" &
        Natural_Image (Natural (Component.Sloc_Range.Start_Line)) & "!" &
        Natural_Image (Natural (Component.Sloc_Range.Start_Column)) &
        "!c1O>O| " & Token & ")";
   end Component_Token;

   --  The token whose contents are those of Component of the elements of
   --  the array whose value has the token Token; Token itself where
   --  Component is null, the elements being scalars.
   function Element_Token
     (Component : Libadalang.Analysis.Ada_Node;
      Token     : String) return String
   is (if Libadalang.Analysis.Is_Null (Component) then Token
       else Component_Token (Component, Token));

   --  The record type, seen through a private type, of the components of
   --  the one-dimensional array that Name indexes with one index, where
   --  Name is such an element and that type is a record type; null
   --  otherwise.
   function Element_Record_Type
     (Name : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Base_Type_Decl
   is
      Typ : Libadalang.Analysis.Base_Type_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Name)
        or else Name.Kind /= Libadalang.Common.Ada_Call_Expr
        or else Name.As_Call_Expr.P_Kind /= Libadalang.Common.Array_Index
        or else Name.As_Call_Expr.F_Suffix.Kind /=
          Libadalang.Common.Ada_Assoc_List
        or else Name.As_Call_Expr.F_Suffix.Children_Count /= 1
      then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      Typ := Name.As_Expr.P_Expression_Type;
      if not Libadalang.Analysis.Is_Null (Typ) and then Typ.P_Is_Private then
         Typ := Typ.P_Full_View;
      end if;
      if Libadalang.Analysis.Is_Null (Typ) or else not Typ.P_Is_Record_Type
        or else Typ.P_Is_Tagged_Type
      then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      return Typ;
   exception
      when others =>
         return Libadalang.Analysis.No_Base_Type_Decl;
   end Element_Record_Type;

   function Element_Of_Records
     (Name : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is (not Libadalang.Analysis.Is_Null (Element_Record_Type (Name)));

   --  True for a fact Link_Elements makes: "(= S (select C N))", S a
   --  symbol and N a numeral.
   function Is_Element_Link (Fact : String) return Boolean is
      Head  : constant String := "(= ";
      Mark  : constant String := " (select ";
      Space : Natural;
      Last  : Natural;
   begin
      if Fact'Length < Head'Length + Mark'Length + 4
        or else Fact (Fact'First .. Fact'First + Head'Length - 1) /= Head
        or else Fact (Fact'Last - 1 .. Fact'Last) /= "))"
      then
         return False;
      end if;
      Space := Ada.Strings.Fixed.Index
        (Fact (Fact'First + Head'Length .. Fact'Last), " ");
      if Space = 0
        or else Ada.Strings.Fixed.Index
          (Fact (Fact'First + Head'Length .. Space - 1), "(") /= 0
        or else Space + Mark'Length - 1 > Fact'Last
        or else Fact (Space .. Space + Mark'Length - 1) /= Mark
      then
         return False;
      end if;
      Last := Fact'Last - 2;
      while Last > Space and then Fact (Last) in '0' .. '9' loop
         Last := Last - 1;
      end loop;
      return Last < Fact'Last - 2 and then Fact (Last) = ' ';
   end Is_Element_Link;

   --  Context with the links of elements to contents (Link_Elements) that
   --  the translation of a part in Inner made: a fact of the state both
   --  are of, which neither the formals of a function nor the parameter of
   --  a quantified expression is part of.
   procedure Keep_Element_Links
     (Context : in out Translation_Context;
      Inner   : Translation_Context) is
   begin
      for Fact of Inner.Symbols.Assumptions loop
         if Is_Element_Link (To_String (Fact))
           and then not Context.Symbols.Assumptions.Contains (Fact)
         then
            Context.Symbols.Assumptions.Append (Fact);
         end if;
      end loop;
   end Keep_Element_Links;

   --  Names, each with a flag.
   package Name_Flags is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Boolean,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   --  Context with each element of the array at Place, at an index whose
   --  value is known, that Context has a value for -- a binding, or a root
   --  under its own name, which a key has until it is written (Renew_Keys)
   --  -- equal to the element at that index of Contents, the contents of
   --  the array's current value. The two are values of one state, and
   --  every write that renews the one renews the other but where the
   --  element is not changed (Forget_Designated). Only an element something
   --  is known of besides such links: a value a write has just renewed says
   --  nothing, and a link for each of many such makes queries the solvers
   --  give up on. Where Component is not null, the elements are records,
   --  Contents are those of that component (Element_Token), and what is
   --  linked is the component of each element.
   procedure Link_Elements
     (Context   : in out Translation_Context;
      Place     : Located_Object;
      Contents  : String;
      Sort      : Scalar_Sort;
      Component : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node)
   is
      Prefix : constant String := To_String (Place.Path) & "@";
      Formal : constant Libadalang.Analysis.Ada_Node :=
        (if Libadalang.Analysis.Is_Null (Place.Object)
         then Libadalang.Analysis.No_Ada_Node
         else Declaration_Formal (Place.Object));

      --  The index Key is the element at, where it is one of Place.
      function Index_Of (Key : Symbol_Key) return String is
         Path : constant String := To_String (Key.Path);
      begin
         if (Key.Object /= Place.Object and then Key.Object /= Formal)
           or else
             (if Libadalang.Analysis.Is_Null (Component)
              then Key.Component /= Key.Object
              else Key.Component /= Component)
           or else Path'Length <= Prefix'Length
           or else Path (Path'First .. Path'First + Prefix'Length - 1) /=
             Prefix
         then
            return "";
         end if;
         declare
            Rest : constant String :=
              Path (Path'First + Prefix'Length .. Path'Last);
         begin
            return (if Is_Numeral (Rest) then Rest else "");
         end;
      end Index_Of;

      --  The symbol of each element of Place that has one, with its
      --  index, then whether a fact other than its link speaks of it.
      type Candidate is record
         Value : Unbounded_String;
         Index : Unbounded_String;
      end record;
      package Candidate_Vectors is new Ada.Containers.Vectors
        (Index_Type => Positive, Element_Type => Candidate);
      Candidates : Candidate_Vectors.Vector;
      Known      : Name_Flags.Map;
      Present    : Name_Flags.Map;

      procedure Note (Value, Index : String) is  --  adalang-analyzer: ignore Swappable_Parameters
      begin
         if not Known.Contains (Value) then
            Known.Insert (Value, False);
            Candidates.Append
              ((Value => To_Unbounded_String (Value),
                Index => To_Unbounded_String (Index)));
         end if;
      end Note;

      --  Each name of the fact Text that is a candidate is known, but the
      --  one Text links (Is_Element_Link): a fact speaks of it there only
      --  in being its link. A name is a word between blanks and
      --  parentheses, without the bars that quote it.
      procedure Scan (Text : String) is
         Linked : constant String :=
           (if Is_Element_Link (Text)
            then Text (Text'First + 3 ..
                       Ada.Strings.Fixed.Index
                         (Text (Text'First + 3 .. Text'Last), " ") - 1)
            else "");
         Start  : Natural := 0;

         procedure Word (Name : String) is
            First : Positive := Name'First;
            Last  : Natural := Name'Last;
         begin
            while First <= Last and then Name (First) = '|' loop
               First := First + 1;
            end loop;
            while Last >= First and then Name (Last) = '|' loop
               Last := Last - 1;
            end loop;
            if First <= Last then
               declare
                  Found : constant Name_Flags.Cursor :=
                    Known.Find (Name (First .. Last));
               begin
                  if Name_Flags.Has_Element (Found)
                    and then Name (First .. Last) /= Linked
                  then
                     Known.Replace_Element (Found, True);
                  end if;
               end;
            end if;
         end Word;
      begin
         if Linked /= "" then
            Present.Include (Text, True);
         end if;
         for Index in Text'Range loop
            if Text (Index) in ' ' | '(' | ')' then
               if Start /= 0 then
                  Word (Text (Start .. Index - 1));
               end if;
               Start := 0;
            elsif Start = 0 then
               Start := Index;
            end if;
         end loop;
         if Start /= 0 then
            Word (Text (Start .. Text'Last));
         end if;
      end Scan;
   begin
      if Libadalang.Analysis.Is_Null (Place.Object)
        or else Is_Old_Path (Place.Path)
      then
         return;
      end if;
      for Item of Context.Symbols.Bindings loop
         if Index_Of (Item.Key) /= ""
           and then (Item.Sort = Boolean_Sort) = (Sort = Boolean_Sort)
         then
            Note (To_String (Item.Term), Index_Of (Item.Key));
         end if;
      end loop;
      for Item of Context.Symbols.Roots loop
         if Index_Of (Item.Key) /= ""
           and then (Item.Sort = Boolean_Sort) = (Sort = Boolean_Sort)
           and then Binding_Index (Context.Symbols, Item.Key) = 0
           and then To_String (Item.Name) = Root_Name (Item.Key)
         then
            Note (To_String (Item.Name), Index_Of (Item.Key));
         end if;
      end loop;
      if Candidates.Is_Empty then
         return;
      end if;
      for Item of Context.Symbols.Assumptions loop
         Scan (To_String (Item));
      end loop;
      for Item of Candidates loop
         if Known.Element (To_String (Item.Value)) then
            declare
               Fact : constant String :=
                 "(= " & To_String (Item.Value) & " (select " & Contents &
                 " " & To_String (Item.Index) & "))";
            begin
               if not Present.Contains (Fact) then
                  Present.Include (Fact, True);
                  Context.Symbols.Assumptions.Append
                    (To_Unbounded_String (Fact));
               end if;
            end;
         end if;
      end loop;
   end Link_Elements;

   --  The term for Call, the scalar element of a one-dimensional array at
   --  an index whose value is not known where Call stands, Sort_Info being
   --  the sort of the element: the element at that index in the contents
   --  of the value of the array, an object or the part of one that its
   --  name settles. The token is renewed by every write that may change an
   --  element, as the symbol of an element at a known index is
   --  (Forget_Values_Of, Forget_Overlapping), and each such symbol of the
   --  array is linked to the contents (Link_Elements).
   --  Where component subtypes hold the element is within the subtype of
   --  the array's components. That is said where the term is made, which a
   --  quantified expression's parameter in the index would leave free:
   --  Boolean_Term keeps no fact the body of one adds, nor
   --  Inlined_Call_Term one the body of a function adds. Element_Type is
   --  the subtype of the components.
   --  Link_Elements for each scalar component of Record_Type, the type of
   --  the elements of the array at Place whose value has the token Token
   --  and the first bound First, but Except, whose contents some fact of
   --  Context already speaks of: what is said of the contents of one
   --  component is said of each element's component there, whichever
   --  component was read.
   procedure Link_Components
     (Context     : in out Translation_Context;
      Place       : Located_Object;
      Token       : String;
      First       : String;  --  adalang-analyzer: ignore Swappable_Parameters
      Record_Type : Libadalang.Analysis.Base_Type_Decl;
      Except      : Libadalang.Analysis.Ada_Node)
   is
      Def      : Libadalang.Analysis.Type_Def;
      --  The facts that speak of the contents of some component.
      Mentions : Assumption_Vectors.Vector;
   begin
      if Libadalang.Analysis.Is_Null (Record_Type)
        or else Record_Type.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl
      then
         return;
      end if;
      for Fact of Context.Symbols.Assumptions loop
         if Ada.Strings.Unbounded.Index (Fact, "!c1O>O| " & Token & ")") /= 0
         then
            Mentions.Append (Fact);
         end if;
      end loop;
      if Mentions.Is_Empty then
         return;
      end if;
      Def := Record_Type.As_Type_Decl.F_Type_Def;
      if Def.Kind /= Libadalang.Common.Ada_Record_Type_Def
        or else Def.As_Record_Type_Def.F_Record_Def.Kind /=
          Libadalang.Common.Ada_Record_Def
      then
         return;
      end if;
      for Item of Def.As_Record_Type_Def.F_Record_Def.F_Components.F_Components
      loop
         if Item.Kind = Libadalang.Common.Ada_Component_Decl then
            declare
               Sort_Info : constant Sort_Resolution :=
                 Type_Sort
                   (Item.As_Component_Decl.F_Component_Def.F_Type_Expr
                      .P_Designated_Type_Decl);
            begin
               if Sort_Info.Supported and then Sort_Info.Sort /= Opaque_Sort
               then
                  for Id of Item.As_Component_Decl.F_Ids loop
                     declare
                        Field    : constant Libadalang.Analysis.Ada_Node :=
                          Libadalang.Analysis.Ada_Node (Id);
                        Contents : constant String :=
                          Contents_Term
                            (Component_Token (Field, Token), First,
                             Sort_Info.Sort);
                        Used     : Boolean := False;
                     begin
                        if Field /= Except then
                           for Fact of Mentions loop
                              Used := Used
                                or else Ada.Strings.Unbounded.Index
                                          (Fact, Contents) /= 0;
                              exit when Used;
                           end loop;
                           if Used then
                              Link_Elements
                                (Context, Place, Contents, Sort_Info.Sort,
                                 Field);
                           end if;
                        end if;
                     end;
                  end loop;
               end if;
            end;
         end if;
      end loop;
   end Link_Components;

   --  Where Component is not null, Call is an element of an array of
   --  records, the term is that of the component it names of the element,
   --  read in the contents of that component (Element_Token), and
   --  Element_Type is the subtype of the component.
   function Selected_Element_Term
     (Call         : Libadalang.Analysis.Call_Expr;
      Context      : in out Translation_Context;
      Sort_Info    : Sort_Resolution;
      Element_Type : Libadalang.Analysis.Base_Type_Decl;
      Component    : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node)
      return Unbounded_String
   is
      Prefix      : constant Libadalang.Analysis.Name := Call.F_Name;
      Instance    : constant Libadalang.Analysis.Base_Type_Decl :=
        Current_Instance_Array (Call, Context);
      Index       : constant Libadalang.Analysis.Expr :=
        Single_Actual_Expr (Call.F_Suffix);
      Prefix_Type : Libadalang.Analysis.Base_Type_Decl;
      Place       : Located_Object;

      function Marked (Name : String) return Boolean is
        (Prefix_Type.P_Has_Aspect
           (Langkit_Support.Text.To_Unbounded_Text
              (Langkit_Support.Text.To_Text (Name))));

      procedure Assume (Fact : String) is
         Item : constant Unbounded_String := To_Unbounded_String (Fact);
      begin
         if not Context.Symbols.Assumptions.Contains (Item) then
            Context.Symbols.Assumptions.Append (Item);
         end if;
      end Assume;
   begin
      if Call.F_Suffix.Kind /= Libadalang.Common.Ada_Assoc_List
        or else Call.F_Suffix.Children_Count /= 1
        or else Libadalang.Analysis.Is_Null (Index)
        or else not Expression_Sort (Index).Supported
        or else Expression_Sort (Index).Sort not in Integer_Sort | Enum_Sort
      then
         Mark_Unsupported (Context, Call, Unsupported_Call);
         return Null_Unbounded_String;
      end if;

      Prefix_Type :=
        (if Libadalang.Analysis.Is_Null (Instance)
         then Prefix.P_Expression_Type else Instance);
      if Libadalang.Analysis.Is_Null (Prefix_Type)
        or else Prefix_Type.P_Is_Access_Type
        or else not Prefix_Type.P_Is_Array_Type
        or else not Is_Opaque_Type (Prefix_Type)
        or else Marked ("Volatile_Components")
        or else Marked ("Atomic_Components")
      then
         Mark_Unsupported (Context, Call, Unsupported_Call);
         return Null_Unbounded_String;
      end if;

      Place := Location (Prefix, Context);
      if Libadalang.Analysis.Is_Null (Place.Object) then
         Mark_Unsupported (Context, Call, Unsupported_Call);
         return Null_Unbounded_String;
      elsif not Initialized_At (Context, Place) then
         Mark_Unsupported (Context, Call, Uninitialized_Object);
         return Null_Unbounded_String;
      end if;

      declare
         Token    : constant String :=
           Symbol_For (Context, Part_Key (Place), Opaque_Sort);
         --  X'Old has the bounds of X.
         Bounds_Of : constant Libadalang.Analysis.Name :=
           (if Prefix.Kind = Libadalang.Common.Ada_Attribute_Ref
            then Prefix.As_Attribute_Ref.F_Prefix
            else Prefix);
         First    : constant String :=
           (if Context.Supported
            then To_String
              (Array_Attribute_Term (Bounds_Of, "first", Call, Context))
            else "");
         Value    : constant String :=
           (if Context.Supported
            then To_String (Integer_Term (Index, Context))
            else "");
         Term     : Unbounded_String;
         Bounds   : Domain.Abstract_Range := Domain.Unknown_Range;
      begin
         if not Context.Supported
           or else Token = "" or else First = "" or else Value = ""
         then
            if Context.Supported then
               Mark_Unsupported (Context, Call, Unsupported_Call);
            end if;
            return Null_Unbounded_String;
         end if;

         Term := To_Unbounded_String
           ("(select " &
            Contents_Term
              (Element_Token (Component, Token), First, Sort_Info.Sort) &
            " " & Value & ")");
         Link_Elements
           (Context, Place,
            Contents_Term
              (Element_Token (Component, Token), First, Sort_Info.Sort),
            Sort_Info.Sort, Component);
         if not Libadalang.Analysis.Is_Null (Component) then
            Link_Components
              (Context, Place, Token, First, Element_Record_Type (Call),
               Except => Component);
         end if;

         if Component_Subtypes_Hold then
            Bounds :=
              (case Sort_Info.Sort is
                  when Integer_Sort =>
                    Eval.Type_Range (Element_Type, Context.State),
                  when Enum_Sort => Enum_Type_Position_Range (Element_Type),
                  when others => Domain.Unknown_Range);
         end if;
         if Bounds.Has_Low and then Bounds.Has_High
           and then Bounds.Low > Bounds.High
         then
            --  No value: a path the domain found infeasible (FP-098).
            Bounds := Domain.Unknown_Range;
         end if;
         if Bounds.Has_Low then
            Assume
              ("(<= " & SMT_Integer (Bounds.Low) & " " & To_String (Term) &
               ")");
         end if;
         if Bounds.Has_High then
            Assume
              ("(<= " & To_String (Term) & " " & SMT_Integer (Bounds.High) &
               ")");
         end if;
         return Term;
      end;
   exception
      when others =>
         Mark_Unsupported (Context, Call, Translation_Error);
         return Null_Unbounded_String;
   end Selected_Element_Term;

   --  Where the state already speaks of the contents of the current value
   --  of the array Call reads an element of at an index whose value is
   --  known (Selected_Element_Term), Context with the elements of that
   --  array linked to them (Link_Elements): what is said of the contents
   --  is said of the element. Context as it is otherwise. Element is the
   --  term of the element read, at Element_Place, which is linked whatever
   --  is known of it. Where Component is not null, the elements are
   --  records and Element is their component Component (Link_Elements).
   function Link_Known
     (Call          : Libadalang.Analysis.Call_Expr;
      Context       : Translation_Context;
      Sort          : Scalar_Sort;
      Element       : String;
      Element_Place : Located_Object;
      Component     : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node) return Translation_Context
   is
      Prefix : constant Libadalang.Analysis.Name := Call.F_Name;
      Place  : constant Located_Object := Location (Prefix, Context);
      Key    : Symbol_Key;
      Bound  : Natural;
      Token  : Unbounded_String;
   begin
      if Libadalang.Analysis.Is_Null (Place.Object)
        or else Is_Old_Path (Place.Path)
        or else Context.Symbols.Assumptions.Is_Empty
      then
         return Context;
      end if;
      Key := Part_Key (Place);
      Bound := Binding_Index (Context.Symbols, Key);
      if Bound /= 0 then
         if Context.Symbols.Bindings.Element (Bound).Sort /= Opaque_Sort then
            return Context;
         end if;
         Token := Context.Symbols.Bindings.Element (Bound).Term;
      elsif Root_Index (Context.Symbols, Root_Name (Key)) /= 0 then
         Token := To_Unbounded_String (Root_Name (Key));
      else
         return Context;
      end if;

      declare
         Trial    : Translation_Context := Context;
         First    : constant String :=
           To_String (Array_Attribute_Term (Prefix, "first", Call, Trial));
         Contents : constant String :=
           Contents_Term
             (Element_Token (Component, To_String (Token)), First, Sort);
         Used     : Boolean := False;
      begin
         if not Trial.Supported or else First = "" then
            return Context;
         end if;
         for Item of Context.Symbols.Assumptions loop
            Used := Used
              or else Ada.Strings.Unbounded.Index (Item, Contents) /= 0;
         end loop;
         if not Used then
            return Context;
         end if;
         Link_Elements (Trial, Place, Contents, Sort, Component);
         if not Libadalang.Analysis.Is_Null (Component) then
            Link_Components
              (Trial, Place, To_String (Token), First,
               Element_Record_Type (Call), Except => Component);
         end if;
         declare
            Path  : constant String := To_String (Element_Place.Path);
            Index : constant String :=
              (if Path'Length > Length (Place.Path) + 1
               then Path (Path'First + Length (Place.Path) + 1 .. Path'Last)
               else "");
            Fact  : constant Unbounded_String := To_Unbounded_String
              ("(= " & Element & " (select " & Contents & " " & Index & "))");
         begin
            if Element_Place.Object = Place.Object
              and then Path'Length > Length (Place.Path)
              and then Path (Path'First .. Path'First + Length (Place.Path)) =
                To_String (Place.Path) & "@"
              and then Is_Numeral (Index)
              and then not Trial.Symbols.Assumptions.Contains (Fact)
            then
               Trial.Symbols.Assumptions.Append (Fact);
            end if;
         end;
         return Trial;
      end;
   exception
      when others =>
         return Context;
   end Link_Known;

   --  The symbol for Call, the scalar element of an array at an index
   --  whose value is known, as a value of Sort, Integer_Sort standing for
   --  an enumeration too. It is keyed by where the element is, as the
   --  value of a part of the array, and a write to any element of any
   --  array renews it. Where component subtypes hold it is within the
   --  subtype of the array's components. At any other index, the term
   --  Selected_Element_Term gives. Call may be the current instance of an
   --  array type indexed in a predicate of the type (Current_Instance_
   --  Array): an element of the object it stands for.
   function Element_Term
     (Call    : Libadalang.Analysis.Call_Expr;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Place     : constant Located_Object := Location (Call, Context);
      Instance  : constant Libadalang.Analysis.Base_Type_Decl :=
        Current_Instance_Array (Call, Context);

      function Component_Type return Libadalang.Analysis.Base_Type_Decl is
      begin
         return (if Libadalang.Analysis.Is_Null (Instance)
                 then Call.P_Expression_Type
                 else Instance.P_Comp_Type);
      exception
         when others =>
            return Libadalang.Analysis.No_Base_Type_Decl;
      end Component_Type;

      Element_Type : constant Libadalang.Analysis.Base_Type_Decl :=
        Component_Type;
      Sort_Info    : constant Sort_Resolution := Type_Sort (Element_Type);
   begin
      if Libadalang.Analysis.Is_Null (Place.Object) then
         if not Sort_Info.Supported
           or else (Sort_Info.Sort = Boolean_Sort) /= (Sort = Boolean_Sort)
         then
            Mark_Unsupported (Context, Call, Unsupported_Call);
            return Null_Unbounded_String;
         end if;
         return Selected_Element_Term
           (Call, Context, Sort_Info, Element_Type);
      elsif not Initialized_At (Context, Place) then
         Mark_Unsupported (Context, Call, Uninitialized_Object);
         return Null_Unbounded_String;
      elsif not Sort_Info.Supported
        or else (Sort_Info.Sort = Boolean_Sort) /= (Sort = Boolean_Sort)
      then
         Mark_Unsupported (Context, Call, Sort_Mismatch);
         return Null_Unbounded_String;
      end if;

      declare
         Symbol : constant Unbounded_String :=
           To_Unbounded_String
             (if Sort_Info.Sort = Enum_Sort
              then Symbol_For
                (Context, Part_Key (Place), Enum_Sort,
                 Enum_Type_Position_Range (Element_Type))
              else Symbol_For
                (Context, Part_Key (Place), Sort_Info.Sort,
                 Explicit_Bounds =>
                   (if Component_Subtypes_Hold
                      and then Sort_Info.Sort = Integer_Sort
                    then Eval.Type_Range (Element_Type, Context.State)
                    else Domain.Unknown_Range)));
      begin
         if Context.Supported then
            Context :=
              Link_Known
                (Call, Context, Sort_Info.Sort, To_String (Symbol), Place);
         end if;
         return Symbol;
      end;
   end Element_Term;

   --  The symbol for Dotted, a component or a discriminant of a record
   --  object read by name ("TheAdmin.RolePresent"), as a value of Sort,
   --  Integer_Sort standing for an enumeration too. Never GNAT's own RM
   --  8.3 own-name-qualification shape ("Subp_Name.Param" inside
   --  "procedure Subp_Name (Param : ...)", Flow_Assigned_Name's own special
   --  case in Flow_Interp), nor a package-qualified name
   --  ("Some_Package.Some_Constant"): both are excluded by the checks below
   --  (the resolved declaration must be a component or a discriminant, and
   --  the prefix must be a flow-initialized object -- a subprogram's or
   --  package's own defining name is neither).
   --
   --  The symbol is keyed by where the record is (Location) and by the
   --  component. The object an indexed component resolves to is the
   --  array, and keyed by that alone "A (1).V" and "A (2).V" were one
   --  symbol, equal whatever the two elements hold (FP-119): the element
   --  is part of the key, and a record that is nowhere a name settles has
   --  no symbol for its components.
   --  Context with the component Field of the element at Place -- an
   --  element at a known index of an array of records, "X.Cur@3" -- whose
   --  term is Symbol linked to the contents of that component, where some
   --  fact of Context already speaks of those contents: the first bound is
   --  read from that fact. So are the other components of the element,
   --  whose type is Record_Type (Link_Components). Context as it is for any
   --  other place.
   procedure Link_Element_Place
     (Context     : in out Translation_Context;
      Place       : Located_Object;
      Field       : Libadalang.Analysis.Ada_Node;
      Sort        : Scalar_Sort;
      Symbol      : String;
      Record_Type : Libadalang.Analysis.Base_Type_Decl)
   is
      Path  : constant String := To_String (Place.Path);
      At_Mark : Natural := 0;
   begin
      if Libadalang.Analysis.Is_Null (Place.Object)
        or else Is_Old_Path (Place.Path) or else Is_Entry_Path (Place.Path)
        or else Context.Symbols.Assumptions.Is_Empty
      then
         return;
      end if;
      for Index in reverse Path'Range loop
         if Path (Index) = '@' then
            At_Mark := Index;
            exit;
         end if;
      end loop;
      if At_Mark = 0 or else not Is_Numeral (Path (At_Mark + 1 .. Path'Last))
      then
         return;
      end if;
      declare
         Array_Place : constant Located_Object :=
           (Object => Place.Object,
            Path   => To_Unbounded_String (Path (Path'First .. At_Mark - 1)));
         Key         : constant Symbol_Key := Part_Key (Array_Place);
         Bound       : constant Natural := Binding_Index (Context.Symbols, Key);
         Token       : Unbounded_String;
      begin
         if Bound /= 0 then
            if Context.Symbols.Bindings.Element (Bound).Sort /= Opaque_Sort then
               return;
            end if;
            Token := Context.Symbols.Bindings.Element (Bound).Term;
         elsif Root_Index (Context.Symbols, Root_Name (Key)) /= 0 then
            Token := To_Unbounded_String (Root_Name (Key));
         else
            return;
         end if;
         declare
            Head  : constant String :=
              "(" & (if Sort = Boolean_Sort then Boolean_Contents
                     else Integer_Contents) & " " &
              Component_Token (Field, To_String (Token)) & " ";
            First : Unbounded_String;
         begin
            for Fact of Context.Symbols.Assumptions loop
               declare
                  Found : constant Natural :=
                    Ada.Strings.Unbounded.Index (Fact, Head);
               begin
                  if Found /= 0 then
                     declare
                        Rest : constant String :=
                          Slice (Fact, Found + Head'Length, Length (Fact));
                        Stop : constant Natural :=
                          Ada.Strings.Fixed.Index (Rest, ")");
                     begin
                        if Stop > Rest'First then
                           First := To_Unbounded_String
                             (Rest (Rest'First .. Stop - 1));
                           exit;
                        end if;
                     end;
                  end if;
               end;
            end loop;
            if Length (First) = 0
              or else Ada.Strings.Unbounded.Index (First, " ") /= 0
              or else Ada.Strings.Unbounded.Index (First, "(") /= 0
            then
               return;
            end if;
            declare
               Fact : constant Unbounded_String := To_Unbounded_String
                 ("(= " & Symbol & " (select " &
                  Contents_Term
                    (Component_Token (Field, To_String (Token)),
                     To_String (First), Sort) &
                  " " & Path (At_Mark + 1 .. Path'Last) & "))");
            begin
               if not Context.Symbols.Assumptions.Contains (Fact) then
                  Context.Symbols.Assumptions.Append (Fact);
               end if;
            end;
            if not Libadalang.Analysis.Is_Null (Record_Type) then
               Link_Components
                 (Context, Array_Place, To_String (Token), To_String (First),
                  (if Record_Type.P_Is_Private then Record_Type.P_Full_View
                   else Record_Type),
                  Except => Field);
            end if;
         end;
      end;
   end Link_Element_Place;

   --  The term for the component Field, of subtype Field_Type, of the
   --  record Prefix names (Component_Term), Node being what is reported
   --  where it has none.
   function Component_Of
     (Prefix     : Libadalang.Analysis.Name;
      Field      : Libadalang.Analysis.Ada_Node;
      Field_Type : Libadalang.Analysis.Base_Type_Decl;
      Node       : Libadalang.Analysis.Ada_Node'Class;
      Context    : in out Translation_Context;
      Sort       : Scalar_Sort) return Unbounded_String
   is
      Place      : constant Located_Object := Location (Prefix, Context);
      Object_Key : constant Libadalang.Analysis.Ada_Node := Place.Object;
      Is_Field   : constant Boolean :=
        not Libadalang.Analysis.Is_Null (Field)
        and then Field.Kind = Libadalang.Common.Ada_Defining_Name
        and then Field.As_Defining_Name.P_Basic_Decl.Kind in
          Libadalang.Common.Ada_Component_Decl
            | Libadalang.Common.Ada_Discriminant_Spec;
      Sort_Info  : constant Sort_Resolution := Type_Sort (Field_Type);
   begin
      --  A component of the element of an array of records at an index
      --  whose value is not known where Prefix stands: read in the
      --  contents of that component (Selected_Element_Term).
      if Libadalang.Analysis.Is_Null (Object_Key) and then Is_Field
        and then Element_Of_Records (Prefix)
      then
         if not Sort_Info.Supported
           or else Sort_Info.Sort = Opaque_Sort
           or else (Sort_Info.Sort = Boolean_Sort) /= (Sort = Boolean_Sort)
         then
            Mark_Unsupported (Context, Node, Sort_Mismatch);
            return Null_Unbounded_String;
         end if;
         return Selected_Element_Term
           (Prefix.As_Call_Expr, Context, Sort_Info, Field_Type,
            Component => Field);
      end if;

      if Libadalang.Analysis.Is_Null (Object_Key)
        or else not Is_Field
        or else not (Initialized_At (Context, Place)
                     or else
                       --  A discriminant always has a value: an out
                       --  parameter's is its actual's (RM 6.4.1(12)).
                       (Field.As_Defining_Name.P_Basic_Decl.Kind =
                          Libadalang.Common.Ada_Discriminant_Spec
                        and then not Is_Entry_Path (Place.Path)
                        and then not Is_Old_Path (Place.Path)))
      then
         Mark_Unsupported
           (Context, Node,
            (if not Libadalang.Analysis.Is_Null (Object_Key) and then Is_Field
             then Uninitialized_Object
             else Unsupported_Expression_Kind));
         return Null_Unbounded_String;
      end if;

      declare
         --  No per-component tracking exists anywhere in this codebase's
         --  abstract interpreter (Flow_Domain never models
         --  "Object.Component" writes at all -- only the RM 8.3 shape
         --  excluded above), so there is no way to verify this specific
         --  field was itself written, only that its enclosing object was.
         --  This is the same level of trust the interpreter already places
         --  at every subprogram boundary (an "in"/"in out" parameter's own
         --  Flow_Initialization is asserted, not proven, from Ada's
         --  calling-convention discipline), not a new category of risk
         --  this addition introduces.
         Key : constant Symbol_Key :=
           (Object => Object_Key, Component => Field, Path => Place.Path);
      begin
         if not Sort_Info.Supported
           or else (Sort_Info.Sort = Boolean_Sort) /= (Sort = Boolean_Sort)
         then
            Mark_Unsupported (Context, Node, Sort_Mismatch);
            return Null_Unbounded_String;
         end if;
         declare
            Symbol : constant Unbounded_String :=
              To_Unbounded_String
                (if Sort_Info.Sort = Enum_Sort
                 then Symbol_For
                   (Context, Key, Enum_Sort,
                    Enum_Type_Position_Range (Field_Type))
                 else Symbol_For (Context, Key, Sort_Info.Sort));
         begin
            --  The component of an element at a known index: what the
            --  contents of that component say of it is said of it.
            if Context.Supported and then Element_Of_Records (Prefix) then
               Context :=
                 Link_Known
                   (Prefix.As_Call_Expr, Context, Sort_Info.Sort,
                    To_String (Symbol), Place, Component => Field);
            elsif Context.Supported then
               --  The same element named otherwise: a formal of an inlined
               --  function bound to it ("C.State" of "Valid (Cursors (F))").
               Link_Element_Place
                 (Context, Place, Field, Sort_Info.Sort, To_String (Symbol),
                  Prefix.P_Expression_Type);
            end if;
            return Symbol;
         end;
      end;
   end Component_Of;

   function Component_Term
     (Dotted  : Libadalang.Analysis.Dotted_Name;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Field_Name : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node;
   begin
      if Dotted.F_Suffix.Kind = Libadalang.Common.Ada_Identifier then
         Field_Name := Canonical_Discriminant (Referenced_Key (Dotted.F_Suffix));
      end if;
      return Component_Of
        (Dotted.F_Prefix, Field_Name, Dotted.P_Expression_Type, Dotted,
         Context, Sort);
   end Component_Term;

   --  The record type, seen through a private type, of the value of Value,
   --  where it is one whose predefined equality compares scalar components
   --  alone: no discriminant, no variant part, not tagged, not derived, and
   --  each component of a scalar sort. Null otherwise.
   function Scalar_Record_Type
     (Value : Libadalang.Analysis.Expr'Class)
      return Libadalang.Analysis.Base_Type_Decl
   is
      Typ : Libadalang.Analysis.Base_Type_Decl := Value.P_Expression_Type;
      Def : Libadalang.Analysis.Type_Def;
   begin
      if not Libadalang.Analysis.Is_Null (Typ) and then Typ.P_Is_Private then
         Typ := Typ.P_Full_View;
      end if;
      if Libadalang.Analysis.Is_Null (Typ)
        or else Typ.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl
        or else not Libadalang.Analysis.Is_Null (Typ.As_Type_Decl.F_Discriminants)
        or else Typ.P_Is_Tagged_Type
      then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      Def := Typ.As_Type_Decl.F_Type_Def;
      if Def.Kind /= Libadalang.Common.Ada_Record_Type_Def
        or else Def.As_Record_Type_Def.F_Record_Def.Kind /=
          Libadalang.Common.Ada_Record_Def
        or else not Libadalang.Analysis.Is_Null
          (Def.As_Record_Type_Def.F_Record_Def.F_Components.F_Variant_Part)
      then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      for Item of Def.As_Record_Type_Def.F_Record_Def.F_Components.F_Components
      loop
         if Item.Kind = Libadalang.Common.Ada_Component_Decl then
            declare
               Sort_Info : constant Sort_Resolution :=
                 Type_Sort
                   (Item.As_Component_Decl.F_Component_Def.F_Type_Expr
                      .P_Designated_Type_Decl);
            begin
               if not Sort_Info.Supported
                 or else Sort_Info.Sort = Opaque_Sort
               then
                  return Libadalang.Analysis.No_Base_Type_Decl;
               end if;
            end;
         elsif Item.Kind not in Libadalang.Common.Ada_Pragma_Node
                              | Libadalang.Common.Ada_Null_Component_Decl
         then
            return Libadalang.Analysis.No_Base_Type_Decl;
         end if;
      end loop;
      return Typ;
   exception
      when others =>
         return Libadalang.Analysis.No_Base_Type_Decl;
   end Scalar_Record_Type;

   --  The term of the component Field, of subtype Field_Type and at
   --  Position among the components of its record type, of the record
   --  Side is: a name of a record, whose component Component_Of reads, or
   --  a record aggregate. Node is what is reported where there is none.
   --  With Box_Default, a component the aggregate gives the default value
   --  ("<>") has the value of its default expression where Eval folds that
   --  to a value, and no term (nothing reported) otherwise: a default
   --  expression may read a discriminant, which is no object of its own.
   function Record_Component_Term
     (Side        : Libadalang.Analysis.Expr;
      Field       : Libadalang.Analysis.Ada_Node;
      Field_Type  : Libadalang.Analysis.Base_Type_Decl;
      Position    : Positive;
      Sort        : Scalar_Sort;
      Node        : Libadalang.Analysis.Ada_Node'Class;
      Context     : in out Translation_Context;
      Box_Default : Boolean := False) return Unbounded_String
   is
      Value : Libadalang.Analysis.Expr := Side;

      function Default_Term return Unbounded_String is
         Decl    : constant Libadalang.Analysis.Basic_Decl :=
           Field.As_Defining_Name.P_Basic_Decl;
         Default : Libadalang.Analysis.Expr;
      begin
         if Decl.Kind /= Libadalang.Common.Ada_Component_Decl then
            return Null_Unbounded_String;
         end if;
         Default := Decl.As_Component_Decl.F_Default_Expr;
         if Libadalang.Analysis.Is_Null (Default) then
            return Null_Unbounded_String;
         elsif Sort = Boolean_Sort then
            return
              (if Eval.Is_Boolean_Literal (Default)
               then To_Unbounded_String
                 (Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                    (Adalang_Analyzer.Ada_Text.Node_Text (Default)))
               else Null_Unbounded_String);
         end if;
         declare
            Position : constant Domain.Abstract_Int :=
              Enum_Literal_Position (Default);
            Folded   : constant Domain.Abstract_Int :=
              (if Position.Known then Position
               else Eval.Integer_Value (Default, Context.State));
         begin
            return
              (if Folded.Known
               then To_Unbounded_String (SMT_Integer (Folded.Value))
               else Null_Unbounded_String);
         end;
      exception
         when others =>
            return Null_Unbounded_String;
      end Default_Term;
   begin
      while Value.Kind = Libadalang.Common.Ada_Paren_Expr loop
         Value := Value.As_Paren_Expr.F_Expr;
      end loop;
      if Value.Kind = Libadalang.Common.Ada_Aggregate then
         declare
            Assocs : constant Libadalang.Analysis.Assoc_List :=
              Value.As_Aggregate.F_Assocs;
            Count  : Natural := 0;
         begin
            if not Libadalang.Analysis.Is_Null
              (Value.As_Aggregate.F_Ancestor_Expr)
            then
               Mark_Unsupported (Context, Node, Unsupported_Expression_Kind);
               return Null_Unbounded_String;
            end if;
            for Item of Assocs loop
               Count := Count + 1;
               if Item.Kind = Libadalang.Common.Ada_Aggregate_Assoc then
                  declare
                     Assoc   : constant Libadalang.Analysis.Aggregate_Assoc :=
                       Item.As_Aggregate_Assoc;
                     Choices : constant Libadalang.Analysis.Alternatives_List :=
                       Assoc.F_Designators;
                     Chosen  : Boolean := Choices.Children_Count = 0
                       and then Count = Position;
                  begin
                     for Choice of Choices loop
                        Chosen := Chosen
                          or else
                            (Choice.Kind = Libadalang.Common.Ada_Identifier
                             and then Referenced_Key (Choice) = Field)
                          or else Choice.Kind =
                            Libadalang.Common.Ada_Others_Designator;
                     end loop;
                     if Chosen then
                        if Assoc.F_R_Expr.Kind = Libadalang.Common.Ada_Box_Expr
                        then
                           if Box_Default then
                              return Default_Term;
                           end if;
                           exit;
                        end if;
                        return
                          (if Sort = Boolean_Sort
                           then Boolean_Term (Assoc.F_R_Expr, Context)
                           else Integer_Term (Assoc.F_R_Expr, Context));
                     end if;
                  end;
               end if;
            end loop;
            Mark_Unsupported (Context, Node, Unsupported_Expression_Kind);
            return Null_Unbounded_String;
         end;
      elsif Value.Kind in Libadalang.Common.Ada_Name then
         return Component_Of
           (Value.As_Name, Field, Field_Type, Node, Context, Sort);
      end if;
      Mark_Unsupported (Context, Node, Unsupported_Expression_Kind);
      return Null_Unbounded_String;
   exception
      when others =>
         Mark_Unsupported (Context, Node, Translation_Error);
         return Null_Unbounded_String;
   end Record_Component_Term;

   --  The term for Left = Right, both of the record type Typ that
   --  Scalar_Record_Type gives, by the predefined equality: each component
   --  of the one equal to that of the other. Each side is a name of a
   --  record, the component of which Component_Of reads -- an element of an
   --  array of records at any index, X'Old and X'Loop_Entry of one included
   --  -- or a record aggregate that gives each component a value. Node is
   --  what is reported where there is no term.
   function Record_Equality_Term
     (Left, Right : Libadalang.Analysis.Expr;
      Typ         : Libadalang.Analysis.Base_Type_Decl;
      Node        : Libadalang.Analysis.Ada_Node'Class;
      Context     : in out Translation_Context) return Unbounded_String
   is
      Result : Unbounded_String := To_Unbounded_String ("(and true");

      Position : Natural := 0;
      Def      : constant Libadalang.Analysis.Component_List :=
        Typ.As_Type_Decl.F_Type_Def.As_Record_Type_Def.F_Record_Def
          .F_Components;
   begin
      for Item of Def.F_Components loop
         if Item.Kind = Libadalang.Common.Ada_Component_Decl then
            declare
               Field_Type : constant Libadalang.Analysis.Base_Type_Decl :=
                 Item.As_Component_Decl.F_Component_Def.F_Type_Expr
                   .P_Designated_Type_Decl;
               Sort       : constant Scalar_Sort :=
                 (if Type_Sort (Field_Type).Sort = Boolean_Sort
                  then Boolean_Sort else Integer_Sort);
            begin
               for Id of Item.As_Component_Decl.F_Ids loop
                  Position := Position + 1;
                  declare
                     Field : constant Libadalang.Analysis.Ada_Node :=
                       Libadalang.Analysis.Ada_Node (Id);
                     Left_Term  : constant Unbounded_String :=
                       Record_Component_Term
                         (Left, Field, Field_Type, Position, Sort, Node,
                          Context);
                     Right_Term : constant Unbounded_String :=
                       Record_Component_Term
                         (Right, Field, Field_Type, Position, Sort, Node,
                          Context);
                  begin
                     if not Context.Supported or else Length (Left_Term) = 0
                       or else Length (Right_Term) = 0
                     then
                        if Context.Supported then
                           Mark_Unsupported
                             (Context, Node, Unsupported_Expression_Kind);
                        end if;
                        return Null_Unbounded_String;
                     end if;
                     Append
                       (Result,
                        " (= " & To_String (Left_Term) & " " &
                        To_String (Right_Term) & ")");
                  end;
               end loop;
            end;
         end if;
      end loop;
      return Result & ")";
   exception
      when others =>
         Mark_Unsupported (Context, Node, Translation_Error);
         return Null_Unbounded_String;
   end Record_Equality_Term;

   --  Whether the object declaration Decl declares a constant: with the
   --  reserved word, or as a formal object of mode in, which has none
   --  (RM 12.4(9)).
   function Is_Constant_Object
     (Decl : Libadalang.Analysis.Basic_Decl'Class) return Boolean
   is (Decl.As_Object_Decl.F_Has_Constant
       or else
         (not Libadalang.Analysis.Is_Null (Decl.Parent)
          and then Decl.Parent.Kind =
            Libadalang.Common.Ada_Generic_Formal_Obj_Decl
          and then Decl.As_Object_Decl.F_Mode.Kind in
            Libadalang.Common.Ada_Mode_In
              | Libadalang.Common.Ada_Mode_Default));

   --  The key of what is known of Object'Constrained when Object is a
   --  parameter bound to an actual: no component of Object, nor Object
   --  itself, which is the key of its value.
   function Constrained_Key
     (Object : Libadalang.Analysis.Ada_Node) return Symbol_Key
   is (Object => Object, Component => Object.Parent,
       Path => Null_Unbounded_String);

   --  The term for Prefix'Constrained (RM 3.7.2), Prefix naming an object
   --  directly or by an expanded name, or a component of one. It is True of
   --  a constant (a formal object of mode in among them) and of a parameter
   --  of mode in. Of a parameter of another mode it is what it
   --  is of the actual (RM 6.4.1), which nothing the subprogram does can
   --  change: the term the call bound it to, or a symbol of its own that,
   --  named as the bounds of an array are, no write to the object renews.
   --  Of a variable it is True where the declaration gives a discriminant
   --  constraint, and False where it gives the name of a type, or of a
   --  subtype that adds no constraint, every discriminant of the type having
   --  a default, the type being neither tagged nor limited: such an object
   --  is constrained by nothing. Any other variable is left alone.
   function Constrained_Term
     (Prefix  : Libadalang.Analysis.Ada_Node'Class;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is
      Id   : constant Libadalang.Analysis.Ada_Node :=
        (if Libadalang.Analysis.Is_Null (Prefix)
           then Libadalang.Analysis.No_Ada_Node
         elsif Prefix.Kind = Libadalang.Common.Ada_Identifier
           then Libadalang.Analysis.Ada_Node (Prefix)
         else Eval.Expanded_Name_Target (Prefix));
      Decl : Libadalang.Analysis.Basic_Decl;
      Key  : Libadalang.Analysis.Ada_Node;

      --  Whether Typ is a type whose objects nothing constrains when their
      --  declaration gives its name alone: neither tagged nor limited, and
      --  a default for every discriminant.
      function Defaulted
        (Typ : Libadalang.Analysis.Base_Type_Decl) return Boolean
      is
         Result : Boolean := False;
      begin
         if not Libadalang.Analysis.Is_Null (Typ)
           and then Typ.Kind = Libadalang.Common.Ada_Concrete_Type_Decl
           and then not Typ.P_Is_Tagged_Type
           and then not Typ.P_Is_Limited_Type
           and then not Libadalang.Analysis.Is_Null
             (Typ.As_Concrete_Type_Decl.F_Discriminants)
           and then Typ.As_Concrete_Type_Decl.F_Discriminants.Kind =
             Libadalang.Common.Ada_Known_Discriminant_Part
         then
            Result := True;
            for Spec of Typ.As_Concrete_Type_Decl.F_Discriminants
                          .As_Known_Discriminant_Part.F_Discr_Specs
            loop
               Result := Result
                 and then not Libadalang.Analysis.Is_Null
                   (Spec.As_Discriminant_Spec.F_Default_Expr);
            end loop;
         end if;
         return Result;
      end Defaulted;

      --  Prefix'Constrained where Prefix selects a component, at any depth,
      --  of an object a name denotes: True of a component of a constant (a
      --  parameter of mode in among them); False where the object is a
      --  variable and the declaration of the component gives the name of a
      --  type alone, of the kind Defaulted accepts, and does not make it
      --  aliased (RM 3.3(23), 3.7.2(3)); unknown otherwise.
      function Component_Constrained return Unbounded_String is
         Selected : constant Libadalang.Analysis.Dotted_Name :=
           Prefix.As_Dotted_Name;
         Component : constant Libadalang.Analysis.Basic_Decl :=
           Selected.F_Suffix.P_Referenced_Decl;
         Base : Libadalang.Analysis.Ada_Node :=
           Libadalang.Analysis.Ada_Node (Selected.F_Prefix);
      begin
         if Libadalang.Analysis.Is_Null (Component)
           or else Component.Kind /= Libadalang.Common.Ada_Component_Decl
         then
            return Null_Unbounded_String;
         end if;

         --  The object the components are of: every step a component of
         --  a record, none a dereference (an access-to-constant value
         --  designates a constant).
         loop
            if Base.Kind not in Libadalang.Common.Ada_Expr
              or else Libadalang.Analysis.Is_Null
                (Base.As_Expr.P_Expression_Type)
              or else Base.As_Expr.P_Expression_Type.P_Is_Access_Type
            then
               return Null_Unbounded_String;
            elsif Base.Kind = Libadalang.Common.Ada_Dotted_Name then
               declare
                  Step : constant Libadalang.Analysis.Basic_Decl :=
                    Base.As_Dotted_Name.F_Suffix.P_Referenced_Decl;
               begin
                  if Libadalang.Analysis.Is_Null (Step)
                    or else Step.Kind /= Libadalang.Common.Ada_Component_Decl
                  then
                     exit;
                  end if;
               end;
               Base :=
                 Libadalang.Analysis.Ada_Node (Base.As_Dotted_Name.F_Prefix);
            else
               exit;
            end if;
         end loop;

         declare
            Base_Id : constant Libadalang.Analysis.Ada_Node :=
              (if Base.Kind = Libadalang.Common.Ada_Identifier then Base
               else Eval.Expanded_Name_Target (Base));
            Object : Libadalang.Analysis.Basic_Decl;
         begin
            if Libadalang.Analysis.Is_Null (Base_Id) then
               return Null_Unbounded_String;
            end if;
            Object := Base_Id.As_Name.P_Referenced_Decl;
            if Libadalang.Analysis.Is_Null (Object) then
               return Null_Unbounded_String;
            elsif Object.Kind = Libadalang.Common.Ada_Param_Spec then
               if Object.As_Param_Spec.F_Mode in
                 Libadalang.Common.Ada_Mode_Default
                 | Libadalang.Common.Ada_Mode_In
               then
                  return To_Unbounded_String ("true");
               end if;
            elsif Object.Kind = Libadalang.Common.Ada_Object_Decl
              and then Libadalang.Analysis.Is_Null
                (Object.As_Object_Decl.F_Renaming_Clause)
            then
               if Is_Constant_Object (Object) then
                  return To_Unbounded_String ("true");
               end if;
            else
               return Null_Unbounded_String;
            end if;
         end;

         declare
            Definition : constant Libadalang.Analysis.Component_Def :=
              Component.As_Component_Decl.F_Component_Def;
            Type_Expr  : constant Libadalang.Analysis.Type_Expr :=
              Definition.F_Type_Expr;
         begin
            if not Definition.F_Has_Aliased
              and then Type_Expr.Kind = Libadalang.Common.Ada_Subtype_Indication
              and then Libadalang.Analysis.Is_Null
                (Type_Expr.As_Subtype_Indication.F_Constraint)
            then
               declare
                  Max_Depth : constant := 16;
                  Typ : Libadalang.Analysis.Base_Type_Decl :=
                    Type_Expr.P_Designated_Type_Decl;
               begin
                  --  Through subtypes that add no constraint.
                  for Depth in 1 .. Max_Depth loop
                     exit when Libadalang.Analysis.Is_Null (Typ)
                       or else Typ.Kind /= Libadalang.Common.Ada_Subtype_Decl
                       or else not Libadalang.Analysis.Is_Null
                         (Typ.As_Subtype_Decl.F_Subtype.F_Constraint);
                     Typ :=
                       Typ.As_Subtype_Decl.F_Subtype.P_Designated_Type_Decl;
                  end loop;
                  if Defaulted (Typ) then
                     return To_Unbounded_String ("false");
                  end if;
               end;
            end if;
         end;
         return Null_Unbounded_String;
      end Component_Constrained;
   begin
      if Libadalang.Analysis.Is_Null (Id)
        and then not Libadalang.Analysis.Is_Null (Prefix)
        and then Prefix.Kind = Libadalang.Common.Ada_Dotted_Name
      then
         declare
            Term : constant Unbounded_String := Component_Constrained;
         begin
            if Length (Term) > 0 then
               return Term;
            end if;
         end;
      end if;
      if Libadalang.Analysis.Is_Null (Id) then
         Mark_Unsupported (Context, Node, Unsupported_Attribute);
         return Null_Unbounded_String;
      end if;

      Decl := Id.As_Name.P_Referenced_Decl;
      if Libadalang.Analysis.Is_Null (Decl) then
         Mark_Unsupported (Context, Node, Unsupported_Attribute);
         return Null_Unbounded_String;
      elsif Decl.Kind = Libadalang.Common.Ada_Param_Spec
        and then Decl.As_Param_Spec.F_Mode in
          Libadalang.Common.Ada_Mode_Default | Libadalang.Common.Ada_Mode_In
      then
         return To_Unbounded_String ("true");
      end if;

      --  What a call said of a formal, before the formal is taken for the
      --  object it stands for (With_Constrained).
      declare
         Formal : constant Libadalang.Analysis.Ada_Node :=
           Declaration_Formal (Referenced_Key (Id));
         Bound  : constant Natural :=
           (if Libadalang.Analysis.Is_Null (Formal) then 0
            else Binding_Index (Context.Symbols, Constrained_Key (Formal)));
      begin
         if Bound /= 0 then
            if Context.Symbols.Bindings.Element (Bound).Sort /= Boolean_Sort
            then
               Mark_Unsupported (Context, Node, Sort_Mismatch);
               return Null_Unbounded_String;
            end if;
            return Context.Symbols.Bindings.Element (Bound).Term;
         end if;
      end;

      --  A formal that stands for an object in the caller is that object,
      --  keyed as the caller keys it when it is a parameter of its own.
      Key :=
        Declaration_Formal
          (Object_Identity (Context, Declaration_Formal (Referenced_Key (Id))));
      if Libadalang.Analysis.Is_Null (Key)
        or else Key.Kind /= Libadalang.Common.Ada_Defining_Name
        or else Domain.Classify (Key) /= Domain.Tracked
      then
         Mark_Unsupported (Context, Node, Unsupported_Attribute);
         return Null_Unbounded_String;
      end if;

      declare
         Bound : constant Natural :=
           Binding_Index (Context.Symbols, Constrained_Key (Key));
      begin
         if Bound /= 0 then
            if Context.Symbols.Bindings.Element (Bound).Sort /= Boolean_Sort
            then
               Mark_Unsupported (Context, Node, Sort_Mismatch);
               return Null_Unbounded_String;
            end if;
            return Context.Symbols.Bindings.Element (Bound).Term;
         end if;
      end;

      Decl := Key.As_Defining_Name.P_Basic_Decl;
      if Decl.Kind = Libadalang.Common.Ada_Param_Spec then
         if Decl.As_Param_Spec.F_Mode in
           Libadalang.Common.Ada_Mode_Default | Libadalang.Common.Ada_Mode_In
         then
            return To_Unbounded_String ("true");
         end if;
         declare
            Name : constant String := Root_Name (Plain_Key (Key), "ac");
         begin
            Add_Root
              (Context.Symbols, Name, Constrained_Key (Key), Boolean_Sort,
               Context.State);
            return To_Unbounded_String (Name);
         end;
      elsif Decl.Kind /= Libadalang.Common.Ada_Object_Decl
        or else not Libadalang.Analysis.Is_Null
          (Decl.As_Object_Decl.F_Renaming_Clause)
      then
         Mark_Unsupported (Context, Node, Unsupported_Attribute);
         return Null_Unbounded_String;
      elsif Is_Constant_Object (Decl) then
         return To_Unbounded_String ("true");
      end if;

      declare
         Type_Expr : constant Libadalang.Analysis.Type_Expr :=
           Decl.As_Object_Decl.F_Type_Expr;
         Typ       : Libadalang.Analysis.Base_Type_Decl;
         Defaulted : Boolean := False;
      begin
         if Type_Expr.Kind = Libadalang.Common.Ada_Subtype_Indication
           and then Libadalang.Analysis.Is_Null
             (Type_Expr.As_Subtype_Indication.F_Constraint)
         then
            Typ := Type_Expr.P_Designated_Type_Decl;
         elsif Type_Expr.Kind = Libadalang.Common.Ada_Subtype_Indication
           and then Type_Expr.As_Subtype_Indication.F_Constraint.Kind =
             Libadalang.Common.Ada_Composite_Constraint
           and then Type_Expr.As_Subtype_Indication.F_Constraint
             .As_Composite_Constraint.P_Is_Discriminant_Constraint
         then
            --  Declared with a discriminant constraint (RM 3.7.2(3)).
            return To_Unbounded_String ("true");
         end if;
         --  Through subtypes that add no constraint.
         for Depth in 1 .. 16 loop
            exit when Libadalang.Analysis.Is_Null (Typ)
              or else Typ.Kind /= Libadalang.Common.Ada_Subtype_Decl
              or else not Libadalang.Analysis.Is_Null
                (Typ.As_Subtype_Decl.F_Subtype.F_Constraint);
            Typ := Typ.As_Subtype_Decl.F_Subtype.P_Designated_Type_Decl;
         end loop;
         if not Libadalang.Analysis.Is_Null (Typ)
           and then Typ.Kind = Libadalang.Common.Ada_Concrete_Type_Decl
           and then not Typ.P_Is_Tagged_Type
           and then not Typ.P_Is_Limited_Type
           and then not Libadalang.Analysis.Is_Null
             (Typ.As_Concrete_Type_Decl.F_Discriminants)
           and then Typ.As_Concrete_Type_Decl.F_Discriminants.Kind =
             Libadalang.Common.Ada_Known_Discriminant_Part
         then
            Defaulted := True;
            for Spec of Typ.As_Concrete_Type_Decl.F_Discriminants
                          .As_Known_Discriminant_Part.F_Discr_Specs
            loop
               Defaulted := Defaulted
                 and then not Libadalang.Analysis.Is_Null
                   (Spec.As_Discriminant_Spec.F_Default_Expr);
            end loop;
         end if;
         if Defaulted then
            return To_Unbounded_String ("false");
         end if;
      end;
      Mark_Unsupported (Context, Node, Unsupported_Attribute);
      return Null_Unbounded_String;
   end Constrained_Term;

   --  The condition under which Subject is one of the values Choice
   --  stands for, Choice being an alternative of a membership test or a
   --  choice of a case expression: a range (Low .. High), the range of an
   --  array's index, a subtype without a predicate, or a single value. A
   --  choice that cannot be translated fails the whole expression, the
   --  set being under-approximated by leaving it out.
   function Choice_Term
     (Choice  : Libadalang.Analysis.Ada_Node'Class;
      Subject : Unbounded_String;
      Context : in out Translation_Context) return Unbounded_String
   is
      function Within (Low, High : String) return Unbounded_String is
        (To_Unbounded_String
           ("(and (<= " & Low & " " & To_String (Subject) & ") (<= " &
            To_String (Subject) & " " & High & "))"));
   begin
      if Choice.Kind in Libadalang.Common.Ada_Bin_Op_Range
        and then Choice.As_Bin_Op.F_Op = Libadalang.Common.Ada_Op_Double_Dot
      then
         declare
            Low  : constant Unbounded_String :=
              Integer_Term (Choice.As_Bin_Op.F_Left, Context);
            High : constant Unbounded_String :=
              Integer_Term (Choice.As_Bin_Op.F_Right, Context);
         begin
            if not Context.Supported then
               return Null_Unbounded_String;
            end if;
            return Within (To_String (Low), To_String (High));
         end;
      elsif Choice.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text
             (Choice.As_Attribute_Ref.F_Attribute)) = "range"
        and then Attribute_Dimension (Choice.As_Attribute_Ref) /= 0
      then
         --  "X in A'Range" is "X in A'First .. A'Last".
         declare
            Dimension : constant Positive :=
              Attribute_Dimension (Choice.As_Attribute_Ref);
            Low  : constant Unbounded_String :=
              Array_Attribute_Term
                (Choice.As_Attribute_Ref.F_Prefix, "first", Choice, Context,
                 Dimension);
            High : constant Unbounded_String :=
              Array_Attribute_Term
                (Choice.As_Attribute_Ref.F_Prefix, "last", Choice, Context,
                 Dimension);
         begin
            if not Context.Supported then
               return Null_Unbounded_String;
            end if;
            return Within (To_String (Low), To_String (High));
         end;
      end if;

      declare
         --  A subtype-mark choice (e.g. "X in Some_Subtype") is
         --  syntactically a Name but isn't a value-yielding expression;
         --  resolve it to its own static range instead of trying to
         --  translate it as one, mirroring the range shape above.
         Type_Decl : Libadalang.Analysis.Basic_Decl :=
           Libadalang.Analysis.No_Basic_Decl;
      begin
         if Choice.Kind in Libadalang.Common.Ada_Name then
            Type_Decl := Choice.As_Name.P_Referenced_Decl;
         end if;

         if not Libadalang.Analysis.Is_Null (Type_Decl)
           and then Type_Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
           and then Eval.Has_Subtype_Predicate (Type_Decl.As_Base_Type_Decl)
         then
            --  The members of a predicated subtype are a subset of its
            --  range, so the range shape below would wrongly admit every
            --  in-range value: its negation ("not in") then proves a
            --  non-member out of range (FP-086).
            Mark_Unsupported (Context, Choice, Unsupported_Expression_Kind);
            return Null_Unbounded_String;
         elsif not Libadalang.Analysis.Is_Null (Type_Decl)
           and then Type_Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
         then
            declare
               Int_Bounds : constant Domain.Abstract_Range :=
                 Eval.Type_Range
                   (Type_Decl.As_Base_Type_Decl, Context.State);
               --  Eval.Type_Range only resolves integer subtypes; when the
               --  choice is an enum subtype mark instead (Type_Range
               --  leaves both bounds unset), fall back to its
               --  literal-position range.
               Bounds     : constant Domain.Abstract_Range :=
                 (if Int_Bounds.Has_Low or else Int_Bounds.Has_High
                  then Int_Bounds
                  else Enum_Type_Position_Range
                    (Type_Decl.As_Base_Type_Decl));
            begin
               if not Bounds.Has_Low or else not Bounds.Has_High then
                  Mark_Unsupported (Context, Choice, Missing_Static_Bounds);
                  return Null_Unbounded_String;
               end if;
               return Within
                 (SMT_Integer (Bounds.Low), SMT_Integer (Bounds.High));
            end;
         end if;
      end;

      declare
         Value : constant Unbounded_String := Integer_Term (Choice, Context);
      begin
         if not Context.Supported then
            return Null_Unbounded_String;
         end if;
         return Binary ("=", Subject, Value);
      end;
   end Choice_Term;

   --  The term for a conditional expression as a value of Sort: that of
   --  the first dependent expression whose condition holds, and True for
   --  a Boolean one that has no else part and no condition holding. Each
   --  dependent expression is translated with what is known where the
   --  whole expression stands, not with what its condition adds: one that
   --  needs its condition to be translated at all -- a divisor it shows to
   --  be other than zero -- is not translated.
   function If_Term
     (Expr    : Libadalang.Analysis.If_Expr;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Result : Unbounded_String;

      procedure Guard
        (Condition : Libadalang.Analysis.Expr'Class;
         Value     : Libadalang.Analysis.Expr'Class)
      is
         Holds : constant Unbounded_String :=
           Boolean_Term (Condition, Context);
         Term  : constant Unbounded_String :=
           Sorted_Term (Value, Context, Sort);
      begin
         Result := "(ite " & Holds & " " & Term & " " & Result & ")";
      end Guard;
   begin
      if not Sort_Agrees (Expr, Sort) then
         Mark_Unsupported (Context, Expr, Sort_Mismatch);
         return Null_Unbounded_String;
      elsif not Libadalang.Analysis.Is_Null (Expr.F_Else_Expr) then
         Result := Sorted_Term (Expr.F_Else_Expr, Context, Sort);
      elsif Sort = Boolean_Sort then
         Result := To_Unbounded_String ("true");
      else
         Mark_Unsupported (Context, Expr, Unsupported_Expression_Kind);
         return Null_Unbounded_String;
      end if;

      for Index in reverse 1 .. Expr.F_Alternatives.Children_Count loop
         declare
            Part : constant Libadalang.Analysis.Elsif_Expr_Part :=
              Expr.F_Alternatives.Child (Index).As_Elsif_Expr_Part;
         begin
            Guard (Part.F_Cond_Expr, Part.F_Then_Expr);
         end;
      end loop;
      Guard (Expr.F_Cond_Expr, Expr.F_Then_Expr);

      if not Context.Supported then
         return Null_Unbounded_String;
      end if;
      return Result;
   end If_Term;

   --  Whether Choice, a choice of a case expression, covers Value, the
   --  position for an enumeration: told from literals, named numbers,
   --  ranges of them, a subtype without a predicate whose range is fixed,
   --  and "others". Undecided for any other choice.
   type Choice_Answer is (Chosen, Not_Chosen, Undecided);

   function Chooses
     (Choice : Libadalang.Analysis.Ada_Node'Class;
      Value  : Long_Long_Integer;
      State  : Domain.Flow_State) return Choice_Answer
   is
      function Fixed
        (Node : Libadalang.Analysis.Ada_Node'Class) return Domain.Abstract_Int
      is
         Position : constant Domain.Abstract_Int :=
           Enum_Literal_Position (Node);
      begin
         return (if Position.Known then Position
                 else Eval.Integer_Value (Node));
      end Fixed;

      function Within (Low, High : Long_Long_Integer) return Choice_Answer is
        (if Value in Low .. High then Chosen else Not_Chosen);
   begin
      if Choice.Kind = Libadalang.Common.Ada_Others_Designator then
         return Chosen;
      elsif Choice.Kind in Libadalang.Common.Ada_Bin_Op_Range then
         if Choice.As_Bin_Op.F_Op /= Libadalang.Common.Ada_Op_Double_Dot then
            return Undecided;
         end if;
         declare
            Low  : constant Domain.Abstract_Int :=
              Fixed (Choice.As_Bin_Op.F_Left);
            High : constant Domain.Abstract_Int :=
              Fixed (Choice.As_Bin_Op.F_Right);
         begin
            return (if Low.Known and then High.Known
                    then Within (Low.Value, High.Value) else Undecided);
         end;
      elsif Choice.Kind not in Libadalang.Common.Ada_Name then
         declare
            Single : constant Domain.Abstract_Int := Fixed (Choice);
         begin
            return (if Single.Known then Within (Single.Value, Single.Value)
                    else Undecided);
         end;
      end if;

      declare
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Choice.As_Name.P_Referenced_Decl;
      begin
         if not Libadalang.Analysis.Is_Null (Decl)
           and then Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
         then
            if Eval.Has_Subtype_Predicate (Decl.As_Base_Type_Decl) then
               return Undecided;
            end if;
            declare
               Int_Bounds : constant Domain.Abstract_Range :=
                 Eval.Type_Range (Decl.As_Base_Type_Decl, State);
               Bounds     : constant Domain.Abstract_Range :=
                 (if Int_Bounds.Has_Low or else Int_Bounds.Has_High
                  then Int_Bounds
                  else Enum_Type_Position_Range (Decl.As_Base_Type_Decl));
            begin
               return (if Bounds.Has_Low and then Bounds.Has_High
                       then Within (Bounds.Low, Bounds.High) else Undecided);
            end;
         end if;
      end;

      declare
         Single : constant Domain.Abstract_Int := Fixed (Choice);
      begin
         return (if Single.Known then Within (Single.Value, Single.Value)
                 else Undecided);
      end;
   exception
      when others =>
         return Undecided;
   end Chooses;

   --  The term for a case expression as a value of Sort: that of the
   --  alternative one of whose choices the selecting expression is. Where
   --  no alternative is "others", the value when none is chosen is a
   --  symbol of which nothing is known, named after the expression and
   --  what selects: the choices cover every value of the selecting
   --  expression's subtype, which is not every value the term for it can
   --  take, and nothing may follow from a value it cannot hold.
   function Case_Term
     (Expr    : Libadalang.Analysis.Case_Expr;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Selector_Sort : constant Sort_Resolution :=
        Expression_Sort (Expr.F_Expr);
      Count         : constant Natural := Expr.F_Cases.Children_Count;
      Selector      : Unbounded_String;
      Result        : Unbounded_String;
   begin
      if not Sort_Agrees (Expr, Sort) then
         Mark_Unsupported (Context, Expr, Sort_Mismatch);
         return Null_Unbounded_String;
      elsif Count = 0
        or else not Selector_Sort.Supported
        or else Selector_Sort.Sort not in Integer_Sort | Enum_Sort
      then
         Mark_Unsupported (Context, Expr, Unsupported_Expression_Kind);
         return Null_Unbounded_String;
      end if;

      Selector := Integer_Term (Expr.F_Expr, Context);
      if not Context.Supported or else Length (Selector) = 0 then
         return Null_Unbounded_String;
      end if;

      --  Where what selects is a known value -- a formal of an inlined
      --  function bound to a literal, most of all -- the alternative is
      --  chosen here and the others are not translated at all, as long as
      --  each choice met on the way can be told from that value.
      if Is_Numeral (To_String (Selector)) then
         declare
            Value : constant Long_Long_Integer :=
              Long_Long_Integer'Value (To_String (Selector));
         begin
            Alternatives :
            for Index in 1 .. Count loop
               declare
                  Alternative : constant
                    Libadalang.Analysis.Case_Expr_Alternative :=
                      Expr.F_Cases.Child (Index).As_Case_Expr_Alternative;
               begin
                  for Choice of Alternative.F_Choices loop
                     declare
                        Answer : constant Choice_Answer :=
                          Chooses (Choice, Value, Context.State);
                     begin
                        if Answer = Chosen then
                           return Sorted_Term
                             (Alternative.F_Expr, Context, Sort);
                        end if;
                        exit Alternatives when Answer = Undecided;
                     end;
                  end loop;
               end;
            end loop Alternatives;
         end;
      end if;

      for Index in reverse 1 .. Count loop
         declare
            Alternative : constant Libadalang.Analysis.Case_Expr_Alternative :=
              Expr.F_Cases.Child (Index).As_Case_Expr_Alternative;
            Choices     : constant Libadalang.Analysis.Alternatives_List :=
              Alternative.F_Choices;
            Is_Others   : constant Boolean :=
              Choices.Children_Count = 1
              and then Choices.Child (1).Kind =
                Libadalang.Common.Ada_Others_Designator;
            Value       : constant Unbounded_String :=
              Sorted_Term (Alternative.F_Expr, Context, Sort);
            Chosen      : Unbounded_String;
         begin
            if not Context.Supported or else Length (Value) = 0 then
               return Null_Unbounded_String;
            elsif Is_Others then
               if Index /= Count then
                  Mark_Unsupported
                    (Context, Alternative, Unsupported_Expression_Kind);
                  return Null_Unbounded_String;
               end if;
               Result := Value;
            else
               if Index = Count then
                  declare
                     Key  : constant Symbol_Key :=
                       Plain_Key (Libadalang.Analysis.Ada_Node (Expr));
                     Name : constant String :=
                       "|" & Root_Name (Key, "cv") & " " &
                       Unquoted (To_String (Selector)) & "|";
                  begin
                     Add_Root
                       (Context.Symbols, Name, Key,
                        (if Sort = Boolean_Sort then Boolean_Sort
                         else Integer_Sort),
                        Domain.Empty_Flow_State);
                     Result := To_Unbounded_String (Name);
                  end;
               end if;

               for Choice of Choices loop
                  declare
                     Term : constant Unbounded_String :=
                       Choice_Term (Choice, Selector, Context);
                  begin
                     if not Context.Supported or else Length (Term) = 0 then
                        if Context.Supported then
                           Mark_Unsupported
                             (Context, Choice, Unsupported_Expression_Kind);
                        end if;
                        return Null_Unbounded_String;
                     end if;
                     Chosen :=
                       (if Length (Chosen) = 0 then Term
                        else "(or " & Chosen & " " & Term & ")");
                  end;
               end loop;
               Result := "(ite " & Chosen & " " & Value & " " & Result & ")";
            end if;
         end;
      end loop;
      return Result;
   end Case_Term;

   function Integer_Term_Unwrapped
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         Mark_Unsupported (Context, Node, Null_Expression);
         return Null_Unbounded_String;
      elsif not Libadalang.Analysis.Is_Null (Eval.Expanded_Name_Target (Node))
      then
         --  "Pkg.Obj" is Obj.
         return Integer_Term (Eval.Expanded_Name_Target (Node), Context);
      elsif Is_Parameterless_Call (Node) then
         return Call_Term (Node.As_Name, Context, Integer_Sort);
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Int_Literal =>
            declare
               Value : constant Domain.Abstract_Int := Eval.Integer_Value (Node);
            begin
               if not Value.Known then
                  Mark_Unsupported
                    (Context, Node, Unsupported_Expression_Kind);
                  return Null_Unbounded_String;
               end if;
               return To_Unbounded_String (SMT_Integer (Value.Value));
            end;

         when Libadalang.Common.Ada_Identifier =>
            declare
               Sort_Info : constant Sort_Resolution := Expression_Sort (Node);
               --  Checked first: an enum literal (e.g. "Mon") is not a
               --  flow-tracked object at all, so it must be recognized
               --  before the ordinary variable path below, which would
               --  otherwise (correctly, but needlessly) reject it as
               --  uninitialized.
               Literal_Position : constant Domain.Abstract_Int :=
                 Enum_Literal_Position (Node);
            begin
               if not Sort_Info.Supported
                 or else Sort_Info.Sort not in Integer_Sort | Enum_Sort
               then
                  Mark_Unsupported (Context, Node, Sort_Mismatch);
                  return Null_Unbounded_String;
               end if;
               if Literal_Position.Known then
                  return To_Unbounded_String
                    (SMT_Integer (Literal_Position.Value));
               end if;

               --  Nor is a named number an object: it is its value.
               declare
                  Number : constant Domain.Abstract_Int :=
                    Eval.Named_Number_Value (Node);
               begin
                  if Number.Known then
                     return To_Unbounded_String (SMT_Integer (Number.Value));
                  end if;
               end;
            end;

            declare
               Key   : constant Libadalang.Analysis.Ada_Node :=
                 Referenced_Key (Node);
               Value : constant Domain.Abstract_Int :=
                 Domain.Flow_Lookup (Context.State, Key);
               Bool_Value : constant Domain.Abstract_Bool :=
                 Domain.Flow_Bool_Lookup (Context.State, Key);
               Sort_Info : constant Sort_Resolution := Expression_Sort (Node);
            begin
               if not Sort_Info.Supported
                 or else Sort_Info.Sort not in Integer_Sort | Enum_Sort
               then
                  Mark_Unsupported (Context, Node, Sort_Mismatch);
                  return Null_Unbounded_String;
               elsif Domain.Flow_Initialization (Context.State, Key) /=
                 Domain.Bool_True
                 or else Bool_Value /= Domain.Bool_Unknown
               then
                  Mark_Unsupported (Context, Node, Uninitialized_Object);
                  return Null_Unbounded_String;
               elsif Value.Known then
                  return To_Unbounded_String (SMT_Integer (Value.Value));
               else
                  declare
                     --  Unknown-valued and not otherwise flow-tracked: if
                     --  Node's own type is an enum, bound its symbolic
                     --  root to the type's position range instead of
                     --  leaving it a plain unconstrained Integer_Sort
                     --  symbol -- same idea as an ordinary integer
                     --  subtype's declared range, just resolved from the
                     --  type declaration instead of Flow_Range_Lookup.
                     Enum_Bounds : constant Domain.Abstract_Range :=
                       Enum_Variable_Bounds (Node);
                  begin
                     if Sort_Info.Sort = Enum_Sort then
                        return To_Unbounded_String
                          (Symbol_For
                             (Context, Plain_Key (Key), Enum_Sort,
                              Enum_Bounds));
                     end if;
                     return To_Unbounded_String
                       (Symbol_For (Context, Plain_Key (Key), Integer_Sort));
                  end;
               end if;
            end;

         when Libadalang.Common.Ada_Call_Expr =>
            declare
               Call : constant Libadalang.Analysis.Call_Expr :=
                 Node.As_Call_Expr;
            begin
               --  T'Succ(X)/T'Pred(X) on a discrete integer-valued
               --  expression translates to plain +1/-1. Libadalang parses
               --  this as a CallExpr whose F_Name is the bare attribute
               --  ref (T'Succ, no args of its own) and whose F_Suffix
               --  carries the single argument -- Call.P_Kind's five kinds
               --  (Call/Array_Slice/Array_Index/Type_Conversion/Family_
               --  Index) don't classify an attribute call at all, so this
               --  is checked ahead of the P_Kind dispatch below rather
               --  than folded into it. Anything other than this exact
               --  shape (an enum 'Succ/'Pred, a missing/extra argument, a
               --  non-integer result) falls through unchanged to the
               --  P_Kind dispatch, which correctly marks it Unsupported.
               if Call.F_Name.Kind = Libadalang.Common.Ada_Attribute_Ref then
                  declare
                     Attr_Name : constant String :=
                       Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                         (Adalang_Analyzer.Ada_Text.Node_Text
                            (Call.F_Name.As_Attribute_Ref.F_Attribute));
                  begin
                     --  T'Pos (X) is the position of X, and T'Val (N) the
                     --  value at position N: an integer is its own
                     --  position, and the term of an enumeration value is
                     --  its position already.
                     if Attr_Name in "pos" | "val" then
                        declare
                           Operand : constant Libadalang.Analysis.Expr :=
                             Single_Actual_Expr (Call.F_Suffix);
                           Operand_Sort : constant Sort_Resolution :=
                             (if Libadalang.Analysis.Is_Null (Operand)
                              then (Supported => False, others => <>)
                              else Expression_Sort (Operand));
                           Result_Sort  : constant Sort_Resolution :=
                             Expression_Sort (Node);
                        begin
                           if Libadalang.Analysis.Is_Null (Operand)
                             or else not Operand_Sort.Supported
                             or else Operand_Sort.Sort
                                       not in Integer_Sort | Enum_Sort
                             or else not Result_Sort.Supported
                             or else Result_Sort.Sort
                                       not in Integer_Sort | Enum_Sort
                           then
                              Mark_Unsupported
                                (Context, Node, Unsupported_Attribute);
                              return Null_Unbounded_String;
                           end if;
                           return Integer_Term (Operand, Context);
                        end;
                     end if;

                     --  T'Min (L, R) and T'Max (L, R) of an integer (or
                     --  enumeration, by positions) subtype: the lesser and
                     --  the greater of the two operands.
                     if Attr_Name in "min" | "max" then
                        declare
                           Sort_Info : constant Sort_Resolution :=
                             Expression_Sort (Node);
                           Left, Right : Libadalang.Analysis.Expr;
                           Count : Natural := 0;
                        begin
                           if Call.F_Suffix.Kind =
                             Libadalang.Common.Ada_Assoc_List
                           then
                              for Index in 1 .. Call.F_Suffix.Children_Count
                              loop
                                 Count := Count + 1;
                                 if Call.F_Suffix.Child (Index).Kind =
                                   Libadalang.Common.Ada_Param_Assoc
                                 then
                                    if Count = 1 then
                                       Left := Call.F_Suffix.Child (Index)
                                         .As_Param_Assoc.F_R_Expr;
                                    elsif Count = 2 then
                                       Right := Call.F_Suffix.Child (Index)
                                         .As_Param_Assoc.F_R_Expr;
                                    end if;
                                 end if;
                              end loop;
                           end if;
                           if not Sort_Info.Supported
                             or else Sort_Info.Sort /= Integer_Sort
                             or else Count /= 2
                             or else Libadalang.Analysis.Is_Null (Left)
                             or else Libadalang.Analysis.Is_Null (Right)
                           then
                              Mark_Unsupported
                                (Context, Node, Unsupported_Attribute);
                              return Null_Unbounded_String;
                           end if;
                           declare
                              L : constant String :=
                                To_String (Integer_Term (Left, Context));
                              R : constant String :=
                                To_String (Integer_Term (Right, Context));
                           begin
                              if not Context.Supported
                                or else L'Length = 0 or else R'Length = 0
                              then
                                 return Null_Unbounded_String;
                              end if;
                              return To_Unbounded_String
                                ("(ite (<= " & L & " " & R & ") " &
                                 (if Attr_Name = "min" then L & " " & R
                                  else R & " " & L) & ")");
                           end;
                        end;
                     end if;

                     if Attr_Name in "succ" | "pred" then
                        declare
                           Sort_Info : constant Sort_Resolution :=
                             Expression_Sort (Node);
                           Operand   : constant Libadalang.Analysis.Expr :=
                             Single_Actual_Expr (Call.F_Suffix);
                        begin
                           if not Sort_Info.Supported
                             or else Sort_Info.Sort /= Integer_Sort
                             or else Libadalang.Analysis.Is_Null (Operand)
                           then
                              Mark_Unsupported
                                (Context, Node, Unsupported_Attribute);
                              return Null_Unbounded_String;
                           end if;

                           declare
                              Term : constant String :=
                                To_String (Integer_Term (Operand, Context));
                           begin
                              return To_Unbounded_String
                                ((if Attr_Name = "succ"
                                  then "(+ " else "(- ") &
                                   Term & " 1)");
                           end;
                        end;
                     end if;
                  end;
               end if;

               --  Interfaces.Shift_Right (X, N), N known, is X div 2**N: X,
               --  of a modular type, is never negative. Shift_Left
               --  (X, N) is X * 2**N reduced by the modulus, where that is
               --  known.
               if Call.P_Kind = Libadalang.Common.Call then
                  declare
                     Callee : constant Libadalang.Analysis.Basic_Decl :=
                       Call.F_Name.P_Referenced_Decl;
                     Name   : constant String :=
                       (if Libadalang.Analysis.Is_Null (Callee) then ""
                        else Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                          (Langkit_Support.Text.To_UTF8
                             (Callee.P_Canonical_Part
                                .P_Fully_Qualified_Name)));
                  begin
                     if Name in "interfaces.shift-right"
                              | "interfaces.shift-left"
                     then
                        declare
                           Value  : Libadalang.Analysis.Expr;
                           Amount : Libadalang.Analysis.Expr;
                        begin
                           for Pair of Call.F_Name.P_Call_Params loop
                              if Adalang_Analyzer.Text_Utils
                                   .Normalize_Rule_Name
                                     (Adalang_Analyzer.Ada_Text.Node_Text
                                        (Libadalang.Analysis.Param (Pair)))
                                 = "amount"
                              then
                                 Amount := Libadalang.Analysis.Actual (Pair)
                                   .As_Expr;
                              else
                                 Value := Libadalang.Analysis.Actual (Pair)
                                   .As_Expr;
                              end if;
                           end loop;
                           declare
                              Count : constant Domain.Abstract_Int :=
                                (if Libadalang.Analysis.Is_Null (Amount)
                                 then Domain.Unknown_Int
                                 else Eval.Integer_Value
                                   (Amount, Context.State));
                              Range_Of : constant Domain.Abstract_Range :=
                                Eval.Type_Range
                                  (Call.P_Expression_Type, Context.State);
                              Factor : Long_Long_Integer := 1;
                           begin
                              if not Libadalang.Analysis.Is_Null (Value)
                                and then Count.Known
                                and then Count.Value in 0 .. 62
                              then
                                 for Step in 1 .. Count.Value loop
                                    Factor := Factor * 2;
                                 end loop;
                                 if Name = "interfaces.shift-right" then
                                    return To_Unbounded_String
                                      ("(div " &
                                       To_String
                                         (Integer_Term (Value, Context)) &
                                       " " & SMT_Integer (Factor) & ")");
                                 elsif Count.Value = 0 then
                                    return Integer_Term (Value, Context);
                                 elsif Range_Of.Has_Low
                                   and then Range_Of.Low = 0
                                   and then Range_Of.Has_High
                                   and then Range_Of.High <
                                     Long_Long_Integer'Last
                                 then
                                    return To_Unbounded_String
                                      ("(mod (* " &
                                       To_String
                                         (Integer_Term (Value, Context)) &
                                       " " & SMT_Integer (Factor) & ") " &
                                       SMT_Integer (Range_Of.High + 1) & ")");
                                 end if;
                              end if;
                           end;
                        end;
                     end if;
                  end;
               end if;

               case Call.P_Kind is
                  when Libadalang.Common.Type_Conversion =>
                     declare
                        Target : constant Libadalang.Analysis.Basic_Decl :=
                          Call.F_Name.P_Referenced_Decl;
                        Actual : constant Libadalang.Analysis.Expr :=
                          Single_Actual_Expr (Call.F_Suffix);
                     begin
                        if not Libadalang.Analysis.Is_Null
                                 (Current_Instance_Array (Call, Context))
                        then
                           return Element_Term (Call, Context, Integer_Sort);
                        elsif Libadalang.Analysis.Is_Null (Target)
                          or else Libadalang.Analysis.Is_Null (Actual)
                          or else not Signed_Integer_Target (Target)
                        then
                           Mark_Unsupported
                             (Context, Node, Unsupported_Conversion);
                           return Null_Unbounded_String;
                        end if;
                        return Integer_Term (Actual, Context);
                     end;

                  when Libadalang.Common.Call =>
                     return Call_Term (Call, Context, Integer_Sort);

                  when Libadalang.Common.Array_Index =>
                     return Element_Term (Call, Context, Integer_Sort);

                  when others =>
                     Mark_Unsupported (Context, Node, Unsupported_Call);
                     return Null_Unbounded_String;
               end case;
            end;

         when Libadalang.Common.Ada_Paren_Expr =>
            return Integer_Term (Node.As_Paren_Expr.F_Expr, Context);

         when Libadalang.Common.Ada_Qual_Expr =>
            return Integer_Term (Node.As_Qual_Expr.F_Suffix, Context);

         when Libadalang.Common.Ada_Un_Op =>
            declare
               Expr : constant Libadalang.Analysis.Un_Op := Node.As_Un_Op;
               Item : constant Unbounded_String :=
                 Integer_Term (Expr.F_Expr, Context);
            begin
               case Expr.F_Op is
                  when Libadalang.Common.Ada_Op_Plus =>
                     return Item;
                  when Libadalang.Common.Ada_Op_Minus =>
                     return To_Unbounded_String ("(- " & To_String (Item) & ")");
                  when Libadalang.Common.Ada_Op_Abs =>
                     return To_Unbounded_String (Abs_Of (To_String (Item)));
                  when others =>
                     Mark_Unsupported (Context, Node, Unsupported_Operator);
                     return Null_Unbounded_String;
               end case;
            end;

         when Libadalang.Common.Ada_Bin_Op_Range =>
            declare
               Expr  : constant Libadalang.Analysis.Bin_Op := Node.As_Bin_Op;
               Left  : constant Unbounded_String :=
                 Integer_Term (Expr.F_Left, Context);
               Right : constant Unbounded_String :=
                 Integer_Term (Expr.F_Right, Context);
            begin
               case Expr.F_Op is
                  when Libadalang.Common.Ada_Op_Plus =>
                     return Binary ("+", Left, Right);
                  when Libadalang.Common.Ada_Op_Minus =>
                     return Binary ("-", Left, Right);
                  when Libadalang.Common.Ada_Op_Mult =>
                     return Binary ("*", Left, Right);

                  when Libadalang.Common.Ada_Op_Div
                     | Libadalang.Common.Ada_Op_Mod
                     | Libadalang.Common.Ada_Op_Rem =>
                     --  Only translated once the divisor is provably
                     --  nonzero (see Divisor_Provably_Nonzero) -- SMT-LIB's
                     --  native div/mod are Euclidean (remainder always in
                     --  [0, |divisor|)), which is neither Ada's truncating
                     --  "/" nor Ada's floored "mod" in general, so both are
                     --  rebuilt from the Euclidean primitives via sign
                     --  correction rather than mapped 1:1.
                     if not Divisor_Provably_Nonzero
                       (Expr.F_Right, Context.State)
                     then
                        Mark_Unsupported
                          (Context, Node, Unsafe_Divisor_Semantics);
                        return Null_Unbounded_String;
                     end if;

                     declare
                        --  The operands are bound once, by a "let", and
                        --  named below by ada!l and ada!r: each is used
                        --  several times, and written out each time a
                        --  nest of divisions (a carry chain) grows
                        --  exponentially.
                        Bind : constant String :=
                          "(let ((ada!l " & To_String (Left) & ") (ada!r " &
                          To_String (Right) & ")) ";
                        L : constant String := "ada!l";
                        R : constant String := "ada!r";

                        --  Euclidean division of absolute values coincides
                        --  with truncating division when both operands are
                        --  non-negative; reapplying the operands' combined
                        --  sign then gives Ada's truncating "/".
                        Mag       : constant String :=
                          "(div " & Abs_Of (L) & " " & Abs_Of (R) & ")";
                        Same_Sign : constant String :=
                          "(= (>= " & L & " 0) (>= " & R & " 0))";
                        Tdiv      : constant String :=
                          "(ite " & Same_Sign & " " & Mag &
                            " (- " & Mag & "))";
                     begin
                        case Expr.F_Op is
                           when Libadalang.Common.Ada_Op_Div =>
                              return To_Unbounded_String (Bind & Tdiv & ")");

                           when Libadalang.Common.Ada_Op_Rem =>
                              --  Ada "rem" truncates toward zero and
                              --  follows the dividend's sign, by
                              --  definition a - b * (a / b).
                              return To_Unbounded_String
                                (Bind & "(- " & L & " (* " & R & " " & Tdiv &
                                   ")))");

                           when others =>
                              --  Ada "mod" floors and follows the
                              --  divisor's sign. SMT-LIB's Euclidean
                              --  "mod" already matches when the divisor
                              --  is positive; when it is negative and
                              --  the (nonzero) Euclidean remainder needs
                              --  to fall below zero, shift down by the
                              --  divisor's own magnitude (i.e. add it,
                              --  since it is negative).
                              declare
                                 Er : constant String :=
                                   "(mod " & L & " " & R & ")";
                              begin
                                 return To_Unbounded_String
                                   (Bind & "(ite (and (< " & R &
                                      " 0) (not (= " & Er & " 0))) (+ " &
                                      Er & " " & R & ") " & Er & "))");
                              end;
                        end case;
                     end;

                  when Libadalang.Common.Ada_Op_Pow =>
                     --  A power Eval folds is a number (Integer_Value
                     --  reduces a modular one). So is one of a base Eval
                     --  folds and an exponent whose term is a numeral, as
                     --  a formal of an expression function is once bound
                     --  ("2 ** Bits", Bits = 4); in a modular type only
                     --  below the modulus, where nothing is reduced: one
                     --  Eval knows, or one of "mod 2 ** 64", which a
                     --  number of at most 18 digits is below. A base Eval
                     --  folds, 2 .. 16, and any other exponent: a function
                     --  of the exponent, one for each base and base type,
                     --  of which nothing else is known ("2 ** Size" is
                     --  "2 ** Size" wherever Size is the same).
                     declare
                        Value    : constant Domain.Abstract_Int :=
                          Eval.Integer_Value (Node, Context.State);
                        Base     : Domain.Abstract_Int;
                        Exponent : Natural;
                     begin
                        if Value.Known then
                           return To_Unbounded_String
                             (SMT_Integer (Value.Value));
                        end if;
                        Base := Eval.Integer_Value (Expr.F_Left, Context.State);
                        if Base.Known
                          and then Base.Value in 0 .. 1_024
                          and then Small_Numeral (To_String (Right), Exponent)
                          and then Exponent <= 256
                        then
                           declare
                              Number     : constant String :=
                                Power_Numeral (Base.Value, Exponent);
                              Is_Modular : Boolean;
                              Modulus    : constant Domain.Abstract_Int :=
                                Eval.Expression_Modulus (Node, Is_Modular);
                           begin
                              if not Is_Modular
                                or else
                                  (Modulus.Known
                                   and then Number'Length <= 18
                                   and then Long_Long_Integer'Value (Number) <
                                     Modulus.Value)
                                or else
                                  (not Modulus.Known
                                   and then Number'Length <= 18
                                   and then Wide_Binary_Modulus (Node))
                              then
                                 return To_Unbounded_String (Number);
                              end if;
                           end;
                        end if;
                     end;
                     if Context.Supported and then Length (Right) > 0 then
                        declare
                           Base : constant Domain.Abstract_Int :=
                             Eval.Integer_Value (Expr.F_Left, Context.State);
                           Typ  : Libadalang.Analysis.Base_Type_Decl :=
                             Node.As_Expr.P_Expression_Type;
                        begin
                           if not Libadalang.Analysis.Is_Null
                                    (Eval.Bound_Type (Typ))
                           then
                              Typ := Eval.Bound_Type (Typ);
                           end if;
                           Typ := Typ.P_Base_Subtype;
                           --  A type of a generic unit is a different type
                           --  in each instance ("mod 2 ** N", N a formal).
                           if Base.Known and then Base.Value in 2 .. 16
                             and then Typ.P_Is_Int_Type
                             and then not In_Generic_Unit (Typ)
                           then
                              return To_Unbounded_String
                                ("(" & Function_Symbol
                                   (Typ.P_Defining_Name,
                                    "!pow" & Natural_Image (Natural (Base.Value))
                                    & "!1I>I") &
                                 " " & To_String (Right) & ")");
                           end if;
                        exception
                           when others =>
                              Mark_Unsupported
                                (Context, Node, Unsupported_Operator);
                              return Null_Unbounded_String;
                        end;
                     end if;
                     Mark_Unsupported (Context, Node, Unsupported_Operator);
                     return Null_Unbounded_String;

                  when Libadalang.Common.Ada_Op_And =>
                     --  X and (2**K - 1) of a modular type keeps the K low
                     --  bits of X, which is never negative: X mod 2**K.
                     declare
                        Is_Modular : Boolean;
                        Modulus    : constant Domain.Abstract_Int :=
                          Eval.Expression_Modulus (Node, Is_Modular);
                        Right_Mask : constant Domain.Abstract_Int :=
                          Eval.Integer_Value (Expr.F_Right, Context.State);
                        Left_Mask  : constant Domain.Abstract_Int :=
                          Eval.Integer_Value (Expr.F_Left, Context.State);

                        function Low_Bits (Mask : Domain.Abstract_Int)
                          return Boolean
                        is
                           Count : Long_Long_Integer;
                        begin
                           if not Mask.Known or else Mask.Value < 0
                             or else Mask.Value = Long_Long_Integer'Last
                           then
                              return False;
                           end if;
                           Count := Mask.Value + 1;
                           while Count mod 2 = 0 loop
                              Count := Count / 2;
                           end loop;
                           return Count = 1;
                        end Low_Bits;
                     begin
                        if Is_Modular and then Modulus.Known then
                           if Low_Bits (Right_Mask) then
                              return To_Unbounded_String
                                ("(mod " & To_String (Left) & " " &
                                 SMT_Integer (Right_Mask.Value + 1) & ")");
                           elsif Low_Bits (Left_Mask) then
                              return To_Unbounded_String
                                ("(mod " & To_String (Right) & " " &
                                 SMT_Integer (Left_Mask.Value + 1) & ")");
                           end if;
                        end if;
                     end;
                     Mark_Unsupported (Context, Node, Unsupported_Operator);
                     return Null_Unbounded_String;

                  when others =>
                     Mark_Unsupported (Context, Node, Unsupported_Operator);
                     return Null_Unbounded_String;
               end case;
            end;

         when Libadalang.Common.Ada_Attribute_Ref =>
            declare
               Attr : constant Libadalang.Analysis.Attribute_Ref :=
                 Node.As_Attribute_Ref;
               Name : constant String :=
                 Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                   (Adalang_Analyzer.Ada_Text.Node_Text (Attr.F_Attribute));
            begin
               if Name = "old" then
                  return Old_Term (Attr.F_Prefix, Node, Context, Integer_Sort);
               elsif Name = "loop-entry" then
                  return Entry_Term (Node, Context, Integer_Sort);
               elsif Name = "result" then
                  return Result_Term (Attr.F_Prefix, Node, Context,
                                      Integer_Sort);
               end if;

               --  T'Size of a static discrete subtype is a number.
               if Name = "size" then
                  declare
                     Size : constant Domain.Abstract_Int :=
                       Eval.Integer_Value (Node);
                  begin
                     if Size.Known then
                        return To_Unbounded_String (SMT_Integer (Size.Value));
                     end if;
                     Mark_Unsupported (Context, Node, Unsupported_Attribute);
                     return Null_Unbounded_String;
                  end;
               end if;

               --  Otherwise 'First/'Last/'Length only, of the dimension a
               --  literal argument names (the first without one), and no
               --  attempt at 'Range (not itself integer-valued) or any
               --  other attribute. A wrong guess here only costs
               --  Unsupported, never an incorrect bound.
               if Attribute_Dimension (Attr) = 0
                 or else Name not in "first" | "last" | "length"
               then
                  Mark_Unsupported (Context, Node, Unsupported_Attribute);
                  return Null_Unbounded_String;
               end if;

               return Array_Attribute_Term
                 (Attr.F_Prefix, Name, Node, Context,
                  Attribute_Dimension (Attr));
            end;

         when Libadalang.Common.Ada_Dotted_Name =>
            --  An expanded name of a named number, of a constant whose
            --  initializer is static or of a formal object seen through an
            --  instance is its value, as the identifier is.
            declare
               Number : constant Domain.Abstract_Int :=
                 Eval.Named_Number_Value (Node);
            begin
               if Number.Known then
                  return To_Unbounded_String (SMT_Integer (Number.Value));
               end if;
            end;
            return Component_Term (Node.As_Dotted_Name, Context, Integer_Sort);

         when Libadalang.Common.Ada_If_Expr =>
            return If_Term (Node.As_If_Expr, Context, Integer_Sort);

         when Libadalang.Common.Ada_Case_Expr =>
            return Case_Term (Node.As_Case_Expr, Context, Integer_Sort);

         when others =>
            Mark_Unsupported
              (Context, Node, Unsupported_Expression_Kind);
            return Null_Unbounded_String;
      end case;
   exception
      when others =>
         Mark_Unsupported (Context, Node, Translation_Error);
         return Null_Unbounded_String;
   end Integer_Term_Unwrapped;

   function Full_Integer_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is
      Term : Unbounded_String;
   begin
      --  An operator a declaration defines is a call of that function, not
      --  the operation its symbol reads as (FP-116).
      if Eval.Is_User_Operator (Node) then
         declare
            Callee : constant Libadalang.Analysis.Basic_Decl :=
              Eval.Operator_Callee (Node);
         begin
            if Libadalang.Analysis.Is_Null (Callee) then
               Mark_Unsupported (Context, Node, Unsupported_Call);
               return Null_Unbounded_String;
            elsif not Callee.P_Is_Predefined_Operator then
               return Call_Term (Operator_Name (Node), Context, Integer_Sort);
            end if;
         end;
      end if;

      Term := Integer_Term_Unwrapped (Node, Context);
      if not Context.Supported or else Length (Term) = 0
        or else Libadalang.Analysis.Is_Null (Node)
        or else Node.Kind not in Libadalang.Common.Ada_Un_Op
                               | Libadalang.Common.Ada_Bin_Op_Range
      then
         return Term;
      end if;

      --  Modular arithmetic wraps: the mathematical term is the Ada value
      --  only after reduction by the modulus (FP-091). "/", "mod" and
      --  "rem" stay within the type's range on their own; anything else
      --  without a known modulus is outside the translation.
      declare
         Is_Modular : Boolean;
         Modulus    : constant Domain.Abstract_Int :=
           Eval.Expression_Modulus (Node, Is_Modular);
         Op         : constant Libadalang.Common.Ada_Node_Kind_Type :=
           (if Node.Kind = Libadalang.Common.Ada_Un_Op
            then Libadalang.Common.Ada_Node_Kind_Type'(Node.As_Un_Op.F_Op)
            else Libadalang.Common.Ada_Node_Kind_Type'(Node.As_Bin_Op.F_Op));
      begin
         if not Is_Modular
           or else Op in Libadalang.Common.Ada_Op_Div
                       | Libadalang.Common.Ada_Op_Mod
                       | Libadalang.Common.Ada_Op_Rem
           or else
             (Node.Kind = Libadalang.Common.Ada_Un_Op
              and then Op = Libadalang.Common.Ada_Op_Plus)
           --  An "and" is translated only where it keeps low bits, a power
           --  only where Eval folds it, reduced.
           or else
             (Node.Kind in Libadalang.Common.Ada_Bin_Op_Range
              and then Op in Libadalang.Common.Ada_Op_And
                           | Libadalang.Common.Ada_Op_Pow)
         then
            return Term;
         elsif Modulus.Known
           and then Op in Libadalang.Common.Ada_Op_Plus
                        | Libadalang.Common.Ada_Op_Minus
                        | Libadalang.Common.Ada_Op_Mult
         then
            --  The reduction costs the solvers dearly, so it is left out
            --  when the operands' intervals already show the mathematical
            --  result within the type's range: Range_Value reduces a
            --  result that can wrap to the whole range, so anything
            --  narrower was computed without wrapping.
            declare
               Bounds : constant Domain.Abstract_Range :=
                 Eval.Range_Value (Node, Context.State);
            begin
               if Bounds.Has_Low and then Bounds.Has_High
                 and then Bounds.Low >= 0
                 and then Bounds.High < Modulus.Value
                 and then
                   (Bounds.Low > 0 or else Bounds.High < Modulus.Value - 1)
               then
                  return Term;
               end if;
            end;

            --  A product of two unknowns reduced by a modulus is beyond
            --  what the solvers decide within their time limit. All that
            --  is kept of it is that it is some value of the type: a
            --  symbol bounded by the modulus and named after this operator
            --  and its two operand terms, so that the same operands give
            --  the same symbol and different ones never do.
            if Op = Libadalang.Common.Ada_Op_Mult
              and then not Eval.Integer_Value
                (Node.As_Bin_Op.F_Left, Context.State).Known
              and then not Eval.Integer_Value
                (Node.As_Bin_Op.F_Right, Context.State).Known
            then
               declare
                  Key   : constant Symbol_Key :=
                    Plain_Key (Libadalang.Analysis.Ada_Node (Node));
                  Left  : constant String :=
                    To_String (Integer_Term (Node.As_Bin_Op.F_Left, Context));
                  Right : constant String :=
                    To_String
                      (Integer_Term (Node.As_Bin_Op.F_Right, Context));
                  Name  : constant String :=
                    "|" & Root_Name (Key, "mm") & " " & Unquoted (Left) &
                    " * " & Unquoted (Right) & "|";
               begin
                  if not Context.Supported then
                     return Null_Unbounded_String;
                  end if;
                  Add_Root
                    (Context.Symbols, Name, Key, Integer_Sort, Context.State,
                     Explicit_Bounds =>
                       (Has_Low => True, Low => 0,
                        Has_High => True, High => Modulus.Value - 1));
                  return To_Unbounded_String (Name);
               end;
            end if;
            return To_Unbounded_String
              ("(mod " & To_String (Term) & " " &
               SMT_Integer (Modulus.Value) & ")");
         end if;
         Mark_Unsupported (Context, Node, Unsupported_Operator);
         return Null_Unbounded_String;
      end;
   end Full_Integer_Term;

   function Integer_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is (Within_Limit (Full_Integer_Term (Node, Context), Node, Context));

   --  Token, the token of the value of the array Prefix names, and First,
   --  the term of its first bound, where Prefix is a whole object of
   --  relaxed initialization (Relaxed), or what a formal is bound to, of
   --  an array type of one dimension that has contents (Is_Opaque_Type);
   --  both "" otherwise, Context then as it was.
   procedure Relaxed_Array_Value
     (Prefix  : Libadalang.Analysis.Name;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context;
      Token   : out Unbounded_String;
      First   : out Unbounded_String)  --  adalang-analyzer: ignore Swappable_Parameters
   is
      Typ   : Libadalang.Analysis.Base_Type_Decl;
      Place : Located_Object;
      Trial : Translation_Context := Context;

      function More_Dimensions return Boolean is
      begin
         return not Libadalang.Analysis.Is_Null (Typ.P_Index_Type (1));
      exception
         when Libadalang.Common.Property_Error =>
            return False;
      end More_Dimensions;
   begin
      Token := Null_Unbounded_String;
      First := Null_Unbounded_String;
      if Relaxed = null
        or else Prefix.Kind not in Libadalang.Common.Ada_Identifier
                                 | Libadalang.Common.Ada_Dotted_Name
      then
         return;
      end if;
      Typ := Prefix.P_Expression_Type;
      if Libadalang.Analysis.Is_Null (Typ)
        or else Typ.P_Is_Access_Type
        or else not Typ.P_Is_Array_Type
        or else More_Dimensions
        or else not Is_Opaque_Type (Typ)
      then
         return;
      end if;
      Place := Location (Prefix, Trial);
      if Libadalang.Analysis.Is_Null (Place.Object)
        or else Length (Place.Path) /= 0
        or else not Relaxed (Place.Object)
      then
         return;
      end if;
      declare
         Its_Token : constant String :=
           Symbol_For (Trial, Part_Key (Place), Opaque_Sort);
         Its_First : constant String :=
           (if Trial.Supported
            then To_String (Array_Attribute_Term (Prefix, "first", Node, Trial))
            else "");
      begin
         if Trial.Supported and then Its_Token /= "" and then Its_First /= ""
         then
            Context := Trial;
            Token := To_Unbounded_String (Its_Token);
            First := To_Unbounded_String (Its_First);
         end if;
      end;
   exception
      when Libadalang.Common.Property_Error =>
         Token := Null_Unbounded_String;
         First := Null_Unbounded_String;
   end Relaxed_Array_Value;

   --  Low and High, the terms of the bounds of the range Interval, the
   --  suffix of a slice: "L .. H", "Y'Range" or a subtype whose bounds are
   --  static. Both "" where it is none of those, Context then as it was.
   procedure Slice_Range_Terms
     (Interval : Libadalang.Analysis.Ada_Node'Class;
      Node     : Libadalang.Analysis.Ada_Node'Class;
      Context  : in out Translation_Context;
      Low      : out Unbounded_String;
      High     : out Unbounded_String)  --  adalang-analyzer: ignore Swappable_Parameters
   is
      Trial : Translation_Context := Context;
   begin
      Low := Null_Unbounded_String;
      High := Null_Unbounded_String;
      if Interval.Kind = Libadalang.Common.Ada_Bin_Op
        and then Interval.As_Bin_Op.F_Op.Kind =
          Libadalang.Common.Ada_Op_Double_Dot
      then
         Low := Integer_Term (Interval.As_Bin_Op.F_Left, Trial);
         High := Integer_Term (Interval.As_Bin_Op.F_Right, Trial);
      elsif Interval.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                   (Adalang_Analyzer.Ada_Text.Node_Text
                      (Interval.As_Attribute_Ref.F_Attribute)) = "range"
        and then
          (Libadalang.Analysis.Is_Null (Interval.As_Attribute_Ref.F_Args)
           or else Interval.As_Attribute_Ref.F_Args.Children_Count = 0)
      then
         Low := Array_Attribute_Term
           (Interval.As_Attribute_Ref.F_Prefix, "first", Node, Trial);
         High := Array_Attribute_Term
           (Interval.As_Attribute_Ref.F_Prefix, "last", Node, Trial);
      elsif Interval.Kind in Libadalang.Common.Ada_Identifier
                           | Libadalang.Common.Ada_Dotted_Name
        and then not Libadalang.Analysis.Is_Null
          (Interval.As_Name.P_Referenced_Decl)
        and then Interval.As_Name.P_Referenced_Decl.Kind in
          Libadalang.Common.Ada_Base_Type_Decl
      then
         declare
            Bounds : constant Domain.Abstract_Range :=
              Eval.Type_Range
                (Interval.As_Name.P_Referenced_Decl.As_Base_Type_Decl,
                 Context.State);
         begin
            if Bounds.Has_Low and then Bounds.Has_High then
               Low := To_Unbounded_String (SMT_Integer (Bounds.Low));
               High := To_Unbounded_String (SMT_Integer (Bounds.High));
            end if;
         end;
      end if;
      if Trial.Supported and then Length (Low) > 0 and then Length (High) > 0
      then
         Context := Trial;
      else
         Low := Null_Unbounded_String;
         High := Null_Unbounded_String;
      end if;
   exception
      when Libadalang.Common.Property_Error =>
         Low := Null_Unbounded_String;
         High := Null_Unbounded_String;
   end Slice_Range_Terms;

   --  The term saying that every element of Prefix -- the element of an
   --  array at an index, a slice of one, or the whole of one -- has a
   --  value, the array being of an object with relaxed initialization
   --  whose value has contents of its initialization (Init_Contents): the
   --  element there, every element between the bounds. "" where Prefix is
   --  none of those, Context then as it was.
   function Elements_Initialized_Term
     (Prefix  : Libadalang.Analysis.Ada_Node'Class;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is
      Trial : Translation_Context := Context;
      Arr   : Libadalang.Analysis.Name;
      Token, First, Low, High, Index : Unbounded_String;
   begin
      if Prefix.Kind = Libadalang.Common.Ada_Call_Expr
        and then Prefix.As_Call_Expr.P_Kind in Libadalang.Common.Array_Index
                                             | Libadalang.Common.Array_Slice
      then
         Arr := Prefix.As_Call_Expr.F_Name;
      elsif Prefix.Kind in Libadalang.Common.Ada_Identifier
                         | Libadalang.Common.Ada_Dotted_Name
      then
         Arr := Prefix.As_Name;
      else
         return Null_Unbounded_String;
      end if;
      Relaxed_Array_Value (Arr, Node, Trial, Token, First);
      if Length (Token) = 0 then
         return Null_Unbounded_String;
      end if;

      if Prefix.Kind = Libadalang.Common.Ada_Call_Expr
        and then Prefix.As_Call_Expr.P_Kind = Libadalang.Common.Array_Index
      then
         declare
            Call  : constant Libadalang.Analysis.Call_Expr :=
              Prefix.As_Call_Expr;
            Value : constant Libadalang.Analysis.Expr :=
              (if Call.F_Suffix.Kind = Libadalang.Common.Ada_Assoc_List
                 and then Call.F_Suffix.Children_Count = 1
               then Single_Actual_Expr (Call.F_Suffix)
               else Libadalang.Analysis.No_Expr);
         begin
            if Libadalang.Analysis.Is_Null (Value)
              or else not Expression_Sort (Value).Supported
              or else Expression_Sort (Value).Sort not in
                Integer_Sort | Enum_Sort
            then
               return Null_Unbounded_String;
            end if;
            Index := Integer_Term (Value, Trial);
            if not Trial.Supported or else Length (Index) = 0 then
               return Null_Unbounded_String;
            end if;
            Context := Trial;
            return To_Unbounded_String
              ("(select " &
               Init_Contents_Term (To_String (Token), To_String (First)) &
               " " & To_String (Index) & ")");
         end;
      elsif Prefix.Kind = Libadalang.Common.Ada_Call_Expr then
         Slice_Range_Terms
           (Prefix.As_Call_Expr.F_Suffix, Node, Trial, Low, High);
      else
         Low := First;
         High := Array_Attribute_Term (Arr, "last", Node, Trial);
      end if;
      if not Trial.Supported or else Length (Low) = 0
        or else Length (High) = 0
      then
         return Null_Unbounded_String;
      end if;
      Context := Trial;
      declare
         Bound : constant String :=
           Root_Name
             (Plain_Key (Libadalang.Analysis.Ada_Node (Node)), "q");
      begin
         return To_Unbounded_String
           ("(forall ((" & Bound & " Int)) (=> (and (<= " & To_String (Low) &
            " " & Bound & ") (<= " & Bound & " " & To_String (High) &
            ")) (select " &
            Init_Contents_Term (To_String (Token), To_String (First)) & " " &
            Bound & ")))");
      end;
   exception
      when Libadalang.Common.Property_Error =>
         return Null_Unbounded_String;
   end Elements_Initialized_Term;

   --  X'Initialized: true where the object X is a part of (in the state
   --  as it is, through what a formal is bound to) has a value in every
   --  part, as the state itself holds it; otherwise, for elements of an
   --  array of an object with relaxed initialization, what the contents
   --  of its initialization say (Elements_Initialized_Term).
   function Initialized_Term
     (Node    : Libadalang.Analysis.Attribute_Ref;
      Context : in out Translation_Context) return Unbounded_String
   is
      Object : constant Libadalang.Analysis.Ada_Node :=
        (if Libadalang.Analysis.Is_Null (Node.F_Args)
            or else Node.F_Args.Children_Count = 0
         then Eval.Initialized_Prefix_Object (Node.F_Prefix)
         else Libadalang.Analysis.No_Ada_Node);
      Place  : constant Located_Object :=
        (if Libadalang.Analysis.Is_Null (Object) then Nowhere
         else Location (Object, Context));
   begin
      if Libadalang.Analysis.Is_Null (Place.Object)
        or else Is_Entry_Path (Place.Path)
        or else Is_Old_Path (Place.Path)
      then
         Mark_Unsupported (Context, Node, Unsupported_Attribute);
         return Null_Unbounded_String;
      elsif Domain.Stored_Initialization (Context.State, Place.Object) =
        Domain.Bool_True
      then
         return To_Unbounded_String ("true");
      end if;
      declare
         Term : constant Unbounded_String :=
           Elements_Initialized_Term (Node.F_Prefix, Node, Context);
      begin
         if Length (Term) > 0 then
            return Term;
         end if;
      end;
      Mark_Unsupported (Context, Node, Uninitialized_Object);
      return Null_Unbounded_String;
   end Initialized_Term;

   function Full_Boolean_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         Mark_Unsupported (Context, Node, Null_Expression);
         return Null_Unbounded_String;
      elsif Eval.Is_User_Operator (Node)
        and then (Libadalang.Analysis.Is_Null (Eval.Operator_Callee (Node))
                  or else not Eval.Operator_Callee (Node)
                                .P_Is_Predefined_Operator)
      then
         --  A call of the function that defines the operator (FP-116).
         if not Libadalang.Analysis.Is_Null (Eval.Operator_Callee (Node)) then
            return Call_Term (Operator_Name (Node), Context, Boolean_Sort);
         end if;
         Mark_Unsupported (Context, Node, Unsupported_Call);
         return Null_Unbounded_String;
      elsif not Libadalang.Analysis.Is_Null (Eval.Expanded_Name_Target (Node))
      then
         return Boolean_Term (Eval.Expanded_Name_Target (Node), Context);
      elsif Is_Parameterless_Call (Node) then
         return Call_Term (Node.As_Name, Context, Boolean_Sort);
      end if;

      if Node.Kind = Libadalang.Common.Ada_Identifier then
         declare
            Text : constant String :=
              Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                (Adalang_Analyzer.Ada_Text.Node_Text (Node));
            Key : Libadalang.Analysis.Ada_Node;
            Value : Domain.Abstract_Bool;
            Sort_Info : constant Sort_Resolution := Expression_Sort (Node);
         begin
            if not Sort_Info.Supported
              or else Sort_Info.Sort /= Boolean_Sort
            then
               Mark_Unsupported (Context, Node, Sort_Mismatch);
               return Null_Unbounded_String;
            elsif Eval.Is_Boolean_Literal (Node) then
               return To_Unbounded_String (Text);
            end if;
            Key := Referenced_Key (Node);
            Value := Domain.Flow_Bool_Lookup (Context.State, Key);
            if Domain.Flow_Initialization (Context.State, Key) /=
              Domain.Bool_True
              or else Domain.Flow_Lookup (Context.State, Key).Known
              or else Domain.Flow_Range_Lookup
                (Context.State, Key).Has_Low
              or else Domain.Flow_Range_Lookup
                (Context.State, Key).Has_High
            then
               Mark_Unsupported (Context, Node, Uninitialized_Object);
               return Null_Unbounded_String;
            elsif Value = Domain.Bool_True then
               return To_Unbounded_String ("true");
            elsif Value = Domain.Bool_False then
               return To_Unbounded_String ("false");
            else
               return To_Unbounded_String
                 (Symbol_For (Context, Plain_Key (Key), Boolean_Sort));
            end if;
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Paren_Expr then
         return Boolean_Term (Node.As_Paren_Expr.F_Expr, Context);
      elsif Node.Kind = Libadalang.Common.Ada_Call_Expr then
         declare
            Call : constant Libadalang.Analysis.Call_Expr := Node.As_Call_Expr;
         begin
            if Call.P_Kind = Libadalang.Common.Call then
               return Call_Term (Call, Context, Boolean_Sort);
            elsif Call.P_Kind = Libadalang.Common.Array_Index
              or else not Libadalang.Analysis.Is_Null
                            (Current_Instance_Array (Call, Context))
            then
               return Element_Term (Call, Context, Boolean_Sort);
            end if;
            Mark_Unsupported (Context, Node, Unsupported_Call);
            return Null_Unbounded_String;
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Quantified_Expr then
         declare
            Quant     : constant Libadalang.Analysis.Quantified_Expr :=
              Node.As_Quantified_Expr;
            Spec      : constant Libadalang.Analysis.For_Loop_Spec :=
              Quant.F_Loop_Spec;
            Iter_Expr : constant Libadalang.Analysis.Ada_Node :=
              Spec.F_Iter_Expr;
            --  The domain: a range written with its two bounds, the range
            --  of a one-dimensional array with an integer index, or a
            --  subtype whose bounds a declaration fixes (Find_Iteration_
            --  Domain), the positions of its values for an enumeration.
            Is_Range     : constant Boolean :=
              Iter_Expr.Kind = Libadalang.Common.Ada_Bin_Op
              and then Iter_Expr.As_Bin_Op.F_Op =
                Libadalang.Common.Ada_Op_Double_Dot;
            Array_Range  : constant Boolean :=
              Iter_Expr.Kind = Libadalang.Common.Ada_Attribute_Ref
              and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                (Adalang_Analyzer.Ada_Text.Node_Text
                   (Iter_Expr.As_Attribute_Ref.F_Attribute)) = "range"
              and then Iter_Expr.As_Attribute_Ref.F_Args.Children_Count = 0
              and then Iter_Expr.As_Attribute_Ref.F_Prefix.Kind in
                Libadalang.Common.Ada_Identifier
                  | Libadalang.Common.Ada_Dotted_Name
              and then not Libadalang.Analysis.Is_Null
                (Iter_Expr.As_Attribute_Ref.F_Prefix.P_Expression_Type)
              and then Iter_Expr.As_Attribute_Ref.F_Prefix.P_Expression_Type
                .P_Is_Array_Type
              and then Iter_Expr.As_Attribute_Ref.F_Prefix.P_Expression_Type
                .P_Index_Type (0).P_Is_Int_Type;
            Bounds       : Domain.Abstract_Range := Domain.Unknown_Range;
            Bound_Sort   : Scalar_Sort := Integer_Sort;
            --  The range written in "T range Low .. High", T an integer
            --  subtype without a predicate, whose bounds no declaration
            --  fixes: "Index_16 range 0 .. I - 1".
            Constrained  : Libadalang.Analysis.Bin_Op :=
              Libadalang.Analysis.No_Bin_Op;
            Written      : Libadalang.Analysis.Bin_Op :=
              Libadalang.Analysis.No_Bin_Op;
         begin
            if not Is_Range and then not Array_Range then
               Find_Iteration_Domain (Iter_Expr, Bounds, Bound_Sort);
               if not (Bounds.Has_Low and then Bounds.Has_High) then
                  Constrained := Constrained_Range (Iter_Expr);
               end if;
            end if;
            if Spec.F_Loop_Type /= Libadalang.Common.Ada_Iter_Type_In
              or else not Libadalang.Analysis.Is_Null (Spec.F_Iter_Filter)
              or else
                (not Is_Range and then not Array_Range
                 and then Libadalang.Analysis.Is_Null (Constrained)
                 and then not (Bounds.Has_Low and then Bounds.Has_High))
            then
               Mark_Unsupported (Context, Node, Unsupported_Quantifier);
               return Null_Unbounded_String;
            end if;
            if Is_Range then
               Written := Iter_Expr.As_Bin_Op;
            elsif not Libadalang.Analysis.Is_Null (Constrained) then
               Written := Constrained;
               Bound_Sort := Integer_Sort;
            end if;

            declare
               Low        : constant Unbounded_String :=
                 (if not Libadalang.Analysis.Is_Null (Written)
                  then Integer_Term (Written.F_Left, Context)
                  elsif Array_Range
                  then Array_Attribute_Term
                    (Iter_Expr.As_Attribute_Ref.F_Prefix, "first", Node,
                     Context)
                  else To_Unbounded_String (SMT_Integer (Bounds.Low)));
               High       : constant Unbounded_String :=
                 (if not Libadalang.Analysis.Is_Null (Written)
                  then Integer_Term (Written.F_Right, Context)
                  elsif Array_Range
                  then Array_Attribute_Term
                    (Iter_Expr.As_Attribute_Ref.F_Prefix, "last", Node,
                     Context)
                  else To_Unbounded_String (SMT_Integer (Bounds.High)));
               Bound_Key  : constant Libadalang.Analysis.Ada_Node :=
                 Libadalang.Analysis.Ada_Node (Spec.F_Var_Decl.F_Id);
               Bound_Name : constant String :=
                 Root_Name (Plain_Key (Bound_Key), "q");
               Child      : Translation_Context := Context;
            begin
               Child.Depth := Context.Depth + 1;
               Domain.Flow_Set_Initialized
                 (Child.State, Bound_Key, Domain.Bool_True);
               Set_Binding
                 (Child.Symbols,
                  (Key  => Plain_Key (Bound_Key),
                   Sort => Bound_Sort,
                   Term => To_Unbounded_String (Bound_Name)));

               declare
                  Body_Term : constant Unbounded_String :=
                    Boolean_Term (Quant.F_Expr, Child);
                  Range_Hyp : constant String :=
                    "(and (<= " & To_String (Low) & " " & Bound_Name &
                      ") (<= " & Bound_Name & " " & To_String (High) & "))";

                  --  A few values a declaration fixes, where the body has
                  --  no term with the parameter free -- "Cursors (F)"
                  --  given to a record formal: the body of each value,
                  --  the parameter that value, all of them for "for all",
                  --  one of them for "for some". The same for a finite
                  --  domain, as Took_Each takes an assumption.
                  function Expanded_Term return Unbounded_String is
                     Operator : constant String :=
                       (if Quant.F_Quantifier =
                          Libadalang.Common.Ada_Quantifier_All
                        then "and" else "or");
                     Result   : Unbounded_String;
                  begin
                     for Value in Bounds.Low .. Bounds.High loop
                        declare
                           Each : Translation_Context := Context;
                           Term : Unbounded_String;
                        begin
                           Each.Depth := Context.Depth + 1;
                           Each.Expanded := Context.Expanded + 1;
                           Domain.Flow_Havoc (Each.State, Bound_Key);
                           Domain.Flow_Set_Initialized
                             (Each.State, Bound_Key, Domain.Bool_True);
                           Set_Binding
                             (Each.Symbols,
                              (Key  => Plain_Key (Bound_Key),
                               Sort => Bound_Sort,
                               Term => To_Unbounded_String
                                 (SMT_Integer (Value))));
                           Term := Boolean_Term (Quant.F_Expr, Each);
                           --  What the body's terms say of themselves
                           --  holds: no parameter is left in them.
                           Copy_Failure (Context, Each);
                           Context.Symbols.Roots := Each.Symbols.Roots;
                           Context.Symbols.Assumptions :=
                             Each.Symbols.Assumptions;
                           Keep_Element_Links (Context, Each);
                           if not Context.Supported or else Length (Term) = 0
                           then
                              if Context.Supported then
                                 Mark_Unsupported
                                   (Context, Node, Unsupported_Quantifier);
                              end if;
                              return Null_Unbounded_String;
                           end if;
                           Result :=
                             (if Length (Result) = 0 then Term
                              else "(" & Operator & " " & Result & " " &
                                Term & ")");
                        end;
                     end loop;
                     return Result;
                  end Expanded_Term;
               begin
                  if (not Child.Supported or else Length (Body_Term) = 0)
                    and then not Is_Range and then not Array_Range
                    and then Libadalang.Analysis.Is_Null (Constrained)
                    and then Bounds.Has_Low and then Bounds.Has_High
                    and then Bounds.Low >= 0
                    and then Bounds.High - Bounds.Low < Max_Expanded_Values
                    and then not Spec.F_Has_Reverse
                    and then Context.Expanded < Max_Expanded_Depth
                  then
                     return Expanded_Term;
                  end if;

                  Copy_Failure (Context, Child);
                  Context.Symbols.Roots := Child.Symbols.Roots;
                  Keep_Element_Links (Context, Child);

                  case Quant.F_Quantifier is
                     when Libadalang.Common.Ada_Quantifier_All =>
                        return To_Unbounded_String
                          ("(forall ((" & Bound_Name & " Int)) (=> " &
                             Range_Hyp & " " & To_String (Body_Term) & "))");
                     when Libadalang.Common.Ada_Quantifier_Some =>
                        return To_Unbounded_String
                          ("(exists ((" & Bound_Name & " Int)) (and " &
                             Range_Hyp & " " & To_String (Body_Term) & "))");
                  end case;
               end;
            end;
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Un_Op then
         declare
            Expr : constant Libadalang.Analysis.Un_Op := Node.As_Un_Op;
         begin
            if Expr.F_Op = Libadalang.Common.Ada_Op_Not then
               return To_Unbounded_String
                 ("(not " & To_String
                    (Boolean_Term (Expr.F_Expr, Context)) & ")");
            end if;
            Mark_Unsupported (Context, Node, Unsupported_Operator);
            return Null_Unbounded_String;
         end;
      elsif Node.Kind in Libadalang.Common.Ada_Bin_Op_Range then
         declare
            Expr : constant Libadalang.Analysis.Bin_Op := Node.As_Bin_Op;
            Op   : constant Libadalang.Common.Ada_Node_Kind_Type := Expr.F_Op;
         begin
            case Op is
               when Libadalang.Common.Ada_Op_And
                  | Libadalang.Common.Ada_Op_And_Then =>
                  return Binary
                    ("and", Boolean_Term (Expr.F_Left, Context),
                     Boolean_Term (Expr.F_Right, Context));
               when Libadalang.Common.Ada_Op_Or
                  | Libadalang.Common.Ada_Op_Or_Else =>
                  return Binary
                    ("or", Boolean_Term (Expr.F_Left, Context),
                     Boolean_Term (Expr.F_Right, Context));
               when Libadalang.Common.Ada_Op_Xor =>
                  return Binary
                    ("xor", Boolean_Term (Expr.F_Left, Context),
                     Boolean_Term (Expr.F_Right, Context));
               when Libadalang.Common.Ada_Op_Lt =>
                  return Binary
                    ("<", Integer_Term (Expr.F_Left, Context),
                     Integer_Term (Expr.F_Right, Context));
               when Libadalang.Common.Ada_Op_Lte =>
                  return Binary
                    ("<=", Integer_Term (Expr.F_Left, Context),
                     Integer_Term (Expr.F_Right, Context));
               when Libadalang.Common.Ada_Op_Gt =>
                  return Binary
                    (">", Integer_Term (Expr.F_Left, Context),
                     Integer_Term (Expr.F_Right, Context));
               when Libadalang.Common.Ada_Op_Gte =>
                  return Binary
                    (">=", Integer_Term (Expr.F_Left, Context),
                     Integer_Term (Expr.F_Right, Context));
               when Libadalang.Common.Ada_Op_Eq
                  | Libadalang.Common.Ada_Op_Neq =>
                  --  An access value is a token, and null the one token
                  --  that is the same wherever it is written.
                  if Expr.F_Left.Kind = Libadalang.Common.Ada_Null_Literal
                    or else Expr.F_Right.Kind =
                      Libadalang.Common.Ada_Null_Literal
                  then
                     declare
                        Other : constant Libadalang.Analysis.Expr :=
                          (if Expr.F_Left.Kind =
                             Libadalang.Common.Ada_Null_Literal
                           then Expr.F_Right else Expr.F_Left);
                        Typ   : constant Libadalang.Analysis.Base_Type_Decl :=
                          Other.P_Expression_Type;
                        Token : Unbounded_String;
                     begin
                        if Other.Kind = Libadalang.Common.Ada_Null_Literal then
                           return To_Unbounded_String
                             (if Op = Libadalang.Common.Ada_Op_Eq
                              then "true" else "false");
                        elsif Libadalang.Analysis.Is_Null (Typ)
                          or else not Typ.P_Is_Access_Type
                        then
                           Mark_Unsupported
                             (Context, Node, Unsupported_Expression_Kind);
                           return Null_Unbounded_String;
                        end if;
                        Token := Opaque_Term (Other, Context);
                        if not Context.Supported or else Length (Token) = 0
                        then
                           return Null_Unbounded_String;
                        end if;
                        return To_Unbounded_String
                          ((if Op = Libadalang.Common.Ada_Op_Eq
                            then "(= " else "(distinct ") &
                           To_String (Token) & " 0)");
                     end;
                  end if;

                  --  Records: component by component.
                  declare
                     Typ : constant Libadalang.Analysis.Base_Type_Decl :=
                       Scalar_Record_Type (Expr.F_Left);
                  begin
                     if not Libadalang.Analysis.Is_Null (Typ) then
                        declare
                           Equality : constant Unbounded_String :=
                             Record_Equality_Term
                               (Expr.F_Left, Expr.F_Right, Typ, Node, Context);
                        begin
                           if not Context.Supported or else Length (Equality) = 0
                           then
                              return Null_Unbounded_String;
                           end if;
                           return
                             (if Op = Libadalang.Common.Ada_Op_Neq
                              then "(not " & Equality & ")" else Equality);
                        end;
                     end if;
                  end;

                  declare
                     Trial : Translation_Context := Context;
                     Left_Bool : constant Unbounded_String :=
                       Boolean_Term (Expr.F_Left, Trial);
                     Right_Bool : constant Unbounded_String :=
                       Boolean_Term (Expr.F_Right, Trial);
                     Equality : Unbounded_String;
                  begin
                     if Trial.Supported then
                        Context := Trial;
                        Equality := Binary ("=", Left_Bool, Right_Bool);
                     elsif Expression_Sort (Expr.F_Left).Supported
                       and then Expression_Sort (Expr.F_Left).Sort =
                                  Boolean_Sort
                     then
                        --  Booleans: what stopped their translation is
                        --  the reason, not the integer one.
                        Context := Trial;
                        return Null_Unbounded_String;
                     else
                        Equality := Binary
                          ("=", Integer_Term (Expr.F_Left, Context),
                           Integer_Term (Expr.F_Right, Context));
                     end if;
                     if Op = Libadalang.Common.Ada_Op_Neq then
                        return To_Unbounded_String
                          ("(not " & To_String (Equality) & ")");
                     else
                        return Equality;
                     end if;
                  end;
               when others =>
                  Mark_Unsupported (Context, Node, Unsupported_Operator);
                  return Null_Unbounded_String;
            end case;
         end;
      elsif Node.Kind = Libadalang.Common.Ada_Membership_Expr then
         --  Mirrors Flow_Eval's own Ada_Membership_Expr case: each
         --  alternative is either a range (Low .. High) or a single value,
         --  combined with "or", negated for "not in". Any one alternative
         --  this bridge cannot translate (a subtype-mark choice, e.g.) fails
         --  the whole expression rather than silently under-approximating
         --  the membership set, the same fail-fast-on-any-unhandled-shape
         --  discipline every other case in this file already follows.
         declare
            Expr      : constant Libadalang.Analysis.Membership_Expr :=
              Node.As_Membership_Expr;
            Composite : constant Unbounded_String :=
              Composite_Membership_Term (Expr, Context);
            Subject   : constant Unbounded_String :=
              (if Length (Composite) > 0 or else not Context.Supported
               then Null_Unbounded_String
               else Integer_Term (Expr.F_Expr, Context));
            Goal      : Unbounded_String;
         begin
            if Length (Composite) > 0 then
               return Composite;
            elsif not Context.Supported or else Length (Subject) = 0 then
               if Context.Failure_Reason = No_Unsupported_Reason then
                  Mark_Unsupported
                    (Context, Node, Unsupported_Expression_Kind);
               end if;
               return Null_Unbounded_String;
            end if;

            for I in 1 .. Expr.F_Membership_Exprs.Children_Count loop
               declare
                  Term : constant Unbounded_String :=
                    Choice_Term
                      (Expr.F_Membership_Exprs.Child (I), Subject, Context);
               begin
                  if not Context.Supported then
                     return Null_Unbounded_String;
                  end if;
                  Goal :=
                    (if Length (Goal) = 0 then Term
                     else To_Unbounded_String
                       ("(or " & To_String (Goal) & " " & To_String (Term) &
                          ")"));
               end;
            end loop;

            if Length (Goal) = 0 then
               Mark_Unsupported
                 (Context, Node, Unsupported_Expression_Kind);
               return Null_Unbounded_String;
            elsif Expr.F_Op = Libadalang.Common.Ada_Op_In then
               return Goal;
            else
               return To_Unbounded_String ("(not " & To_String (Goal) & ")");
            end if;
         end;
      elsif Node.Kind = Libadalang.Common.Ada_If_Expr then
         return If_Term (Node.As_If_Expr, Context, Boolean_Sort);
      elsif Node.Kind = Libadalang.Common.Ada_Case_Expr then
         return Case_Term (Node.As_Case_Expr, Context, Boolean_Sort);
      elsif Node.Kind = Libadalang.Common.Ada_Dotted_Name then
         return Component_Term (Node.As_Dotted_Name, Context, Boolean_Sort);
      elsif Node.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text
             (Node.As_Attribute_Ref.F_Attribute)) = "constrained"
        and then Node.As_Attribute_Ref.F_Args.Children_Count = 0
      then
         return Constrained_Term
           (Node.As_Attribute_Ref.F_Prefix, Node, Context);
      elsif Node.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text
             (Node.As_Attribute_Ref.F_Attribute)) = "old"
      then
         return Old_Term
           (Node.As_Attribute_Ref.F_Prefix, Node, Context, Boolean_Sort);
      elsif Is_Loop_Entry (Node) then
         return Entry_Term (Node, Context, Boolean_Sort);
      elsif Node.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text
             (Node.As_Attribute_Ref.F_Attribute)) = "initialized"
      then
         return Initialized_Term (Node.As_Attribute_Ref, Context);
      elsif Node.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text
             (Node.As_Attribute_Ref.F_Attribute)) = "result"
      then
         return Result_Term
           (Node.As_Attribute_Ref.F_Prefix, Node, Context, Boolean_Sort);
      end if;

      Mark_Unsupported (Context, Node, Unsupported_Expression_Kind);
      return Null_Unbounded_String;
   exception
      when others =>
         Mark_Unsupported (Context, Node, Translation_Error);
         return Null_Unbounded_String;
   end Full_Boolean_Term;

   function Boolean_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is (Within_Limit (Full_Boolean_Term (Node, Context), Node, Context));

   --  The formal the body of the expression function Decl is written
   --  with. A call that is resolved to a declaration the expression
   --  function completes gives the formals of that declaration, and the
   --  expression names those of the completion: what a formal is bound to
   --  has to be bound to the one the expression names, or it reads there as
   --  an object nothing is known of, and the same one at every call
   --  (FP-118).
   function Body_Formal
     (Decl   : Libadalang.Analysis.Expr_Function;
      Formal : Libadalang.Analysis.Defining_Name'Class)
      return Libadalang.Analysis.Ada_Node
   is
      Name : constant String :=
        Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text (Formal));
   begin
      for Param of Decl.F_Subp_Spec.P_Params loop
         for Id of Param.F_Ids loop
            if Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                 (Adalang_Analyzer.Ada_Text.Node_Text (Id)) = Name
            then
               return Libadalang.Analysis.Ada_Node (Id);
            end if;
         end loop;
      end loop;
      return Libadalang.Analysis.No_Ada_Node;
   end Body_Formal;

   function Formal_Count
     (Decl : Libadalang.Analysis.Expr_Function) return Natural
   is
      Result : Natural := 0;
   begin
      for Param of Decl.F_Subp_Spec.P_Params loop
         Result := Result + Param.F_Ids.Children_Count;
      end loop;
      return Result;
   end Formal_Count;

   --  The names of the formals of Spec, in order, each followed by a comma.
   function Formal_Names
     (Spec : Libadalang.Analysis.Base_Subp_Spec) return String
   is
      Result : Unbounded_String;
   begin
      for Param of Spec.P_Params loop
         for Id of Param.F_Ids loop
            Append
              (Result,
               Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                 (Adalang_Analyzer.Ada_Text.Node_Text (Id)) & ",");
         end loop;
      end loop;
      return To_String (Result);
   end Formal_Names;

   --  The subprogram a call of Decl runs: for a renaming-as-declaration
   --  ("function Fits (V : U64; Bits : Natural) return Boolean renames
   --  Fits_Into"), the one it renames, where the formals of both have the
   --  same names in the same order; Decl otherwise. The formals of a
   --  renaming stand for those of the renamed subprogram by position, and
   --  Body_Formal binds those of an expression function by name.
   function Renamed_Callee
     (Decl  : Libadalang.Analysis.Basic_Decl;
      Depth : Natural := 0) return Libadalang.Analysis.Basic_Decl
   is
      Target : Libadalang.Analysis.Basic_Decl;
   begin
      if Libadalang.Analysis.Is_Null (Decl)
        or else Decl.Kind /= Libadalang.Common.Ada_Subp_Renaming_Decl
        or else Depth >= 4
      then
         return Decl;
      end if;
      Target :=
        Decl.As_Subp_Renaming_Decl.F_Renames.F_Renamed_Object
          .P_Referenced_Decl;
      if Libadalang.Analysis.Is_Null (Target)
        or else Libadalang.Analysis.Is_Null (Target.P_Subp_Spec_Or_Null)
        or else Formal_Names
                  (Libadalang.Analysis.Base_Subp_Spec
                     (Decl.As_Subp_Renaming_Decl.F_Subp_Spec)) /=
                Formal_Names (Target.P_Subp_Spec_Or_Null)
      then
         return Decl;
      end if;
      return Renamed_Callee (Target, Depth + 1);
   exception
      when others =>
         return Decl;
   end Renamed_Callee;

   function Inlined_Call_Term
     (Call    : Libadalang.Analysis.Name'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Function_Name : constant Libadalang.Analysis.Name := Called_Name (Call);
      Operator_Call : constant Libadalang.Analysis.Ada_Node :=
        Operation (Call);
      Decl : Libadalang.Analysis.Basic_Decl :=
        (if Libadalang.Analysis.Is_Null (Operator_Call)
         then Function_Name.P_Referenced_Decl
         else Eval.Operator_Callee (Operator_Call));
   begin
      if Context.Depth >= Max_Inline_Depth
        or else Libadalang.Analysis.Is_Null (Decl)
        or else Function_Name.P_Is_Dispatching_Call
      then
         Context.Inlining_Path := Appended_Path (Context.Inlining_Path, Call);
         Mark_Unsupported
           (Context, Call,
            (if Context.Depth >= Max_Inline_Depth
             then Inline_Depth_Exceeded
             else Unsupported_Call));
         return Null_Unbounded_String;
      end if;

      Decl := Renamed_Callee (Decl);
      if Decl.Kind = Libadalang.Common.Ada_Subp_Decl then
         Decl := Libadalang.Analysis.Basic_Decl
           (Decl.As_Subp_Decl.P_Body_Part (Imprecise_Fallback => True));
      end if;

      if Libadalang.Analysis.Is_Null (Decl)
        or else Decl.Kind /= Libadalang.Common.Ada_Expr_Function
      then
         Context.Inlining_Path := Appended_Path (Context.Inlining_Path, Call);
         Mark_Unsupported
           (Context, Call, Callee_Not_Expression_Function);
         return Null_Unbounded_String;
      end if;

      declare
         Callee : Translation_Context := Context;
         Bound  : Natural := 0;
      begin
         Callee.Depth := Context.Depth + 1;
         Callee.Inlining_Path := Appended_Path (Context.Inlining_Path, Call);

         declare
            Failed : Boolean := False;

            procedure Bind
              (Formal : Libadalang.Analysis.Defining_Name'Class;
               Actual : Libadalang.Analysis.Expr'Class)
            is
               Named : constant Libadalang.Analysis.Ada_Node :=
                 Body_Formal (Decl.As_Expr_Function, Formal);
            begin
               if Formal_Is_Writable (Formal) then
                  Mark_Unsupported (Callee, Call, Writable_Formal);
                  Copy_Failure (Context, Callee);
                  Failed := True;
                  return;
               elsif Libadalang.Analysis.Is_Null (Named) then
                  Mark_Unsupported (Callee, Call, Unsupported_Call);
                  Copy_Failure (Context, Callee);
                  Failed := True;
                  return;
               end if;
               Bound := Bound + 1;

               if Formal_Is_Composite (Formal) then
                  --  A record or an array has no scalar SMT term of its
                  --  own. The formal stands for where the actual is -- an
                  --  object, or a part of one that its name settles -- so
                  --  that Formal.Field builds the same Symbol_Key as
                  --  Actual.Field in the caller.
                  declare
                     Place : constant Located_Object :=
                       (if May_Slide (Formal, Actual) then Nowhere
                        else Location (Actual, Context));
                  begin
                     if Libadalang.Analysis.Is_Null (Place.Object) then
                        Mark_Unsupported
                          (Callee, Actual, Record_Actual_Not_Object);
                        Copy_Failure (Context, Callee);
                        Failed := True;
                        return;
                     elsif Domain.Flow_Initialization
                       (Context.State, Place.Object) /= Domain.Bool_True
                     then
                        Mark_Unsupported
                          (Callee, Actual, Uninitialized_Object);
                        Copy_Failure (Context, Callee);
                        Failed := True;
                        return;
                     end if;
                     Set_Object_Binding (Callee, Named, Place);
                  end;
               elsif Is_Access_Expression (Actual) then
                  --  An access value is a token. The formal stands for
                  --  the object, or the part of one, the actual names, as
                  --  a composite formal does, so that what the caller
                  --  knows of that token is known of the formal; for
                  --  any other actual, for the token of its value.
                  declare
                     Place : constant Located_Object :=
                       Location (Actual, Context);
                     Token : Unbounded_String;
                  begin
                     if not Libadalang.Analysis.Is_Null (Place.Object)
                       and then Domain.Flow_Initialization
                         (Context.State, Place.Object) = Domain.Bool_True
                     then
                        Set_Object_Binding (Callee, Named, Place);
                     else
                        Token := Opaque_Term (Actual, Context);
                        if not Context.Supported or else Length (Token) = 0
                        then
                           Failed := True;
                           return;
                        end if;
                        Set_Binding
                          (Callee.Symbols,
                           (Key  => Part_Key
                              ((Object => Named,
                                Path   => Null_Unbounded_String)),
                            Sort => Opaque_Sort,
                            Term => Token));
                     end if;
                  end;
               else
                  declare
                     Formal_Sort_Info : constant Sort_Resolution :=
                       Formal_Sort (Formal);
                     Term : Unbounded_String;
                  begin
                     if not Formal_Sort_Info.Supported then
                        Mark_Unsupported
                          (Context, Actual, Unsupported_Expression_Kind);
                        Failed := True;
                        return;
                     end if;
                     case Formal_Sort_Info.Sort is
                        when Integer_Sort =>
                           Term := Integer_Term (Actual, Context);
                        when Boolean_Sort =>
                           Term := Boolean_Term (Actual, Context);
                        when Enum_Sort =>
                           Term := Integer_Term (Actual, Context);
                        when Opaque_Sort =>
                           --  Formal_Sort gives scalar sorts only.
                           Mark_Unsupported
                             (Context, Actual, Unsupported_Expression_Kind);
                           Failed := True;
                           return;
                     end case;

                     if not Context.Supported then
                        Failed := True;
                        return;
                     end if;

                     Set_Binding
                       (Callee.Symbols,
                        (Key  => Plain_Key (Named),
                         Sort => Formal_Sort_Info.Sort,
                         Term => Term));
                  end;
               end if;

               --  Scalar identifier translation and record dotted-name
               --  translation both require the formal to be initialized in
               --  the callee's scratch flow state.
               Domain.Flow_Set_Initialized
                 (Callee.State, Named, Domain.Bool_True);
            end Bind;
         begin
            if Libadalang.Analysis.Is_Null (Operator_Call) then
               for Pair of Function_Name.P_Call_Params loop
                  Bind (Libadalang.Analysis.Param (Pair),
                        Libadalang.Analysis.Actual (Pair));
                  exit when Failed;
               end loop;
            else
               --  The operands are the actuals, in the order of the
               --  formals of the function the operator calls.
               --  Each element gets its own conditional expression: GNAT
               --  15.1 rejects a conditional expression whose branches are
               --  aggregates of an anonymous array type.
               declare
                  Is_Unary : constant Boolean :=
                    Operator_Call.Kind = Libadalang.Common.Ada_Un_Op;
                  Operands : constant array (1 .. 2)
                    of Libadalang.Analysis.Expr :=
                      (1 => (if Is_Unary
                             then Operator_Call.As_Un_Op.F_Expr
                             else Operator_Call.As_Bin_Op.F_Left),
                       2 => (if Is_Unary
                             then Libadalang.Analysis.No_Expr
                             else Operator_Call.As_Bin_Op.F_Right));
                  Position : Positive := 1;
               begin
                  for Param of Decl.As_Expr_Function.F_Subp_Spec.P_Params loop
                     for Id of Param.F_Ids loop
                        if Position > 2
                          or else Libadalang.Analysis.Is_Null
                                    (Operands (Position))
                        then
                           Mark_Unsupported (Callee, Call, Unsupported_Call);
                           Copy_Failure (Context, Callee);
                           Failed := True;
                        else
                           Bind (Id, Operands (Position));
                        end if;
                        exit when Failed;
                        Position := Position + 1;
                     end loop;
                     exit when Failed;
                  end loop;
               end;
            end if;
            if Failed then
               return Null_Unbounded_String;
            end if;
         end;

         --  A formal the call leaves to its default is bound to nothing.
         if Bound /= Formal_Count (Decl.As_Expr_Function) then
            Mark_Unsupported (Callee, Call, Unsupported_Call);
            Copy_Failure (Context, Callee);
            return Null_Unbounded_String;
         end if;

         --  The actuals were translated in the caller's context: a symbol
         --  one of them is the first to use is declared there, and the
         --  declarations of the body are added to those, not put in their
         --  place.
         Callee.Symbols.Roots := Context.Symbols.Roots;

         declare
            Body_Expr : constant Libadalang.Analysis.Expr :=
              Decl.As_Expr_Function.F_Expr;
            Result    : Unbounded_String;
         begin
            case Sort is
               when Integer_Sort =>
                  Result := Integer_Term (Body_Expr, Callee);
               when Boolean_Sort =>
                  Result := Boolean_Term (Body_Expr, Callee);
               when Enum_Sort | Opaque_Sort =>
                  --  Inlined_Call_Term is only ever called with the Sort of
                  --  an Integer_Term/Boolean_Term call site (line ~486,
                  --  ~748 below), never Enum_Sort; kept exhaustive for
                  --  Scalar_Sort's sake. Callee.Supported (not
                  --  Context.Supported) is the one that actually reaches
                  --  the caller, via the unconditional assignment just
                  --  below.
                  Mark_Unsupported (Callee, Call, Sort_Mismatch);
                  Result := Null_Unbounded_String;
            end case;

            Copy_Failure (Context, Callee);
            Context.Symbols.Roots := Callee.Symbols.Roots;
            Keep_Element_Links (Context, Callee);
            return Result;
         end;
      end;
   end Inlined_Call_Term;

   ------------------------------------------------------------------
   --  Function terms
   ------------------------------------------------------------------

   Function_Of_Arguments : Function_Oracle := null;

   procedure Set_Function_Oracle (Oracle : Function_Oracle) is
   begin
      Function_Of_Arguments := Oracle;
   end Set_Function_Oracle;

   Assumed_Function : Function_Oracle := null;

   procedure Set_Assumed_Function_Oracle (Oracle : Function_Oracle) is
   begin
      Assumed_Function := Oracle;
   end Set_Assumed_Function_Oracle;

   Result_Contract : Result_Contract_Oracle := null;

   procedure Set_Result_Contract_Oracle (Oracle : Result_Contract_Oracle) is
   begin
      Result_Contract := Oracle;
   end Set_Result_Contract_Oracle;

   --  The function symbols of the calls Assumed_Function answers for.
   package Symbol_Sets is new Ada.Containers.Indefinite_Hashed_Sets
     (Element_Type        => String,
      Hash                => Ada.Strings.Hash,
      Equivalent_Elements => "=");
   Assumed_Symbols : Symbol_Sets.Set;

   function Mentions_Assumed_Function (Formula : String) return Boolean is
   begin
      for Symbol of Assumed_Symbols loop
         if Ada.Strings.Fixed.Index (Formula, Symbol) > 0 then
            return True;
         end if;
      end loop;
      return False;
   end Mentions_Assumed_Function;

   --  The key under which the value of a whole object that is not a
   --  scalar is kept. Its component is the object itself, which no record
   --  component is, so that it meets neither the object's scalar
   --  components nor the bound symbols of an array, all keyed by the
   --  object.
   function Value_Key
     (Object : Libadalang.Analysis.Ada_Node) return Symbol_Key
   is (Object => Object, Component => Object, Path => Null_Unbounded_String);

   --  True for the type of a value that can stand as a token: not one of
   --  the scalar sorts, which have terms of their own, not a task or a
   --  protected type, whose state other tasks change, and not volatile.
   function Is_Opaque_Type
     (Typ : Libadalang.Analysis.Base_Type_Decl'Class) return Boolean
   is
      function Marked (Name : String) return Boolean is
        (Typ.P_Has_Aspect
           (Langkit_Support.Text.To_Unbounded_Text
              (Langkit_Support.Text.To_Text (Name))));
   begin
      if Libadalang.Analysis.Is_Null (Typ) or else Type_Sort (Typ).Supported
      then
         return False;
      end if;

      declare
         Full : constant Libadalang.Analysis.Base_Type_Decl :=
           Typ.P_Full_View;
      begin
         if Typ.Kind in Libadalang.Common.Ada_Task_Type_Decl_Range
                      | Libadalang.Common.Ada_Protected_Type_Decl
           or else
             (not Libadalang.Analysis.Is_Null (Full)
              and then Full.Kind in
                Libadalang.Common.Ada_Task_Type_Decl_Range
                  | Libadalang.Common.Ada_Protected_Type_Decl)
         then
            return False;
         end if;
      end;
      return not (Marked ("Volatile") or else Marked ("Atomic")
                  or else Marked ("Volatile_Full_Access"));
   exception
      when others =>
         return False;
   end Is_Opaque_Type;

   --  The name of the function symbol for the declaration whose defining
   --  name is Name: the place of that name, then Profile, which is the
   --  instantiations it was reached through -- one generic function is a
   --  different function in each instance -- a "!", and the sorts of the
   --  arguments and the result, from which Function_Declarations declares
   --  it.
   function Function_Symbol
     (Name    : Libadalang.Analysis.Ada_Node'Class;
      Profile : String) return String
   is
      File : Positive;
   begin
      Number_File (Name.Unit.Get_Filename, File);
      return "|f!" & File_Mark (File) & "!" &
        Natural_Image (Natural (Name.Sloc_Range.Start_Line)) & "!" &
        Natural_Image (Natural (Name.Sloc_Range.Start_Column)) &
        Profile & "|";
   end Function_Symbol;

   function Applied_Call_Term
     (Call    : Libadalang.Analysis.Name'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String;

   --  The token for the value of Node: a whole object, a component of
   --  one that is reached without a dereference, or the result of a
   --  function of its arguments.
   function Opaque_Term
     (Node    : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context) return Unbounded_String
   is
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         Mark_Unsupported (Context, Node, Null_Expression);
         return Null_Unbounded_String;
      elsif not Libadalang.Analysis.Is_Null (Eval.Expanded_Name_Target (Node))
      then
         return Opaque_Term (Eval.Expanded_Name_Target (Node), Context);
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_Paren_Expr =>
            return Opaque_Term (Node.As_Paren_Expr.F_Expr, Context);

         when Libadalang.Common.Ada_Identifier =>
            declare
               Decl : constant Libadalang.Analysis.Basic_Decl :=
                 Node.As_Name.P_Referenced_Decl;
            begin
               if Libadalang.Analysis.Is_Null (Decl)
                 or else Decl.Kind not in
                   Libadalang.Common.Ada_Object_Decl_Range
                     | Libadalang.Common.Ada_Param_Spec
                 or else not Is_Opaque_Type (Node.As_Expr.P_Expression_Type)
               then
                  Mark_Unsupported
                    (Context, Node, Unsupported_Expression_Kind);
                  return Null_Unbounded_String;
               end if;
               declare
                  Key : constant Symbol_Key :=
                    Part_Key (Resolved (Context, Referenced_Key (Node)));
               begin
                  Note_Access_Value (Key, Node);
                  return To_Unbounded_String
                    (Symbol_For (Context, Key, Opaque_Sort));
               end;
            end;

         when Libadalang.Common.Ada_Call_Expr =>
            declare
               Typ : constant Libadalang.Analysis.Base_Type_Decl :=
                 Node.As_Expr.P_Expression_Type;
            begin
               --  A function that allocates returns another value each
               --  time it is called.
               if Node.As_Call_Expr.P_Kind /= Libadalang.Common.Call
                 or else Libadalang.Analysis.Is_Null (Typ)
                 or else Typ.P_Is_Access_Type
               then
                  Mark_Unsupported (Context, Node, Unsupported_Call);
                  return Null_Unbounded_String;
               end if;
               return Applied_Call_Term
                 (Node.As_Call_Expr, Context, Opaque_Sort);
            end;

         when Libadalang.Common.Ada_Dotted_Name =>
            declare
               Dotted : constant Libadalang.Analysis.Dotted_Name :=
                 Node.As_Dotted_Name;
               Field  : constant Libadalang.Analysis.Ada_Node :=
                 (if Dotted.F_Suffix.Kind = Libadalang.Common.Ada_Identifier
                  then Referenced_Key (Dotted.F_Suffix)
                  else Libadalang.Analysis.No_Ada_Node);
               Prefix_Type : constant Libadalang.Analysis.Base_Type_Decl :=
                 Dotted.F_Prefix.P_Expression_Type;
            begin
               if Libadalang.Analysis.Is_Null (Field)
                 or else Field.Kind /= Libadalang.Common.Ada_Defining_Name
                 or else Field.As_Defining_Name.P_Basic_Decl.Kind not in
                   Libadalang.Common.Ada_Component_Decl
                     | Libadalang.Common.Ada_Discriminant_Spec
                 or else Libadalang.Analysis.Is_Null (Prefix_Type)
                 or else Prefix_Type.P_Is_Access_Type
                 or else not Is_Opaque_Type (Node.As_Expr.P_Expression_Type)
               then
                  Mark_Unsupported
                    (Context, Node, Unsupported_Expression_Kind);
                  return Null_Unbounded_String;
               end if;

               --  A part of an object the name settles is the value of
               --  that part, as a formal bound to it is: "S.Ptr" in a
               --  function called with "Ctx.P.Slots" is "Ctx.P.Slots.Ptr".
               declare
                  Place : constant Located_Object := Location (Node, Context);
               begin
                  if not Libadalang.Analysis.Is_Null (Place.Object)
                    and then Initialized_At (Context, Place)
                  then
                     Note_Access_Value (Part_Key (Place), Node);
                     return To_Unbounded_String
                       (Symbol_For (Context, Part_Key (Place), Opaque_Sort));
                  end if;
               end;

               declare
                  Prefix : constant Unbounded_String :=
                    Opaque_Term (Dotted.F_Prefix, Context);
               begin
                  if not Context.Supported or else Length (Prefix) = 0 then
                     return Null_Unbounded_String;
                  end if;
                  --  A component is a function of the object it is in.
                  return To_Unbounded_String
                    ("(" & Function_Symbol (Field, "!1O>O") & " " &
                     To_String (Prefix) & ")");
               end;
            end;

         when Libadalang.Common.Ada_Attribute_Ref =>
            if Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                 (Adalang_Analyzer.Ada_Text.Node_Text
                    (Node.As_Attribute_Ref.F_Attribute)) = "old"
            then
               return Old_Term
                 (Node.As_Attribute_Ref.F_Prefix, Node, Context, Opaque_Sort);
            elsif Is_Loop_Entry (Node) then
               return Entry_Term (Node, Context, Opaque_Sort);
            end if;
            Mark_Unsupported (Context, Node, Unsupported_Expression_Kind);
            return Null_Unbounded_String;

         when others =>
            Mark_Unsupported (Context, Node, Unsupported_Expression_Kind);
            return Null_Unbounded_String;
      end case;
   exception
      when others =>
         Mark_Unsupported (Context, Node, Translation_Error);
         return Null_Unbounded_String;
   end Opaque_Term;

   function Applied_Call_Term
     (Call    : Libadalang.Analysis.Name'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Max_Formals : constant := 16;

      Result_Sort : constant Sort_Resolution := Expression_Sort (Call);
      Decl        : Libadalang.Analysis.Basic_Decl;
      Canonical   : Libadalang.Analysis.Basic_Decl;
      Formals     : array (1 .. Max_Formals) of Unbounded_String;
      Terms       : array (1 .. Max_Formals) of Unbounded_String;
      Letters     : String (1 .. Max_Formals) := (others => ' ');
      Count       : Natural := 0;
      Instances   : Unbounded_String;
      Signature   : Unbounded_String;
      Arguments   : Unbounded_String;
      Function_Name : constant Libadalang.Analysis.Name := Called_Name (Call);
   begin
      if Function_Of_Arguments = null
        or else Function_Name.P_Is_Dispatching_Call
        or else not Function_Of_Arguments (Function_Name)
        or else
          (case Sort is
              when Integer_Sort | Enum_Sort =>
                not Result_Sort.Supported
                or else Result_Sort.Sort not in Integer_Sort | Enum_Sort,
              when Boolean_Sort =>
                not Result_Sort.Supported
                or else Result_Sort.Sort /= Boolean_Sort,
              when Opaque_Sort =>
                not Is_Opaque_Type (Call.P_Expression_Type))
      then
         Mark_Unsupported (Context, Call, Unsupported_Call);
         return Null_Unbounded_String;
      end if;

      Decl := Function_Name.P_Referenced_Decl;
      Canonical := Decl.P_Canonical_Part;
      for Instance of Decl.P_Generic_Instantiations loop
         declare
            File : Positive;
         begin
            Number_File (Instance.Unit.Get_Filename, File);
            Append
              (Instances,
               "@" & File_Mark (File) & "." &
               Natural_Image (Natural (Instance.Sloc_Range.Start_Line)) & "." &
               Natural_Image (Natural (Instance.Sloc_Range.Start_Column)));
         end;
      end loop;

      for Param of Canonical.P_Subp_Spec_Or_Null.P_Params loop
         for Id of Param.F_Ids loop
            if Count = Max_Formals then
               Mark_Unsupported (Context, Call, Unsupported_Call);
               return Null_Unbounded_String;
            end if;
            Count := Count + 1;
            Formals (Count) := To_Unbounded_String
              (Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                 (Adalang_Analyzer.Ada_Text.Node_Text (Id)));
         end loop;
      end loop;

      for Pair of Function_Name.P_Call_Params loop
         declare
            Formal : constant Libadalang.Analysis.Defining_Name'Class :=
              Libadalang.Analysis.Param (Pair);
            Actual : constant Libadalang.Analysis.Expr'Class :=
              Libadalang.Analysis.Actual (Pair);
            Name   : constant String :=
              Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                (Adalang_Analyzer.Ada_Text.Node_Text (Formal));
            Formal_Sort_Info : constant Sort_Resolution :=
              Formal_Sort (Formal);
            Position : Natural := 0;
         begin
            for Index in 1 .. Count loop
               if To_String (Formals (Index)) = Name then
                  Position := Index;
               end if;
            end loop;
            if Position = 0
              or else Letters (Position) /= ' '
              or else Formal_Is_Writable (Formal)
            then
               Mark_Unsupported (Context, Call, Unsupported_Call);
               return Null_Unbounded_String;
            end if;

            if not Formal_Sort_Info.Supported then
               Terms (Position) := Opaque_Term (Actual, Context);
               Letters (Position) := 'O';
            elsif Formal_Sort_Info.Sort = Boolean_Sort then
               Terms (Position) := Boolean_Term (Actual, Context);
               Letters (Position) := 'B';
            else
               Terms (Position) := Integer_Term (Actual, Context);
               Letters (Position) := 'I';
            end if;
            if not Context.Supported or else Length (Terms (Position)) = 0
            then
               if Context.Supported then
                  Mark_Unsupported
                    (Context, Actual, Unsupported_Expression_Kind);
               end if;
               return Null_Unbounded_String;
            end if;
         end;
      end loop;

      --  A formal the call leaves to its default has no argument here,
      --  and the symbol says which ones were given.
      for Index in 1 .. Count loop
         if Letters (Index) /= ' ' then
            Append (Signature, Natural_Image (Index) & Letters (Index));
            Append (Arguments, " " & To_String (Terms (Index)));
         end if;
      end loop;
      Append
        (Signature,
         ">" & (case Sort is
                   when Boolean_Sort => 'B',
                   when Integer_Sort | Enum_Sort => 'I',
                   when Opaque_Sort => 'O'));

      declare
         Symbol : constant String :=
           Function_Symbol
             (Canonical.P_Defining_Name,
              To_String (Instances) & "!" & To_String (Signature));
      begin
         if Assumed_Function /= null
           and then Assumed_Function (Function_Name)
         then
            Assumed_Symbols.Include (Symbol);
         end if;
         if Length (Arguments) = 0 then
            return To_Unbounded_String (Symbol);
         end if;
         return To_Unbounded_String
           ("(" & Symbol & To_String (Arguments) & ")");
      end;
   exception
      when others =>
         Mark_Unsupported (Context, Call, Translation_Error);
         return Null_Unbounded_String;
   end Applied_Call_Term;

   --  What the postcondition of the function Call calls says of Term, the
   --  term of the call as a function of its arguments, added to the
   --  assumptions of Context: "(=> Pre C)" for each conjunct C of the
   --  postcondition, Pre the precondition ("true" without one), each
   --  formal standing for its actual and F'Result for Term. Under its
   --  precondition: where the call is not made, or made where the
   --  precondition fails, nothing of it is known ("X >= 0 and then F (X) =
   --  X"). Each formal is given an actual, a scalar its term in Context, a
   --  composite the object it names, as for a call under proof; otherwise
   --  nothing is assumed, nor where the precondition has no term. A
   --  conjunct that has no term, or names X'Old, which the state of the
   --  call would not give, is left out. The actuals are translated as
   --  Applied_Call_Term translated them, to the same terms.
   procedure Assume_Result_Contract
     (Call       : Libadalang.Analysis.Name'Class;
      Term       : Unbounded_String;
      Context    : in out Translation_Context;
      First_Term : Unbounded_String := Null_Unbounded_String;
      Last_Term  : Unbounded_String := Null_Unbounded_String)  --  adalang-analyzer: ignore Swappable_Parameters
   is
      --  An array result, whose bounds are First_Term and Last_Term: they
      --  stand for F'Result'First and F'Result'Last in the postcondition,
      --  and nothing for F'Result itself, of which a conjunct that reads
      --  it has no term and is left out.
      Bounds_Mode : constant Boolean := Length (First_Term) > 0;
      Max_Formals   : constant := 16;
      Function_Name : constant Libadalang.Analysis.Name := Called_Name (Call);
      Pre    : Libadalang.Analysis.Expr;
      Post   : Libadalang.Analysis.Expr;
      Part   : Libadalang.Analysis.Basic_Decl;
      Decl   : Libadalang.Analysis.Basic_Decl;
      Result_Sort : Sort_Resolution;
      type Bound_Kind is (Scalar, Composite);
      Named  : array (1 .. Max_Formals) of Libadalang.Analysis.Ada_Node;
      Twins  : array (1 .. Max_Formals) of Libadalang.Analysis.Ada_Node;
      Kinds  : array (1 .. Max_Formals) of Bound_Kind := (others => Scalar);
      Sorts  : array (1 .. Max_Formals) of Scalar_Sort :=
        (others => Integer_Sort);
      Terms  : array (1 .. Max_Formals) of Unbounded_String;
      Places : array (1 .. Max_Formals) of Located_Object;
      Count  : Natural := 0;

      --  The formal of Part that has the name of Formal, which a
      --  postcondition on Part names.
      function Twin_Of (Formal : Libadalang.Analysis.Ada_Node)
        return Libadalang.Analysis.Ada_Node
      is
         Name : constant String :=
           Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
             (Adalang_Analyzer.Ada_Text.Node_Text (Formal));
      begin
         if Libadalang.Analysis.Is_Null (Part)
           or else Libadalang.Analysis.Is_Null (Part.P_Subp_Spec_Or_Null)
         then
            return Libadalang.Analysis.No_Ada_Node;
         end if;
         for Param of Part.P_Subp_Spec_Or_Null.P_Params loop
            for Id of Param.F_Ids loop
               if Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                    (Adalang_Analyzer.Ada_Text.Node_Text (Id)) = Name
               then
                  return Libadalang.Analysis.Ada_Node (Id);
               end if;
            end loop;
         end loop;
         return Libadalang.Analysis.No_Ada_Node;
      end Twin_Of;

      --  True where E names X'Old or X'Loop_Entry.
      function Names_Earlier (E : Libadalang.Analysis.Ada_Node'Class)
        return Boolean
      is
      begin
         if Libadalang.Analysis.Is_Null (E) then
            return False;
         elsif E.Kind = Libadalang.Common.Ada_Attribute_Ref
           and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
             (Adalang_Analyzer.Ada_Text.Node_Text
                (E.As_Attribute_Ref.F_Attribute)) in "old" | "loop-entry"
         then
            return True;
         end if;
         for Index in 1 .. E.Children_Count loop
            if Names_Earlier (E.Child (Index)) then
               return True;
            end if;
         end loop;
         return False;
      end Names_Earlier;
   begin
      if Result_Contract = null
        or else Context.Depth >= Max_Inline_Depth
        or else Call.Kind not in Libadalang.Common.Ada_Expr
      then
         return;
      end if;
      Result_Sort := Expression_Sort (Call);
      if Bounds_Mode then
         if Length (Last_Term) = 0 then
            return;
         end if;
      elsif not Result_Sort.Supported or else Result_Sort.Sort = Opaque_Sort
      then
         return;
      end if;
      Result_Contract (Function_Name, Pre, Post, Part);
      if Libadalang.Analysis.Is_Null (Post) then
         return;
      end if;
      Decl := Function_Name.P_Referenced_Decl;
      if Libadalang.Analysis.Is_Null (Decl)
        or else Libadalang.Analysis.Is_Null (Decl.P_Subp_Spec_Or_Null)
      then
         return;
      end if;

      --  The actuals, in the caller's state.
      for Pair of Function_Name.P_Call_Params loop
         declare
            Formal : constant Libadalang.Analysis.Defining_Name'Class :=
              Libadalang.Analysis.Param (Pair);
            Actual : constant Libadalang.Analysis.Expr'Class :=
              Libadalang.Analysis.Actual (Pair);
         begin
            if Count = Max_Formals or else Formal_Is_Writable (Formal) then
               return;
            end if;
            Count := Count + 1;
            Named (Count) := Libadalang.Analysis.Ada_Node (Formal);
            Twins (Count) := Twin_Of (Named (Count));
            if Formal_Is_Composite (Formal) then
               Kinds (Count) := Composite;
               Places (Count) :=
                 (if May_Slide (Formal, Actual) then Nowhere
                  else Location (Actual, Context));
               if Libadalang.Analysis.Is_Null (Places (Count).Object)
                 or else Domain.Flow_Initialization
                   (Context.State, Places (Count).Object) /= Domain.Bool_True
               then
                  return;
               end if;
            else
               declare
                  Info  : constant Sort_Resolution := Formal_Sort (Formal);
                  Trial : Translation_Context := Context;
               begin
                  if not Info.Supported or else Info.Sort = Opaque_Sort then
                     return;
                  end if;
                  Sorts (Count) := Info.Sort;
                  Terms (Count) :=
                    (if Info.Sort = Boolean_Sort
                     then Boolean_Term (Actual, Trial)
                     else Integer_Term (Actual, Trial));
                  if not Trial.Supported or else Length (Terms (Count)) = 0
                  then
                     return;
                  end if;
                  Context := Trial;
               end;
            end if;
         end;
      end loop;

      --  Every formal is given an actual.
      declare
         Formals : Natural := 0;
      begin
         for Param of Decl.P_Subp_Spec_Or_Null.P_Params loop
            Formals := Formals + Param.F_Ids.Children_Count;
         end loop;
         if Formals /= Count then
            return;
         end if;
      end;

      declare
         Callee : Translation_Context := Context;
         Key    : constant Libadalang.Analysis.Ada_Node := Result_Key (Decl);
         Guard  : Unbounded_String := To_Unbounded_String ("true");
         Facts  : Assumption_Vectors.Vector;

         procedure Bind
           (Formal : Libadalang.Analysis.Ada_Node; Index : Positive) is
         begin
            if Libadalang.Analysis.Is_Null (Formal) then
               return;
            end if;
            if Kinds (Index) = Composite then
               Set_Object_Binding (Callee, Formal, Places (Index));
            else
               Set_Binding
                 (Callee.Symbols,
                  (Key => Plain_Key (Formal), Sort => Sorts (Index),
                   Term => Terms (Index)));
            end if;
            Domain.Flow_Set_Initialized
              (Callee.State, Formal, Domain.Bool_True);
         end Bind;

         procedure Each (E : Libadalang.Analysis.Expr) is
         begin
            if E.Kind = Libadalang.Common.Ada_Paren_Expr then
               Each (E.As_Paren_Expr.F_Expr);
            elsif E.Kind = Libadalang.Common.Ada_Bin_Op
              and then E.As_Bin_Op.F_Op.Kind in
                Libadalang.Common.Ada_Op_And | Libadalang.Common.Ada_Op_And_Then
              and then Expression_Sort (E).Supported
              and then Expression_Sort (E).Sort = Boolean_Sort
            then
               Each (E.As_Bin_Op.F_Left);
               Each (E.As_Bin_Op.F_Right);
            elsif not Names_Earlier (E) then
               declare
                  Trial : Translation_Context := Callee;
                  Fact  : constant Unbounded_String := Boolean_Term (E, Trial);
               begin
                  if Trial.Supported and then Length (Fact) > 0
                    and then To_String (Fact) /= "true"
                  then
                     Callee.Symbols.Roots := Trial.Symbols.Roots;
                     Facts.Append ("(=> " & Guard & " " & Fact & ")");
                  end if;
               end;
            end if;
         end Each;
      begin
         if Libadalang.Analysis.Is_Null (Key) then
            return;
         end if;
         Callee.Depth := Context.Depth + 1;
         for Index in 1 .. Count loop
            Bind (Named (Index), Index);
            if Twins (Index) /= Named (Index) then
               Bind (Twins (Index), Index);
            end if;
         end loop;
         if Bounds_Mode then
            Set_Binding
              (Callee.Symbols,
               (Key  => Result_Bound_Key (Key, Result_First_Path),
                Sort => Integer_Sort, Term => First_Term));
            Set_Binding
              (Callee.Symbols,
               (Key  => Result_Bound_Key (Key, Result_Last_Path),
                Sort => Integer_Sort, Term => Last_Term));
         else
            Set_Binding
              (Callee.Symbols,
               (Key => Plain_Key (Key), Sort => Result_Sort.Sort,
                Term => Term));
            Domain.Flow_Set_Initialized (Callee.State, Key, Domain.Bool_True);
         end if;

         if not Libadalang.Analysis.Is_Null (Pre) then
            declare
               Trial : Translation_Context := Callee;
            begin
               Guard := Boolean_Term (Pre, Trial);
               if not Trial.Supported or else Length (Guard) = 0 then
                  return;
               end if;
               Callee.Symbols.Roots := Trial.Symbols.Roots;
            end;
         end if;
         Each (Post);

         Context.Symbols.Roots := Callee.Symbols.Roots;
         Keep_Element_Links (Context, Callee);
         for Fact of Facts loop
            declare
               Known : Boolean := False;
            begin
               for Item of Context.Symbols.Assumptions loop
                  Known := Known or else Item = Fact;
               end loop;
               if not Known then
                  Context.Symbols.Assumptions.Append (Fact);
               end if;
            end;
         end loop;
      end;
   exception
      when others =>
         return;
   end Assume_Result_Contract;

   function Call_Term
     (Call    : Libadalang.Analysis.Name'Class;
      Context : in out Translation_Context;
      Sort    : Scalar_Sort) return Unbounded_String
   is
      Inlined : Translation_Context := Context;
      Result  : constant Unbounded_String :=
        Inlined_Call_Term (Call, Inlined, Sort);
   begin
      if Inlined.Supported and then Length (Result) > 0
        and then Call.Kind in Libadalang.Common.Ada_Op
      then
         --  The function symbol of an operator would be that of the
         --  declaration Libadalang resolves it to, which need not be the
         --  function it calls (Eval.Operator_Callee): the body alone.
         Context := Inlined;
         return Result;
      elsif Inlined.Supported and then Length (Result) > 0 then
         Context := Inlined;

         --  Where the call is also a function of its arguments, the
         --  function symbol has, for these arguments, the value its body
         --  has: said once, so that what is known of the call in one form
         --  -- a contract translated where the body could not be used --
         --  is known of it in the other.
         declare
            Applied : Translation_Context := Context;
            Term    : constant Unbounded_String :=
              Applied_Call_Term (Call, Applied, Sort);
            Link    : Unbounded_String;
            Linked  : Boolean := False;
         begin
            if Applied.Supported and then Length (Term) > 0
              and then Term /= Result
            then
               Link := "(= " & Term & " " & Result & ")";
               Context := Applied;
               for Item of Context.Symbols.Assumptions loop
                  Linked := Linked or else Item = Link;
               end loop;
               if not Linked then
                  Context.Symbols.Assumptions.Append (Link);
               end if;
            end if;
         end;
         return Result;
      elsif not Context.Supported then
         return Null_Unbounded_String;
      end if;

      declare
         Applied : Translation_Context := Context;
         Term    : constant Unbounded_String :=
           (if Call.Kind in Libadalang.Common.Ada_Op
            then Null_Unbounded_String
            else Applied_Call_Term (Call, Applied, Sort));
      begin
         if Applied.Supported and then Length (Term) > 0 then
            Context := Applied;
            Assume_Result_Contract (Call, Term, Context);
            return Term;
         end if;
      end;

      --  Neither: the reason reported is why the body could not be used.
      Context := Inlined;
      if Context.Supported then
         Mark_Unsupported (Context, Call, Unsupported_Call);
      end if;
      return Null_Unbounded_String;
   end Call_Term;

   --  The declarations of the function symbols Text uses, each read from
   --  the symbol itself: after its last "!", the position and the sort of
   --  each argument, then ">" and the sort of the result. Then those of the
   --  contents of arrays it reads.
   function Function_Declarations (Text : String) return String is
      function SMT_Sort (Letter : Character) return String is
        (if Letter = 'B' then "Bool" else "Int");

      Result : Unbounded_String;
      Index  : Natural := Text'First;
   begin
      while Index + 2 <= Text'Last loop
         if Text (Index .. Index + 2) = "|f!" then
            declare
               Stop : Natural := Index + 3;
               Mark : Natural := Index + 2;
            begin
               while Stop <= Text'Last and then Text (Stop) /= '|' loop
                  if Text (Stop) = '!' then
                     Mark := Stop;
                  end if;
                  Stop := Stop + 1;
               end loop;
               exit when Stop > Text'Last;

               declare
                  Symbol : constant String := Text (Index .. Stop);
                  Header : constant String :=
                    "(declare-fun " & Symbol & " (";
                  Sorts  : Unbounded_String;
                  Output : Character := 'I';
               begin
                  if Ada.Strings.Unbounded.Index (Result, Header) = 0 then
                     for Position in Mark + 1 .. Stop - 1 loop
                        if Text (Position) = '>' then
                           Output := Text (Position + 1);
                           exit;
                        elsif Text (Position) in 'I' | 'B' | 'O' then
                           Append
                             (Sorts,
                              (if Length (Sorts) = 0 then "" else " ") &
                              SMT_Sort (Text (Position)));
                        end if;
                     end loop;
                     Append
                       (Result,
                        Header & To_String (Sorts) & ") " &
                        SMT_Sort (Output) & ")" & ASCII.LF);
                  end if;
               end;
               Index := Stop + 1;
            end;
         else
            Index := Index + 1;
         end if;
      end loop;

      if Ada.Strings.Fixed.Index (Text, Integer_Contents) /= 0 then
         Append
           (Result,
            "(declare-fun " & Integer_Contents &
            " (Int Int) (Array Int Int))" & ASCII.LF);
      end if;
      if Ada.Strings.Fixed.Index (Text, Boolean_Contents) /= 0 then
         Append
           (Result,
            "(declare-fun " & Boolean_Contents &
            " (Int Int) (Array Int Bool))" & ASCII.LF);
      end if;
      if Ada.Strings.Fixed.Index (Text, Init_Contents) /= 0 then
         Append
           (Result,
            "(declare-fun " & Init_Contents &
            " (Int Int) (Array Int Bool))" & ASCII.LF);
      end if;
      return To_String (Result);
   end Function_Declarations;

   procedure Set_Binding
     (State : in out Symbolic_State;
      Item  : Symbolic_Binding)
   is
      Index : constant Natural := Binding_Index (State, Item.Key);
   begin
      if Index = 0 then
         State.Bindings.Append (Item);
      else
         State.Bindings.Replace_Element (Index, Item);
      end if;
   end Set_Binding;

   function Result_Key
     (Subprogram : Libadalang.Analysis.Basic_Decl'Class)
      return Libadalang.Analysis.Ada_Node
   is
   begin
      return Libadalang.Analysis.Ada_Node
        (Subprogram.P_Canonical_Part.P_Defining_Name);
   exception
      when others =>
         return Libadalang.Analysis.No_Ada_Node;
   end Result_Key;

   --  The first (Tag "vf") or the last ("vl") bound of the array value
   --  whose token is Token, of an array type whose first subtype is Typ's:
   --  a function of the token, one value having one pair of bounds. It is
   --  given only to the token of a call, a function of its arguments
   --  (Applied_Call_Term): two calls with the same arguments give the same
   --  value.
   function Value_Bound_Term
     (Typ   : Libadalang.Analysis.Base_Type_Decl;
      Token : Unbounded_String;
      Tag   : String) return Unbounded_String
   is
      Base : constant Libadalang.Analysis.Base_Type_Decl :=
        Typ.P_Base_Subtype;
   begin
      if Libadalang.Analysis.Is_Null (Base)
        or else Libadalang.Analysis.Is_Null (Base.P_Defining_Name)
      then
         return Null_Unbounded_String;
      end if;
      return To_Unbounded_String
        ("(" & Function_Symbol (Base.P_Defining_Name, "~" & Tag & "!1O>I") &
         " " & To_String (Token) & ")");
   exception
      when others =>
         return Null_Unbounded_String;
   end Value_Bound_Term;

   --  The terms of the two bounds of the value of Value, an array of one
   --  index whose nominal subtype is unconstrained, so that there is no
   --  applicable index constraint (RM 4.3.3(11)): an array object, a
   --  component or what an access value designates (Array_Attribute_Term);
   --  a slice L .. H or X'Range; a string literal or a positional aggregate,
   --  from the first value of the index subtype (RM 4.3.3(26)); a named
   --  aggregate whose choices are static, from the least to the greatest
   --  (RM 4.3.3(27)); a qualified expression or a conversion to an
   --  unconstrained subtype, of one of those (RM 4.6(38)); a call, its
   --  bounds functions of its value (Value_Bound_Term), of which the
   --  postcondition of the function is assumed (Assume_Result_Contract).
   --  Both empty, Context untouched, otherwise.
   procedure Value_Bound_Terms
     (Value   : Libadalang.Analysis.Expr'Class;
      Context : in out Translation_Context;
      First   : out Unbounded_String;
      Last    : out Unbounded_String)  --  adalang-analyzer: ignore Swappable_Parameters
   is
      V     : Libadalang.Analysis.Expr := Value.As_Expr;
      Trial : Translation_Context := Context;
      F, L  : Unbounded_String;

      function Unconstrained_Array
        (Typ : Libadalang.Analysis.Base_Type_Decl) return Boolean is
      begin
         return not Libadalang.Analysis.Is_Null (Typ)
           and then Typ.P_Is_Array_Type
           and then not Typ.P_Is_Access_Type
           and then not Typ.P_Is_Definite_Subtype (V)
           and then Libadalang.Analysis.Is_Null (Typ.P_Index_Type (1));
      exception
         when others =>
            return False;
      end Unconstrained_Array;

      --  The first value of the index subtype of the type of V.
      function Index_First return Unbounded_String is
         Typ   : constant Libadalang.Analysis.Base_Type_Decl :=
           V.P_Expression_Type;
         Index : Libadalang.Analysis.Base_Type_Decl;
         Within : Domain.Abstract_Range;
      begin
         if Libadalang.Analysis.Is_Null (Typ) or else not Typ.P_Is_Array_Type
         then
            return Null_Unbounded_String;
         end if;
         Index := Typ.P_Index_Type (0);
         if Libadalang.Analysis.Is_Null (Index) or else not Index.P_Is_Int_Type
         then
            return Null_Unbounded_String;
         end if;
         Within := Eval.Type_Range (Index, Domain.Empty_Flow_State);
         return (if Within.Has_Low
                 then To_Unbounded_String (SMT_Integer (Within.Low))
                 else Null_Unbounded_String);
      exception
         when others =>
            return Null_Unbounded_String;
      end Index_First;

      --  Low + Count - 1, Low a numeral.
      function Upper (Low : Unbounded_String; Count : Natural)
        return Unbounded_String is
        (To_Unbounded_String
           (SMT_Integer
              (Long_Long_Integer'Value (To_String (Low)) +
               Long_Long_Integer (Count) - 1)));

      function Static (E : Libadalang.Analysis.Expr) return Domain.Abstract_Int
      is
      begin
         if E.P_Is_Static_Expr then
            return Eval.Integer_Value (E, Domain.Empty_Flow_State);
         end if;
         return (Known => False, others => <>);
      exception
         when others =>
            return (Known => False, others => <>);
      end Static;
   begin
      First := Null_Unbounded_String;
      Last := Null_Unbounded_String;
      while V.Kind = Libadalang.Common.Ada_Paren_Expr loop
         V := V.As_Paren_Expr.F_Expr;
      end loop;

      case V.Kind is
         when Libadalang.Common.Ada_Qual_Expr =>
            if Unconstrained_Array
                 (V.As_Qual_Expr.F_Prefix.P_Referenced_Decl.As_Base_Type_Decl)
            then
               Value_Bound_Terms (V.As_Qual_Expr.F_Suffix, Context, First, Last);
            end if;
            return;

         when Libadalang.Common.Ada_String_Literal =>
            declare
               Text  : constant String :=
                 Adalang_Analyzer.Ada_Text.Node_Text (V);
               Count : Natural := 0;
               Index : Positive := Text'First + 1;
            begin
               while Index < Text'Last loop
                  Count := Count + 1;
                  Index := Index +
                    (if Text (Index) = '"' then 2 else 1);
               end loop;
               F := Index_First;
               if Length (F) > 0 then
                  L := Upper (F, Count);
               end if;
            end;

         when Libadalang.Common.Ada_Aggregate =>
            declare
               Assocs : constant Libadalang.Analysis.Assoc_List :=
                 V.As_Aggregate.F_Assocs;
               Count  : Natural := 0;
               Named  : Natural := 0;
               Low, High : Long_Long_Integer := 0;
               Bad    : Boolean := False;

               procedure Cover (Value : Long_Long_Integer) is
               begin
                  if Named = 0 then
                     Low := Value;
                     High := Value;
                  else
                     Low := Long_Long_Integer'Min (Low, Value);
                     High := Long_Long_Integer'Max (High, Value);
                  end if;
                  Named := Named + 1;
               end Cover;
            begin
               if Libadalang.Analysis.Is_Null (Assocs)
                 or else not Libadalang.Analysis.Is_Null
                               (V.As_Aggregate.F_Ancestor_Expr)
               then
                  return;
               end if;
               for Item of Assocs loop
                  if Item.Kind /= Libadalang.Common.Ada_Aggregate_Assoc then
                     Bad := True;
                  elsif Item.As_Aggregate_Assoc.F_Designators.Children_Count = 0
                  then
                     Count := Count + 1;
                  else
                     for Choice of Item.As_Aggregate_Assoc.F_Designators loop
                        if Choice.Kind = Libadalang.Common.Ada_Bin_Op
                          and then Choice.As_Bin_Op.F_Op.Kind =
                            Libadalang.Common.Ada_Op_Double_Dot
                        then
                           declare
                              A : constant Domain.Abstract_Int :=
                                Static (Choice.As_Bin_Op.F_Left);
                              B : constant Domain.Abstract_Int :=
                                Static (Choice.As_Bin_Op.F_Right);
                           begin
                              if not A.Known or else not B.Known
                                or else A.Value > B.Value
                              then
                                 Bad := True;
                              else
                                 Cover (A.Value);
                                 Cover (B.Value);
                              end if;
                           end;
                        elsif Choice.Kind in Libadalang.Common.Ada_Expr then
                           declare
                              A : constant Domain.Abstract_Int :=
                                Static (Choice.As_Expr);
                           begin
                              if A.Known then
                                 Cover (A.Value);
                              else
                                 Bad := True;
                              end if;
                           end;
                        else
                           Bad := True;
                        end if;
                     end loop;
                  end if;
               end loop;
               if Bad or else (Count > 0) = (Named > 0) then
                  return;
               elsif Count > 0 then
                  F := Index_First;
                  if Length (F) > 0 then
                     L := Upper (F, Count);
                  end if;
               else
                  F := To_Unbounded_String (SMT_Integer (Low));
                  L := To_Unbounded_String (SMT_Integer (High));
               end if;
            end;

         when Libadalang.Common.Ada_Call_Expr =>
            declare
               Call : constant Libadalang.Analysis.Call_Expr := V.As_Call_Expr;
            begin
               case Call.P_Kind is
                  when Libadalang.Common.Array_Slice =>
                     declare
                        Bounds : constant Libadalang.Analysis.Ada_Node :=
                          Call.F_Suffix.As_Ada_Node;
                     begin
                        if Bounds.Kind = Libadalang.Common.Ada_Bin_Op
                          and then Bounds.As_Bin_Op.F_Op.Kind =
                            Libadalang.Common.Ada_Op_Double_Dot
                        then
                           F := Integer_Term (Bounds.As_Bin_Op.F_Left, Trial);
                           if Trial.Supported then
                              L := Integer_Term
                                (Bounds.As_Bin_Op.F_Right, Trial);
                           end if;
                        elsif Bounds.Kind = Libadalang.Common.Ada_Attribute_Ref
                          and then Bounds.As_Attribute_Ref.F_Args
                                     .Children_Count = 0
                          and then Adalang_Analyzer.Text_Utils
                            .Normalize_Rule_Name
                              (Adalang_Analyzer.Ada_Text.Node_Text
                                 (Bounds.As_Attribute_Ref.F_Attribute)) =
                            "range"
                        then
                           F := Array_Attribute_Term
                             (Bounds.As_Attribute_Ref.F_Prefix, "first",
                              Bounds, Trial);
                           if Trial.Supported then
                              L := Array_Attribute_Term
                                (Bounds.As_Attribute_Ref.F_Prefix, "last",
                                 Bounds, Trial);
                           end if;
                        end if;
                     end;

                  when Libadalang.Common.Type_Conversion =>
                     if Unconstrained_Array
                          (Call.F_Name.P_Referenced_Decl.As_Base_Type_Decl)
                       and then Call.F_Suffix.Kind =
                         Libadalang.Common.Ada_Assoc_List
                       and then Call.F_Suffix.Children_Count = 1
                     then
                        Value_Bound_Terms
                          (Call.F_Suffix.Child (1).As_Param_Assoc.F_R_Expr,
                           Context, First, Last);
                     end if;
                     return;

                  when Libadalang.Common.Call =>
                     declare
                        Typ   : constant Libadalang.Analysis.Base_Type_Decl :=
                          V.P_Expression_Type;
                        Token : Unbounded_String;
                     begin
                        if Libadalang.Analysis.Is_Null (Typ)
                          or else not Typ.P_Is_Array_Type
                          or else Typ.P_Is_Access_Type
                          or else not Libadalang.Analysis.Is_Null
                                        (Typ.P_Index_Type (1))
                        then
                           return;
                        end if;
                        Token := Opaque_Term (V, Trial);
                        if not Trial.Supported or else Length (Token) = 0 then
                           return;
                        end if;
                        F := Value_Bound_Term (Typ, Token, "vf");
                        L := Value_Bound_Term (Typ, Token, "vl");
                        if Length (F) = 0 or else Length (L) = 0 then
                           return;
                        end if;
                        Assume_Result_Contract
                          (Call, Token, Trial, First_Term => F,
                           Last_Term => L);
                     end;

                  when others =>
                     return;
               end case;
            end;

         when Libadalang.Common.Ada_Identifier
            | Libadalang.Common.Ada_Dotted_Name
            | Libadalang.Common.Ada_Explicit_Deref
            | Libadalang.Common.Ada_Attribute_Ref =>
            if V.As_Name.P_Is_Call then
               return;
            end if;
            F := Array_Attribute_Term (V.As_Name, "first", V, Trial);
            if Trial.Supported and then Length (F) > 0 then
               L := Array_Attribute_Term (V.As_Name, "last", V, Trial);
            end if;

         when others =>
            return;
      end case;

      if Trial.Supported and then Length (F) > 0 and then Length (L) > 0 then
         Context := Trial;
         First := F;
         Last := L;
      end if;
   exception
      when others =>
         First := Null_Unbounded_String;
         Last := Null_Unbounded_String;
   end Value_Bound_Terms;

   function Assign_Result
     (State    : Symbolic_State;
      Function_Key : Libadalang.Analysis.Ada_Node;
      Value    : Libadalang.Analysis.Expr'Class;
      Flow     : Domain.Flow_State) return Symbolic_State
   is
      Context : Translation_Context :=
        (State => Flow, Symbols => State, Supported => State.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Sort_Info : constant Sort_Resolution := Expression_Sort (Value);
      Term      : Unbounded_String;

      --  True where the result subtype of the function is an unconstrained
      --  array subtype of one integer index: the bounds of the result are
      --  those of the value returned, which does not slide.
      function Unconstrained_Array_Result return Boolean is
         Decl : constant Libadalang.Analysis.Basic_Decl :=
           Function_Key.As_Defining_Name.P_Basic_Decl;
         Spec : constant Libadalang.Analysis.Base_Subp_Spec :=
           Decl.P_Subp_Spec_Or_Null;
         Typ  : Libadalang.Analysis.Base_Type_Decl;
      begin
         if Libadalang.Analysis.Is_Null (Spec)
           or else Libadalang.Analysis.Is_Null (Spec.P_Returns)
         then
            return False;
         end if;
         Typ := Spec.P_Returns.P_Designated_Type_Decl;
         return not Libadalang.Analysis.Is_Null (Typ)
           and then Typ.P_Is_Array_Type
           and then not Typ.P_Is_Access_Type
           and then not Typ.P_Is_Definite_Subtype (Function_Key)
           and then not Libadalang.Analysis.Is_Null (Typ.P_Index_Type (0))
           and then Typ.P_Index_Type (0).P_Is_Int_Type
           and then Libadalang.Analysis.Is_Null (Typ.P_Index_Type (1));
      exception
         when others =>
            return False;
      end Unconstrained_Array_Result;
   begin
      --  An array result: the bounds of the value returned are bound under
      --  the function's key (Result_Bound_Key), where F'Result'First and
      --  'Last are read (Array_Attribute_Term); nothing where that value has
      --  no bounds here.
      if not Libadalang.Analysis.Is_Null (Function_Key)
        and then not Libadalang.Analysis.Is_Null (Value)
        and then State.Supported
        and then Unconstrained_Array_Result
      then
         declare
            First, Last : Unbounded_String;
         begin
            Value_Bound_Terms (Value, Context, First, Last);
            if Length (First) = 0 or else Length (Last) = 0 then
               return State;
            end if;
            Set_Binding
              (Context.Symbols,
               (Key  => Result_Bound_Key (Function_Key, Result_First_Path),
                Sort => Integer_Sort, Term => First));
            Set_Binding
              (Context.Symbols,
               (Key  => Result_Bound_Key (Function_Key, Result_Last_Path),
                Sort => Integer_Sort, Term => Last));
            return Context.Symbols;
         end;
      end if;
      if Libadalang.Analysis.Is_Null (Function_Key)
        or else Libadalang.Analysis.Is_Null (Value)
        or else not State.Supported
        or else not Sort_Info.Supported
        or else Sort_Info.Sort = Opaque_Sort
      then
         return State;
      end if;
      Term :=
        (if Sort_Info.Sort = Boolean_Sort then Boolean_Term (Value, Context)
         else Integer_Term (Value, Context));
      if not Context.Supported or else Length (Term) = 0 then
         return State;
      end if;
      Set_Binding
        (Context.Symbols,
         (Key  => Plain_Key (Function_Key),
          Sort => Sort_Info.Sort,
          Term => Term));
      return Context.Symbols;
   exception
      when others =>
         return State;
   end Assign_Result;

   function Assign
     (State       : Symbolic_State;
      Destination : Libadalang.Analysis.Ada_Node;
      Value       : Libadalang.Analysis.Expr'Class;
      Flow        : Domain.Flow_State) return Symbolic_State
   is
      Context : Translation_Context :=
        (State => Flow, Symbols => State, Supported => State.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Sort_Info : constant Sort_Resolution := Expression_Sort (Value);
      Term      : Unbounded_String;
   begin
      --  An untracked destination is a write the symbolic state must not
      --  turn into a fact about the destination, and that may change what
      --  other names denote.
      if Libadalang.Analysis.Is_Null (Destination)
        or else Libadalang.Analysis.Is_Null (Value)
        or else Domain.Classify (Destination) /= Domain.Tracked
      then
         return Havoc;
      elsif State.Supported
        and then (Value.Kind = Libadalang.Common.Ada_Null_Literal
                  or else Is_Access_Expression (Value))
      then
         --  An access value: the destination holds its token, 0 for null
         --  (as "X /= null" is translated), a token of its own where the
         --  value has none, which nothing is known of. What is known of
         --  other objects stays.
         declare
            Key   : constant Symbol_Key :=
              Part_Key ((Object => Destination,
                         Path   => Null_Unbounded_String));
            Trial : Translation_Context := Context;
            Token : Unbounded_String :=
              (if Value.Kind = Libadalang.Common.Ada_Null_Literal
               then To_Unbounded_String ("0")
               else Opaque_Term (Value, Trial));
         begin
            if Trial.Supported and then Length (Token) > 0 then
               Context := Trial;
            else
               declare
                  Made : constant Symbol_Key :=
                    Plain_Key (Libadalang.Analysis.Ada_Node (Value));
               begin
                  Token := To_Unbounded_String (Root_Name (Made, "u"));
                  Add_Root
                    (Context.Symbols, To_String (Token), Made, Opaque_Sort,
                     Flow);
                  --  An allocator never gives null (Storage_Error is
                  --  raised instead).
                  if Value.Kind = Libadalang.Common.Ada_Allocator then
                     Context.Symbols.Assumptions.Append
                       ("(distinct " & Token & " 0)");
                  end if;
               end;
            end if;
            Note_Access_Value (Key, Value);
            Set_Binding
              (Context.Symbols,
               (Key => Key, Sort => Opaque_Sort, Term => Token));
            return Context.Symbols;
         end;
      elsif not Sort_Info.Supported then
         return Havoc;
      end if;

      case Sort_Info.Sort is
         when Boolean_Sort =>
            Term := Boolean_Term (Value, Context);
         when Integer_Sort | Enum_Sort =>
            Term := Integer_Term (Value, Context);
         when Opaque_Sort =>
            --  Expression_Sort gives scalar sorts only.
            return Havoc;
      end case;
      if not Context.Supported or else Length (Term) = 0 then
         --  The value has no term, but its sort is known: the destination
         --  now holds some value of that sort, which is all that needs
         --  saying. It gets a symbol of its own, named after the
         --  expression that produced it, and everything known about other
         --  objects stays. Nothing is known about the symbol itself; in
         --  particular it is not the destination's previous value, which
         --  earlier facts may still mention under the old term.
         if not State.Supported or else Sort_Info.Sort = Boolean_Sort then
            return Havoc;
         end if;
         declare
            Result : Symbolic_State := State;
            Key    : constant Symbol_Key :=
              Plain_Key (Libadalang.Analysis.Ada_Node (Value));
            Name   : constant String := Root_Name (Key, "u");
         begin
            Add_Root (Result, Name, Key, Sort_Info.Sort, Flow);
            Set_Binding
              (Result,
               (Key  => Plain_Key (Destination),
                Sort => Sort_Info.Sort,
                Term => To_Unbounded_String (Name)));
            return Result;
         end;
      end if;
      Set_Binding
        (Context.Symbols,
         (Key => Plain_Key (Destination), Sort => Sort_Info.Sort, Term => Term));
      return Context.Symbols;
   exception
      when others =>
         return Havoc;
   end Assign;

   ------------------------------------------------------------------
   --  Conditions taken part by part
   ------------------------------------------------------------------

   package Node_Vectors is new Ada.Containers.Vectors
     (Index_Type   => Positive,
      Element_Type => Libadalang.Analysis.Ada_Node,
      "="          => Libadalang.Analysis."=");

   --  Within the declaration of a record type a component is named alone
   --  ("Rate > Min_Padding_Bits"), and is then the component of the
   --  current instance: the names in Node that are such a name, not the
   --  selector of a selected component.
   procedure Collect_Named_Components
     (Node  : Libadalang.Analysis.Ada_Node'Class;
      Found : in out Node_Vectors.Vector)
   is
      Field : Libadalang.Analysis.Ada_Node;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return;
      elsif Node.Kind = Libadalang.Common.Ada_Dotted_Name then
         Collect_Named_Components (Node.As_Dotted_Name.F_Prefix, Found);
         return;
      elsif Node.Kind = Libadalang.Common.Ada_Identifier then
         Field := Referenced_Key (Node);
         if not Libadalang.Analysis.Is_Null (Field)
           and then Field.Kind = Libadalang.Common.Ada_Defining_Name
           and then Field.As_Defining_Name.P_Basic_Decl.Kind in
             Libadalang.Common.Ada_Component_Decl
               | Libadalang.Common.Ada_Discriminant_Spec
         then
            Found.Append (Libadalang.Analysis.Ada_Node (Node));
         end if;
         return;
      end if;
      for Index in 1 .. Node.Children_Count loop
         Collect_Named_Components (Node.Child (Index), Found);
      end loop;
   end Collect_Named_Components;

   --  Where the component Name names alone (Collect_Named_Components) is,
   --  of the object at Place.
   function Named_Component_Place
     (Name  : Libadalang.Analysis.Ada_Node;
      Place : Located_Object) return Located_Object
   is ((Object => Place.Object,
        Path   =>
          Place.Path & "." &
          Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
            (Adalang_Analyzer.Ada_Text.Node_Text (Referenced_Key (Name)))));

   --  The term for the component Name names alone (Collect_Named_Components)
   --  of the object at Place; empty when its type is not a scalar one.
   function Named_Component_Term
     (Name    : Libadalang.Analysis.Ada_Node;
      Place   : Located_Object;
      Context : in out Translation_Context;
      Sort    : out Scalar_Sort) return Unbounded_String
   is
      Sort_Info : constant Sort_Resolution := Expression_Sort (Name);
   begin
      Sort := (if Sort_Info.Supported then Sort_Info.Sort else Opaque_Sort);
      if Sort = Opaque_Sort then
         return Null_Unbounded_String;
      end if;
      return To_Unbounded_String
        (Symbol_For
           (Context,
            (Object => Place.Object, Component => Referenced_Key (Name),
             Path   => Place.Path),
            Sort_Info.Sort,
            (if Sort_Info.Sort = Enum_Sort then Enum_Variable_Bounds (Name)
             else Domain.Unknown_Range)));
   end Named_Component_Term;

   --  "X in T" where X is a record or an array object and T a type or a
   --  subtype of X's own type that adds predicates and no constraint: the
   --  membership is then that each predicate of T, and of the subtypes T
   --  is declared from, holds of X (RM 4.5.2(29/4)); each is read as
   --  Decide_Predicate reads it, the name of the declaration carrying it
   --  standing for X. Only one choice, only a subtype chain without a
   --  constraint, not through a derivation, and only an X Location
   --  settles. Empty, and Context untouched, for any other membership;
   --  empty and Context unsupported when a predicate does not translate.
   function Composite_Membership_Term
     (Expr    : Libadalang.Analysis.Membership_Expr;
      Context : in out Translation_Context) return Unbounded_String
   is
      Max_Steps  : constant := 8;
      Choice     : Libadalang.Analysis.Ada_Node;
      Decl       : Libadalang.Analysis.Basic_Decl;
      Current    : Libadalang.Analysis.Base_Type_Decl;
      Subject    : Libadalang.Analysis.Base_Type_Decl;
      Predicates : Node_Vectors.Vector;
      Place      : Located_Object;
      Goal       : Unbounded_String;

      procedure Add
        (Part   : Libadalang.Analysis.Basic_Decl'Class;
         Aspect : String)
      is
         Found : constant Libadalang.Analysis.Expr :=
           Part.P_Get_Aspect_Spec_Expr
             (Langkit_Support.Text.To_Unbounded_Text
                (Langkit_Support.Text.To_Text (Aspect)));
      begin
         if not Libadalang.Analysis.Is_Null (Found)
           and then not Predicates.Contains
                          (Libadalang.Analysis.Ada_Node (Found))
         then
            Predicates.Append (Libadalang.Analysis.Ada_Node (Found));
         end if;
      end Add;

      --  The type a subtype chain ends at, through subtypes only; null
      --  when a step adds a constraint and Strict is set, or the chain
      --  is longer than Max_Steps.
      function Chain_End
        (Start  : Libadalang.Analysis.Base_Type_Decl;
         Strict : Boolean;
         Collect : Boolean)  --  adalang-analyzer: ignore Swappable_Parameters
         return Libadalang.Analysis.Base_Type_Decl
      is
         Step_Decl : Libadalang.Analysis.Base_Type_Decl := Start;
      begin
         for Step in 1 .. Max_Steps loop
            if Libadalang.Analysis.Is_Null (Step_Decl) then
               return Libadalang.Analysis.No_Base_Type_Decl;
            end if;
            if Collect then
               for Part of Step_Decl.P_All_Parts loop
                  Add (Part, "Dynamic_Predicate");
                  Add (Part, "Static_Predicate");
                  Add (Part, "Predicate");
               end loop;
            end if;
            if Step_Decl.Kind /= Libadalang.Common.Ada_Subtype_Decl then
               return Step_Decl;
            elsif Strict
              and then not Libadalang.Analysis.Is_Null
                (Step_Decl.As_Subtype_Decl.F_Subtype.F_Constraint)
            then
               return Libadalang.Analysis.No_Base_Type_Decl;
            end if;
            Step_Decl :=
              Step_Decl.As_Subtype_Decl.F_Subtype.P_Designated_Type_Decl;
         end loop;
         return Libadalang.Analysis.No_Base_Type_Decl;
      end Chain_End;

      function Is_Derived
        (Typ : Libadalang.Analysis.Base_Type_Decl) return Boolean is
      begin
         for Part of Typ.P_All_Parts loop
            if Part.Kind in Libadalang.Common.Ada_Type_Decl
              and then Part.As_Type_Decl.F_Type_Def.Kind =
                Libadalang.Common.Ada_Derived_Type_Def
            then
               return True;
            end if;
         end loop;
         return False;
      end Is_Derived;
   begin
      if Expr.F_Membership_Exprs.Children_Count /= 1 then
         return Null_Unbounded_String;
      end if;
      Choice := Expr.F_Membership_Exprs.Child (1);
      if Choice.Kind not in Libadalang.Common.Ada_Identifier
        | Libadalang.Common.Ada_Dotted_Name
      then
         return Null_Unbounded_String;
      end if;
      Decl := Choice.As_Name.P_Referenced_Decl;
      Subject := Expr.F_Expr.P_Expression_Type;
      if Libadalang.Analysis.Is_Null (Decl)
        or else Decl.Kind not in Libadalang.Common.Ada_Base_Type_Decl
        or else Libadalang.Analysis.Is_Null (Subject)
        or else not (Subject.P_Is_Record_Type or else Subject.P_Is_Array_Type)
      then
         return Null_Unbounded_String;
      end if;

      Current := Chain_End (Decl.As_Base_Type_Decl, True, True);
      Subject := Chain_End (Subject, False, False);
      if Libadalang.Analysis.Is_Null (Current)
        or else Libadalang.Analysis.Is_Null (Subject)
        or else Is_Derived (Current)
        or else Libadalang.Analysis.Ada_Node (Current.P_Canonical_Type) /=
                Libadalang.Analysis.Ada_Node (Subject.P_Canonical_Type)
      then
         return Null_Unbounded_String;
      end if;

      Place := Location (Expr.F_Expr, Context);
      if Libadalang.Analysis.Is_Null (Place.Object)
        or else Domain.Classify (Place.Object) /= Domain.Tracked
      then
         Mark_Unsupported (Context, Expr.F_Expr, Record_Actual_Not_Object);
         return Null_Unbounded_String;
      end if;

      for Item of Predicates loop
         declare
            Predicate : constant Libadalang.Analysis.Expr := Item.As_Expr;
            Inner     : Translation_Context := Context;
            Carrier   : Libadalang.Analysis.Ada_Node := Predicate.Parent;
            Named     : Node_Vectors.Vector;
            Term      : Unbounded_String;
         begin
            while not Libadalang.Analysis.Is_Null (Carrier)
              and then Carrier.Kind not in Libadalang.Common.Ada_Base_Type_Decl
            loop
               Carrier := Carrier.Parent;
            end loop;
            if Libadalang.Analysis.Is_Null (Carrier) then
               Mark_Unsupported
                 (Context, Expr, Unsupported_Expression_Kind);
               return Null_Unbounded_String;
            end if;
            Inner.Depth := Context.Depth + 1;
            Domain.Flow_Set_Initialized
              (Inner.State, Place.Object, Domain.Bool_True);
            for Part of Carrier.As_Base_Type_Decl.P_All_Parts loop
               Set_Object_Binding
                 (Inner, Libadalang.Analysis.Ada_Node
                           (Part.P_Defining_Name),
                  Place);
            end loop;
            Collect_Named_Components (Predicate, Named);
            for Name of Named loop
               declare
                  Sort  : Scalar_Sort;
                  Field : constant Libadalang.Analysis.Ada_Node :=
                    Referenced_Key (Name);
                  Value : constant Unbounded_String :=
                    Named_Component_Term (Name, Place, Inner, Sort);
               begin
                  if Length (Value) > 0 then
                     Set_Binding
                       (Inner.Symbols,
                        (Key => Plain_Key (Field), Sort => Sort,
                         Term => Value));
                     Domain.Flow_Havoc (Inner.State, Field);
                     Domain.Flow_Set_Initialized
                       (Inner.State, Field, Domain.Bool_True);
                  elsif Sort = Opaque_Sort then
                     Set_Object_Binding
                       (Inner, Field, Named_Component_Place (Name, Place));
                     Domain.Flow_Set_Initialized
                       (Inner.State, Field, Domain.Bool_True);
                  end if;
               end;
            end loop;
            Inner.Symbols.Roots := Context.Symbols.Roots;
            Term := Boolean_Term (Predicate, Inner);
            Copy_Failure (Context, Inner);
            Context.Symbols.Roots := Inner.Symbols.Roots;
            Keep_Element_Links (Context, Inner);
            if not Context.Supported or else Length (Term) = 0 then
               if Context.Failure_Reason = No_Unsupported_Reason then
                  Mark_Unsupported
                    (Context, Expr, Unsupported_Expression_Kind);
               end if;
               return Null_Unbounded_String;
            end if;
            Goal :=
              (if Length (Goal) = 0 then Term
               else To_Unbounded_String
                 ("(and " & To_String (Goal) & " " & To_String (Term) & ")"));
         end;
      end loop;

      if Length (Goal) = 0 then
         Goal := To_Unbounded_String ("true");
      end if;
      return
        (if Expr.F_Op = Libadalang.Common.Ada_Op_In then Goal
         else To_Unbounded_String ("(not " & To_String (Goal) & ")"));
   exception
      when others =>
         Mark_Unsupported (Context, Expr, Translation_Error);
         return Null_Unbounded_String;
   end Composite_Membership_Term;

   --  What a condition that holds is written in terms of, where that is
   --  not only the names of the subprogram being verified: the formals of
   --  an expression function whose body is being read, the parameter of a
   --  quantified expression, the current instance of a type in its
   --  predicate. Flow is the state the condition is read in, each such
   --  name being initialized in it when it stands for something. Scalars
   --  has the term of each scalar one, Objects what each record or array
   --  one stands for. Blocked are the formals that stand for nothing the
   --  translation can name: nothing is taken from a part that reads one.
   --  Guards are the conditions, as terms, under which the condition is
   --  known to hold. Depth counts the bodies of expression functions being
   --  read, as the translation counts those it inlines, and Quantified the
   --  quantified expressions being taken value by value.
   type Part_Frame is record
      Flow       : Domain.Flow_State;
      Scalars    : Symbolic_Binding_Vectors.Vector;
      Objects    : Object_Binding_Vectors.Vector;
      Blocked    : Node_Vectors.Vector;
      Guards     : Unbounded_String;
      Depth      : Natural := 0;
      Quantified : Natural := 0;
   end record;

   procedure Set_Part_Scalar
     (Frame : in out Part_Frame;
      Item  : Symbolic_Binding)
   is
   begin
      for Index in 1 .. Natural (Frame.Scalars.Length) loop
         if Frame.Scalars.Element (Index).Key = Item.Key then
            Frame.Scalars.Replace_Element (Index, Item);
            return;
         end if;
      end loop;
      Frame.Scalars.Append (Item);
   end Set_Part_Scalar;

   procedure Set_Part_Object
     (Frame  : in out Part_Frame;
      Formal : Libadalang.Analysis.Ada_Node;
      Place  : Located_Object)
   is
   begin
      --  A formal stands for one thing: what it stood for before goes.
      for Index in reverse 1 .. Natural (Frame.Objects.Length) loop
         if Frame.Objects.Element (Index).Formal = Formal then
            Frame.Objects.Delete (Index);
         end if;
      end loop;
      Frame.Objects.Append
        ((Formal => Formal, Actual => Place.Object, Path => Place.Path));
   end Set_Part_Object;

   --  The context a part of a condition is translated in: State, with
   --  what Frame says its names stand for.
   function Part_Context
     (State : Symbolic_State;
      Frame : Part_Frame) return Translation_Context
   is
      Context : Translation_Context :=
        (State => Frame.Flow, Symbols => State, Supported => True,
         Object_Bindings => Frame.Objects,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => Frame.Depth,
         Priming_Old => False, Expanded => 0);
   begin
      for Item of Frame.Scalars loop
         Set_Binding (Context.Symbols, Item);
      end loop;
      return Context;
   end Part_Context;

   --  True when Term, translated in Context, speaks of a formal Frame
   --  blocks. Such a formal read as a scalar is a symbol of its own, the
   --  same wherever the function is called: a fact about it would be a
   --  fact about no value, and one that every other reading of the formal
   --  finds.
   function Reads_Blocked
     (Term    : Unbounded_String;
      Context : Translation_Context;
      Frame   : Part_Frame) return Boolean
   is
   begin
      if Frame.Blocked.Is_Empty then
         return False;
      end if;
      for Root of Context.Symbols.Roots loop
         if Frame.Blocked.Contains (Root.Key.Object)
           and then Ada.Strings.Unbounded.Index
                      (Term, To_String (Root.Name)) /= 0
         then
            return True;
         end if;
      end loop;
      return False;
   end Reads_Blocked;

   --  State with what the translation of a part added to it. The terms
   --  Frame gave its scalars were in the context only.
   procedure Keep_Symbols
     (State   : in out Symbolic_State;
      Context : Translation_Context;
      Frame   : Part_Frame)
   is
   begin
      if Frame.Scalars.Is_Empty then
         State := Context.Symbols;
      else
         State.Roots := Context.Symbols.Roots;
         State.Assumptions := Context.Symbols.Assumptions;
      end if;
   end Keep_Symbols;

   --  The values the parameter of a quantified expression takes -- for an
   --  enumeration, their positions -- where its domain is a subtype or a
   --  range whose bounds a declaration fixes, and the sort of the
   --  parameter. Unknown bounds for any other domain.
   procedure Find_Iteration_Domain
     (Definition : Libadalang.Analysis.Ada_Node'Class;
      Bounds     : out Domain.Abstract_Range;
      Sort       : out Scalar_Sort)
   is
      --  The positions "First .. Last" spans, written with two literals.
      function Range_Positions
        (Written : Libadalang.Analysis.Ada_Node'Class)
         return Domain.Abstract_Range
      is
      begin
         if Written.Kind not in Libadalang.Common.Ada_Bin_Op_Range
           or else Written.As_Bin_Op.F_Op /=
             Libadalang.Common.Ada_Op_Double_Dot
         then
            return Domain.Unknown_Range;
         end if;
         declare
            Low  : constant Domain.Abstract_Int :=
              Enum_Literal_Position (Written.As_Bin_Op.F_Left);
            High : constant Domain.Abstract_Int :=
              Enum_Literal_Position (Written.As_Bin_Op.F_Right);
         begin
            return
              (Has_Low => Low.Known, Low => Low.Value,
               Has_High => High.Known, High => High.Value);
         end;
      end Range_Positions;

      --  The positions of the values of an enumeration subtype.
      function Positions
        (Decl  : Libadalang.Analysis.Basic_Decl'Class;
         Steps : Natural) return Domain.Abstract_Range
      is
      begin
         if Libadalang.Analysis.Is_Null (Decl) or else Steps = 0 then
            return Domain.Unknown_Range;
         elsif Decl.Kind = Libadalang.Common.Ada_Subtype_Decl then
            declare
               Indication : constant Libadalang.Analysis.Subtype_Indication :=
                 Decl.As_Subtype_Decl.F_Subtype;
            begin
               if Libadalang.Analysis.Is_Null (Indication.F_Constraint) then
                  return Positions
                    (Indication.F_Name.P_Referenced_Decl, Steps - 1);
               elsif Indication.F_Constraint.Kind =
                 Libadalang.Common.Ada_Range_Constraint
               then
                  return Range_Positions
                    (Indication.F_Constraint.As_Range_Constraint.F_Range
                       .F_Range);
               end if;
               return Domain.Unknown_Range;
            end;
         elsif Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl then
            return Enum_Type_Position_Range (Decl.As_Base_Type_Decl);
         end if;
         return Domain.Unknown_Range;
      end Positions;

      Sort_Info : Sort_Resolution := (Supported => False, Sort => Integer_Sort);
      Subtype_Of : Libadalang.Analysis.Basic_Decl :=
        Libadalang.Analysis.No_Basic_Decl;
      Written   : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node;
   begin
      Bounds := Domain.Unknown_Range;
      Sort := Integer_Sort;
      if Libadalang.Analysis.Is_Null (Definition) then
         return;
      end if;

      --  A subtype mark, a range, or a subtype mark with a range.
      if Definition.Kind in Libadalang.Common.Ada_Identifier
                          | Libadalang.Common.Ada_Dotted_Name
      then
         Subtype_Of := Definition.As_Name.P_Referenced_Decl;
      elsif Definition.Kind in Libadalang.Common.Ada_Subtype_Indication_Range
      then
         Subtype_Of :=
           Definition.As_Subtype_Indication.F_Name.P_Referenced_Decl;
         if not Libadalang.Analysis.Is_Null
                  (Definition.As_Subtype_Indication.F_Constraint)
         then
            if Definition.As_Subtype_Indication.F_Constraint.Kind /=
              Libadalang.Common.Ada_Range_Constraint
            then
               return;
            end if;
            Written :=
              Libadalang.Analysis.Ada_Node
                (Definition.As_Subtype_Indication.F_Constraint
                   .As_Range_Constraint.F_Range.F_Range);
         end if;
      elsif Definition.Kind in Libadalang.Common.Ada_Bin_Op_Range then
         Written := Libadalang.Analysis.Ada_Node (Definition);
      else
         return;
      end if;

      if not Libadalang.Analysis.Is_Null (Subtype_Of) then
         --  Over a subtype that has a predicate the parameter takes the
         --  values that satisfy it, which are not all those of its range.
         if Subtype_Of.Kind not in Libadalang.Common.Ada_Base_Type_Decl
           or else Eval.Has_Subtype_Predicate (Subtype_Of.As_Base_Type_Decl)
         then
            return;
         end if;
         Sort_Info := Type_Sort (Subtype_Of.As_Base_Type_Decl);
      elsif not Libadalang.Analysis.Is_Null (Written)
        and then Written.Kind in Libadalang.Common.Ada_Bin_Op_Range
      then
         Sort_Info := Expression_Sort (Written.As_Bin_Op.F_Left);
      end if;
      if not Sort_Info.Supported
        or else Sort_Info.Sort not in Integer_Sort | Enum_Sort
      then
         return;
      end if;

      Sort := Sort_Info.Sort;
      if Sort = Integer_Sort then
         Bounds :=
           Eval.Discrete_Definition_Range
             (Definition, Domain.Empty_Flow_State);
      elsif not Libadalang.Analysis.Is_Null (Written) then
         Bounds := Range_Positions (Written);
      else
         Bounds := Positions (Subtype_Of, Steps => 4);
      end if;
   exception
      when others =>
         Bounds := Domain.Unknown_Range;
         Sort := Integer_Sort;
   end Find_Iteration_Domain;

   --  The range "Low .. High" of a subtype indication "T range Low ..
   --  High", T an integer subtype without a predicate: the values the
   --  parameter of a quantified expression over it takes, whatever its
   --  bounds. No_Bin_Op for any other definition.
   function Constrained_Range
     (Definition : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Bin_Op
   is
      Indication : Libadalang.Analysis.Subtype_Indication;
      Subtype_Of : Libadalang.Analysis.Basic_Decl;
      Written    : Libadalang.Analysis.Ada_Node;
      Sort_Info  : Sort_Resolution;
   begin
      if Libadalang.Analysis.Is_Null (Definition)
        or else Definition.Kind not in
          Libadalang.Common.Ada_Subtype_Indication_Range
      then
         return Libadalang.Analysis.No_Bin_Op;
      end if;
      Indication := Definition.As_Subtype_Indication;
      if Libadalang.Analysis.Is_Null (Indication.F_Constraint)
        or else Indication.F_Constraint.Kind /=
          Libadalang.Common.Ada_Range_Constraint
      then
         return Libadalang.Analysis.No_Bin_Op;
      end if;
      Written :=
        Libadalang.Analysis.Ada_Node
          (Indication.F_Constraint.As_Range_Constraint.F_Range.F_Range);
      Subtype_Of := Indication.F_Name.P_Referenced_Decl;
      if Libadalang.Analysis.Is_Null (Written)
        or else Written.Kind not in Libadalang.Common.Ada_Bin_Op_Range
        or else Written.As_Bin_Op.F_Op /= Libadalang.Common.Ada_Op_Double_Dot
        or else Libadalang.Analysis.Is_Null (Subtype_Of)
        or else Subtype_Of.Kind not in Libadalang.Common.Ada_Base_Type_Decl
        or else Eval.Has_Subtype_Predicate (Subtype_Of.As_Base_Type_Decl)
      then
         return Libadalang.Analysis.No_Bin_Op;
      end if;
      Sort_Info := Type_Sort (Subtype_Of.As_Base_Type_Decl);
      if not Sort_Info.Supported or else Sort_Info.Sort /= Integer_Sort then
         return Libadalang.Analysis.No_Bin_Op;
      end if;
      return Written.As_Bin_Op;
   exception
      when others =>
         return Libadalang.Analysis.No_Bin_Op;
   end Constrained_Range;

   --  Adds to State what Node having the value Truth says, Node being
   --  written in terms of Frame, and sets Any when something was added.
   --
   --  A conjunction that holds is each of its operands holding, and a
   --  disjunction that does not is each of its operands not holding: each
   --  is taken on its own, so that one the translation cannot express
   --  does not cost the others. In the same way a conditional expression
   --  that holds is each part of what it selects holding under the
   --  condition that selects it, a quantified expression over a few
   --  values is its predicate holding of each, and a call of an
   --  expression function that returned True is the parts of its body
   --  holding of the actuals.
   procedure Take_Part
     (State : in out Symbolic_State;
      Any   : in out Boolean;
      Node  : Libadalang.Analysis.Expr'Class;
      Truth : Boolean;
      Frame : Part_Frame)
   is
      --  True once Take_Whole has taken Node.
      Whole_Taken : Boolean := False;

      --  Node as one term; with Only_Selected, only where the term reads
      --  an element of an array at an index whose value is not known.
      procedure Take_Whole (Only_Selected : Boolean := False) is
         Context : Translation_Context := Part_Context (State, Frame);
         Term    : constant Unbounded_String := Boolean_Term (Node, Context);
         Fact    : Unbounded_String;
         Present : Boolean := False;
      begin
         if not Context.Supported or else Length (Term) = 0
           or else Reads_Blocked (Term, Context, Frame)
           or else (Only_Selected
                    and then Ada.Strings.Unbounded.Index (Term, "(select ") = 0)
         then
            return;
         end if;

         Fact :=
           (if Truth then Term
            else To_Unbounded_String ("(not " & To_String (Term) & ")"));
         if Length (Frame.Guards) > 0 then
            Fact :=
              To_Unbounded_String
                ("(=> (and true" & To_String (Frame.Guards) & ") " &
                 To_String (Fact) & ")");
         end if;
         for Item of Context.Symbols.Assumptions loop
            if Item = Fact then
               Present := True;
               exit;
            end if;
         end loop;
         if not Present then
            Context.Symbols.Assumptions.Append (Fact);
         end if;
         Keep_Symbols (State, Context, Frame);
         Any := True;
         Whole_Taken := True;
      end Take_Whole;

      --  "(if C then A else B)" that holds: A under C, and B under not C.
      --  False when the condition has no term, and nothing was taken.
      function Took_Conditional
        (Expr : Libadalang.Analysis.If_Expr) return Boolean
      is
         Context   : Translation_Context := Part_Context (State, Frame);
         Condition : constant Unbounded_String :=
           Boolean_Term (Expr.F_Cond_Expr, Context);
         Inner     : Part_Frame := Frame;
      begin
         if not Context.Supported or else Length (Condition) = 0
           or else Reads_Blocked (Condition, Context, Frame)
         then
            return False;
         end if;

         Keep_Symbols (State, Context, Frame);
         Inner.Guards := Frame.Guards & " " & Condition;
         Take_Part (State, Any, Expr.F_Then_Expr, True, Inner);
         if not Libadalang.Analysis.Is_Null (Expr.F_Else_Expr) then
            Inner.Guards := Frame.Guards & " (not " & Condition & ")";
            Take_Part (State, Any, Expr.F_Else_Expr, True, Inner);
         end if;
         return True;
      end Took_Conditional;

      --  "(for all P in D => E)" that holds: E of each value of D. False
      --  when D is not a few values a declaration fixes, and nothing was
      --  taken.
      function Took_Each
        (Expr : Libadalang.Analysis.Quantified_Expr) return Boolean
      is
         Spec      : constant Libadalang.Analysis.For_Loop_Spec :=
           Expr.F_Loop_Spec;
         Parameter : constant Libadalang.Analysis.Ada_Node :=
           Libadalang.Analysis.Ada_Node (Spec.F_Var_Decl.F_Id);
         Bounds    : Domain.Abstract_Range;
         Sort      : Scalar_Sort;
      begin
         if Spec.F_Loop_Type /= Libadalang.Common.Ada_Iter_Type_In
           or else not Libadalang.Analysis.Is_Null (Spec.F_Iter_Filter)
           or else Spec.F_Has_Reverse
           or else Frame.Quantified >= Max_Expanded_Depth
         then
            return False;
         end if;

         Find_Iteration_Domain (Spec.F_Iter_Expr, Bounds, Sort);
         if not Bounds.Has_Low or else not Bounds.Has_High
           or else Bounds.Low < 0
           or else Bounds.High - Bounds.Low >= Max_Expanded_Values
         then
            return False;
         end if;

         for Value in Bounds.Low .. Bounds.High loop
            declare
               Inner : Part_Frame := Frame;
            begin
               Inner.Quantified := Frame.Quantified + 1;
               Domain.Flow_Havoc (Inner.Flow, Parameter);
               Domain.Flow_Set_Initialized
                 (Inner.Flow, Parameter, Domain.Bool_True);
               Set_Part_Scalar
                 (Inner,
                  (Key  => Plain_Key (Parameter),
                   Sort => Sort,
                   Term => To_Unbounded_String (SMT_Integer (Value))));
               Take_Part (State, Any, Expr.F_Expr, True, Inner);
            end;
         end loop;
         return True;
      end Took_Each;

      --  A call of an expression function that returned True: its body
      --  holds of the actuals, part by part. Nothing is done where the
      --  body can be put in the place of the call down to the last call
      --  in it, the term for the call being all of it then; nor for a
      --  call Inlined_Call_Term would not look into for another reason
      --  than what its body or its actuals are made of.
      procedure Take_Body (Call : Libadalang.Analysis.Name'Class) is
         Function_Name : constant Libadalang.Analysis.Name :=
           Called_Name (Call);
         Decl  : Libadalang.Analysis.Basic_Decl :=
           Function_Name.P_Referenced_Decl;
         Inner : Part_Frame := Frame;
         Bound : Natural := 0;

         procedure Block (Formal : Libadalang.Analysis.Ada_Node) is
         begin
            Inner.Blocked.Append (Formal);
            Set_Part_Object (Inner, Formal, Nowhere);
         end Block;

         procedure Bind_Scalar
           (Formal : Libadalang.Analysis.Defining_Name'Class;
            Actual : Libadalang.Analysis.Expr'Class;
            Named  : Libadalang.Analysis.Ada_Node)
         is
            Sort_Info : constant Sort_Resolution := Formal_Sort (Formal);
         begin
            if not Sort_Info.Supported or else Sort_Info.Sort = Opaque_Sort
            then
               Block (Named);
               return;
            end if;

            declare
               Context : Translation_Context := Part_Context (State, Frame);
               Term    : constant Unbounded_String :=
                 (if Sort_Info.Sort = Boolean_Sort
                  then Boolean_Term (Actual, Context)
                  else Integer_Term (Actual, Context));
            begin
               if not Context.Supported or else Length (Term) = 0
                 or else Reads_Blocked (Term, Context, Frame)
               then
                  Block (Named);
                  return;
               end if;
               Keep_Symbols (State, Context, Frame);
               Set_Part_Scalar
                 (Inner,
                  (Key  => Plain_Key (Named),
                   Sort => Sort_Info.Sort,
                   Term => Term));
               Domain.Flow_Set_Initialized
                 (Inner.Flow, Named, Domain.Bool_True);
            end;
         end Bind_Scalar;

         procedure Bind_Composite
           (Formal : Libadalang.Analysis.Defining_Name'Class;
            Actual : Libadalang.Analysis.Expr'Class;
            Named  : Libadalang.Analysis.Ada_Node)
         is
            Place : constant Located_Object :=
              (if May_Slide (Formal, Actual) then Nowhere
               else Location (Actual, Part_Context (State, Frame)));
         begin
            if Libadalang.Analysis.Is_Null (Place.Object)
              or else Domain.Flow_Initialization
                        (Frame.Flow, Place.Object) /= Domain.Bool_True
            then
               Block (Named);
               return;
            end if;
            Set_Part_Object (Inner, Named, Place);
            Domain.Flow_Set_Initialized (Inner.Flow, Named, Domain.Bool_True);
         end Bind_Composite;
      begin
         if Frame.Depth >= Max_Inline_Depth
           or else Libadalang.Analysis.Is_Null (Decl)
           or else Function_Name.P_Is_Dispatching_Call
         then
            return;
         end if;
         if Decl.Kind = Libadalang.Common.Ada_Subp_Decl then
            Decl := Libadalang.Analysis.Basic_Decl
              (Decl.As_Subp_Decl.P_Body_Part (Imprecise_Fallback => True));
         end if;
         if Libadalang.Analysis.Is_Null (Decl)
           or else Decl.Kind /= Libadalang.Common.Ada_Expr_Function
         then
            return;
         end if;

         declare
            Probe : Translation_Context := Part_Context (State, Frame);
            Whole : constant Unbounded_String :=
              Inlined_Call_Term (Call, Probe, Boolean_Sort);
         begin
            if Probe.Supported and then Length (Whole) > 0
              and then Ada.Strings.Unbounded.Index (Whole, "|f!") = 0
            then
               return;
            end if;
         end;

         Inner.Depth := Frame.Depth + 1;
         for Pair of Function_Name.P_Call_Params loop
            declare
               Formal : constant Libadalang.Analysis.Defining_Name'Class :=
                 Libadalang.Analysis.Param (Pair);
               Named  : constant Libadalang.Analysis.Ada_Node :=
                 Body_Formal (Decl.As_Expr_Function, Formal);
            begin
               if Formal_Is_Writable (Formal)
                 or else Libadalang.Analysis.Is_Null (Named)
               then
                  return;
               end if;
               Bound := Bound + 1;
               Domain.Flow_Havoc (Inner.Flow, Named);
               if Formal_Is_Composite (Formal) then
                  Bind_Composite
                    (Formal, Libadalang.Analysis.Actual (Pair), Named);
               else
                  Bind_Scalar
                    (Formal, Libadalang.Analysis.Actual (Pair), Named);
               end if;
            end;
         end loop;

         --  A formal the call leaves to its default is bound to nothing.
         if Bound = Formal_Count (Decl.As_Expr_Function) then
            Take_Part
              (State, Any, Decl.As_Expr_Function.F_Expr, True, Inner);
         end if;
      end Take_Body;
   begin
      if Libadalang.Analysis.Is_Null (Node) then
         return;
      elsif Node.Kind = Libadalang.Common.Ada_Paren_Expr then
         Take_Part (State, Any, Node.As_Paren_Expr.F_Expr, Truth, Frame);
         return;
      elsif not Eval.Is_User_Operator (Node) then
         --  Nothing follows for the operands of an operator a
         --  declaration defines from what that function returns.
         if Node.Kind = Libadalang.Common.Ada_Un_Op
           and then Node.As_Un_Op.F_Op = Libadalang.Common.Ada_Op_Not
         then
            Take_Part (State, Any, Node.As_Un_Op.F_Expr, not Truth, Frame);
            return;
         elsif Node.Kind in Libadalang.Common.Ada_Bin_Op_Range
           and then
             (if Truth
              then Node.As_Bin_Op.F_Op in
                Libadalang.Common.Ada_Op_And
                  | Libadalang.Common.Ada_Op_And_Then
              else Node.As_Bin_Op.F_Op in
                Libadalang.Common.Ada_Op_Or
                  | Libadalang.Common.Ada_Op_Or_Else)
         then
            Take_Part (State, Any, Node.As_Bin_Op.F_Left, Truth, Frame);
            Take_Part (State, Any, Node.As_Bin_Op.F_Right, Truth, Frame);
            return;
         end if;
      end if;

      if Truth
        and then Node.Kind = Libadalang.Common.Ada_If_Expr
        and then Node.As_If_Expr.F_Alternatives.Children_Count = 0
        and then Took_Conditional (Node.As_If_Expr)
      then
         return;
      elsif Truth
        and then Node.Kind = Libadalang.Common.Ada_Quantified_Expr
        and then Node.As_Quantified_Expr.F_Quantifier.Kind =
          Libadalang.Common.Ada_Quantifier_All
      then
         --  One that reads elements of an array at its parameter is the
         --  whole, which speaks of the element at any index, one at a
         --  known index too, through its link to the contents (Link_
         --  Known): the values one by one would say it again, for each
         --  linked to the contents, more than the solvers take with a
         --  few stores. Any other, over a few values, is taken value by
         --  value.
         Take_Whole (Only_Selected => True);
         if Whole_Taken or else Took_Each (Node.As_Quantified_Expr) then
            return;
         end if;
      end if;

      Take_Whole;
      if Truth
        and then Node.Kind = Libadalang.Common.Ada_Call_Expr
        and then Node.As_Call_Expr.P_Kind = Libadalang.Common.Call
      then
         Take_Body (Node.As_Call_Expr);
      elsif Truth and then Is_Parameterless_Call (Node) then
         Take_Body (Node.As_Name);
      end if;
   end Take_Part;

   function Assume
     (State     : Symbolic_State;
      Condition : Libadalang.Analysis.Expr;
      Truth     : Boolean;
      Flow      : Domain.Flow_State) return Symbolic_State
   is
      Result : Symbolic_State := State;
      Any    : Boolean := False;
   begin
      if not State.Supported then
         return Havoc;
      end if;
      Take_Part (Result, Any, Condition, Truth, (Flow => Flow, others => <>));
      --  With nothing taken the answer is the empty state, as it always
      --  was for a condition that does not translate: callers tell the
      --  two apart by it.
      return (if Any then Result else Havoc);
   exception
      when others =>
         return Havoc;
   end Assume;

   --  False where Typ is a definite array subtype and the object at Place
   --  is not a whole one whose declaration gives it the bounds Typ fixes,
   --  in every dimension. The current instance of Typ has its elements at
   --  the indexes of those bounds, and an object that slides to them, as
   --  an actual does to those of a formal of the subtype, has them at
   --  others (FP-138).
   function Has_Bounds_Of
     (Typ   : Libadalang.Analysis.Base_Type_Decl;
      Place : Located_Object;
      Flow  : Domain.Flow_State) return Boolean
   is
      Dimension : Positive := 1;
   begin
      if not Typ.P_Is_Array_Type or else not Typ.P_Is_Definite_Subtype then
         return True;
      elsif Length (Place.Path) > 0 then
         return False;
      end if;
      loop
         declare
            Index_Type : Libadalang.Analysis.Base_Type_Decl;
         begin
            begin
               Index_Type := Typ.P_Index_Type (Dimension - 1);
            exception
               when others =>
                  Index_Type := Libadalang.Analysis.No_Base_Type_Decl;
            end;
            exit when Libadalang.Analysis.Is_Null (Index_Type);
            declare
               Fixed : constant Domain.Abstract_Range :=
                 Eval.Array_Index_Range
                   (Typ, Dimension, Domain.Empty_Flow_State);
               Own   : constant Domain.Abstract_Range :=
                 Eval.Declared_Index_Range (Place.Object, Dimension, Flow);
            begin
               if not (Fixed.Has_Low and then Fixed.Has_High
                       and then Own.Has_Low and then Own.Has_High
                       and then Fixed.Low = Own.Low
                       and then Fixed.High = Own.High)
               then
                  return False;
               end if;
            end;
            if Dimension = 16 then
               return False;
            end if;
            Dimension := Dimension + 1;
         end;
      end loop;
      return Dimension > 1;
   exception
      when others =>
         return False;
   end Has_Bounds_Of;

   function Assume_Predicate
     (State     : Symbolic_State;
      Object    : Libadalang.Analysis.Ada_Node'Class;
      Predicate : Libadalang.Analysis.Expr;
      Flow      : Domain.Flow_State;
      Part      : String := "") return Symbolic_State
   is
      Result  : Symbolic_State := State;
      Any     : Boolean := False;
      Frame   : Part_Frame := (Flow => Flow, others => <>);
      Place   : Located_Object;
      Current : Libadalang.Analysis.Ada_Node;
   begin
      if not State.Supported
        or else Libadalang.Analysis.Is_Null (Object)
        or else Libadalang.Analysis.Is_Null (Predicate)
      then
         return State;
      end if;

      Place :=
        (if Object.Kind = Libadalang.Common.Ada_Defining_Name
         then (Object => Libadalang.Analysis.Ada_Node (Object),
               Path   => Null_Unbounded_String)
         else Location (Object, Part_Context (State, Frame)));
      Place.Path := Place.Path & Part;
      if Libadalang.Analysis.Is_Null (Place.Object)
        or else Domain.Classify (Place.Object) /= Domain.Tracked
        or else Domain.Flow_Initialization (Flow, Place.Object) /=
          Domain.Bool_True
      then
         return State;
      end if;

      --  The predicate names the current instance by the name of the type
      --  or subtype whose declaration carries it: each part of that
      --  declaration stands for the object.
      Current := Predicate.Parent;
      while not Libadalang.Analysis.Is_Null (Current)
        and then Current.Kind not in Libadalang.Common.Ada_Base_Type_Decl
      loop
         Current := Current.Parent;
      end loop;
      if Libadalang.Analysis.Is_Null (Current)
        or else not Has_Bounds_Of (Current.As_Base_Type_Decl, Place, Flow)
      then
         return State;
      end if;
      for Part of Current.As_Base_Type_Decl.P_All_Parts loop
         Set_Part_Object
           (Frame, Libadalang.Analysis.Ada_Node (Part.P_Defining_Name),
            Place);
      end loop;
      declare
         Named : Node_Vectors.Vector;
      begin
         Collect_Named_Components (Predicate, Named);
         for Name of Named loop
            declare
               Context : Translation_Context := Part_Context (Result, Frame);
               Sort    : Scalar_Sort;
               Term    : constant Unbounded_String :=
                 Named_Component_Term (Name, Place, Context, Sort);
               Field   : constant Libadalang.Analysis.Ada_Node :=
                 Referenced_Key (Name);
            begin
               if Context.Supported and then Length (Term) > 0 then
                  Keep_Symbols (Result, Context, Frame);
                  Set_Part_Scalar
                    (Frame, (Key => Plain_Key (Field), Sort => Sort,
                             Term => Term));
                  Domain.Flow_Havoc (Frame.Flow, Field);
                  Domain.Flow_Set_Initialized
                    (Frame.Flow, Field, Domain.Bool_True);
               elsif Sort = Opaque_Sort then
                  --  A component that is a record or an array is a part
                  --  of the object.
                  Set_Part_Object
                    (Frame, Field, Named_Component_Place (Name, Place));
                  Domain.Flow_Set_Initialized
                    (Frame.Flow, Field, Domain.Bool_True);
               end if;
            end;
         end loop;
      end;

      Take_Part (Result, Any, Predicate, True, Frame);
      return (if Any then Result else State);
   exception
      when others =>
         return State;
   end Assume_Predicate;

   --  The prefix of the symbols minted for what Writer changes.
   function Writer_Prefix
     (Writer : Libadalang.Analysis.Ada_Node'Class) return String
   is
      File : Positive;
   begin
      Number_File (Writer.Unit.Get_Filename, File);
      return "w" & File_Mark (File) & "_" &
        Natural_Image (Natural (Writer.Sloc_Range.Start_Line)) & "_" &
        Natural_Image (Natural (Writer.Sloc_Range.Start_Column)) & "_";
   end Writer_Prefix;

   ------------------------------------------------------------------
   --  Contract frames
   ------------------------------------------------------------------

   procedure Set_Frame_Object
     (Frame  : in out Contract_Frame;
      Formal : Libadalang.Analysis.Ada_Node;
      Actual : Libadalang.Analysis.Ada_Node;
      Path   : Unbounded_String := Null_Unbounded_String)
   is
      Item : constant Frame_Object :=
        (Formal => Formal, Actual => Actual, Path => Path);
   begin
      for Index in 1 .. Natural (Frame.Objects.Length) loop
         if Frame.Objects.Element (Index).Formal = Formal then
            Frame.Objects.Replace_Element (Index, Item);
            return;
         end if;
      end loop;
      Frame.Objects.Append (Item);
   end Set_Frame_Object;

   procedure Block_Formal
     (Frame  : in out Contract_Frame;
      Formal : Libadalang.Analysis.Ada_Node)
   is
   begin
      if Libadalang.Analysis.Is_Null (Formal) then
         return;
      end if;
      for Index in reverse 1 .. Natural (Frame.Scalars.Length) loop
         if Frame.Scalars.Element (Index).Key.Object = Formal then
            Frame.Scalars.Delete (Index);
         end if;
      end loop;
      Set_Frame_Object (Frame, Formal, Libadalang.Analysis.No_Ada_Node);
   end Block_Formal;

   procedure Bind_Formal
     (Frame  : in out Contract_Frame;
      State  : in out Symbolic_State;
      Formal : Libadalang.Analysis.Ada_Node;
      Actual : Libadalang.Analysis.Expr'Class;
      Flow   : Domain.Flow_State)
   is
      Sort_Info : Sort_Resolution;
   begin
      if Libadalang.Analysis.Is_Null (Formal) then
         return;
      end if;
      Block_Formal (Frame, Formal);
      if Libadalang.Analysis.Is_Null (Actual)
        or else not State.Supported
        or else Formal.Kind /= Libadalang.Common.Ada_Defining_Name
      then
         return;
      end if;

      Sort_Info := Formal_Sort (Formal.As_Defining_Name);
      if Sort_Info.Supported then
         declare
            Context : Translation_Context :=
              (State => Flow, Symbols => State, Supported => True,
               Object_Bindings => Object_Binding_Vectors.Empty_Vector,
               Failure_Reason => No_Unsupported_Reason,
               Failure_Node => Libadalang.Analysis.No_Ada_Node,
               Inlining_Path => Null_Unbounded_String, Depth => 0,
               Priming_Old => False, Expanded => 0);
            Term : constant Unbounded_String :=
              (if Sort_Info.Sort = Boolean_Sort
               then Boolean_Term (Actual, Context)
               else Integer_Term (Actual, Context));
         begin
            if Context.Supported and then Length (Term) > 0 then
               State := Context.Symbols;
               Frame.Scalars.Append
                 ((Key  => Plain_Key (Formal),
                   Sort => Sort_Info.Sort,
                   Term => Term));
               --  A scalar is no object of the frame.
               for Index in reverse 1 .. Natural (Frame.Objects.Length) loop
                  if Frame.Objects.Element (Index).Formal = Formal then
                     Frame.Objects.Delete (Index);
                  end if;
               end loop;
            end if;
         end;
         return;
      end if;

      --  Blocked: its elements are not those of the object.
      if May_Slide (Formal.As_Defining_Name, Actual) then
         return;
      end if;

      declare
         Id : constant Libadalang.Analysis.Ada_Node :=
           (if Actual.Kind = Libadalang.Common.Ada_Identifier
              then Libadalang.Analysis.Ada_Node (Actual)
            else Eval.Expanded_Name_Target (Actual));
         Decl : Libadalang.Analysis.Basic_Decl;
      begin
         if Libadalang.Analysis.Is_Null (Id) then
            --  A component of a record object, and so on inwards, is an
            --  object too. An element of an array is left out: the index
            --  that picked it was read when the call was made, and State
            --  is what holds once it has returned.
            declare
               Place : constant Located_Object :=
                 Location
                   (Actual,
                    (State => Flow, Symbols => State, Supported => True,
                     Object_Bindings => Object_Binding_Vectors.Empty_Vector,
                     Failure_Reason => No_Unsupported_Reason,
                     Failure_Node => Libadalang.Analysis.No_Ada_Node,
                     Inlining_Path => Null_Unbounded_String, Depth => 0,
                     Priming_Old => False, Expanded => 0));
            begin
               if Actual.Kind = Libadalang.Common.Ada_Dotted_Name
                 and then not Libadalang.Analysis.Is_Null (Place.Object)
                 and then Length (Place.Path) > 0
                 and then Ada.Strings.Unbounded.Index (Place.Path, "@") = 0
                 and then Domain.Classify (Place.Object) = Domain.Tracked
               then
                  Set_Frame_Object (Frame, Formal, Place.Object, Place.Path);
               end if;
            end;
            return;
         end if;
         Decl := Id.As_Name.P_Referenced_Decl;
         if not Libadalang.Analysis.Is_Null (Decl)
           and then Decl.Kind in Libadalang.Common.Ada_Object_Decl_Range
                               | Libadalang.Common.Ada_Param_Spec
           and then Domain.Classify (Referenced_Key (Id)) = Domain.Tracked
         then
            Set_Frame_Object (Frame, Formal, Referenced_Key (Id));
         end if;
      end;
   exception
      when others =>
         Block_Formal (Frame, Formal);
   end Bind_Formal;

   procedure Bind_Record
     (Frame  : in out Contract_Frame;
      Formal : Libadalang.Analysis.Ada_Node;
      Actual : Libadalang.Analysis.Expr'Class;
      State  : Symbolic_State;
      Flow   : Domain.Flow_State)
   is
      Context : constant Translation_Context :=
        (State => Flow, Symbols => State, Supported => True,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Place   : Located_Object;
   begin
      if Libadalang.Analysis.Is_Null (Formal)
        or else Libadalang.Analysis.Is_Null (Actual)
        or else Formal.Kind /= Libadalang.Common.Ada_Defining_Name
        or else Formal_Class (Formal.As_Defining_Name) = Other_Type
        or else
          (Formal_Class (Formal.As_Defining_Name) = Array_Type
           and then
             (May_Slide (Formal.As_Defining_Name, Actual)
              or else not Enclosing_Param_Spec (Formal.As_Defining_Name)
                            .F_Type_Expr.P_Designated_Type_Decl
                            .P_Is_Definite_Subtype))
      then
         return;
      end if;

      --  An object that is not initialized has no component to read: the
      --  formal is then left to what Bind_Actual made of it.
      Place := Location (Actual, Context);
      if not Libadalang.Analysis.Is_Null (Place.Object)
        and then Domain.Classify (Place.Object) = Domain.Tracked
        and then Domain.Flow_Initialization (Flow, Place.Object) =
          Domain.Bool_True
      then
         Set_Frame_Object (Frame, Formal, Place.Object, Place.Path);
      end if;
   exception
      when others =>
         Block_Formal (Frame, Formal);
   end Bind_Record;

   function Assume_In_Frame
     (State     : Symbolic_State;
      Frame     : Contract_Frame;
      Condition : Libadalang.Analysis.Expr;
      Flow      : Domain.Flow_State) return Symbolic_State
   is
      Result     : Symbolic_State := State;
      Any        : Boolean := False;
      Frame_Flow : Domain.Flow_State := Flow;
      Objects    : Object_Binding_Vectors.Vector;

      procedure Take (Node : Libadalang.Analysis.Expr'Class) is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return;
         elsif Node.Kind = Libadalang.Common.Ada_Paren_Expr then
            Take (Node.As_Paren_Expr.F_Expr);
            return;
         elsif Node.Kind in Libadalang.Common.Ada_Bin_Op_Range
           and then Node.As_Bin_Op.F_Op in
             Libadalang.Common.Ada_Op_And
               | Libadalang.Common.Ada_Op_And_Then
           and then not Eval.Is_User_Operator (Node)
         then
            Take (Node.As_Bin_Op.F_Left);
            Take (Node.As_Bin_Op.F_Right);
            return;
         end if;

         declare
            --  The formals have their terms in this context only: of what
            --  the translation leaves, the bindings are not kept.
            Context : Translation_Context :=
              (State => Frame_Flow, Symbols => Result, Supported => True,
               Object_Bindings => Objects,
               Failure_Reason => No_Unsupported_Reason,
               Failure_Node => Libadalang.Analysis.No_Ada_Node,
               Inlining_Path => Null_Unbounded_String, Depth => 0,
               Priming_Old => False, Expanded => 0);
            Term    : Unbounded_String;
            Present : Boolean := False;
         begin
            for Item of Frame.Scalars loop
               Set_Binding (Context.Symbols, Item);
            end loop;
            Term := Boolean_Term (Node, Context);
            if not Context.Supported or else Length (Term) = 0 then
               return;
            end if;

            Result.Roots := Context.Symbols.Roots;
            Result.Assumptions := Context.Symbols.Assumptions;
            for Item of Result.Assumptions loop
               Present := Present or else Item = Term;
            end loop;
            if not Present then
               Result.Assumptions.Append (Term);
            end if;
            Any := True;
         end;
      end Take;
   begin
      if not State.Supported or else Libadalang.Analysis.Is_Null (Condition)
      then
         return Havoc;
      end if;

      for Item of Frame.Scalars loop
         Domain.Flow_Havoc (Frame_Flow, Item.Key.Object);
         Domain.Flow_Set_Initialized
           (Frame_Flow, Item.Key.Object, Domain.Bool_True);
      end loop;
      for Item of Frame.Objects loop
         --  A blocked formal is no object: nothing reads it as a scalar,
         --  nothing finds an object behind it.
         if Libadalang.Analysis.Is_Null (Item.Actual) then
            Domain.Flow_Havoc (Frame_Flow, Item.Formal);
         end if;
         Objects.Append
           ((Formal => Item.Formal, Actual => Item.Actual,
             Path   => Item.Path));
      end loop;

      Take (Condition);
      return (if Any then Result else Havoc);
   exception
      when others =>
         return Havoc;
   end Assume_In_Frame;

   --  What a write leaves of what Forget_Values_Of would renew: with
   --  Access_Values, an access value outside an element; with Named_Parts,
   --  that and a scalar read in an element as well.
   type Kept_Values is (Nothing, Access_Values, Named_Parts);

   --  As Forget_Composite_Values, for the objects Touched is True for when
   --  it is given.
   function Forget_Values_Of
     (State       : Symbolic_State;
      Writer      : Libadalang.Analysis.Ada_Node'Class;
      Touched     : access function
        (Object : Libadalang.Analysis.Ada_Node) return Boolean;
      Kept        : Kept_Values := Nothing)
      return Symbolic_State
   is
      Result : Symbolic_State := State;

      --  The key gets a symbol of its own, named after the writer: what
      --  earlier facts say of the old value they still say of the old
      --  symbol.
      procedure Renew (Key : Symbol_Key; Sort : Scalar_Sort; Prefix : String)
      is
         Name : constant String := Root_Name (Key, Prefix);
      begin
         Add_Root (Result, Name, Key, Sort, Domain.Empty_Flow_State);
         Set_Binding
           (Result,
            (Key  => Key,
             Sort => Sort,
             Term => To_Unbounded_String (Name)));
      end Renew;

      --  True for what a write to elements of an array can change: a
      --  value that is not a scalar, and a scalar read in an element, but
      --  for what is Kept, and for X'Loop_Entry, a value of the past.
      function Stale (Key : Symbol_Key; Sort : Scalar_Sort) return Boolean is
        ((Sort = Opaque_Sort
          or else
            (Kept /= Named_Parts
             and then Ada.Strings.Unbounded.Index (Key.Path, "@") /= 0))
         and then not (Kept /= Nothing and then Is_Access_Value (Key))
         and then not Is_Entry_Path (Key.Path)
         and then (Touched = null or else Touched (Key.Object)));
   begin
      if not State.Supported or else Libadalang.Analysis.Is_Null (Writer) then
         return Havoc;
      end if;

      declare
         Prefix : constant String := Writer_Prefix (Writer);
      begin
         for Root of State.Roots loop
            if Stale (Root.Key, Root.Sort) then
               Renew (Root.Key, Root.Sort, Prefix);
            end if;
         end loop;
         for Binding of State.Bindings loop
            if Stale (Binding.Key, Binding.Sort) then
               Renew (Binding.Key, Binding.Sort, Prefix);
            end if;
         end loop;
      end;
      return Result;
   exception
      when others =>
         return Havoc;
   end Forget_Values_Of;

   function Forget_Composite_Values
     (State  : Symbolic_State;
      Writer : Libadalang.Analysis.Ada_Node'Class) return Symbolic_State
   is (Forget_Values_Of (State, Writer, null));

   function Forget_Element_Values
     (State  : Symbolic_State;
      Writer : Libadalang.Analysis.Ada_Node'Class) return Symbolic_State
   is (Forget_Values_Of (State, Writer, null, Kept => Access_Values));

   function Forget_Designated
     (State  : Symbolic_State;
      Writer : Libadalang.Analysis.Ada_Node'Class) return Symbolic_State
   is (Forget_Values_Of (State, Writer, null, Kept => Named_Parts));

   function Forget_Elements
     (State   : Symbolic_State;
      Writer  : Libadalang.Analysis.Ada_Node'Class;
      Written : Libadalang.Analysis.Ada_Node) return Symbolic_State
   is
      --  The declaration and the body of a subprogram name each of its
      --  parameters, a key being of either.
      function Canonical
        (Name : Libadalang.Analysis.Ada_Node) return Libadalang.Analysis.Ada_Node
      is (Libadalang.Analysis.Ada_Node (Name.As_Defining_Name.P_Canonical_Part));

      Target : constant Libadalang.Analysis.Ada_Node := Canonical (Written);

      --  True for an object the write may change a part of: the array
      --  written, an object that renames another, and whatever the key
      --  does not say.
      function Touched (Object : Libadalang.Analysis.Ada_Node) return Boolean
      is
      begin
         if Libadalang.Analysis.Is_Null (Object)
           or else Object.Kind /= Libadalang.Common.Ada_Defining_Name
         then
            return True;
         end if;
         declare
            Decl : constant Libadalang.Analysis.Basic_Decl :=
              Object.As_Defining_Name.P_Basic_Decl;
         begin
            return Canonical (Object) = Target
              or else
                (Decl.Kind in Libadalang.Common.Ada_Object_Decl_Range
                 and then not Libadalang.Analysis.Is_Null
                   (Decl.As_Object_Decl.F_Renaming_Clause))
              or else Decl.Kind not in Libadalang.Common.Ada_Object_Decl_Range
                                     | Libadalang.Common.Ada_Param_Spec;
         end;
      exception
         when others =>
            return True;
      end Touched;
   begin
      if Libadalang.Analysis.Is_Null (Target) then
         return Havoc;
      end if;
      return Forget_Values_Of (State, Writer, Touched'Access);
   exception
      when others =>
         return Havoc;
   end Forget_Elements;

   --  Gives each key of State that Renewed selects a symbol of its own. A
   --  key is live when it has a binding, or a root under its own name: any
   --  other root is a symbol some term uses, not the value of an object.
   function Renew_Keys
     (State   : Symbolic_State;
      Writer  : Libadalang.Analysis.Ada_Node'Class;
      After   : Domain.Flow_State;
      Renewed : not null access function (Key : Symbol_Key) return Boolean)
      return Symbolic_State
   is
      Result : Symbolic_State := State;
      Prefix : constant String := Writer_Prefix (Writer);

      --  The bounds an element of an array is given where component
      --  subtypes hold (Element_Term), which its renewed value keeps: the
      --  bounds of a root of Key that has them, for the value of a part of
      --  an object (a record component gets its own from its declaration).
      function Kept_Bounds (Key : Symbol_Key) return Domain.Abstract_Range is
      begin
         if Component_Subtypes_Hold
           and then Key.Component = Key.Object
           and then Length (Key.Path) > 0
         then
            for Root of State.Roots loop
               if Root.Key = Key and then Root.Has_Low and then Root.Has_High
               then
                  return (Has_Low => True, Low => Root.Low,
                          Has_High => True, High => Root.High);
               end if;
            end loop;
         end if;
         return Domain.Unknown_Range;
      end Kept_Bounds;

      procedure Renew (Key : Symbol_Key; Sort : Scalar_Sort) is
         Name : constant String := Root_Name (Key, Prefix);
      begin
         Add_Root
           (Result, Name, Key, Sort, After,
            Explicit_Bounds =>
              (if Sort = Integer_Sort then Kept_Bounds (Key)
               else Domain.Unknown_Range));
         Set_Binding
           (Result,
            (Key => Key, Sort => Sort, Term => To_Unbounded_String (Name)));
      end Renew;
   begin
      --  X'Loop_Entry is a value of the past, which no write changes.
      for Root of State.Roots loop
         if Binding_Index (State, Root.Key) = 0
           and then To_String (Root.Name) = Root_Name (Root.Key)
           and then not Is_Entry_Path (Root.Key.Path)
           and then not Fixed_Discriminant (Root.Key)
           and then Renewed (Root.Key)
         then
            Renew (Root.Key, Root.Sort);
         end if;
      end loop;
      for Binding of State.Bindings loop
         if not Is_Entry_Path (Binding.Key.Path)
           and then not Fixed_Discriminant (Binding.Key)
           and then Renewed (Binding.Key)
         then
            Renew (Binding.Key, Binding.Sort);
         end if;
      end loop;
      return Result;
   end Renew_Keys;

   function Forget_Unowned_Values
     (State      : Symbolic_State;
      Writer     : Libadalang.Analysis.Ada_Node'Class;
      Scope      : Libadalang.Analysis.Ada_Node;
      After      : Domain.Flow_State;
      Keep_Parts : Boolean := False;
      Left_Alone : access function
        (Object : Libadalang.Analysis.Ada_Node) return Boolean := null)
      return Symbolic_State
   is
      function Owned (Object : Libadalang.Analysis.Ada_Node) return Boolean
      is
         Current : Libadalang.Analysis.Ada_Node := Object;
      begin
         if Libadalang.Analysis.Is_Null (Scope) then
            return False;
         end if;
         while not Libadalang.Analysis.Is_Null (Current) loop
            if Current = Scope then
               return True;
            end if;
            Current := Current.Parent;
         end loop;
         return False;
      end Owned;

      --  A parameter of Scope as its declaration names it, which its
      --  contracts use.
      function Declared_Formal
        (Object : Libadalang.Analysis.Ada_Node) return Boolean is
      begin
         if Libadalang.Analysis.Is_Null (Scope)
           or else Scope.Kind not in Libadalang.Common.Ada_Base_Subp_Body
         then
            return False;
         end if;
         for Param of Scope.As_Base_Subp_Body.F_Subp_Spec.P_Params loop
            for Id of Param.F_Ids loop
               if Declaration_Formal (Libadalang.Analysis.Ada_Node (Id)) =
                 Object
               then
                  return True;
               end if;
            end loop;
         end loop;
         return False;
      exception
         when others =>
            return False;
      end Declared_Formal;

      --  A constant, or a generic formal object of mode in, has the value
      --  it was given when it was elaborated, and so have its parts: no
      --  call changes them.
      function Fixed (Object : Libadalang.Analysis.Ada_Node) return Boolean
      is
         Decl : Libadalang.Analysis.Basic_Decl;
      begin
         if Libadalang.Analysis.Is_Null (Object)
           or else Object.Kind /= Libadalang.Common.Ada_Defining_Name
           or else Domain.Classify (Object) /= Domain.Tracked
         then
            return False;
         end if;
         Decl := Object.As_Defining_Name.P_Basic_Decl;
         if not Libadalang.Analysis.Is_Null (Decl)
           and then Decl.Kind = Libadalang.Common.Ada_Generic_Formal_Obj_Decl
         then
            Decl := Decl.As_Generic_Formal_Obj_Decl.F_Decl;
         end if;
         if Libadalang.Analysis.Is_Null (Decl)
           or else Decl.Kind not in Libadalang.Common.Ada_Object_Decl_Range
           or else not Libadalang.Analysis.Is_Null
                         (Decl.As_Object_Decl.F_Renaming_Clause)
         then
            return False;
         end if;
         return Decl.As_Object_Decl.F_Has_Constant
           or else
             (not Libadalang.Analysis.Is_Null (Decl.Parent)
              and then Decl.Parent.Kind =
                Libadalang.Common.Ada_Generic_Formal_Obj_Decl
              and then Decl.As_Object_Decl.F_Mode.Kind in
                Libadalang.Common.Ada_Mode_In | Libadalang.Common.Ada_Mode_Default);
      exception
         when others =>
            return False;
      end Fixed;

      function Renewed (Key : Symbol_Key) return Boolean is
        (not Fixed (Key.Object)
         and then not
           (Left_Alone /= null
            and then not Owned (Key.Object)
            and then Left_Alone (Key.Object))
         and then
           (if Keep_Parts
            then not Owned (Key.Object)
                 and then not Declared_Formal (Key.Object)
            else not Libadalang.Analysis.Is_Null (Key.Component)
              or else not Owned (Key.Object)));
   begin
      if not State.Supported or else Libadalang.Analysis.Is_Null (Writer) then
         return Havoc;
      end if;
      return Renew_Keys (State, Writer, After, Renewed'Access);
   exception
      when others =>
         return Havoc;
   end Forget_Unowned_Values;

   function Forget_Object
     (State  : Symbolic_State;
      Writer : Libadalang.Analysis.Ada_Node'Class;
      Object : Libadalang.Analysis.Ada_Node;
      After  : Domain.Flow_State) return Symbolic_State
   is
      --  The body's statements name a parameter by the body's defining
      --  name, its contracts by the declaration's: a write is of both.
      function Renewed (Key : Symbol_Key) return Boolean is
        (Key.Object = Object or else Key.Object = Declaration_Formal (Object));
   begin
      if not State.Supported or else Libadalang.Analysis.Is_Null (Writer) then
         return Havoc;
      elsif Libadalang.Analysis.Is_Null (Object) then
         return State;
      elsif Domain.Classify (Object) /= Domain.Tracked then
         --  A write that may change what other names denote.
         return Havoc;
      end if;
      return Renew_Keys (State, Writer, After, Renewed'Access);
   exception
      when others =>
         return Havoc;
   end Forget_Object;

   --  Where in its object the part Key is the value of lies, as a
   --  Located_Object's path: "" for the whole object. What is known of
   --  Object'Constrained (Constrained_Key) is taken for the whole.
   function Key_Path (Key : Symbol_Key) return String is
     (if Libadalang.Analysis.Is_Null (Key.Component)
        or else Key.Component = Key.Object
        or else Key.Component.Kind = Libadalang.Common.Ada_Defining_Name_List
      then To_String (Key.Path)
      else To_String (Key.Path) & "." &
        Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text (Key.Component)));

   --  True when the parts at paths Left and Right of one object share
   --  storage: one of them is the other, or a part of it.
   function Overlapping
     (Left, Right : String)  --  adalang-analyzer: ignore Swappable_Parameters
      return Boolean
   is
      function Within (Inner, Outer : String) return Boolean is
        (Inner'Length >= Outer'Length
         and then Inner (Inner'First .. Inner'First + Outer'Length - 1) =
           Outer
         and then
           (Inner'Length = Outer'Length
            or else Inner (Inner'First + Outer'Length) in '.' | '@'));
   begin
      return Within (Left, Right) or else Within (Right, Left);
   end Overlapping;

   --  State after Writer has changed the part of an object at Place: each
   --  key of what overlaps it gets a value of its own, and what State
   --  says of the other parts of the object stands. With Others_Too,
   --  where another name may denote the object, each part of every other
   --  object gets a value of its own as well.
   function Forget_Overlapping
     (State      : Symbolic_State;
      Writer     : Libadalang.Analysis.Ada_Node'Class;
      Place      : Located_Object;
      After      : Domain.Flow_State;
      Others_Too : Boolean := False) return Symbolic_State
   is
      Path : constant String := To_String (Place.Path);

      function Renewed (Key : Symbol_Key) return Boolean is
        (if Key.Object = Place.Object
           or else Key.Object = Declaration_Formal (Place.Object)
         then Overlapping (Key_Path (Key), Path)
         else Others_Too
           and then not Libadalang.Analysis.Is_Null (Key.Component));
   begin
      return Renew_Keys (State, Writer, After, Renewed'Access);
   end Forget_Overlapping;

   function With_Flow_Ranges
     (State : Symbolic_State;
      Flow  : Domain.Flow_State) return Symbolic_State
   is
      Result : Symbolic_State := State;

      procedure Bound (Term : String; Key : Symbol_Key) is
         Bounds : constant Domain.Abstract_Range :=
           Domain.Flow_Range_Lookup (Flow, Key.Object);

         procedure Add (Fact : String) is
         begin
            for Item of Result.Assumptions loop
               if To_String (Item) = Fact then
                  return;
               end if;
            end loop;
            Result.Assumptions.Append (To_Unbounded_String (Fact));
         end Add;
      begin
         --  Bounds that exclude every value come from a path the domain
         --  found infeasible: nothing is said of them (as of such roots,
         --  FP-098).
         if Bounds.Has_Low and then Bounds.Has_High
           and then Bounds.Low > Bounds.High
         then
            return;
         end if;
         if Bounds.Has_Low then
            Add ("(<= " & SMT_Integer (Bounds.Low) & " " & Term & ")");
         end if;
         if Bounds.Has_High then
            Add ("(<= " & Term & " " & SMT_Integer (Bounds.High) & ")");
         end if;
      end Bound;

      --  The value of a whole scalar object, which the interval domain
      --  tracks: none of a part of one.
      function Whole_Scalar (Key : Symbol_Key; Sort : Scalar_Sort)
        return Boolean
      is
        (Sort = Integer_Sort
         and then Libadalang.Analysis.Is_Null (Key.Component)
         and then Length (Key.Path) = 0
         and then not Libadalang.Analysis.Is_Null (Key.Object));
   begin
      if not State.Supported then
         return State;
      end if;
      for Binding of State.Bindings loop
         if Whole_Scalar (Binding.Key, Binding.Sort) then
            Bound (To_String (Binding.Term), Binding.Key);
         end if;
      end loop;
      --  A root under its own name, with no binding, is the value the
      --  object still has.
      for Root of State.Roots loop
         if Whole_Scalar (Root.Key, Root.Sort)
           and then Binding_Index (State, Root.Key) = 0
           and then To_String (Root.Name) = Root_Name (Root.Key)
         then
            Bound (To_String (Root.Name), Root.Key);
         end if;
      end loop;
      return Result;
   exception
      when others =>
         return State;
   end With_Flow_Ranges;

   --  Where Part is, when that is a part of a tracked object its name
   --  settles, the object being declared as one or a parameter; Nowhere
   --  otherwise. The parameter of "for E of A" names an element of A, and
   --  writing a part of it writes A.
   function Settled_Place
     (Part : Libadalang.Analysis.Ada_Node'Class;
      Flow : Domain.Flow_State) return Located_Object
   is
      Context : constant Translation_Context :=
        (State => Flow, Symbols => Empty_Symbolic_State, Supported => True,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Place   : constant Located_Object := Location (Part, Context);
   begin
      if Libadalang.Analysis.Is_Null (Place.Object)
        or else Length (Place.Path) = 0
        or else Place.Object.Kind /= Libadalang.Common.Ada_Defining_Name
        or else Domain.Classify (Place.Object) /= Domain.Tracked
        or else Place.Object.As_Defining_Name.P_Basic_Decl.Kind not in
          Libadalang.Common.Ada_Object_Decl
            | Libadalang.Common.Ada_Param_Spec
      then
         return Nowhere;
      end if;
      return Place;
   exception
      when others =>
         return Nowhere;
   end Settled_Place;

   function Settled_Object
     (Part : Libadalang.Analysis.Ada_Node'Class;
      Flow : Domain.Flow_State) return Libadalang.Analysis.Ada_Node
   is (Settled_Place (Part, Flow).Object);

   function Is_Settled_Part
     (Part : Libadalang.Analysis.Ada_Node'Class;
      Flow : Domain.Flow_State) return Boolean
   is (not Libadalang.Analysis.Is_Null (Settled_Place (Part, Flow).Object));

   function Forget_Part
     (State  : Symbolic_State;
      Writer : Libadalang.Analysis.Ada_Node'Class;
      Part   : Libadalang.Analysis.Ada_Node'Class;
      After  : Domain.Flow_State) return Symbolic_State
   is
      Place : constant Located_Object := Settled_Place (Part, After);
   begin
      if not State.Supported or else Libadalang.Analysis.Is_Null (Writer)
        or else Libadalang.Analysis.Is_Null (Place.Object)
      then
         return Havoc;
      end if;
      return Forget_Overlapping (State, Writer, Place, After);
   exception
      when others =>
         return Havoc;
   end Forget_Part;

   function Forget_Element_Part
     (State  : Symbolic_State;
      Writer : Libadalang.Analysis.Ada_Node'Class;
      Dest   : Libadalang.Analysis.Name'Class;
      After  : Domain.Flow_State;
      Shared : Boolean) return Symbolic_State
   is
      Place : Located_Object := Settled_Place (Dest, After);

      --  True for an object that renames another, and for anything that is
      --  no object nor parameter (as Forget_Elements).
      function Unsettled (Object : Libadalang.Analysis.Ada_Node) return Boolean
      is
      begin
         if Libadalang.Analysis.Is_Null (Object)
           or else Object.Kind /= Libadalang.Common.Ada_Defining_Name
         then
            return True;
         end if;
         declare
            Decl : constant Libadalang.Analysis.Basic_Decl :=
              Object.As_Defining_Name.P_Basic_Decl;
         begin
            return
              (Decl.Kind in Libadalang.Common.Ada_Object_Decl_Range
               and then not Libadalang.Analysis.Is_Null
                 (Decl.As_Object_Decl.F_Renaming_Clause))
              or else Decl.Kind not in Libadalang.Common.Ada_Object_Decl_Range
                                     | Libadalang.Common.Ada_Param_Spec;
         end;
      exception
         when others =>
            return True;
      end Unsettled;

      function Renewed (Key : Symbol_Key) return Boolean is
      begin
         if Key.Object = Place.Object
           or else Key.Object = Declaration_Formal (Place.Object)
         then
            return Overlapping (Key_Path (Key), To_String (Place.Path));
         elsif Shared and then not Libadalang.Analysis.Is_Null (Key.Component)
         then
            return True;
         end if;
         return Unsettled (Key.Object)
           and then
             (Key.Component = Key.Object
              or else Ada.Strings.Unbounded.Index (Key.Path, "@") /= 0);
      end Renewed;
   begin
      if not State.Supported or else Libadalang.Analysis.Is_Null (Writer)
        or else Dest.Kind /= Libadalang.Common.Ada_Call_Expr
      then
         return Havoc;
      end if;
      if Libadalang.Analysis.Is_Null (Place.Object) then
         Place := Settled_Place (Dest.As_Call_Expr.F_Name, After);
      end if;
      if Libadalang.Analysis.Is_Null (Place.Object) then
         return Havoc;
      end if;
      return Renew_Keys (State, Writer, After, Renewed'Access);
   exception
      when others =>
         return Havoc;
   end Forget_Element_Part;

   --  True for a value that is a record, seen through a private type.
   --  The record type Typ is, through subtypes and a private view, where
   --  it is not tagged and has known discriminants: the declaration that
   --  lists them. Null otherwise.
   function Discriminated_Record
     (Typ : Libadalang.Analysis.Base_Type_Decl'Class)
      return Libadalang.Analysis.Base_Type_Decl
   is
      Max_Depth : constant := 16;
      Full : Libadalang.Analysis.Base_Type_Decl :=
        Libadalang.Analysis.Base_Type_Decl (Typ);
   begin
      for Depth in 1 .. Max_Depth loop
         exit when Libadalang.Analysis.Is_Null (Full)
           or else Full.Kind /= Libadalang.Common.Ada_Subtype_Decl;
         Full := Full.As_Subtype_Decl.F_Subtype.P_Designated_Type_Decl;
      end loop;
      if Libadalang.Analysis.Is_Null (Full) then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      if Full.P_Is_Private then
         Full := Full.P_Full_View;
      end if;
      if Libadalang.Analysis.Is_Null (Full)
        or else Full.Kind /= Libadalang.Common.Ada_Concrete_Type_Decl
        or else Full.P_Is_Tagged_Type
        or else Libadalang.Analysis.Is_Null
          (Full.As_Concrete_Type_Decl.F_Discriminants)
        or else Full.As_Concrete_Type_Decl.F_Discriminants.Kind /=
          Libadalang.Common.Ada_Known_Discriminant_Part
        or else Full.As_Type_Decl.F_Type_Def.Kind /=
          Libadalang.Common.Ada_Record_Type_Def
      then
         return Libadalang.Analysis.No_Base_Type_Decl;
      end if;
      return Full;
   exception
      when others =>
         return Libadalang.Analysis.No_Base_Type_Decl;
   end Discriminated_Record;

   function Is_Discriminated_Record
     (Typ : Libadalang.Analysis.Base_Type_Decl'Class) return Boolean is
     (not Libadalang.Analysis.Is_Null (Discriminated_Record (Typ)));

   --  The sort of the value of the discriminant Spec in a term: Boolean,
   --  or the integer sort an enumeration shares.
   function Discriminant_Sort
     (Spec : Libadalang.Analysis.Discriminant_Spec) return Scalar_Sort
   is
      Info : constant Sort_Resolution :=
        Type_Sort (Spec.F_Type_Expr.P_Designated_Type_Decl);
   begin
      return (if Info.Supported and then Info.Sort = Boolean_Sort
              then Boolean_Sort else Integer_Sort);
   end Discriminant_Sort;

   --  The expression that gives the discriminant Discr, at Position among
   --  the discriminants of the type, in Aggregate: by its name, or by its
   --  position among the positional associations, which come first (RM
   --  4.3.1). Null where there is none, and for an extension aggregate.
   function Aggregate_Discriminant
     (Aggregate : Libadalang.Analysis.Aggregate;
      Discr     : Libadalang.Analysis.Ada_Node;
      Position  : Positive) return Libadalang.Analysis.Expr
   is
      Positional : Natural := 0;
      Name_Text  : constant String :=
        Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text (Discr));
   begin
      if not Libadalang.Analysis.Is_Null (Aggregate.F_Ancestor_Expr) then
         return Libadalang.Analysis.No_Expr;
      end if;
      for Assoc of Aggregate.F_Assocs loop
         if Assoc.Kind = Libadalang.Common.Ada_Aggregate_Assoc then
            declare
               Item : constant Libadalang.Analysis.Aggregate_Assoc :=
                 Assoc.As_Aggregate_Assoc;
            begin
               if Item.F_Designators.Children_Count = 0 then
                  Positional := Positional + 1;
                  if Positional = Position then
                     return Item.F_R_Expr;
                  end if;
               else
                  for Index in 1 .. Item.F_Designators.Children_Count loop
                     declare
                        D : constant Libadalang.Analysis.Ada_Node :=
                          Item.F_Designators.Child (Index);
                     begin
                        if D.Kind = Libadalang.Common.Ada_Identifier
                          and then Adalang_Analyzer.Text_Utils
                            .Normalize_Rule_Name
                              (Adalang_Analyzer.Ada_Text.Node_Text (D)) =
                            Name_Text
                        then
                           return Item.F_R_Expr;
                        end if;
                     end;
                  end loop;
               end if;
            end;
         end if;
      end loop;
      return Libadalang.Analysis.No_Expr;
   exception
      when others =>
         return Libadalang.Analysis.No_Expr;
   end Aggregate_Discriminant;

   --  Result, the state after the record at Target was given Value, with
   --  the discriminants of Target those an aggregate Value gives, read in
   --  Prior and Flow, the state before: where the discriminant check of the
   --  assignment passes, Target has them after it. Result for any other
   --  Value.
   function With_Aggregate_Discriminants
     (Result : Symbolic_State;
      Prior  : Symbolic_State;  --  adalang-analyzer: ignore Swappable_Parameters
      Flow   : Domain.Flow_State;
      Target : Located_Object;
      Value  : Libadalang.Analysis.Expr'Class) return Symbolic_State
   is
      Updated     : Symbolic_State := Result;
      Source      : Libadalang.Analysis.Expr :=
        Libadalang.Analysis.Expr (Value);
      Record_Type : Libadalang.Analysis.Base_Type_Decl;
      Position    : Natural := 0;
   begin
      if not Result.Supported
        or else Libadalang.Analysis.Is_Null (Target.Object)
      then
         return Result;
      end if;
      loop
         if Source.Kind = Libadalang.Common.Ada_Paren_Expr then
            Source := Source.As_Paren_Expr.F_Expr;
         elsif Source.Kind = Libadalang.Common.Ada_Qual_Expr then
            Source := Source.As_Qual_Expr.F_Suffix;
         else
            exit;
         end if;
      end loop;
      if Source.Kind /= Libadalang.Common.Ada_Aggregate then
         return Result;
      end if;
      Record_Type := Discriminated_Record (Source.P_Expression_Type);
      if Libadalang.Analysis.Is_Null (Record_Type) then
         return Result;
      end if;
      for Spec of Record_Type.As_Concrete_Type_Decl.F_Discriminants
                    .As_Known_Discriminant_Part.F_Discr_Specs
      loop
         for Id of Spec.As_Discriminant_Spec.F_Ids loop
            Position := Position + 1;
            declare
               Item  : constant Libadalang.Analysis.Expr :=
                 Aggregate_Discriminant
                   (Source.As_Aggregate, Libadalang.Analysis.Ada_Node (Id),
                    Position);
               Trial : Translation_Context :=
                 (State => Flow, Symbols => Prior, Supported => Prior.Supported,
                  Object_Bindings => Object_Binding_Vectors.Empty_Vector,
                  Failure_Reason => No_Unsupported_Reason,
                  Failure_Node => Libadalang.Analysis.No_Ada_Node,
                  Inlining_Path => Null_Unbounded_String, Depth => 0,
                  Priming_Old => False, Expanded => 0);
               Sort  : constant Scalar_Sort :=
                 Discriminant_Sort (Spec.As_Discriminant_Spec);
               Term  : Unbounded_String;
            begin
               if not Libadalang.Analysis.Is_Null (Item) then
                  Term :=
                    (if Sort = Boolean_Sort then Boolean_Term (Item, Trial)
                     else Integer_Term (Item, Trial));
                  if Trial.Supported and then Length (Term) > 0 then
                     for Root of Trial.Symbols.Roots loop
                        Include_Root (Updated, Root);
                     end loop;
                     for Fact of Trial.Symbols.Assumptions loop
                        if not Updated.Assumptions.Contains (Fact) then
                           Updated.Assumptions.Append (Fact);
                        end if;
                     end loop;
                     Set_Binding
                       (Updated,
                        (Key  => (Object    => Target.Object,
                                  Component => Libadalang.Analysis.Ada_Node (Id),
                                  Path      => Target.Path),
                         Sort => Sort,
                         Term => Term));
                  end if;
               end if;
            end;
         end loop;
      end loop;
      return Updated;
   exception
      when others =>
         return Result;
   end With_Aggregate_Discriminants;

   function With_Declared_Discriminants
     (State     : Symbolic_State;
      Object    : Libadalang.Analysis.Ada_Node;
      Type_Expr : Libadalang.Analysis.Type_Expr'Class;
      Flow      : Domain.Flow_State) return Symbolic_State
   is
      Updated    : Symbolic_State := State;
      Constraint : Libadalang.Analysis.Constraint;
   begin
      if not State.Supported
        or else Libadalang.Analysis.Is_Null (Object)
        or else Libadalang.Analysis.Is_Null (Type_Expr)
        or else Type_Expr.Kind /= Libadalang.Common.Ada_Subtype_Indication
      then
         return State;
      end if;
      Constraint := Type_Expr.As_Subtype_Indication.F_Constraint;
      if Libadalang.Analysis.Is_Null (Constraint)
        or else Constraint.Kind /= Libadalang.Common.Ada_Composite_Constraint
        or else not Constraint.As_Composite_Constraint
          .P_Is_Discriminant_Constraint
        or else Libadalang.Analysis.Is_Null
          (Discriminated_Record (Type_Expr.P_Designated_Type_Decl))
      then
         return State;
      end if;
      for Pair of Constraint.As_Composite_Constraint.P_Discriminant_Params loop
         declare
            Discr : constant Libadalang.Analysis.Ada_Node :=
              Canonical_Discriminant
                (Libadalang.Analysis.Ada_Node (Libadalang.Analysis.Param (Pair)));
            Item  : constant Libadalang.Analysis.Expr :=
              Libadalang.Analysis.Expr (Libadalang.Analysis.Actual (Pair));
            Trial : Translation_Context :=
              (State => Flow, Symbols => State, Supported => State.Supported,
               Object_Bindings => Object_Binding_Vectors.Empty_Vector,
               Failure_Reason => No_Unsupported_Reason,
               Failure_Node => Libadalang.Analysis.No_Ada_Node,
               Inlining_Path => Null_Unbounded_String, Depth => 0,
               Priming_Old => False, Expanded => 0);
            Sort  : Scalar_Sort;
            Term  : Unbounded_String;
         begin
            if not Libadalang.Analysis.Is_Null (Discr)
              and then Discr.Kind = Libadalang.Common.Ada_Defining_Name
              and then Discr.As_Defining_Name.P_Basic_Decl.Kind =
                Libadalang.Common.Ada_Discriminant_Spec
              and then not Libadalang.Analysis.Is_Null (Item)
            then
               Sort := Discriminant_Sort
                 (Discr.As_Defining_Name.P_Basic_Decl.As_Discriminant_Spec);
               Term :=
                 (if Sort = Boolean_Sort then Boolean_Term (Item, Trial)
                  else Integer_Term (Item, Trial));
               if Trial.Supported and then Length (Term) > 0 then
                  for Root of Trial.Symbols.Roots loop
                     Include_Root (Updated, Root);
                  end loop;
                  for Fact of Trial.Symbols.Assumptions loop
                     if not Updated.Assumptions.Contains (Fact) then
                        Updated.Assumptions.Append (Fact);
                     end if;
                  end loop;
                  Set_Binding
                    (Updated,
                     (Key  => (Object => Object, Component => Discr,
                               Path => Null_Unbounded_String),
                      Sort => Sort,
                      Term => Term));
               end if;
            end if;
         end;
      end loop;
      return Updated;
   exception
      when others =>
         return State;
   end With_Declared_Discriminants;

   function With_Declared_Bounds
     (State      : Symbolic_State;
      Object     : Libadalang.Analysis.Ada_Node;
      Decl       : Libadalang.Analysis.Object_Decl;
      Flow       : Domain.Flow_State;
      Predicates : Libadalang.Analysis.Ada_Node_Array) return Symbolic_State
   is
      --  What is said of one bound or of the length: Attribute ("first",
      --  "last" or "length") Relation (an SMT comparison) Term.
      type Bound_Fact is record
         Attribute : Unbounded_String;
         Relation  : Unbounded_String;
         Term      : Unbounded_String;
      end record;
      Facts   : array (1 .. 16) of Bound_Fact;
      Count   : Natural := 0;
      Context : Translation_Context :=
        (State => Flow, Symbols => State, Supported => True,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Type_Expr  : Libadalang.Analysis.Type_Expr;
      Array_Type : Libadalang.Analysis.Base_Type_Decl;

      --  True when Term, an SMT term, is linear: no product of two terms
      --  that are not constants, no division or remainder by a term that
      --  is not one. A fact is in the context of every check after the
      --  declaration, and a nonlinear one can keep a solver from a proof
      --  it finds without it: libkeccak's CV_N : Byte_Array (1 ..
      --  CV_Size_Bytes * N) cost the precondition of the next call. Where
      --  one fact is not linear nothing is said of the object: the rest
      --  alone, in the same context, cost the same precondition of the
      --  same call elsewhere.
      function Is_Linear (Term : String) return Boolean is
         Position : Natural := Term'First;
         Linear   : Boolean := True;

         procedure Skip_Spaces is
         begin
            while Position <= Term'Last and then Term (Position) = ' ' loop
               Position := Position + 1;
            end loop;
         end Skip_Spaces;

         --  Moves past the symbol or numeral at Position; Text is what it
         --  moved past.
         procedure Read_Atom (Text : out Unbounded_String) is
            Start : constant Natural := Position;
         begin
            if Position <= Term'Last and then Term (Position) = '|' then
               Position := Position + 1;
               while Position <= Term'Last and then Term (Position) /= '|'
               loop
                  Position := Position + 1;
               end loop;
               Position := Position + 1;
            else
               while Position <= Term'Last
                 and then Term (Position) not in ' ' | '(' | ')'
               loop
                  Position := Position + 1;
               end loop;
            end if;
            Text := To_Unbounded_String
              (Term (Start .. Natural'Min (Position - 1, Term'Last)));
         end Read_Atom;

         --  Moves past the term at Position; Is_Constant is True when it is
         --  a constant: a numeral, or a sum, difference or product of
         --  constants.
         procedure Read_Term (Is_Constant : out Boolean) is
            Text : Unbounded_String;
         begin
            Skip_Spaces;
            if Position > Term'Last then
               Linear := False;
               Is_Constant := False;
               return;
            elsif Term (Position) /= '(' then
               Read_Atom (Text);
               Is_Constant := Length (Text) > 0
                 and then (for all Item of To_String (Text) =>
                             Item in '0' .. '9');
               return;
            end if;
            Position := Position + 1;
            Skip_Spaces;
            if Position > Term'Last or else Term (Position) /= '(' then
               Read_Atom (Text);
            end if;
            declare
               Head             : constant String := To_String (Text);
               Fixed            : Boolean := Head in "+" | "-" | "*";
               Varying          : Natural := 0;
               Operand          : Natural := 0;
               Constant_Operand : Boolean;
            begin
               if Head = "" then
                  --  An indexed head, (_ ...): read as a term; what it
                  --  heads is not a constant (Fixed is False already).
                  Read_Term (Constant_Operand);
               end if;
               loop
                  Skip_Spaces;
                  exit when Position > Term'Last
                    or else Term (Position) = ')';
                  Operand := Operand + 1;
                  Read_Term (Constant_Operand);
                  if not Constant_Operand then
                     Fixed := False;
                     Varying := Varying + 1;
                     if Operand > 1 and then Head in "div" | "mod" | "rem" | "/"
                     then
                        Linear := False;
                     end if;
                  end if;
               end loop;
               if Position > Term'Last then
                  Linear := False;
               else
                  Position := Position + 1;
               end if;
               if Head = "*" and then Varying > 1 then
                  Linear := False;
               end if;
               Is_Constant := Fixed;
            end;
         end Read_Term;

         Whole_Constant : Boolean;
      begin
         --  Only where the read ends and Linear matter here.
         Read_Term (Whole_Constant);  --  adalang-analyzer: ignore Dead_Store
         Skip_Spaces;
         return Linear and then Position > Term'Last;
      end Is_Linear;

      Nonlinear : Boolean := False;

      procedure Say
        (Attribute, Relation : String;  --  adalang-analyzer: ignore Swappable_Parameters
         Term                : Unbounded_String)
      is
      begin
         if Length (Term) > 0 and then not Is_Linear (To_String (Term)) then
            Nonlinear := True;
         elsif Length (Term) > 0 and then Count < Facts'Last then
            Count := Count + 1;
            Facts (Count) :=
              (To_Unbounded_String (Attribute),
               To_Unbounded_String (Relation), Term);
         end if;
      end Say;

      --  The bounds of the array Name names -- an object, a parameter or
      --  what an access value designates -- or, without a Name, the two
      --  bounds Low .. High are written with, read where the declaration
      --  is elaborated; nothing where either has no term.
      procedure Say_Bounds
        (Name      : Libadalang.Analysis.Name := Libadalang.Analysis.No_Name;
         Low, High : Libadalang.Analysis.Expr := Libadalang.Analysis.No_Expr)
      is
         Of_Name : constant Boolean := not Libadalang.Analysis.Is_Null (Name);
         Trial   : Translation_Context := Context;
         First   : constant Unbounded_String :=
           (if Of_Name then Array_Attribute_Term (Name, "first", Name, Trial)
            else Integer_Term (Low, Trial));
         Last    : constant Unbounded_String :=
           (if Of_Name then Array_Attribute_Term (Name, "last", Name, Trial)
            else Integer_Term (High, Trial));
      begin
         if Trial.Supported and then Length (First) > 0
           and then Length (Last) > 0
         then
            Context := Trial;
            Say ("first", "=", First);
            Say ("last", "=", Last);
         end if;
      end Say_Bounds;

      --  True for a term that is an integer literal.
      function Is_Numeral (Term : String) return Boolean is
        (Term'Length > 0
         and then
           ((for all Item of Term => Item in '0' .. '9')
            or else
              (Term'Length > 4
               and then Term (Term'First .. Term'First + 2) = "(- "
               and then Term (Term'Last) = ')'
               and then
                 (for all Item of Term (Term'First + 3 .. Term'Last - 1) =>
                    Item in '0' .. '9'))));

      --  The parts of Predicate, of the subtype whose declaration Owner
      --  is, that compare the first or last bound or the length of the
      --  current instance with a static value.
      procedure Say_Predicate
        (Predicate : Libadalang.Analysis.Expr;
         Owner     : Libadalang.Analysis.Ada_Node)
      is
         Said : constant Natural := Count;

         --  True where Decl, what a name in Predicate refers to, is the
         --  current instance of the subtype: the declaration of the subtype,
         --  or the object Libadalang has stand for the current instance,
         --  which is given the place of that declaration.
         function Is_Current_Instance
           (Decl : Libadalang.Analysis.Basic_Decl) return Boolean is
         begin
            return not Libadalang.Analysis.Is_Null (Decl)
              and then
                (Libadalang.Analysis."="
                   (Libadalang.Analysis.Ada_Node (Decl), Owner)
                 or else
                   (Decl.Kind = Libadalang.Common.Ada_Synthetic_Object_Decl
                    and then Decl.Unit.Get_Filename = Owner.Unit.Get_Filename
                    and then Natural (Decl.Sloc_Range.Start_Line) =
                               Natural (Owner.Sloc_Range.Start_Line)
                    and then Natural (Decl.Sloc_Range.Start_Column) =
                               Natural (Owner.Sloc_Range.Start_Column)));
         end Is_Current_Instance;

         --  The attribute Side names of the current instance, "" for any
         --  other expression.
         function Attribute_Of
           (Side : Libadalang.Analysis.Expr) return String
         is
         begin
            if Side.Kind /= Libadalang.Common.Ada_Attribute_Ref
              or else Side.As_Attribute_Ref.F_Args.Children_Count /= 0
              or else not Is_Current_Instance
                (Side.As_Attribute_Ref.F_Prefix.P_Referenced_Decl)
            then
               return "";
            end if;
            declare
               Name : constant String :=
                 Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                   (Adalang_Analyzer.Ada_Text.Node_Text
                      (Side.As_Attribute_Ref.F_Attribute));
            begin
               return (if Name in "first" | "last" | "length" then Name
                       else "");
            end;
         exception
            when others =>
               return "";
         end Attribute_Of;
      begin
         if Predicate.Kind = Libadalang.Common.Ada_Paren_Expr then
            Say_Predicate (Predicate.As_Paren_Expr.F_Expr, Owner);
         elsif Predicate.Kind = Libadalang.Common.Ada_Bin_Op
           and then Predicate.As_Bin_Op.F_Op.Kind in
             Libadalang.Common.Ada_Op_And | Libadalang.Common.Ada_Op_And_Then
         then
            Say_Predicate (Predicate.As_Bin_Op.F_Left, Owner);
            Say_Predicate (Predicate.As_Bin_Op.F_Right, Owner);
         elsif Predicate.Kind = Libadalang.Common.Ada_Relation_Op then
            declare
               Left     : constant Libadalang.Analysis.Expr :=
                 Predicate.As_Relation_Op.F_Left;
               Right    : constant Libadalang.Analysis.Expr :=
                 Predicate.As_Relation_Op.F_Right;
               On_Left  : constant String := Attribute_Of (Left);
               On_Right : constant String := Attribute_Of (Right);
               Flipped  : constant Boolean := On_Left = "";
               Other    : constant Libadalang.Analysis.Expr :=
                 (if Flipped then Left else Right);
               Op       : constant Libadalang.Common.Ada_Node_Kind_Type :=
                 Predicate.As_Relation_Op.F_Op.Kind;
               Trial    : Translation_Context := Context;
               Value    : Unbounded_String;
               Relation : Unbounded_String;
            begin
               if (On_Left = "") = (On_Right = "") then
                  return;
               end if;
               Value := Integer_Term (Other, Trial);
               if not Trial.Supported or else not Is_Numeral (To_String (Value))
               then
                  return;
               end if;
               case Op is
                  when Libadalang.Common.Ada_Op_Eq =>
                     Relation := To_Unbounded_String ("=");
                  when Libadalang.Common.Ada_Op_Lt =>
                     Relation := To_Unbounded_String
                       (if Flipped then ">" else "<");
                  when Libadalang.Common.Ada_Op_Lte =>
                     Relation := To_Unbounded_String
                       (if Flipped then ">=" else "<=");
                  when Libadalang.Common.Ada_Op_Gt =>
                     Relation := To_Unbounded_String
                       (if Flipped then "<" else ">");
                  when Libadalang.Common.Ada_Op_Gte =>
                     Relation := To_Unbounded_String
                       (if Flipped then "<=" else ">=");
                  when others =>
                     return;
               end case;
               Say ((if Flipped then On_Right else On_Left),
                    To_String (Relation), Value);
            end;
         end if;
      exception
         when others =>
            --  A predicate that cannot be read whole says nothing.
            Count := Said;
      end Say_Predicate;

      --  False where the declaration can be elaborated more than once in
      --  one run of the subprogram it is in -- in a loop, or in a body
      --  with a goto -- and so give a new object, with bounds of its own,
      --  to the one name and the one symbol for each bound; or where it is
      --  in no subprogram, task or entry body.
      function Elaborated_Once return Boolean is
         Node : Libadalang.Analysis.Ada_Node := Decl.Parent;

         function Has_Goto
           (Item : Libadalang.Analysis.Ada_Node'Class) return Boolean is
         begin
            if Libadalang.Analysis.Is_Null (Item) then
               return False;
            elsif Item.Kind = Libadalang.Common.Ada_Goto_Stmt then
               return True;
            end if;
            for Index in 1 .. Item.Children_Count loop
               if Has_Goto (Item.Child (Index)) then
                  return True;
               end if;
            end loop;
            return False;
         end Has_Goto;
      begin
         while not Libadalang.Analysis.Is_Null (Node) loop
            case Node.Kind is
               when Libadalang.Common.Ada_Base_Loop_Stmt =>
                  return False;
               when Libadalang.Common.Ada_Subp_Body
                  | Libadalang.Common.Ada_Task_Body
                  | Libadalang.Common.Ada_Entry_Body
               =>
                  return not Has_Goto (Node);
               when others =>
                  null;
            end case;
            Node := Node.Parent;
         end loop;
         return False;
      end Elaborated_Once;

      --  True where Array_Type has a second index: Libadalang may raise
      --  rather than give none for an array of one dimension.
      function Has_Second_Index return Boolean is
      begin
         return not Libadalang.Analysis.Is_Null (Array_Type.P_Index_Type (1));
      exception
         when others =>
            return False;
      end Has_Second_Index;
   begin
      if not State.Supported
        or else Libadalang.Analysis.Is_Null (Object)
        or else Object.Kind /= Libadalang.Common.Ada_Defining_Name
        or else Libadalang.Analysis.Is_Null (Decl)
        or else not Libadalang.Analysis.Is_Null (Decl.F_Renaming_Clause)
      then
         return State;
      end if;
      Type_Expr := Decl.F_Type_Expr;
      if Libadalang.Analysis.Is_Null (Type_Expr) then
         return State;
      end if;
      Array_Type := Type_Expr.P_Designated_Type_Decl;
      if Libadalang.Analysis.Is_Null (Array_Type)
        or else not Array_Type.P_Is_Array_Type
        or else Array_Type.P_Is_Access_Type
        or else Libadalang.Analysis.Is_Null (Array_Type.P_Index_Type (0))
        or else not Array_Type.P_Index_Type (0).P_Is_Int_Type
        or else not Elaborated_Once
      then
         return State;
      end if;
      if Has_Second_Index then
         return State;
      end if;

      if Type_Expr.Kind in Libadalang.Common.Ada_Subtype_Indication_Range
        and then not Libadalang.Analysis.Is_Null
                       (Type_Expr.As_Subtype_Indication.F_Constraint)
      then
         --  An index constraint of its own: the bounds it is written with.
         declare
            Constraint : constant Libadalang.Analysis.Constraint :=
              Type_Expr.As_Subtype_Indication.F_Constraint;
            Item       : Libadalang.Analysis.Ada_Node;
         begin
            if Constraint.Kind /= Libadalang.Common.Ada_Composite_Constraint
              or else Constraint.As_Composite_Constraint
                        .P_Is_Discriminant_Constraint
              or else Constraint.As_Composite_Constraint.F_Constraints
                        .Children_Count /= 1
            then
               return State;
            end if;
            Item :=
              Constraint.As_Composite_Constraint.F_Constraints.Child (1);
            if Item.Kind = Libadalang.Common.Ada_Composite_Constraint_Assoc
            then
               Item := Item.As_Composite_Constraint_Assoc.F_Constraint_Expr
                 .As_Ada_Node;
            end if;
            if Item.Kind = Libadalang.Common.Ada_Bin_Op
              and then Item.As_Bin_Op.F_Op.Kind =
                Libadalang.Common.Ada_Op_Double_Dot
            then
               Say_Bounds
                 (Low  => Item.As_Bin_Op.F_Left,
                  High => Item.As_Bin_Op.F_Right);
            elsif Item.Kind = Libadalang.Common.Ada_Attribute_Ref
              and then Item.As_Attribute_Ref.F_Args.Children_Count = 0
              and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                (Adalang_Analyzer.Ada_Text.Node_Text
                   (Item.As_Attribute_Ref.F_Attribute)) = "range"
            then
               --  X'Range: the bounds of X.
               Say_Bounds (Name => Item.As_Attribute_Ref.F_Prefix);
            end if;
         end;
      elsif not Array_Type.P_Is_Definite_Subtype (Decl)
        and then not Libadalang.Analysis.Is_Null (Decl.F_Default_Expr)
      then
         --  An unconstrained subtype: the bounds of the initial value.
         declare
            Value : Libadalang.Analysis.Expr := Decl.F_Default_Expr;
         begin
            while Value.Kind = Libadalang.Common.Ada_Paren_Expr loop
               Value := Value.As_Paren_Expr.F_Expr;
            end loop;
            if Value.Kind = Libadalang.Common.Ada_Call_Expr
              and then Value.As_Call_Expr.P_Kind =
                Libadalang.Common.Array_Slice
            then
               --  A slice keeps the bounds its range is written with.
               declare
                  Bounds : constant Libadalang.Analysis.Ada_Node :=
                    Value.As_Call_Expr.F_Suffix.As_Ada_Node;
               begin
                  if Bounds.Kind = Libadalang.Common.Ada_Bin_Op
                    and then Bounds.As_Bin_Op.F_Op.Kind =
                      Libadalang.Common.Ada_Op_Double_Dot
                  then
                     Say_Bounds
                       (Low  => Bounds.As_Bin_Op.F_Left,
                        High => Bounds.As_Bin_Op.F_Right);
                  end if;
               end;
            elsif Value.Kind in Libadalang.Common.Ada_Identifier
                              | Libadalang.Common.Ada_Dotted_Name
                              | Libadalang.Common.Ada_Explicit_Deref
              and then
                (not Libadalang.Analysis.Is_Null
                       (Array_Object_Key (Context, Value))
                 or else
                   (Value.Kind = Libadalang.Common.Ada_Explicit_Deref
                    and then Is_Access_Expression
                               (Value.As_Explicit_Deref.F_Prefix)))
            then
               --  An array object, or what an access value designates.
               Say_Bounds (Name => Value.As_Name);
            elsif (Value.Kind = Libadalang.Common.Ada_Attribute_Ref
                   or else
                     (Value.Kind = Libadalang.Common.Ada_Call_Expr
                      and then Value.As_Call_Expr.F_Name.Kind =
                        Libadalang.Common.Ada_Attribute_Ref))
              and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                (Adalang_Analyzer.Ada_Text.Node_Text
                   ((if Value.Kind = Libadalang.Common.Ada_Attribute_Ref
                     then Value.As_Attribute_Ref.F_Attribute
                     else Value.As_Call_Expr.F_Name.As_Attribute_Ref
                            .F_Attribute)))
                in "image" | "img" | "wide-image" | "wide-wide-image"
            then
               --  An image starts at 1 (RM 3.5).
               Say ("first", "=", To_Unbounded_String ("1"));
            elsif Value.Kind = Libadalang.Common.Ada_Call_Expr
              and then Value.As_Call_Expr.P_Kind = Libadalang.Common.Call
            then
               --  A call: the bounds of its value, of which the
               --  postcondition of its function is assumed.
               declare
                  Trial       : Translation_Context := Context;
                  First, Last : Unbounded_String;
               begin
                  Value_Bound_Terms (Value, Trial, First, Last);
                  if Length (First) > 0 and then Length (Last) > 0 then
                     Context := Trial;
                     Say ("first", "=", First);
                     Say ("last", "=", Last);
                  end if;
               end;
            end if;
         end;
         --  A call whose result subtype states its bounds in a predicate
         --  the caller has found to hold of the result.
         for Predicate of Predicates loop
            if not Libadalang.Analysis.Is_Null (Predicate)
              and then Predicate.Kind in Libadalang.Common.Ada_Expr
            then
               declare
                  Owner : Libadalang.Analysis.Ada_Node := Predicate.Parent;
               begin
                  while not Libadalang.Analysis.Is_Null (Owner)
                    and then Owner.Kind not in
                      Libadalang.Common.Ada_Base_Type_Decl
                  loop
                     Owner := Owner.Parent;
                  end loop;
                  if not Libadalang.Analysis.Is_Null (Owner) then
                     Say_Predicate (Predicate.As_Expr, Owner);
                  end if;
               end;
            end if;
         end loop;
      end if;

      if Count = 0 or else Nonlinear then
         return State;
      end if;

      declare
         First, Last, Size : Unbounded_String;
      begin
         Object_Bound_Symbols
           (Context, Object,
            Eval.Object_Declaration_Range (Decl.As_Basic_Decl, 1, Flow),
            Eval.Type_Index_Limits (Array_Type, 1, Decl), "",
            First, Last, Size);
         if not Context.Supported then
            return State;
         end if;
         for Index in 1 .. Count loop
            declare
               Fact : constant Bound_Fact := Facts (Index);
               Term : constant String :=
                 (if Fact.Attribute = "first" then To_String (First)
                  elsif Fact.Attribute = "last" then To_String (Last)
                  else To_String (Size));
               Text : constant Unbounded_String :=
                 "(" & Fact.Relation & " " & Term & " " & Fact.Term & ")";
            begin
               if not Context.Symbols.Assumptions.Contains (Text) then
                  Context.Symbols.Assumptions.Append (Text);
               end if;
            end;
         end loop;
      end;
      return Context.Symbols;
   exception
      when others =>
         return State;
   end With_Declared_Bounds;

   function Is_Record_Value
     (Value : Libadalang.Analysis.Expr'Class) return Boolean
   is
      Typ : Libadalang.Analysis.Base_Type_Decl := Value.P_Expression_Type;
   begin
      if not Libadalang.Analysis.Is_Null (Typ) and then Typ.P_Is_Private then
         Typ := Typ.P_Full_View;
      end if;
      return not Libadalang.Analysis.Is_Null (Typ)
        and then Typ.P_Is_Record_Type;
   exception
      when others =>
         return False;
   end Is_Record_Value;

   --  State, with what Prior says of the parts of the record at From said
   --  of the parts of the record at Target. Each keeps its path below the
   --  record: a component is where it is in either, and an array in one
   --  has the bounds it has in the other. The object's own 'Constrained is
   --  no part of its value.
   --  Except, where not empty, lists paths below the record, each ended by
   --  ASCII.LF: a part that overlaps one of them is not copied.
   function Parts_Copied
     (State  : Symbolic_State;
      Prior  : Symbolic_State;  --  adalang-analyzer: ignore Swappable_Parameters
      Target : Located_Object;
      From   : Located_Object;  --  adalang-analyzer: ignore Swappable_Parameters
      Except : String := "")
      return Symbolic_State
   is
      Result : Symbolic_State := State;
      Base   : constant String := To_String (From.Path);

      --  True when the part at Below, a path below the record, overlaps a
      --  path Except lists.
      function Excepted (Below : String) return Boolean is
         Start : Positive := Except'First;
      begin
         for Index in Except'Range loop
            if Except (Index) = ASCII.LF then
               if Overlapping (Below, Except (Start .. Index - 1)) then
                  return True;
               end if;
               Start := Index + 1;
            end if;
         end loop;
         return False;
      end Excepted;
      Formal : constant Libadalang.Analysis.Ada_Node :=
        (if Libadalang.Analysis.Is_Null (Target.Object)
         then Libadalang.Analysis.No_Ada_Node
         else Declaration_Formal (Target.Object));

      procedure Copy (Key : Symbol_Key; Sort : Scalar_Sort; Term : String) is
         Path : constant String := To_String (Key.Path);

         procedure Bind (Object : Libadalang.Analysis.Ada_Node) is
         begin
            Set_Binding
              (Result,
               (Key  =>
                  (Object    => Object,
                   Component =>
                     (if Key.Component = Key.Object then Object
                      else Key.Component),
                   Path      =>
                     Target.Path &
                     Path (Path'First + Base'Length .. Path'Last)),
                Sort => Sort,
                Term => To_Unbounded_String (Term)));
         end Bind;
      begin
         if not (Key.Object = From.Object
                 or else Key.Object = Declaration_Formal (From.Object))
           or else
             (not Libadalang.Analysis.Is_Null (Key.Component)
              and then Key.Component.Kind =
                Libadalang.Common.Ada_Defining_Name_List)
           or else Path'Length < Base'Length
           or else Path (Path'First .. Path'First + Base'Length - 1) /= Base
           or else
             (Path'Length > Base'Length
              and then Path (Path'First + Base'Length) not in '.' | '@')
         then
            return;
         end if;
         if Except'Length > 0 then
            declare
               Full : constant String := Key_Path (Key);
            begin
               if Excepted (Full (Full'First + Base'Length .. Full'Last)) then
                  return;
               end if;
            end;
         end if;
         Bind (Target.Object);
         if not Libadalang.Analysis.Is_Null (Formal)
           and then Formal /= Target.Object
         then
            Bind (Formal);
         end if;
      end Copy;
   begin
      if not State.Supported or else not Prior.Supported
        or else Libadalang.Analysis.Is_Null (From.Object)
        or else Libadalang.Analysis.Is_Null (Target.Object)
        or else Domain.Classify (From.Object) /= Domain.Tracked
      then
         return State;
      end if;
      for Root of Prior.Roots loop
         if Binding_Index (Prior, Root.Key) = 0
           and then To_String (Root.Name) = Root_Name (Root.Key)
         then
            Copy (Root.Key, Root.Sort, To_String (Root.Name));
         end if;
      end loop;
      for Binding of Prior.Bindings loop
         Copy (Binding.Key, Binding.Sort, To_String (Binding.Term));
      end loop;
      return Result;
   exception
      when others =>
         return State;
   end Parts_Copied;

   --  With_Parts_Of for Value, X'Update (...) or (X with delta ...) of a
   --  record X a name settles, each choice naming a component: what Prior
   --  says of the parts of X that no choice names is said of those of
   --  Target, and each scalar component a choice names has the term of its
   --  value, read in Prior -- every value is read before any component is
   --  given one. State as it is for any other choice, or where X is not
   --  settled.
   function Updated_Parts
     (State  : Symbolic_State;
      Prior  : Symbolic_State;  --  adalang-analyzer: ignore Swappable_Parameters
      Target : Libadalang.Analysis.Ada_Node;
      Value  : Libadalang.Analysis.Expr'Class;
      Flow   : Domain.Flow_State) return Symbolic_State
   is
      Context : Translation_Context :=
        (State => Flow, Symbols => Prior, Supported => Prior.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Source : constant Libadalang.Analysis.Expr :=
        (if Value.Kind = Libadalang.Common.Ada_Delta_Aggregate
         then Value.As_Base_Aggregate.F_Ancestor_Expr
         else Value.As_Update_Attribute_Ref.F_Prefix.As_Expr);
      Assocs : constant Libadalang.Analysis.Assoc_List :=
        (if Value.Kind = Libadalang.Common.Ada_Delta_Aggregate
         then Value.As_Base_Aggregate.F_Assocs
         else Value.As_Update_Attribute_Ref.F_Values.F_Assocs);
      From   : Located_Object;
      Except : Unbounded_String;
      Formal : constant Libadalang.Analysis.Ada_Node :=
        Declaration_Formal (Target);

      type Given_Value is record
         Field : Libadalang.Analysis.Ada_Node;
         Sort  : Scalar_Sort;
         Term  : Unbounded_String;
      end record;
      package Given_Vectors is new Ada.Containers.Vectors
        (Index_Type => Positive, Element_Type => Given_Value);
      Given  : Given_Vectors.Vector;
      Result : Symbolic_State;
   begin
      if Libadalang.Analysis.Is_Null (Source)
        or else Source.Kind not in Libadalang.Common.Ada_Name
      then
         return State;
      end if;
      From := Location (Source, Context);
      if Libadalang.Analysis.Is_Null (From.Object)
        or else Is_Old_Path (From.Path) or else Is_Entry_Path (From.Path)
      then
         return State;
      end if;

      for Item of Assocs loop
         if Item.Kind /= Libadalang.Common.Ada_Aggregate_Assoc
           or else Item.As_Aggregate_Assoc.F_Designators.Children_Count = 0
         then
            return State;
         end if;
         for Choice of Item.As_Aggregate_Assoc.F_Designators loop
            declare
               Field : constant Libadalang.Analysis.Ada_Node :=
                 (if Choice.Kind = Libadalang.Common.Ada_Identifier
                  then Referenced_Key (Choice)
                  else Libadalang.Analysis.No_Ada_Node);
            begin
               if Libadalang.Analysis.Is_Null (Field)
                 or else Field.Kind /= Libadalang.Common.Ada_Defining_Name
                 or else Field.As_Defining_Name.P_Basic_Decl.Kind /=
                   Libadalang.Common.Ada_Component_Decl
               then
                  return State;
               end if;
               Append
                 (Except,
                  "." & Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                          (Adalang_Analyzer.Ada_Text.Node_Text (Field)) &
                  ASCII.LF);
               declare
                  Sort_Info : constant Sort_Resolution :=
                    Expression_Sort (Item.As_Aggregate_Assoc.F_R_Expr);
                  Trial     : Translation_Context := Context;
                  Term      : Unbounded_String;
               begin
                  if Sort_Info.Supported and then Sort_Info.Sort /= Opaque_Sort
                  then
                     Term :=
                       (if Sort_Info.Sort = Boolean_Sort
                        then Boolean_Term (Item.As_Aggregate_Assoc.F_R_Expr, Trial)
                        else Integer_Term (Item.As_Aggregate_Assoc.F_R_Expr, Trial));
                     if Trial.Supported and then Length (Term) > 0 then
                        Context := Trial;
                        Given.Append
                          ((Field => Field, Sort => Sort_Info.Sort,
                            Term => Term));
                     end if;
                  end if;
               end;
            end;
         end loop;
      end loop;

      --  What reading the values added, and the parts left as they were.
      Result := State;
      for Root of Context.Symbols.Roots loop
         Include_Root (Result, Root);
      end loop;
      for Fact of Context.Symbols.Assumptions loop
         if not Result.Assumptions.Contains (Fact) then
            Result.Assumptions.Append (Fact);
         end if;
      end loop;
      Result :=
        Parts_Copied
          (Result, Prior, (Object => Target, Path => Null_Unbounded_String),
           From, Except => To_String (Except));
      for Item of Given loop
         Set_Binding
           (Result,
            (Key  => (Object => Target, Component => Item.Field,
                      Path => Null_Unbounded_String),
             Sort => Item.Sort, Term => Item.Term));
         if not Libadalang.Analysis.Is_Null (Formal) and then Formal /= Target
         then
            Set_Binding
              (Result,
               (Key  => (Object => Formal, Component => Item.Field,
                         Path => Null_Unbounded_String),
                Sort => Item.Sort, Term => Item.Term));
         end if;
      end loop;
      return (if Result.Supported then Result else State);
   exception
      when others =>
         return State;
   end Updated_Parts;

   function With_Parts_Of
     (State  : Symbolic_State;
      Prior  : Symbolic_State;  --  adalang-analyzer: ignore Swappable_Parameters
      Target : Libadalang.Analysis.Ada_Node;
      Value  : Libadalang.Analysis.Expr'Class;
      Flow   : Domain.Flow_State) return Symbolic_State
   is
      Context : constant Translation_Context :=
        (State => Flow, Symbols => Prior, Supported => Prior.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
   begin
      if not Is_Record_Value (Value) then
         return State;
      elsif Value.Kind in Libadalang.Common.Ada_Update_Attribute_Ref
                        | Libadalang.Common.Ada_Delta_Aggregate
      then
         return Updated_Parts (State, Prior, Target, Value, Flow);
      end if;
      return With_Aggregate_Discriminants
        (Parts_Copied
           (State, Prior,
            (Object => Target, Path => Null_Unbounded_String),
            Location (Value, Context)),
         Prior, Flow, (Object => Target, Path => Null_Unbounded_String),
         Value);
   exception
      when others =>
         return State;
   end With_Parts_Of;

   function Assume_Alternative
     (State        : Symbolic_State;
      Selector     : Libadalang.Analysis.Expr'Class;
      Alternative  : Libadalang.Analysis.Ada_Node'Class;
      Alternatives : Libadalang.Analysis.Ada_Node'Class;
      Flow         : Domain.Flow_State) return Symbolic_State
   is
      Context   : Translation_Context :=
        (State => Flow, Symbols => State, Supported => State.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Sort_Info : constant Sort_Resolution := Expression_Sort (Selector);
      Value     : Unbounded_String;

      --  The term for the selector being Choice, a value or a range of
      --  values; empty for a subtype name, or anything else.
      function Choice_Term
        (Choice : Libadalang.Analysis.Ada_Node'Class) return String
      is
         function Bound
           (Item : Libadalang.Analysis.Ada_Node'Class) return String
         is
            Term : constant Unbounded_String := Integer_Term (Item, Context);
         begin
            return (if Context.Supported then To_String (Term) else "");
         end Bound;
      begin
         if Choice.Kind = Libadalang.Common.Ada_Bin_Op
           and then Choice.As_Bin_Op.F_Op.Kind =
             Libadalang.Common.Ada_Op_Double_Dot
         then
            declare
               Low  : constant String := Bound (Choice.As_Bin_Op.F_Left);
               High : constant String := Bound (Choice.As_Bin_Op.F_Right);
            begin
               return
                 (if Low = "" or else High = "" then ""
                  else "(and (<= " & Low & " " & To_String (Value) &
                    ") (<= " & To_String (Value) & " " & High & "))");
            end;
         elsif Choice.Kind in Libadalang.Common.Ada_Int_Literal
                            | Libadalang.Common.Ada_Char_Literal
           or else
             (Choice.Kind in Libadalang.Common.Ada_Identifier
                            | Libadalang.Common.Ada_Dotted_Name
              and then Choice.As_Name.P_Referenced_Decl.Kind in
                Libadalang.Common.Ada_Enum_Literal_Decl
                  | Libadalang.Common.Ada_Number_Decl
                  | Libadalang.Common.Ada_Object_Decl)
         then
            declare
               Term : constant String := Bound (Choice);
            begin
               return
                 (if Term = "" then ""
                  else "(= " & To_String (Value) & " " & Term & ")");
            end;
         end if;
         return "";
      end Choice_Term;

      --  The choices of Item, an alternative of a case expression or of a
      --  case statement.
      function Choices_Of
        (Item : Libadalang.Analysis.Ada_Node'Class)
         return Libadalang.Analysis.Alternatives_List is
        (if Item.Kind = Libadalang.Common.Ada_Case_Stmt_Alternative
         then Item.As_Case_Stmt_Alternative.F_Choices
         else Item.As_Case_Expr_Alternative.F_Choices);

      --  The term for the selector being a choice of Item; empty when one
      --  has none.
      function Choices_Term
        (Item : Libadalang.Analysis.Ada_Node'Class) return String
      is
         Result : Unbounded_String := To_Unbounded_String ("(or false");
      begin
         for Choice of Choices_Of (Item) loop
            if Choice.Kind /= Libadalang.Common.Ada_Others_Designator then
               declare
                  Term : constant String := Choice_Term (Choice);
               begin
                  if Term = "" then
                     return "";
                  end if;
                  Append (Result, " " & Term);
               end;
            end if;
         end loop;
         return To_String (Result) & ")";
      end Choices_Term;

      function Has_Others
        (Item : Libadalang.Analysis.Ada_Node'Class) return Boolean is
      begin
         for Choice of Choices_Of (Item) loop
            if Choice.Kind = Libadalang.Common.Ada_Others_Designator then
               return True;
            end if;
         end loop;
         return False;
      end Has_Others;

      Fact : Unbounded_String;
   begin
      if not State.Supported or else not Sort_Info.Supported
        or else Sort_Info.Sort not in Integer_Sort | Enum_Sort
      then
         return State;
      end if;
      Value := Integer_Term (Selector, Context);
      if not Context.Supported or else Length (Value) = 0 then
         return State;
      end if;

      if Has_Others (Alternative) then
         Fact := To_Unbounded_String ("(and true");
         for Index in 1 .. Alternatives.Children_Count loop
            if not Has_Others (Alternatives.Child (Index)) then
               declare
                  Term : constant String :=
                    Choices_Term (Alternatives.Child (Index));
               begin
                  if Term = "" then
                     return State;
                  end if;
                  Append (Fact, " (not " & Term & ")");
               end;
            end if;
         end loop;
         Append (Fact, ")");
      else
         Fact := To_Unbounded_String (Choices_Term (Alternative));
         if Length (Fact) = 0 then
            return State;
         end if;
      end if;

      if not Context.Supported then
         return State;
      end if;
      Context.Symbols.Assumptions.Append (Fact);
      return Context.Symbols;
   exception
      when others =>
         return State;
   end Assume_Alternative;

   --  Result, a state after Writer wrote the array whose value is kept
   --  under Key, with what Context added in translating what the write
   --  reads, and with a token for the array's new value that names no
   --  value of before: the one the write gave Key, or one given here.
   --  Old, where not "", is the token of the value before. New_Token is
   --  "" where none could be given.
   procedure Renew_Contents
     (Result    : in out Symbolic_State;
      Context   : Translation_Context;
      Key       : Symbol_Key;
      Old       : String;
      Writer    : Libadalang.Analysis.Ada_Node'Class;
      New_Token : out Unbounded_String)
   is
      Bound : Natural;
   begin
      for Item of Context.Symbols.Roots loop
         Include_Root (Result, Item);
      end loop;
      for Fact of Context.Symbols.Assumptions loop
         if not Result.Assumptions.Contains (Fact) then
            Result.Assumptions.Append (Fact);
         end if;
      end loop;

      Bound := Binding_Index (Result, Key);
      if Bound /= 0
        and then Result.Bindings.Element (Bound).Sort = Opaque_Sort
        and then To_String (Result.Bindings.Element (Bound).Term) /= Old
        and then Binding_Index (Context.Symbols, Key) /= 0
        and then Context.Symbols.Bindings.Element
                   (Binding_Index (Context.Symbols, Key)).Term /=
                 Result.Bindings.Element (Bound).Term
      then
         New_Token := Result.Bindings.Element (Bound).Term;
         return;
      end if;
      --  The write did not renew the value, or did not need to, the state
      --  before having no symbol for it: a root under its own name may
      --  stand for the value before in what Context added.
      New_Token :=
        To_Unbounded_String (Root_Name (Key, Writer_Prefix (Writer)));
      if To_String (New_Token) = Old
        or else To_String (New_Token) = Root_Name (Key)
      then
         New_Token := Null_Unbounded_String;
         return;
      end if;
      Add_Root
        (Result, To_String (New_Token), Key, Opaque_Sort,
         Domain.Empty_Flow_State);
      Set_Binding
        (Result, (Key => Key, Sort => Opaque_Sort, Term => New_Token));
   end Renew_Contents;

   --  Result, the state after Writer has written the object at Place --
   --  where Elements, elements of the array at Place -- with a symbol of
   --  its own for each part written that Context, the translation of the
   --  value in the state Before, has made a root for. That root names the
   --  value the part had before the write: the parts the write changes
   --  were forgotten in Before, which did not have it, and it would be
   --  taken for the value of the part after the write (FP-141).
   function Renew_Read_Parts
     (Result   : Symbolic_State;
      Before   : Symbolic_State;  --  adalang-analyzer: ignore Swappable_Parameters
      Context  : Translation_Context;
      Place    : Located_Object;
      Elements : Boolean;
      Writer   : Libadalang.Analysis.Ada_Node'Class;
      Flow     : Domain.Flow_State) return Symbolic_State
   is
      Prefix : constant String :=
        To_String (Place.Path) & (if Elements then "@" else "");

      --  The declaration and the body of a subprogram name each of its
      --  parameters, a key being of either.
      function Canonical
        (Name : Libadalang.Analysis.Ada_Node) return Libadalang.Analysis.Ada_Node
      is
      begin
         if not Libadalang.Analysis.Is_Null (Name)
           and then Name.Kind = Libadalang.Common.Ada_Defining_Name
         then
            return Libadalang.Analysis.Ada_Node
              (Name.As_Defining_Name.P_Canonical_Part);
         end if;
         return Name;
      exception
         when others =>
            return Name;
      end Canonical;

      Written : constant Libadalang.Analysis.Ada_Node :=
        Canonical (Place.Object);

      function Renewed (Key : Symbol_Key) return Boolean is
         Path : constant String := To_String (Key.Path);
         Name : constant String := Root_Name (Key);
      begin
         return Root_Index (Before, Name) = 0
           and then Root_Index (Context.Symbols, Name) /= 0
           and then Binding_Index (Result, Key) = 0
           and then Path'Length >= Prefix'Length
           and then Path (Path'First .. Path'First + Prefix'Length - 1) =
             Prefix
           and then Canonical (Key.Object) = Written;
      exception
         when others =>
            return True;
      end Renewed;
   begin
      if Libadalang.Analysis.Is_Null (Place.Object)
        or else Libadalang.Analysis.Is_Null (Writer)
      then
         return Result;
      end if;
      return Renew_Keys (Result, Writer, Flow, Renewed'Access);
   end Renew_Read_Parts;

   --  Store_Element for an element of an array of records whose components
   --  are scalars, of type Record_Type: Context is the translation context
   --  of the state before the write, Result the state after it (After),
   --  Place and Key where the array is, Old_Token the token of its value
   --  before, First the term of its first bound and Position that of the
   --  index. The contents of each component of the new value are those of
   --  the old one with the element at Position the component of Value
   --  (Record_Component_Term) -- one of which nothing is known where that
   --  has no term. Where the index is known, the components of the
   --  element there are those values too.
   function Store_Record
     (Context     : in out Translation_Context;
      Result      : in out Symbolic_State;
      Record_Type : Libadalang.Analysis.Base_Type_Decl;
      Place       : Located_Object;
      Key         : Symbol_Key;
      Old_Token   : String;
      First       : String;  --  adalang-analyzer: ignore Swappable_Parameters
      Position    : String;  --  adalang-analyzer: ignore Swappable_Parameters
      Value       : Libadalang.Analysis.Expr'Class;
      Writer      : Libadalang.Analysis.Ada_Node'Class;
      Flow        : Domain.Flow_State) return Symbolic_State
   is
      type Stored_Component is record
         Field : Libadalang.Analysis.Ada_Node;
         Sort  : Scalar_Sort;
         Term  : Unbounded_String;
      end record;
      package Stored_Vectors is new Ada.Containers.Vectors
        (Index_Type => Positive, Element_Type => Stored_Component);

      Stored    : Stored_Vectors.Vector;
      Count     : Natural := 0;
      New_Token : Unbounded_String;
      Def       : constant Libadalang.Analysis.Component_List :=
        Record_Type.As_Type_Decl.F_Type_Def.As_Record_Type_Def.F_Record_Def
          .F_Components;
      After     : constant Symbolic_State := Result;
   begin
      for Item of Def.F_Components loop
         if Item.Kind = Libadalang.Common.Ada_Component_Decl then
            declare
               Field_Type : constant Libadalang.Analysis.Base_Type_Decl :=
                 Item.As_Component_Decl.F_Component_Def.F_Type_Expr
                   .P_Designated_Type_Decl;
               Sort       : constant Scalar_Sort :=
                 Type_Sort (Field_Type).Sort;
            begin
               for Id of Item.As_Component_Decl.F_Ids loop
                  Count := Count + 1;
                  declare
                     Field : constant Libadalang.Analysis.Ada_Node :=
                       Libadalang.Analysis.Ada_Node (Id);
                     Trial : Translation_Context := Context;
                     Term  : Unbounded_String :=
                       Record_Component_Term
                         (Libadalang.Analysis.Expr (Value), Field, Field_Type,
                          Count, Sort, Value, Trial, Box_Default => True);
                  begin
                     if Trial.Supported and then Length (Term) > 0 then
                        Context := Trial;
                     else
                        --  A value of which nothing is known, named after
                        --  the write and the component.
                        declare
                           Fresh_Key : constant Symbol_Key :=
                             (Object    =>
                                Libadalang.Analysis.Ada_Node (Writer),
                              Component => Field,
                              Path      => Null_Unbounded_String);
                           Name      : constant String :=
                             Root_Name (Fresh_Key, "u");
                        begin
                           Add_Root
                             (Context.Symbols, Name, Fresh_Key, Sort, Flow);
                           Term := To_Unbounded_String (Name);
                        end;
                     end if;
                     --  The elements of the array at known indexes are
                     --  those of the contents of its value before.
                     Link_Elements
                       (Context, Place,
                        Contents_Term
                          (Element_Token (Field, Old_Token), First, Sort),
                        Sort, Field);
                     Stored.Append ((Field => Field, Sort => Sort, Term => Term));
                  end;
               end loop;
            end;
         end if;
      end loop;

      Renew_Contents (Result, Context, Key, Old_Token, Writer, New_Token);
      if Length (New_Token) = 0 then
         return After;
      end if;
      for Item of Stored loop
         Result.Assumptions.Append
           (To_Unbounded_String
              ("(= " &
               Contents_Term
                 (Element_Token (Item.Field, To_String (New_Token)), First,
                  Item.Sort) &
               " (store " &
               Contents_Term
                 (Element_Token (Item.Field, Old_Token), First, Item.Sort) &
               " " & Position & " " & To_String (Item.Term) & "))"));
         --  The component of the element written, where its index is
         --  known.
         if Is_Numeral (Position) then
            Set_Binding
              (Result,
               (Key  =>
                  (Object    => Place.Object,
                   Component => Item.Field,
                   Path      => Place.Path & "@" & Position),
                Sort => Item.Sort,
                Term => Item.Term));
         end if;
      end loop;
      return (if Result.Supported then Result else After);
   exception
      when others =>
         return After;
   end Store_Record;

   function Store_Element
     (Before      : Symbolic_State;
      After       : Symbolic_State;  --  adalang-analyzer: ignore Swappable_Parameters
      Destination : Libadalang.Analysis.Name'Class;
      Value       : Libadalang.Analysis.Expr'Class;
      Writer      : Libadalang.Analysis.Ada_Node'Class;
      Flow        : Domain.Flow_State) return Symbolic_State
   is
      Context : Translation_Context :=
        (State => Flow, Symbols => Before, Supported => True,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Result : Symbolic_State := After;
   begin
      if not Before.Supported or else not After.Supported
        or else Libadalang.Analysis.Is_Null (Writer)
        or else Destination.Kind /= Libadalang.Common.Ada_Call_Expr
        or else Destination.As_Call_Expr.P_Kind /=
          Libadalang.Common.Array_Index
        or else (After.Roots.Is_Empty and then After.Bindings.Is_Empty
                 and then After.Assumptions.Is_Empty)
      then
         return After;
      end if;

      declare
         Call        : constant Libadalang.Analysis.Call_Expr :=
           Destination.As_Call_Expr;
         Prefix      : constant Libadalang.Analysis.Name := Call.F_Name;
         Index       : constant Libadalang.Analysis.Expr :=
           Single_Actual_Expr (Call.F_Suffix);
         Prefix_Type : constant Libadalang.Analysis.Base_Type_Decl :=
           Prefix.P_Expression_Type;
         Sort_Info   : constant Sort_Resolution := Expression_Sort (Call);
         --  The type of the elements where they are records whose
         --  components are scalars (Scalar_Record_Type): each component
         --  has contents of its own (Element_Token).
         Record_Type : constant Libadalang.Analysis.Base_Type_Decl :=
           (if Element_Of_Records (Call) then Scalar_Record_Type (Call)
            else Libadalang.Analysis.No_Base_Type_Decl);

         function Marked (Name : String) return Boolean is
           (Prefix_Type.P_Has_Aspect
              (Langkit_Support.Text.To_Unbounded_Text
                 (Langkit_Support.Text.To_Text (Name))));

         Place : Located_Object;
      begin
         if Call.F_Suffix.Kind /= Libadalang.Common.Ada_Assoc_List
           or else Call.F_Suffix.Children_Count /= 1
           or else Libadalang.Analysis.Is_Null (Index)
           or else not Expression_Sort (Index).Supported
           or else Expression_Sort (Index).Sort not in Integer_Sort | Enum_Sort
           or else
             (Libadalang.Analysis.Is_Null (Record_Type)
              and then
                (not Sort_Info.Supported or else Sort_Info.Sort = Opaque_Sort))
           or else Libadalang.Analysis.Is_Null (Prefix_Type)
           or else Prefix_Type.P_Is_Access_Type
           or else not Prefix_Type.P_Is_Array_Type
           or else not Is_Opaque_Type (Prefix_Type)
           or else Marked ("Volatile_Components")
           or else Marked ("Atomic_Components")
         then
            return After;
         end if;

         Place := Location (Prefix, Context);
         if Libadalang.Analysis.Is_Null (Place.Object)
           or else Is_Old_Path (Place.Path)
         then
            return After;
         end if;

         declare
            Key       : constant Symbol_Key := Part_Key (Place);
            Old_Token : constant String :=
              Symbol_For (Context, Key, Opaque_Sort);
            First     : constant String :=
              (if Context.Supported
               then To_String
                 (Array_Attribute_Term (Prefix, "first", Call, Context))
               else "");
            Position  : constant String :=
              (if Context.Supported
               then To_String (Integer_Term (Index, Context))
               else "");
            Element   : Unbounded_String;
            New_Token : Unbounded_String;
         begin
            if not Context.Supported
              or else Old_Token = "" or else First = "" or else Position = ""
            then
               return After;
            elsif not Libadalang.Analysis.Is_Null (Record_Type) then
               declare
                  Stored : constant Symbolic_State :=
                    Store_Record
                      (Context, Result, Record_Type, Place, Key, Old_Token,
                       First, Position, Value, Writer, Flow);
               begin
                  return Renew_Read_Parts
                    (Stored, Before, Context, Place, True, Writer, Flow);
               end;
            end if;

            --  A value with no term is one of which nothing is known: the
            --  other elements are still those of before.
            declare
               Trial : Translation_Context := Context;
               Term  : constant Unbounded_String :=
                 (if Sort_Info.Sort = Boolean_Sort
                  then Boolean_Term (Value, Trial)
                  else Integer_Term (Value, Trial));
            begin
               if Trial.Supported and then Length (Term) > 0 then
                  Context := Trial;
                  Element := Term;
               else
                  declare
                     Value_Key : constant Symbol_Key :=
                       Plain_Key (Libadalang.Analysis.Ada_Node (Value));
                     Name      : constant String := Root_Name (Value_Key, "u");
                  begin
                     Add_Root
                       (Context.Symbols, Name, Value_Key,
                        (if Sort_Info.Sort = Boolean_Sort then Boolean_Sort
                         else Integer_Sort),
                        Flow);
                     Element := To_Unbounded_String (Name);
                  end;
               end if;
            end;

            --  The elements of the array at known indexes are those of the
            --  contents of its value before the write.
            Link_Elements
              (Context, Place, Contents_Term (Old_Token, First, Sort_Info.Sort),
               Sort_Info.Sort);

            --  The value after the write is one of its own, so that the
            --  old token, which may have been made just now, names the
            --  value before.
            Renew_Contents (Result, Context, Key, Old_Token, Writer, New_Token);
            if Length (New_Token) = 0 then
               return After;
            end if;

            Result.Assumptions.Append
              (To_Unbounded_String
                 ("(= " &
                  Contents_Term (To_String (New_Token), First, Sort_Info.Sort) &
                  " (store " &
                  Contents_Term (Old_Token, First, Sort_Info.Sort) & " " &
                  Position & " " & To_String (Element) & "))"));
            --  An element of an object with relaxed initialization given
            --  a value of a scalar type has one: a read of a part with
            --  none in that value is checked where it is.
            if Relaxed /= null and then Length (Place.Path) = 0
              and then Relaxed (Place.Object)
            then
               Result.Assumptions.Append
                 (To_Unbounded_String
                    ("(= " & Init_Contents_Term (To_String (New_Token), First) &
                     " (store " & Init_Contents_Term (Old_Token, First) & " " &
                     Position & " true))"));
            end if;
            Result :=
              Renew_Read_Parts
                (Result, Before, Context, Place, True, Writer, Flow);
            return (if Result.Supported then Result else After);
         end;
      end;
   exception
      when others =>
         return After;
   end Store_Element;

   --  Where Target -- the element X (I) of an array, or the slice
   --  X (L .. H) of one, X a whole object with relaxed initialization
   --  (Relaxed_Array_Value) -- translates in Context: Arr, the array, and
   --  the terms of the token of its value, of its first bound, and of the
   --  lowest and the highest index of Target (one term twice for an
   --  element). Token is "" otherwise.
   procedure Initialized_Range_Terms
     (Target  : Libadalang.Analysis.Ada_Node'Class;
      Context : in out Translation_Context;
      Arr     : out Libadalang.Analysis.Name;
      Token   : out Unbounded_String;
      First   : out Unbounded_String;  --  adalang-analyzer: ignore Swappable_Parameters
      Low     : out Unbounded_String;  --  adalang-analyzer: ignore Swappable_Parameters
      High    : out Unbounded_String)  --  adalang-analyzer: ignore Swappable_Parameters
   is
      Trial : Translation_Context := Context;
      Call  : Libadalang.Analysis.Call_Expr;
   begin
      Arr := Libadalang.Analysis.No_Name;
      Token := Null_Unbounded_String;
      First := Null_Unbounded_String;
      Low := Null_Unbounded_String;
      High := Null_Unbounded_String;
      if Target.Kind /= Libadalang.Common.Ada_Call_Expr
        or else Target.As_Call_Expr.P_Kind not in
          Libadalang.Common.Array_Index | Libadalang.Common.Array_Slice
      then
         return;
      end if;
      Call := Target.As_Call_Expr;
      Relaxed_Array_Value (Call.F_Name, Target, Trial, Token, First);
      if Length (Token) = 0 then
         return;
      end if;
      if Call.P_Kind = Libadalang.Common.Array_Slice then
         Slice_Range_Terms (Call.F_Suffix, Target, Trial, Low, High);
      elsif Call.F_Suffix.Kind = Libadalang.Common.Ada_Assoc_List
        and then Call.F_Suffix.Children_Count = 1
        and then not Libadalang.Analysis.Is_Null
          (Single_Actual_Expr (Call.F_Suffix))
        and then Expression_Sort (Single_Actual_Expr (Call.F_Suffix)).Supported
        and then Expression_Sort (Single_Actual_Expr (Call.F_Suffix)).Sort in
          Integer_Sort | Enum_Sort
      then
         Low := Integer_Term (Single_Actual_Expr (Call.F_Suffix), Trial);
         High := Low;
      end if;
      if not Trial.Supported or else Length (Low) = 0
        or else Length (High) = 0
      then
         Token := Null_Unbounded_String;
         return;
      end if;
      Context := Trial;
      Arr := Call.F_Name;
   exception
      when Libadalang.Common.Property_Error =>
         Arr := Libadalang.Analysis.No_Name;
         Token := Null_Unbounded_String;
         First := Null_Unbounded_String;
         Low := Null_Unbounded_String;
         High := Null_Unbounded_String;
   end Initialized_Range_Terms;

   function Prime_Initialized_Range
     (State  : Symbolic_State;
      Target : Libadalang.Analysis.Ada_Node'Class;
      Flow   : Domain.Flow_State) return Symbolic_State
   is
      Context : Translation_Context :=
        (State => Flow, Symbols => State, Supported => True,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Arr : Libadalang.Analysis.Name;
      Token, First, Low, High : Unbounded_String;
   begin
      if not State.Supported then
         return State;
      end if;
      Initialized_Range_Terms (Target, Context, Arr, Token, First, Low, High);
      if Length (Token) = 0 or else not Context.Symbols.Supported then
         return State;
      end if;
      return Context.Symbols;
   exception
      when others =>
         return State;
   end Prime_Initialized_Range;

   function Store_Initialized_Range
     (Before      : Symbolic_State;
      After       : Symbolic_State;  --  adalang-analyzer: ignore Swappable_Parameters
      Target      : Libadalang.Analysis.Ada_Node'Class;
      Writer      : Libadalang.Analysis.Ada_Node'Class;
      Flow        : Domain.Flow_State;
      Primed_Only : Boolean) return Symbolic_State
   is
      Context : Translation_Context :=
        (State => Flow, Symbols => Before, Supported => True,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Result    : Symbolic_State := After;
      Arr       : Libadalang.Analysis.Name;
      Token, First, Low, High, New_Token : Unbounded_String;
      Place     : Located_Object;
   begin
      if not Before.Supported or else not After.Supported
        or else Libadalang.Analysis.Is_Null (Writer)
      then
         return After;
      end if;
      Initialized_Range_Terms (Target, Context, Arr, Token, First, Low, High);
      --  A name the terms read that the state before did not have may be
      --  a value the writer changed (Prime_Initialized_Range).
      if Length (Token) = 0
        or else (Primed_Only
                 and then Context.Symbols.Roots.Length /= Before.Roots.Length)
      then
         return After;
      end if;
      Place := Location (Arr, Context);
      Renew_Contents
        (Result, Context, Part_Key (Place), To_String (Token), Writer,
         New_Token);
      if Length (New_Token) = 0 then
         return After;
      end if;
      if Low = High then
         Result.Assumptions.Append
           (To_Unbounded_String
              ("(= " &
               Init_Contents_Term (To_String (New_Token), To_String (First)) &
               " (store " &
               Init_Contents_Term (To_String (Token), To_String (First)) &
               " " & To_String (Low) & " true))"));
      else
         declare
            Bound : constant String :=
              Root_Name
                (Plain_Key (Libadalang.Analysis.Ada_Node (Target)), "q");
         begin
            Result.Assumptions.Append
              (To_Unbounded_String
                 ("(forall ((" & Bound & " Int)) (= (select " &
                  Init_Contents_Term
                    (To_String (New_Token), To_String (First)) &
                  " " & Bound & ") (or (and (<= " & To_String (Low) & " " &
                  Bound & ") (<= " & Bound & " " & To_String (High) &
                  ")) (select " &
                  Init_Contents_Term (To_String (Token), To_String (First)) &
                  " " & Bound & "))))"));
         end;
      end if;
      Result :=
        Renew_Read_Parts (Result, Before, Context, Place, True, Writer, Flow);
      return (if Result.Supported then Result else After);
   exception
      when others =>
         return After;
   end Store_Initialized_Range;

   function Assign_Contents
     (Before : Symbolic_State;
      After  : Symbolic_State;  --  adalang-analyzer: ignore Swappable_Parameters
      Target : Libadalang.Analysis.Ada_Node;
      Value  : Libadalang.Analysis.Expr'Class;
      Writer : Libadalang.Analysis.Ada_Node'Class;
      Flow   : Domain.Flow_State) return Symbolic_State
   is
      Max_Choice_Values : constant := 64;

      Context : Translation_Context :=
        (State => Flow, Symbols => Before, Supported => True,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Result    : Symbolic_State := After;
      Key       : constant Symbol_Key := Value_Key (Target);
      Array_Type : Libadalang.Analysis.Base_Type_Decl;
      Sort_Info  : Sort_Resolution;
      First      : Unbounded_String;
      Own        : Domain.Abstract_Range;

      --  Value, the term of an element of the value, of the sort of the
      --  components: a value of which nothing is known where Element has
      --  none.
      procedure Take_Element
        (Element : Libadalang.Analysis.Expr;
         Value   : out Unbounded_String)
      is
         Trial : Translation_Context := Context;
         Term  : constant Unbounded_String :=
           (if Sort_Info.Sort = Boolean_Sort then Boolean_Term (Element, Trial)
            else Integer_Term (Element, Trial));
      begin
         if Trial.Supported and then Length (Term) > 0 then
            Context := Trial;
            Value := Term;
            return;
         end if;
         declare
            Element_Key : constant Symbol_Key :=
              Plain_Key (Libadalang.Analysis.Ada_Node (Element));
            Name        : constant String := Root_Name (Element_Key, "u");
         begin
            Add_Root
              (Context.Symbols, Name, Element_Key,
               (if Sort_Info.Sort = Boolean_Sort then Boolean_Sort
                else Integer_Sort),
               Flow);
            Value := To_Unbounded_String (Name);
         end;
      end Take_Element;

      --  Contents, those of the array a name settles, as they are before
      --  the write, where its first bound is that of the target; "" for
      --  any other value.
      procedure Take_Contents
        (Source   : Libadalang.Analysis.Expr;
         Contents : out Unbounded_String)
      is
         Place : Located_Object;
      begin
         Contents := Null_Unbounded_String;
         if Source.Kind not in Libadalang.Common.Ada_Identifier
                             | Libadalang.Common.Ada_Dotted_Name
                             | Libadalang.Common.Ada_Call_Expr
         then
            return;
         end if;
         Place := Location (Source, Context);
         if Libadalang.Analysis.Is_Null (Place.Object)
           or else Is_Old_Path (Place.Path)
         then
            return;
         end if;
         declare
            Trial : Translation_Context := Context;
            Token : constant String :=
              Symbol_For (Trial, Part_Key (Place), Opaque_Sort);
            Its_First : constant String :=
              (if Trial.Supported
               then To_String
                 (Array_Attribute_Term
                    (Source.As_Name, "first", Source, Trial))
               else "");
         begin
            if not Trial.Supported or else Token = ""
              or else Its_First /= To_String (First)
            then
               return;
            end if;
            Context := Trial;
            Link_Elements
              (Context, Place, Contents_Term (Token, Its_First, Sort_Info.Sort),
               Sort_Info.Sort);
            Contents := To_Unbounded_String
              (Contents_Term (Token, Its_First, Sort_Info.Sort));
         end;
      exception
         when others =>
            Contents := Null_Unbounded_String;
      end Take_Contents;

      --  Base with each association of Assocs stored, the positional ones
      --  from the first bound on; or, where Base is "", the facts of
      --  the elements they give, of the contents New_Contents. "" where
      --  an association is not one this takes: a choice that is a range
      --  or a subtype of more than a few values, or one with no term.
      --  Named choices with no "others" must cover the bounds of the
      --  target exactly, the aggregate sliding to them otherwise.
      Facts      : Unbounded_String;
      Exclusions : Unbounded_String;

      --  True for a choice that is a subtype mark: the values of the
      --  subtype, not one index.
      function Names_Subtype
        (Choice : Libadalang.Analysis.Ada_Node'Class) return Boolean
      is
      begin
         return Choice.Kind in Libadalang.Common.Ada_Identifier
                             | Libadalang.Common.Ada_Dotted_Name
           and then not Libadalang.Analysis.Is_Null
             (Choice.As_Name.P_Referenced_Decl)
           and then Choice.As_Name.P_Referenced_Decl.Kind in
             Libadalang.Common.Ada_Base_Type_Decl;
      exception
         when others =>
            return True;
      end Names_Subtype;

      function Stored
        (Assocs       : Libadalang.Analysis.Assoc_List;
         Base         : String;
         New_Contents : String;  --  adalang-analyzer: ignore Swappable_Parameters
         Positional   : Boolean;
         With_Others  : Boolean := False)  --  adalang-analyzer: ignore Swappable_Parameters
         return String
      is
         Term     : Unbounded_String := To_Unbounded_String (Base);
         Position : Long_Long_Integer := 0;
         Low, High : Long_Long_Integer := 0;
         Any_Named : Boolean := False;

         procedure Put
           (Index, Element : String)  --  adalang-analyzer: ignore Swappable_Parameters
         is
         begin
            if Base = "" then
               Append
                 (Facts,
                  " (= (select " & New_Contents & " " & Index & ") " &
                  Element & ")");
               Append (Exclusions, " (distinct ada!j " & Index & ")");
            else
               Term := To_Unbounded_String
                 ("(store " & To_String (Term) & " " & Index & " " & Element &
                  ")");
            end if;
         end Put;
      begin
         for Item of Assocs loop
            if Item.Kind /= Libadalang.Common.Ada_Aggregate_Assoc then
               return "";
            end if;
            declare
               Assoc   : constant Libadalang.Analysis.Aggregate_Assoc :=
                 Item.As_Aggregate_Assoc;
               Choices : constant Libadalang.Analysis.Alternatives_List :=
                 Assoc.F_Designators;
               Element : constant Libadalang.Analysis.Expr := Assoc.F_R_Expr;
            begin
               if Element.Kind = Libadalang.Common.Ada_Box_Expr then
                  return "";
               elsif Choices.Children_Count = 0 then
                  if not Positional then
                     return "";
                  end if;
                  declare
                     Value_Term : Unbounded_String;
                  begin
                     Take_Element (Element, Value_Term);
                     Put ((if Is_Numeral (To_String (First))
                           then SMT_Integer
                             (Long_Long_Integer'Value (To_String (First)) +
                              Position)
                           else "(+ " & To_String (First) & " " &
                             SMT_Integer (Position) & ")"),
                          To_String (Value_Term));
                  end;
                  Position := Position + 1;
               else
                  declare
                     Value_Text : Unbounded_String;
                  begin
                     Take_Element (Element, Value_Text);
                     --  The indexes "others" stands for are the caller's.
                     for Choice of Choices loop
                        if Choice.Kind in Libadalang.Common.Ada_Expr
                          and then not
                            (Choice.Kind in Libadalang.Common.Ada_Bin_Op_Range
                             and then Choice.As_Bin_Op.F_Op =
                               Libadalang.Common.Ada_Op_Double_Dot)
                          and then Choice.Kind /=
                            Libadalang.Common.Ada_Attribute_Ref
                          and then not Names_Subtype (Choice)
                          and then Expression_Sort (Choice).Supported
                          and then Expression_Sort (Choice).Sort = Integer_Sort
                        then
                           declare
                              Known : constant Domain.Abstract_Int :=
                                Eval.Integer_Value (Choice.As_Expr, Flow);
                              Index : constant Unbounded_String :=
                                Integer_Term (Choice.As_Expr, Context);
                           begin
                              if not Context.Supported
                                or else Length (Index) = 0
                              then
                                 return "";
                              end if;
                              if Known.Known then
                                 Low := (if Any_Named
                                         then Long_Long_Integer'Min
                                           (Low, Known.Value)
                                         else Known.Value);
                                 High := (if Any_Named
                                          then Long_Long_Integer'Max
                                            (High, Known.Value)
                                          else Known.Value);
                              else
                                 Low := Long_Long_Integer'First;
                              end if;
                              Any_Named := True;
                              Put (To_String (Index), To_String (Value_Text));
                           end;
                        elsif Choice.Kind /=
                          Libadalang.Common.Ada_Others_Designator
                        then
                           declare
                              Bounds : Domain.Abstract_Range;
                              Sort   : Scalar_Sort;
                           begin
                              Find_Iteration_Domain (Choice, Bounds, Sort);
                              if Sort /= Integer_Sort
                                or else not Bounds.Has_Low
                                or else not Bounds.Has_High
                                or else Bounds.High - Bounds.Low >=
                                  Max_Choice_Values
                              then
                                 return "";
                              end if;
                              for Index in Bounds.Low .. Bounds.High loop
                                 Put (SMT_Integer (Index), To_String (Value_Text));
                              end loop;
                              Low := (if Any_Named
                                      then Long_Long_Integer'Min
                                        (Low, Bounds.Low)
                                      else Bounds.Low);
                              High := (if Any_Named
                                       then Long_Long_Integer'Max
                                         (High, Bounds.High)
                                       else Bounds.High);
                              Any_Named := True;
                           end;
                        end if;
                     end loop;
                  end;
               end if;
            end;
         end loop;
         --  Without "others" the aggregate has the bounds of its choices
         --  and slides to those of the target.
         if Base = "" and then Any_Named and then not With_Others
           and then not (Own.Has_Low and then Own.Has_High
                         and then Low = Own.Low and then High = Own.High)
         then
            return "";
         end if;
         return (if Base = "" then "true" else To_String (Term));
      end Stored;

      Fact      : Unbounded_String;
      New_Token : Unbounded_String;
      Expr      : Libadalang.Analysis.Expr := Value.As_Expr;
   begin
      if not Before.Supported or else not After.Supported
        or else Libadalang.Analysis.Is_Null (Target)
        or else Target.Kind /= Libadalang.Common.Ada_Defining_Name
        or else (After.Roots.Is_Empty and then After.Bindings.Is_Empty
                 and then After.Assumptions.Is_Empty)
      then
         return After;
      end if;
      while Expr.Kind = Libadalang.Common.Ada_Paren_Expr loop
         Expr := Expr.As_Paren_Expr.F_Expr;
      end loop;

      Array_Type := Expr.P_Expression_Type;
      if Libadalang.Analysis.Is_Null (Array_Type)
        or else not Array_Type.P_Is_Array_Type
        or else Array_Type.P_Is_Access_Type
        or else not Is_Opaque_Type (Array_Type)
        or else not Array_Type.P_Index_Type (0).P_Is_Int_Type
      then
         return After;
      end if;
      declare
         Second : Libadalang.Analysis.Base_Type_Decl;
      begin
         begin
            Second := Array_Type.P_Index_Type (1);
         exception
            when others =>
               Second := Libadalang.Analysis.No_Base_Type_Decl;
         end;
         if not Libadalang.Analysis.Is_Null (Second) then
            return After;
         end if;
      end;
      Sort_Info := Type_Sort (Array_Type.P_Comp_Type);
      if not Sort_Info.Supported or else Sort_Info.Sort = Opaque_Sort
        or else Array_Type.P_Has_Aspect
          (Langkit_Support.Text.To_Unbounded_Text
             (Langkit_Support.Text.To_Text ("Volatile_Components")))
        or else Array_Type.P_Has_Aspect
          (Langkit_Support.Text.To_Unbounded_Text
             (Langkit_Support.Text.To_Text ("Atomic_Components")))
      then
         return After;
      end if;

      --  The first bound of the target as an element read of it takes it:
      --  a number where its declaration fixes it, its symbol otherwise.
      Own := Eval.Declared_Index_Range (Target, 1, Flow);
      if Own.Has_Low then
         First := To_Unbounded_String (SMT_Integer (Own.Low));
      elsif Writer.Kind = Libadalang.Common.Ada_Assign_Stmt
        and then Writer.As_Assign_Stmt.F_Dest.Kind =
          Libadalang.Common.Ada_Identifier
      then
         First := Array_Attribute_Term
           (Writer.As_Assign_Stmt.F_Dest, "first", Writer, Context);
      end if;
      if not Context.Supported or else Length (First) = 0 then
         return After;
      end if;

      declare
         New_Contents_Placeholder : constant String := "|a!new|";
      begin
         if Expr.Kind in Libadalang.Common.Ada_Aggregate
                       | Libadalang.Common.Ada_Bracket_Aggregate
           and then Libadalang.Analysis.Is_Null
                      (Expr.As_Base_Aggregate.F_Ancestor_Expr)
         then
            declare
               Assocs : constant Libadalang.Analysis.Assoc_List :=
                 Expr.As_Base_Aggregate.F_Assocs;
               Others_Value : Libadalang.Analysis.Expr :=
                 Libadalang.Analysis.No_Expr;
               Named  : Boolean := False;
            begin
               for Item of Assocs loop
                  if Item.Kind = Libadalang.Common.Ada_Aggregate_Assoc then
                     for Choice of Item.As_Aggregate_Assoc.F_Designators loop
                        Named := True;
                        if Choice.Kind =
                          Libadalang.Common.Ada_Others_Designator
                        then
                           Others_Value := Item.As_Aggregate_Assoc.F_R_Expr;
                        end if;
                     end loop;
                  end if;
               end loop;
               if not Libadalang.Analysis.Is_Null (Others_Value) then
                  if Others_Value.Kind = Libadalang.Common.Ada_Box_Expr then
                     return After;
                  end if;
                  declare
                     Other_Text : Unbounded_String;
                  begin
                     Take_Element (Others_Value, Other_Text);
                     declare
                        Other_Term : constant String := To_String (Other_Text);
                     begin
                        --  CVC5 takes a constant array of a literal only.
                        if Is_Numeral (Other_Term)
                          or else Other_Term = "true" or else Other_Term = "false"
                        then
                           declare
                              Base : constant String :=
                                "((as const (Array Int " &
                                (if Sort_Info.Sort = Boolean_Sort then "Bool"
                                 else "Int")
                                & ")) " & Other_Term & ")";
                              Term : constant String :=
                                Stored (Assocs, Base, "", Positional => True);
                           begin
                              if Term = "" then
                                 return After;
                              end if;
                              Fact := To_Unbounded_String
                                ("(= " & New_Contents_Placeholder & " " & Term &
                                 ")");
                           end;
                        else
                           if Stored
                                (Assocs, "", New_Contents_Placeholder,
                                 Positional => True, With_Others => True) = ""
                           then
                              return After;
                           end if;
                           Fact := To_Unbounded_String
                             ("(and true" & To_String (Facts) &
                              " (forall ((ada!j Int)) (=> (and true" &
                              To_String (Exclusions) & ") (= (select " &
                              New_Contents_Placeholder & " ada!j) " & Other_Term &
                              "))))");
                        end if;
                     end;
                  end;
               else
                  if Stored
                       (Assocs, "", New_Contents_Placeholder,
                        Positional => not Named) = ""
                    or else Length (Facts) = 0
                  then
                     return After;
                  end if;
                  Fact := "(and" & Facts & ")";
               end if;
            end;
         elsif Expr.Kind = Libadalang.Common.Ada_Delta_Aggregate
           or else Expr.Kind = Libadalang.Common.Ada_Update_Attribute_Ref
         then
            declare
               Source : constant Libadalang.Analysis.Expr :=
                 (if Expr.Kind = Libadalang.Common.Ada_Delta_Aggregate
                  then Expr.As_Base_Aggregate.F_Ancestor_Expr
                  else Expr.As_Update_Attribute_Ref.F_Prefix.As_Expr);
               Assocs : constant Libadalang.Analysis.Assoc_List :=
                 (if Expr.Kind = Libadalang.Common.Ada_Delta_Aggregate
                  then Expr.As_Base_Aggregate.F_Assocs
                  else Expr.As_Update_Attribute_Ref.F_Values.F_Assocs);
               Base   : Unbounded_String;
            begin
               if not Libadalang.Analysis.Is_Null (Source) then
                  Take_Contents (Source, Base);
               end if;
               if Length (Base) = 0 then
                  return After;
               end if;
               declare
                  Term : constant String :=
                    Stored
                      (Assocs, To_String (Base), "", Positional => False);
               begin
                  if Term = "" then
                     return After;
                  end if;
                  Fact := To_Unbounded_String
                    ("(= " & New_Contents_Placeholder & " " & Term & ")");
               end;
            end;
         else
            declare
               Source : Unbounded_String;
            begin
               Take_Contents (Expr, Source);
               if Length (Source) = 0 then
                  return After;
               end if;
               Fact := To_Unbounded_String
                 ("(= " & New_Contents_Placeholder & " " & To_String (Source) &
                  ")");
            end;
         end if;

         if not Context.Supported then
            return After;
         end if;
         Renew_Contents (Result, Context, Key, "", Writer, New_Token);
         if Length (New_Token) = 0 then
            return After;
         end if;
         Result :=
           Renew_Read_Parts
             (Result, Before,
              Context, (Object => Target, Path => Null_Unbounded_String),
              False, Writer, Flow);
         declare
            Contents : constant String :=
              Contents_Term
                (To_String (New_Token), To_String (First), Sort_Info.Sort);
            Text     : constant String := To_String (Fact);
            Output   : Unbounded_String;
            Index    : Natural := Text'First;
         begin
            while Index <= Text'Last loop
               if Index + New_Contents_Placeholder'Length - 1 <= Text'Last
                 and then Text
                   (Index .. Index + New_Contents_Placeholder'Length - 1) =
                     New_Contents_Placeholder
               then
                  Append (Output, Contents);
                  Index := Index + New_Contents_Placeholder'Length;
               else
                  Append (Output, Text (Index));
                  Index := Index + 1;
               end if;
            end loop;
            Result.Assumptions.Append (Output);
         end;
         return (if Result.Supported then Result else After);
      end;
   exception
      when others =>
         return After;
   end Assign_Contents;

   function Assign_Component
     (State       : Symbolic_State;
      Destination : Libadalang.Analysis.Name'Class;
      Value       : Libadalang.Analysis.Expr'Class;
      Writer      : Libadalang.Analysis.Ada_Node'Class;
      Flow        : Domain.Flow_State;
      Shared      : Boolean) return Symbolic_State
   is
      Context   : Translation_Context :=
        (State => Flow, Symbols => State, Supported => State.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Place     : constant Located_Object :=
        Settled_Place (Destination, Flow);
      Sort_Info : constant Sort_Resolution := Expression_Sort (Destination);
      Field     : Libadalang.Analysis.Ada_Node := Libadalang.Analysis.No_Ada_Node;
      Prefix    : Located_Object := Nowhere;
      Term      : Unbounded_String;
      Result    : Symbolic_State;
   begin
      if not State.Supported or else Libadalang.Analysis.Is_Null (Writer)
        or else Destination.Kind /= Libadalang.Common.Ada_Dotted_Name
        or else Libadalang.Analysis.Is_Null (Place.Object)
      then
         return Havoc;
      end if;

      --  A scalar component holds the value, read before the write.
      if Sort_Info.Supported and then Sort_Info.Sort /= Opaque_Sort
        and then Destination.As_Dotted_Name.F_Suffix.Kind =
          Libadalang.Common.Ada_Identifier
      then
         Field := Referenced_Key (Destination.As_Dotted_Name.F_Suffix);
         Prefix := Location (Destination.As_Dotted_Name.F_Prefix, Context);
         if not Libadalang.Analysis.Is_Null (Field)
           and then Prefix.Object = Place.Object
         then
            Term :=
              (if Sort_Info.Sort = Boolean_Sort
               then Boolean_Term (Value, Context)
               else Integer_Term (Value, Context));
         end if;
      end if;

      Result :=
        Forget_Overlapping
          ((if Context.Supported and then Length (Term) > 0
            then Context.Symbols else State),
           Writer, Place, Flow, Others_Too => Shared);
      if Context.Supported and then Length (Term) > 0 then
         declare
            Key    : constant Symbol_Key :=
              (Object => Prefix.Object, Component => Field,
               Path => Prefix.Path);
            --  Where the write completes, the value is within the
            --  subtype of the component, as a value a component is read
            --  with is (Component_Bounds).
            Bounds : constant Domain.Abstract_Range :=
              (if Sort_Info.Sort = Integer_Sort then Component_Bounds (Key)
               else Domain.Unknown_Range);
         begin
            Set_Binding
              (Result, (Key => Key, Sort => Sort_Info.Sort, Term => Term));
            if Bounds.Has_Low then
               Result.Assumptions.Append
                 (To_Unbounded_String
                    ("(<= " & SMT_Integer (Bounds.Low) & " " &
                     To_String (Term) & ")"));
            end if;
            if Bounds.Has_High then
               Result.Assumptions.Append
                 (To_Unbounded_String
                    ("(<= " & To_String (Term) & " " &
                     SMT_Integer (Bounds.High) & ")"));
            end if;
         end;
      elsif Is_Record_Value (Value) then
         Result :=
           With_Aggregate_Discriminants
             (Parts_Copied (Result, State, Place, Location (Value, Context)),
              State, Flow, Place, Value);
      elsif Is_Access_Expression (Destination)
        and then (Value.Kind = Libadalang.Common.Ada_Null_Literal
                  or else Is_Access_Expression (Value))
      then
         --  An access component holds the token of the value, read before
         --  the write, 0 for null; nothing is known of it where the value
         --  has none.
         declare
            Trial : Translation_Context := Context;
            Token : constant Unbounded_String :=
              (if Value.Kind = Libadalang.Common.Ada_Null_Literal
               then To_Unbounded_String ("0")
               else Opaque_Term (Value, Trial));
         begin
            if Trial.Supported and then Length (Token) > 0 then
               --  The symbols the token names, and those the write made.
               for Item of Trial.Symbols.Roots loop
                  Include_Root (Result, Item);
               end loop;
               for Fact of Trial.Symbols.Assumptions loop
                  if not Result.Assumptions.Contains (Fact) then
                     Result.Assumptions.Append (Fact);
                  end if;
               end loop;
               Note_Access_Value (Part_Key (Place), Destination);
               Set_Binding
                 (Result,
                  (Key => Part_Key (Place), Sort => Opaque_Sort,
                   Term => Token));
            end if;
         end;
      end if;
      return Result;
   exception
      when others =>
         return Havoc;
   end Assign_Component;

   --  A formal of an unconstrained array type takes its bounds from its
   --  actual. What is known of the first bounds of Actual is said here of
   --  those of Formal: the bounds a declaration fixes for an object, a
   --  constrained subtype for the result of a function, of a conversion or
   --  of a qualified expression, and the language for a string literal,
   --  which starts at the first value of the index subtype; the bounds a
   --  slice is written with; or the bounds of an object, whatever they
   --  are. Nothing is said of any other actual, nor of a formal whose own
   --  subtype fixes its bounds.
   procedure Bind_Array_Bounds
     (Context : in out Translation_Context;
      Formal  : Libadalang.Analysis.Ada_Node;
      Actual  : Libadalang.Analysis.Expr'Class)
   is
      Formal_Type : Libadalang.Analysis.Base_Type_Decl;
      First_Term, Last_Term, Length_Term : Unbounded_String;

      --  The subtype a value is given by what computes it, where that is
      --  an array subtype with bounds of its own.
      function Own_Subtype return Libadalang.Analysis.Base_Type_Decl is
         Named : Libadalang.Analysis.Basic_Decl;
      begin
         if Actual.Kind = Libadalang.Common.Ada_Qual_Expr then
            Named := Actual.As_Qual_Expr.F_Prefix.P_Referenced_Decl;
         elsif Actual.Kind = Libadalang.Common.Ada_Call_Expr
           and then Actual.As_Call_Expr.P_Kind =
             Libadalang.Common.Type_Conversion
         then
            Named := Actual.As_Call_Expr.F_Name.P_Referenced_Decl;
         elsif Actual.Kind in Libadalang.Common.Ada_Call_Expr
                            | Libadalang.Common.Ada_Identifier
                            | Libadalang.Common.Ada_Dotted_Name
         then
            --  A call, with or without arguments: the result subtype.
            Named :=
              (if Actual.Kind = Libadalang.Common.Ada_Call_Expr
               then Actual.As_Call_Expr.F_Name.P_Referenced_Decl
               else Actual.As_Name.P_Referenced_Decl);
            if Libadalang.Analysis.Is_Null (Named)
              or else Libadalang.Analysis.Is_Null (Named.P_Subp_Spec_Or_Null)
              or else Libadalang.Analysis.Is_Null
                (Named.P_Subp_Spec_Or_Null.P_Returns)
              or else
                (Actual.Kind = Libadalang.Common.Ada_Call_Expr
                 and then Actual.As_Call_Expr.P_Kind /=
                   Libadalang.Common.Call)
            then
               return Libadalang.Analysis.No_Base_Type_Decl;
            end if;
            return Named.P_Subp_Spec_Or_Null.P_Returns
              .P_Designated_Type_Decl;
         end if;
         if Libadalang.Analysis.Is_Null (Named)
           or else Named.Kind not in Libadalang.Common.Ada_Base_Type_Decl
         then
            return Libadalang.Analysis.No_Base_Type_Decl;
         end if;
         return Named.As_Base_Type_Decl;
      end Own_Subtype;

      procedure From_Range (Bounds : Domain.Abstract_Range) is
      begin
         if Bounds.Has_Low and then Bounds.Has_High then
            First_Term := To_Unbounded_String (SMT_Integer (Bounds.Low));
            Last_Term := To_Unbounded_String (SMT_Integer (Bounds.High));
            Length_Term := To_Unbounded_String
              (if Bounds.Low > Bounds.High then "0"
               else SMT_Integer (Bounds.High - Bounds.Low + 1));
         end if;
      end From_Range;

      --  The object Actual names, if it names one.
      Object : constant Libadalang.Analysis.Ada_Node :=
        Array_Object_Key (Context, Actual);
      Before : constant Symbolic_State := Context.Symbols;
   begin
      if Libadalang.Analysis.Is_Null (Formal)
        or else Formal.Kind /= Libadalang.Common.Ada_Defining_Name
        or else Formal.As_Defining_Name.P_Basic_Decl.Kind /=
          Libadalang.Common.Ada_Param_Spec
      then
         return;
      end if;

      Formal_Type :=
        Formal.As_Defining_Name.P_Basic_Decl.As_Param_Spec.F_Type_Expr
          .P_Designated_Type_Decl;
      if Libadalang.Analysis.Is_Null (Formal_Type)
        or else not Formal_Type.P_Is_Array_Type
        or else Formal_Type.P_Is_Access_Type
      then
         return;
      end if;

      declare
         Fixed : constant Domain.Abstract_Range :=
           Eval.Array_Index_Range (Formal_Type, 1, Context.State);
      begin
         if Fixed.Has_Low or else Fixed.Has_High then
            return;
         end if;
      end;

      if Actual.Kind = Libadalang.Common.Ada_String_Literal then
         declare
            Index : constant Libadalang.Analysis.Base_Type_Decl :=
              Formal_Type.P_Index_Type (0);
            Start : constant Domain.Abstract_Range :=
              (if Libadalang.Analysis.Is_Null (Index)
                 or else not Index.P_Is_Int_Type
               then Domain.Unknown_Range
               else Eval.Type_Range (Index, Context.State));
         begin
            if Start.Has_Low then
               From_Range
                 ((Has_Low => True, Low => Start.Low, Has_High => True,
                   High => Start.Low + Long_Long_Integer
                     (Actual.As_String_Literal.P_Denoted_Value'Length) - 1));
            end if;
         end;
      elsif Actual.Kind = Libadalang.Common.Ada_Concat_Op then
         --  A catenation whose first operand is a string literal that is
         --  not null: the lower bound of the result is that of the left
         --  operand (RM 4.5.3(6)), and that of a string literal with no
         --  applicable index constraint is the first value of the index
         --  subtype (RM 4.2(11), 4.3.3). The upper bound is known where
         --  every operand is a literal. Not where an operator is a
         --  function a declaration defines.
         declare
            Concat     : constant Libadalang.Analysis.Concat_Op :=
              Actual.As_Concat_Op;
            First      : constant Libadalang.Analysis.Expr :=
              Concat.F_First_Operand;
            Index      : constant Libadalang.Analysis.Base_Type_Decl :=
              Formal_Type.P_Index_Type (0);
            Start      : constant Domain.Abstract_Range :=
              (if Libadalang.Analysis.Is_Null (Index)
                 or else not Index.P_Is_Int_Type
               then Domain.Unknown_Range
               else Eval.Type_Range (Index, Context.State));
            Total      : Long_Long_Integer := 0;
            All_Static : Boolean := True;
            Predefined : Boolean := True;

            procedure Count (Part : Libadalang.Analysis.Expr) is
            begin
               if Part.Kind = Libadalang.Common.Ada_String_Literal then
                  Total := Total + Long_Long_Integer
                    (Part.As_String_Literal.P_Denoted_Value'Length);
               elsif Part.Kind = Libadalang.Common.Ada_Char_Literal then
                  Total := Total + 1;
               else
                  All_Static := False;
               end if;
            end Count;
         begin
            Count (First);
            for Item of Concat.F_Other_Operands loop
               declare
                  Callee : constant Libadalang.Analysis.Basic_Decl :=
                    Item.As_Concat_Operand.F_Operator.P_Referenced_Decl;
               begin
                  if not Libadalang.Analysis.Is_Null (Callee)
                    and then not Callee.P_Is_Predefined_Operator
                  then
                     Predefined := False;
                  end if;
               end;
               Count (Item.As_Concat_Operand.F_Operand);
            end loop;
            if Predefined
              and then Start.Has_Low
              and then First.Kind = Libadalang.Common.Ada_String_Literal
              and then First.As_String_Literal.P_Denoted_Value'Length > 0
            then
               if All_Static then
                  From_Range
                    ((Has_Low => True, Low => Start.Low, Has_High => True,
                      High => Start.Low + Total - 1));
               else
                  First_Term := To_Unbounded_String (SMT_Integer (Start.Low));
               end if;
            end if;
         end;
      elsif Actual.Kind = Libadalang.Common.Ada_Call_Expr
        and then Actual.As_Call_Expr.P_Kind = Libadalang.Common.Array_Slice
      then
         declare
            Bounds : constant Libadalang.Analysis.Ada_Node :=
              Actual.As_Call_Expr.F_Suffix.As_Ada_Node;
            Probe  : Translation_Context := Context;
         begin
            if not Libadalang.Analysis.Is_Null (Bounds)
              and then Bounds.Kind = Libadalang.Common.Ada_Bin_Op
              and then Bounds.As_Bin_Op.F_Op.Kind =
                Libadalang.Common.Ada_Op_Double_Dot
            then
               declare
                  F : constant Unbounded_String :=
                    Integer_Term (Bounds.As_Bin_Op.F_Left, Probe);
                  L : constant Unbounded_String :=
                    Integer_Term (Bounds.As_Bin_Op.F_Right, Probe);
               begin
                  if Probe.Supported and then Length (F) > 0
                    and then Length (L) > 0
                  then
                     Context := Probe;
                     First_Term := F;
                     Last_Term := L;
                     Length_Term :=
                       "(ite (>= " & L & " " & F & ") (+ (- " & L & " " & F &
                       ") 1) 0)";
                  end if;
               end;
            end if;
         end;
      elsif not Libadalang.Analysis.Is_Null (Object) then
         --  Its declared bounds, or the symbols that stand for them.
         declare
            Probe : Translation_Context := Context;
            F : constant Unbounded_String :=
              Array_Attribute_Term
                (Actual.As_Name, "first", Actual, Probe);
            L : constant Unbounded_String :=
              Array_Attribute_Term (Actual.As_Name, "last", Actual, Probe);
            N : constant Unbounded_String :=
              Array_Attribute_Term
                (Actual.As_Name, "length", Actual, Probe);
         begin
            if Probe.Supported and then Length (F) > 0
              and then Length (L) > 0 and then Length (N) > 0
            then
               Context := Probe;
               First_Term := F;
               Last_Term := L;
               Length_Term := N;
            end if;
         end;
      elsif Actual.Kind = Libadalang.Common.Ada_Dotted_Name
        and then not Libadalang.Analysis.Is_Null
                       (Actual.As_Dotted_Name.F_Suffix.P_Referenced_Decl)
        and then Actual.As_Dotted_Name.F_Suffix.P_Referenced_Decl.Kind =
                   Libadalang.Common.Ada_Component_Decl
      then
         --  A component whose subtype has an index constraint of its own,
         --  the same in every object of the record type: a subtype name,
         --  or a range of two integer literals. Not one that may depend on
         --  a discriminant.
         declare
            Indication : constant Libadalang.Analysis.Type_Expr :=
              Actual.As_Dotted_Name.F_Suffix.P_Referenced_Decl
                .As_Component_Decl.F_Component_Def.F_Type_Expr;
            Constraint : Libadalang.Analysis.Constraint;
            Item       : Libadalang.Analysis.Ada_Node;
         begin
            if Indication.Kind = Libadalang.Common.Ada_Subtype_Indication
              and then not Libadalang.Analysis.Is_Null
                             (Formal_Type.P_Index_Type (0))
              and then Formal_Type.P_Index_Type (0).P_Is_Int_Type
            then
               Constraint := Indication.As_Subtype_Indication.F_Constraint;
               if Libadalang.Analysis.Is_Null (Constraint) then
                  --  A named array subtype, declared outside the record:
                  --  constrained (a component is definite), and by
                  --  nothing of the record's.
                  declare
                     Named : constant Libadalang.Analysis.Basic_Decl :=
                       Indication.As_Subtype_Indication.F_Name
                         .P_Referenced_Decl;
                  begin
                     if not Libadalang.Analysis.Is_Null (Named)
                       and then Named.Kind = Libadalang.Common.Ada_Subtype_Decl
                       and then Named.As_Base_Type_Decl.P_Is_Array_Type
                     then
                        From_Range
                          (Eval.Array_Index_Range
                             (Named.As_Base_Type_Decl, 1, Context.State));
                     end if;
                  end;
               elsif Constraint.Kind =
                            Libadalang.Common.Ada_Composite_Constraint
                 and then Constraint.As_Composite_Constraint.F_Constraints
                            .Children_Count = 1
               then
                  Item := Constraint.As_Composite_Constraint.F_Constraints
                    .Child (1);
                  if Item.Kind = Libadalang.Common.Ada_Composite_Constraint_Assoc
                  then
                     Item := Item.As_Composite_Constraint_Assoc
                       .F_Constraint_Expr.As_Ada_Node;
                  end if;
                  if Item.Kind in Libadalang.Common.Ada_Identifier
                                | Libadalang.Common.Ada_Dotted_Name
                    and then not Libadalang.Analysis.Is_Null
                                   (Item.As_Name.P_Referenced_Decl)
                    and then Item.As_Name.P_Referenced_Decl.Kind in
                               Libadalang.Common.Ada_Base_Type_Decl
                  then
                     From_Range
                       (Eval.Type_Range
                          (Item.As_Name.P_Referenced_Decl.As_Base_Type_Decl,
                           Context.State));
                  elsif Item.Kind = Libadalang.Common.Ada_Bin_Op
                    and then Item.As_Bin_Op.F_Op.Kind =
                               Libadalang.Common.Ada_Op_Double_Dot
                    and then Item.As_Bin_Op.F_Left.Kind =
                               Libadalang.Common.Ada_Int_Literal
                    and then Item.As_Bin_Op.F_Right.Kind =
                               Libadalang.Common.Ada_Int_Literal
                  then
                     From_Range
                       ((Has_Low  => True,
                         Low      => Long_Long_Integer'Value
                           (Adalang_Analyzer.Ada_Text.Node_Text
                              (Item.As_Bin_Op.F_Left)),
                         Has_High => True,
                         High     => Long_Long_Integer'Value
                           (Adalang_Analyzer.Ada_Text.Node_Text
                              (Item.As_Bin_Op.F_Right))));
                  end if;
               end if;
            end if;
         end;
      else
         declare
            Own : constant Libadalang.Analysis.Base_Type_Decl := Own_Subtype;
         begin
            if not Libadalang.Analysis.Is_Null (Own)
              and then Own.P_Is_Array_Type
            then
               From_Range (Eval.Array_Index_Range (Own, 1, Context.State));
            end if;
         end;
      end if;

      if Length (First_Term) = 0 then
         return;
      end if;

      declare
         --  The formal as the caller of this gives it: the one a contract
         --  names is given in its turn (see Check_Call_Precondition), and
         --  a symbol for it here would read as the caller speaking of it.
         Key : constant Symbol_Key := Plain_Key (Formal);

         procedure Say (Prefix : String; Term : Unbounded_String) is
            Name : constant String := Root_Name (Key, Prefix);
         begin
            if Length (Term) = 0 then
               --  Not known: the bound is left free.
               return;
            end if;
            Add_Root
              (Context.Symbols, Name, Key, Integer_Sort, Context.State,
               Explicit_Bounds =>
                 (if Prefix = "an"
                  then (Has_Low => True, Low => 0, others => <>)
                  else Domain.Unknown_Range));
            Context.Symbols.Assumptions.Append
              (To_Unbounded_String
                 ("(= " & Name & " " & To_String (Term) & ")"));
         end Say;
      begin
         Say ("af", First_Term);
         Say ("al", Last_Term);
         Say ("an", Length_Term);
      end;
   exception
      when others =>
         --  Nothing half said.
         Context.Symbols := Before;
   end Bind_Array_Bounds;

   --  Context with what is known of whether Formal is constrained. A
   --  formal of mode in out or out, of a type with discriminants, is
   --  constrained where its actual is (RM 6.4.1): what Actual'Constrained
   --  is, is said of Formal's. Nothing is said for an actual that is not
   --  the name of an object -- a component, an element, a conversion --
   --  nor for one whose own answer is not known.
   function With_Constrained
     (Context : Translation_Context;
      Formal  : Libadalang.Analysis.Ada_Node;
      Actual  : Libadalang.Analysis.Expr'Class) return Translation_Context
   is
      Result : Translation_Context := Context;
      Term   : Unbounded_String;
   begin
      if Formal.Kind /= Libadalang.Common.Ada_Defining_Name
        or else not Formal_Is_Writable (Formal.As_Defining_Name)
        or else Enclosing_Param_Spec (Formal.As_Defining_Name).F_Type_Expr
                  .P_Designated_Type_Decl.P_Discriminants_List'Length = 0
      then
         return Context;
      end if;

      Term := Constrained_Term (Actual, Actual, Result);
      if not Result.Supported or else Length (Term) = 0 then
         return Context;
      end if;
      Set_Binding
        (Result.Symbols,
         (Key  => Constrained_Key (Formal),
          Sort => Boolean_Sort,
          Term => Term));
      return Result;
   exception
      when others =>
         return Context;
   end With_Constrained;

   function Bind_Actual
     (State  : Symbolic_State;
      Formal : Libadalang.Analysis.Ada_Node;
      Actual : Libadalang.Analysis.Expr'Class;
      Flow   : Domain.Flow_State) return Symbolic_State
   is
   begin
      if Libadalang.Analysis.Is_Null (Formal)
        or else Libadalang.Analysis.Is_Null (Actual)
        or else Expression_Sort (Actual).Supported
        or else not State.Supported
        or else Domain.Classify (Formal) /= Domain.Tracked
      then
         return Assign (State, Formal, Actual, Flow);
      end if;

      --  State speaks of Formal already: the caller is the callee, and
      --  what it knows of its own parameter is not what the call passes.
      for Root of State.Roots loop
         if Root.Key.Object = Formal then
            return Havoc;
         end if;
      end loop;
      for Binding of State.Bindings loop
         if Binding.Key.Object = Formal then
            return Havoc;
         end if;
      end loop;

      declare
         Context : Translation_Context :=
           (State => Flow, Symbols => State, Supported => True,
            Object_Bindings => Object_Binding_Vectors.Empty_Vector,
            Failure_Reason => No_Unsupported_Reason,
            Failure_Node => Libadalang.Analysis.No_Ada_Node,
            Inlining_Path => Null_Unbounded_String, Depth => 0,
            Priming_Old => False, Expanded => 0);
         Term : constant Unbounded_String := Opaque_Term (Actual, Context);
      begin
         if not Context.Supported or else Length (Term) = 0 then
            --  No token for the actual: the formal is left with a value
            --  of which nothing is known but, for an array, its bounds.
            declare
               Bounds_Only : Translation_Context :=
                 (State => Flow, Symbols => State, Supported => True,
                  Object_Bindings => Object_Binding_Vectors.Empty_Vector,
                  Failure_Reason => No_Unsupported_Reason,
                  Failure_Node => Libadalang.Analysis.No_Ada_Node,
                  Inlining_Path => Null_Unbounded_String, Depth => 0,
                  Priming_Old => False, Expanded => 0);
            begin
               Bind_Array_Bounds (Bounds_Only, Formal, Actual);
               return With_Constrained (Bounds_Only, Formal, Actual).Symbols;
            end;
         end if;
         Bind_Array_Bounds (Context, Formal, Actual);
         Set_Binding
           (Context.Symbols,
            (Key => Value_Key (Formal), Sort => Opaque_Sort, Term => Term));

         --  Where the actual is an object, what is known of its scalar
         --  components is known of the formal's.
         if Actual.Kind = Libadalang.Common.Ada_Identifier
           and then
             (Formal.Kind /= Libadalang.Common.Ada_Defining_Name
              or else not May_Slide (Formal.As_Defining_Name, Actual))
         then
            Context.Symbols :=
              Alias_Object (Context.Symbols, Referenced_Key (Actual), Formal);
         end if;
         return With_Constrained (Context, Formal, Actual).Symbols;
      end;
   exception
      when others =>
         return Havoc;
   end Bind_Actual;

   procedure Include_Root
     (State : in out Symbolic_State;
      Item  : Symbol_Root)
   is
      Index : constant Natural := Root_Index (State, To_String (Item.Name));
   begin
      if Index = 0 then
         State.Roots.Append (Item);
      else
         declare
            Current : Symbol_Root := State.Roots.Element (Index);
         begin
            if Current.Key /= Item.Key or else Current.Sort /= Item.Sort then
               State.Supported := False;
               return;
            end if;

            if Current.Has_Low and then Item.Has_Low then
               Current.Low := Long_Long_Integer'Min (Current.Low, Item.Low);
            else
               Current.Has_Low := False;
            end if;
            if Current.Has_High and then Item.Has_High then
               Current.High := Long_Long_Integer'Max
                 (Current.High, Item.High);
            else
               Current.Has_High := False;
            end if;
            State.Roots.Replace_Element (Index, Current);
         end;
      end if;
   end Include_Root;

   --  For one side of a join, the name the join gives each term of that
   --  side that is one symbol, the value of a key the two sides disagree
   --  on. Where two such keys have one term on the side (the names of a
   --  parameter in its declaration and in its body), it is given the
   --  first one's name: either is that term's value there.
   package Term_Name_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => String,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   package String_Sets is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Boolean,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   --  A symbol: no operator applied to anything, and no literal.
   function Is_Symbol (Term : String) return Boolean is
     (Term'Length > 0
      and then Term (Term'First) in 'a' .. 'z' | 'A' .. 'Z' | '|'
      and then Term /= "true" and then Term /= "false"
      and then (for all Item of Term =>
                  Item not in ' ' | '(' | ')' | ASCII.LF | ASCII.HT));

   procedure Name_Term
     (Names : in out Term_Name_Maps.Map;
      Term  : String;
      Name  : String)  --  adalang-analyzer: ignore Swappable_Parameters
   is
   begin
      if Is_Symbol (Term) and then not Names.Contains (Term) then
         Names.Insert (Term, Name);
      end if;
   end Name_Term;

   --  Fact with each symbol that Names gives a name replaced by it; empty
   --  when there is none in it. Stale_Found: a symbol of Stale is in it.
   function Renamed
     (Fact        : String;
      Names       : Term_Name_Maps.Map;
      Stale       : String_Sets.Map;
      Stale_Found : out Boolean) return String
   is
      function Separator (Item : Character) return Boolean is
        (Item in ' ' | '(' | ')' | ASCII.LF | ASCII.HT);

      Result  : Unbounded_String;
      Index   : Natural := Fact'First;
      Stop    : Natural;
      Changed : Boolean := False;
   begin
      Stale_Found := False;
      while Index <= Fact'Last loop
         if Separator (Fact (Index)) then
            Append (Result, Fact (Index));
            Index := Index + 1;
         else
            Stop := Index;
            if Fact (Index) = '|' then
               --  A quoted symbol, up to its closing bar.
               Stop := Natural'Min (Index + 1, Fact'Last);
               while Stop < Fact'Last and then Fact (Stop) /= '|' loop
                  Stop := Stop + 1;
               end loop;
            else
               while Stop < Fact'Last and then not Separator (Fact (Stop + 1))
               loop
                  Stop := Stop + 1;
               end loop;
            end if;
            declare
               Token    : constant String := Fact (Index .. Stop);
               Position : constant Term_Name_Maps.Cursor :=
                 Names.Find (Token);
            begin
               if Stale.Contains (Token) then
                  Stale_Found := True;
               end if;
               if Term_Name_Maps.Has_Element (Position) then
                  Append (Result, Term_Name_Maps.Element (Position));
                  Changed := True;
               else
                  Append (Result, Token);
               end if;
            end;
            Index := Stop + 1;
         end if;
      end loop;
      return (if Changed then To_String (Result) else "");
   end Renamed;

   --  What both sides know is known after the join: a binding they agree
   --  on stands, and a key they do not agree on gets a value of its own.
   --  A fact both sides state stands; and so does one each side states of
   --  the values of such keys alike -- side by side, with each of those
   --  values that is one symbol named as the join names the key's value.
   --  That fact holds on each side, the key's value there being the one
   --  the side states it of (a key with no binding on a side has its root
   --  there); this with Rename only. A name the join gives is the one an
   --  earlier pass of the fixpoint gave there: on a side where it is not
   --  the key's value it is a value of before -- a state that went round
   --  a cycle the join is on, which no loop head breaks -- and, with
   --  Rename, nothing said of it is kept.
   function Join
     (Left, Right : Symbolic_State;
      Flow        : Domain.Flow_State;
      Merge_Tag   : Positive;
      Rename      : Boolean := False) return Symbolic_State
   is
      Result : Symbolic_State := Empty_Symbolic_State;
      Left_Names, Right_Names : Term_Name_Maps.Map;
      Left_Stale, Right_Stale : String_Sets.Map;
      No_Names                : Term_Name_Maps.Map;

      function Right_Binding
        (Key : Symbol_Key) return Natural is
        (Binding_Index (Right, Key));

      --  Item is a binding of Left, or one of Right that Left has none
      --  for (From_Right).
      procedure Merge_Binding
        (Item        : Symbolic_Binding;
         Other_Index : Natural;
         From_Right  : Boolean := False)
      is
      begin
         if Other_Index /= 0
           and then Right.Bindings.Element (Other_Index).Sort = Item.Sort
           and then Right.Bindings.Element (Other_Index).Term = Item.Term
         then
            Set_Binding (Result, Item);
         else
            declare
               Name : constant String :=
                 Root_Name (Item.Key, "j" & Natural_Image (Merge_Tag) & "_");
               Left_Term  : constant String :=
                 (if From_Right then Root_Name (Item.Key)
                  else To_String (Item.Term));
               Right_Term : constant String :=
                 (if From_Right then To_String (Item.Term)
                  elsif Other_Index = 0 then Root_Name (Item.Key)
                  else To_String (Right.Bindings.Element (Other_Index).Term));
               Same_Sort  : constant Boolean :=
                 Other_Index = 0
                 or else Right.Bindings.Element (Other_Index).Sort = Item.Sort;
            begin
               Add_Root (Result, Name, Item.Key, Item.Sort, Flow);
               Set_Binding
                 (Result,
                  (Key  => Item.Key,
                   Sort => Item.Sort,
                   Term => To_Unbounded_String (Name)));
               if Same_Sort then
                  Name_Term (Left_Names, Left_Term, Name);
                  Name_Term (Right_Names, Right_Term, Name);
               end if;
               if Left_Term /= Name then
                  Left_Stale.Include (Name, True);
               end if;
               if Right_Term /= Name then
                  Right_Stale.Include (Name, True);
               end if;
            end;
         end if;
      end Merge_Binding;

      --  True when Fact says something of a value of before (Stale).
      function Of_Before
        (Fact  : Unbounded_String;
         Stale : String_Sets.Map) return Boolean
      is
         Found : Boolean := False;
      begin
         --  With no names nothing is renamed: the scan alone is wanted.
         return not Stale.Is_Empty
           and then Renamed (To_String (Fact), No_Names, Stale, Found) = ""
           and then Found;
      end Of_Before;

      --  The facts of Right, as they read with its values named as the
      --  join names them.
      Right_Renamed : String_Sets.Map;
   begin
      if not Left.Supported or else not Right.Supported then
         return Havoc;
      end if;

      for Item of Left.Roots loop
         Include_Root (Result, Item);
      end loop;
      for Item of Right.Roots loop
         Include_Root (Result, Item);
      end loop;

      for Item of Left.Bindings loop
         Merge_Binding (Item, Right_Binding (Item.Key));
      end loop;
      for Item of Right.Bindings loop
         if Binding_Index (Left, Item.Key) = 0 then
            Merge_Binding (Item, 0, From_Right => True);
         end if;
      end loop;

      for Item of Left.Assumptions loop
         for Other of Right.Assumptions loop
            if Item = Other then
               if not Rename
                 or else
                   (not Of_Before (Item, Left_Stale)
                    and then not Of_Before (Item, Right_Stale))
               then
                  Result.Assumptions.Append (Item);
               end if;
               exit;
            end if;
         end loop;
      end loop;

      if Rename
        and then not Left_Names.Is_Empty
        and then not Right_Names.Is_Empty
      then
         for Other of Right.Assumptions loop
            declare
               Stale : Boolean;
               Fact  : constant String :=
                 Renamed (To_String (Other), Right_Names, Right_Stale, Stale);
            begin
               if Fact /= "" and then not Stale then
                  Right_Renamed.Include (Fact, True);
               end if;
            end;
         end loop;
         if not Right_Renamed.Is_Empty then
            for Item of Left.Assumptions loop
               declare
                  Stale : Boolean;
                  Fact  : constant String :=
                    Renamed (To_String (Item), Left_Names, Left_Stale, Stale);
                  Kept  : constant Unbounded_String :=
                    To_Unbounded_String (Fact);
               begin
                  if Fact /= "" and then not Stale
                    and then Right_Renamed.Contains (Fact)
                    and then not Result.Assumptions.Contains (Kept)
                  then
                     Result.Assumptions.Append (Kept);
                  end if;
               end;
            end loop;
         end if;
      end if;
      return Result;
   exception
      when others =>
         return Havoc;
   end Join;

   --  The generic tail of a branch-merge join: everything that doesn't
   --  care how Selector was derived, shared between Join_On_Condition (an
   --  if/elsif boolean condition) and Join_On_Range (a case alternative's
   --  range-membership predicate). Extra_Roots carries whatever the
   --  caller already resolved while computing Selector (a translated
   --  condition's own free-variable roots, or one freshly-minted
   --  anonymous placeholder root) so it can be folded into Result
   --  alongside True_Side/False_Side's own roots.
   function Join_On_Selector
     (True_Side, False_Side : Symbolic_State;
      Extra_Roots            : Symbolic_State;
      Selector                : Unbounded_String;
      Flow                    : Domain.Flow_State;
      Merge_Tag               : Positive) return Symbolic_State
   is
      Result : Symbolic_State := Empty_Symbolic_State;

      --  Exactly Join's fresh-symbol fallback, for one binding only. Used
      --  now only when a binding's sort itself disagrees between arms (an
      --  ite would be ill-typed) -- confirmed unreachable from real Ada
      --  source, since Assign's sort always comes from the assigned
      --  expression's own resolved static Ada type, kept defensive anyway.
      function Fresh_Term (Key : Symbol_Key; Sort : Scalar_Sort) return String
      is
         Name : constant String :=
           Root_Name (Key, "j" & Natural_Image (Merge_Tag) & "_");
      begin
         Add_Root (Result, Name, Key, Sort, Flow);
         return Name;
      end Fresh_Term;

      --  A key's term on a side that carries no binding for it: the
      --  ordinary "plain root" reference (Symbol_For's own no-binding
      --  case), minted directly into Result so it's recorded where the
      --  returned name actually needs to exist.
      function Missing_Term (Key : Symbol_Key; Sort : Scalar_Sort) return String
      is
         Name : constant String := Root_Name (Key);
      begin
         if Root_Index (Result, Name) = 0 then
            Add_Root (Result, Name, Key, Sort, Flow);
         end if;
         return Name;
      end Missing_Term;

   begin
      if not True_Side.Supported or else not False_Side.Supported then
         return Havoc;
      end if;

      for Item of True_Side.Roots loop
         Include_Root (Result, Item);
      end loop;
      for Item of False_Side.Roots loop
         Include_Root (Result, Item);
      end loop;
      for Item of Extra_Roots.Roots loop
         Include_Root (Result, Item);
      end loop;

      for Item of True_Side.Bindings loop
         declare
            False_Index : constant Natural :=
              Binding_Index (False_Side, Item.Key);
         begin
            if False_Index /= 0
              and then False_Side.Bindings.Element (False_Index).Sort =
                Item.Sort
              and then False_Side.Bindings.Element (False_Index).Term =
                Item.Term
            then
               Set_Binding (Result, Item);
            elsif False_Index /= 0
              and then False_Side.Bindings.Element (False_Index).Sort /=
                Item.Sort
            then
               Set_Binding
                 (Result,
                  (Key => Item.Key, Sort => Item.Sort,
                   Term => To_Unbounded_String
                     (Fresh_Term (Item.Key, Item.Sort))));
            else
               declare
                  False_Term : constant String :=
                    (if False_Index = 0
                     then Missing_Term (Item.Key, Item.Sort)
                     else To_String
                       (False_Side.Bindings.Element (False_Index).Term));
               begin
                  Set_Binding
                    (Result,
                     (Key => Item.Key, Sort => Item.Sort,
                      Term => To_Unbounded_String
                        ("(ite " & To_String (Selector) & " " &
                         To_String (Item.Term) & " " & False_Term & ")")));
               end;
            end if;
         end;
      end loop;

      for Item of False_Side.Bindings loop
         if Binding_Index (True_Side, Item.Key) = 0 then
            declare
               True_Term : constant String :=
                 Missing_Term (Item.Key, Item.Sort);
            begin
               Set_Binding
                 (Result,
                  (Key => Item.Key, Sort => Item.Sort,
                   Term => To_Unbounded_String
                     ("(ite " & To_String (Selector) & " " & True_Term &
                      " " & To_String (Item.Term) & ")")));
            end;
         end if;
      end loop;

      for Item of True_Side.Assumptions loop
         for Other of False_Side.Assumptions loop
            if Item = Other then
               Result.Assumptions.Append (Item);
               exit;
            end if;
         end loop;
      end loop;
      return Result;
   exception
      when others =>
         return Havoc;
   end Join_On_Selector;

   function Join_On_Condition
     (True_Side, False_Side : Symbolic_State;
      Pre_Fork_Side          : Symbolic_State;
      Condition              : Libadalang.Analysis.Ada_Node'Class;
      Flow                   : Domain.Flow_State;
      Merge_Tag              : Positive) return Symbolic_State
   is
      Cond_Context : Translation_Context :=
        (State => Flow, Symbols => Pre_Fork_Side, others => <>);
      Cond_Term : constant Unbounded_String :=
        Boolean_Term (Condition, Cond_Context);
      Cond_OK   : constant Boolean :=
        Cond_Context.Supported and then Length (Cond_Term) > 0;

      --  The ite selector for every disagreeing binding at this merge:
      --  Cond_Term when Condition translates (correlating the selector
      --  with any of Condition's own free variables that also appear
      --  elsewhere in the surrounding proof obligation), or an anonymous,
      --  totally unconstrained boolean symbol otherwise -- minted below,
      --  keyed to Condition's own source location so it's deterministic
      --  and unique per merge site, when Condition itself doesn't
      --  translate (an unsupported shape, e.g. an indexed array read).
      --  Sound regardless of what the selector "means": the ite VC is
      --  checked for every possible value of its selector, so proving it
      --  holds for an unconstrained placeholder proves it holds for
      --  whatever the real (but here untranslated) condition actually is
      --  too. A placeholder costs precision relative to a real,
      --  correlated condition (nothing else in the VC can be related back
      --  to it), but is strictly more precise than the fresh-symbol
      --  fallback it replaces, since it still ties the merged value to
      --  exactly the true-arm or false-arm term instead of discarding
      --  both.
      Selector    : Unbounded_String;
      Extra_Roots : Symbolic_State := Empty_Symbolic_State;
   begin
      if not True_Side.Supported or else not False_Side.Supported
        or else not Pre_Fork_Side.Supported
      then
         return Havoc;
      end if;

      if Cond_OK then
         for Item of Cond_Context.Symbols.Roots loop
            Include_Root (Extra_Roots, Item);
         end loop;
         Selector := Cond_Term;
      else
         --  Condition itself doesn't translate: mint one anonymous,
         --  totally unconstrained boolean symbol, keyed to Condition's
         --  own source location so it's deterministic and unique per
         --  merge site, to stand in for it as the ite selector below.
         declare
            Key  : constant Symbol_Key :=
              Plain_Key (Libadalang.Analysis.Ada_Node (Condition));
            Name : constant String :=
              Root_Name (Key, "jc" & Natural_Image (Merge_Tag) & "_");
         begin
            Add_Root (Extra_Roots, Name, Key, Boolean_Sort, Flow);
            Selector := To_Unbounded_String (Name);
         end;
      end if;

      return Join_On_Selector
        (True_Side, False_Side, Extra_Roots, Selector, Flow, Merge_Tag);
   exception
      when others =>
         return Havoc;
   end Join_On_Condition;

   function Equal (Left, Right : Symbolic_State) return Boolean is
   begin
      if Left.Supported /= Right.Supported
        or else Left.Roots.Length /= Right.Roots.Length
        or else Left.Bindings.Length /= Right.Bindings.Length
        or else Left.Assumptions.Length /= Right.Assumptions.Length
      then
         return False;
      end if;

      for Index in 1 .. Natural (Left.Roots.Length) loop
         if Left.Roots.Element (Index) /= Right.Roots.Element (Index) then
            return False;
         end if;
      end loop;
      for Index in 1 .. Natural (Left.Bindings.Length) loop
         if Left.Bindings.Element (Index) /= Right.Bindings.Element (Index) then
            return False;
         end if;
      end loop;
      for Index in 1 .. Natural (Left.Assumptions.Length) loop
         if Left.Assumptions.Element (Index) /=
           Right.Assumptions.Element (Index)
         then
            return False;
         end if;
      end loop;
      return True;
   end Equal;

   function Constraints
     (Context : Translation_Context) return Unbounded_String
   is
      Result : Unbounded_String;
   begin
      for Index in 1 .. Natural (Context.Symbols.Roots.Length) loop
         declare
            Item : constant Symbol_Root :=
              Context.Symbols.Roots.Element (Index);
            Name : constant String := To_String (Item.Name);
         begin
            Append
              (Result,
               "(declare-fun " & Name & " () " &
                 (if Item.Sort = Boolean_Sort then "Bool" else "Int") &
                 ")" & ASCII.LF);
            --  A root whose bounds exclude every value was minted on a
            --  path the interval domain found infeasible (an empty loop
            --  range, a contradictory condition). Roots survive a join
            --  whichever side they came from, so asserting such bounds
            --  would make every later goal follow from a contradiction
            --  (FP-098). They are left out: the symbol is then merely
            --  unconstrained.
            if Item.Sort in Integer_Sort | Enum_Sort
              and then not (Item.Has_Low and then Item.Has_High
                            and then Item.Low > Item.High)
            then
               if Item.Has_Low then
                  Append
                    (Result,
                     "(assert (>= " & Name & " " &
                       SMT_Integer (Item.Low) & "))" &
                       ASCII.LF);
               end if;
               if Item.Has_High then
                  Append
                    (Result,
                     "(assert (<= " & Name & " " &
                       SMT_Integer (Item.High) & "))" &
                       ASCII.LF);
               end if;
            end if;
         end;
      end loop;

      for Item of Context.Symbols.Assumptions loop
         Append
           (Result, "(assert " & To_String (Item) & ")" & ASCII.LF);
      end loop;
      return Result;
   end Constraints;

   type Solver_Answer is
     (Solver_Unsat, Solver_Sat, Solver_Unknown, Solver_Unavailable);

   type Variable_Name is access constant String;
   Home_Variable : aliased constant String := "HOME";
   User_Profile  : aliased constant String := "USERPROFILE";
   Home_Variables : constant array (1 .. 2) of Variable_Name :=
     (Home_Variable'Access, User_Profile'Access);

   --  The directory of the running executable, symbolic links resolved,
   --  or "" when the command it was started with does not tell.
   function Executable_Directory return String is
      Command : constant String := Ada.Command_Line.Command_Name;
      Located : GNAT.OS_Lib.String_Access;
   begin
      if Ada.Strings.Fixed.Index (Command, "/") > 0
        or else Ada.Strings.Fixed.Index (Command, "\") > 0
      then
         return Ada.Directories.Containing_Directory
           (GNAT.OS_Lib.Normalize_Pathname (Command));
      end if;

      --  Started by name, found on the path.
      Located := GNAT.OS_Lib.Locate_Exec_On_Path (Command);
      if Located = null then
         return "";
      end if;
      declare
         Result : constant String :=
           Ada.Directories.Containing_Directory
             (GNAT.OS_Lib.Normalize_Pathname (Located.all));
      begin
         GNAT.OS_Lib.Free (Located);
         return Result;
      end;
   end Executable_Directory;

   function Solver_Path (Name, Override : String) return String is
      Located : GNAT.OS_Lib.String_Access;
   begin
      if Ada.Environment_Variables.Exists (Override) then
         return Ada.Environment_Variables.Value (Override);
      end if;

      --  Beside the analyzer, where a release archive puts the solvers it
      --  was built and tested with: they come before others on the path.
      declare
         Directory : constant String := Executable_Directory;
         Suffix    : GNAT.OS_Lib.String_Access :=
           GNAT.OS_Lib.Get_Executable_Suffix;
         Candidate : constant String :=
           (if Directory = "" then ""
            else Ada.Directories.Compose (Directory, Name & Suffix.all));
      begin
         GNAT.OS_Lib.Free (Suffix);
         if Candidate /= ""
           and then GNAT.OS_Lib.Is_Regular_File (Candidate)
           and then GNAT.OS_Lib.Is_Executable_File (Candidate)
         then
            return Candidate;
         end if;
      end;

      Located := GNAT.OS_Lib.Locate_Exec_On_Path (Name);
      if Located /= null then
         declare
            Result : constant String := Located.all;
         begin
            GNAT.OS_Lib.Free (Located);
            return Result;
         end;
      end if;

      --  Where "alr install gnatprove" puts them: under the user's home
      --  directory, which Windows names USERPROFILE when HOME is not set.
      for Home_Variable of Home_Variables loop
         if Ada.Environment_Variables.Exists (Home_Variable.all) then
            declare
               Executable : GNAT.OS_Lib.String_Access :=
                 GNAT.OS_Lib.Get_Executable_Suffix;
               Candidate  : constant String :=
                 Ada.Environment_Variables.Value (Home_Variable.all) &
                 "/.alire/libexec/spark/bin/" & Name & Executable.all;
            begin
               GNAT.OS_Lib.Free (Executable);
               if Ada.Directories.Exists (Candidate) then
                  return Candidate;
               end if;
            end;
         end if;
      end loop;
      return "";
   end Solver_Path;

   --  Line without the blanks around it. A solver built for Windows may end
   --  its lines with CR LF.
   function Trimmed (Line : String) return String
   is (Ada.Strings.Fixed.Trim
         (Line,
          Ada.Strings.Maps.To_Set (" " & ASCII.HT & ASCII.CR),
          Ada.Strings.Maps.To_Set (" " & ASCII.HT & ASCII.CR)));

   function First_Line (Filename : String) return String is
      File : Ada.Text_IO.File_Type;
   begin
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Filename);
      declare
         Line : constant String :=
           (if Ada.Text_IO.End_Of_File (File)
            then "" else Ada.Text_IO.Get_Line (File));
      begin
         Ada.Text_IO.Close (File);
         return Trimmed (Line);
      end;
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
         return "";
   end First_Line;

   Solver_Time_Limit : Positive := Default_Solver_Time_Limit;
   Time_Limit_Set    : Boolean := False;
   Solver_Steps      : Natural := 0;
   --  0: no resource limit; queries are limited by time alone.
   Instance_Limit    : Boolean := False;
   Instance_Divisor  : constant := 4;

   procedure Set_Solver_Time_Limit (Milliseconds : Positive) is
   begin
      Solver_Time_Limit := Milliseconds;
      Time_Limit_Set := True;
   end Set_Solver_Time_Limit;

   procedure Set_Solver_Steps (Steps : Positive) is
   begin
      Solver_Steps := Steps;
   end Set_Solver_Steps;

   procedure Use_Instance_Solver_Limit is
   begin
      Instance_Limit := True;
   end Use_Instance_Solver_Limit;

   procedure Use_Full_Solver_Limit is
   begin
      Instance_Limit := False;
   end Use_Full_Solver_Limit;

   function Image (Value : Long_Long_Integer) return String
   is (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Left));

   --  Value, or its share for an instance pass.
   function In_Force (Value : Positive) return Long_Long_Integer
   is (if Instance_Limit
       then Long_Long_Integer (Positive'Max (1, Value / Instance_Divisor))
       else Long_Long_Integer (Value));

   --  The time limit of a query, whole: the one set, else with steps their
   --  safety stop, else the default.
   function Time_Limit return Positive
   is (if Solver_Steps = 0 or else Time_Limit_Set then Solver_Time_Limit
       else Positive
              (Long_Long_Integer'Min
                 (Long_Long_Integer (Positive'Last),
                  Long_Long_Integer (Solver_Steps) * Step_Time_Cap)));

   function Solver_Limit_Image return String is
      Time : constant String :=
        "time " & Image (Long_Long_Integer (Time_Limit)) & " ms";
   begin
      if Solver_Steps = 0 then
         return Time;
      else
         return "steps " & Image (Long_Long_Integer (Solver_Steps)) &
           ", " & Time;
      end if;
   end Solver_Limit_Image;

   Runs       : Natural := 0;
   Time_Stops : Natural := 0;

   function Solver_Runs return Natural is (Runs);
   function Solver_Time_Stops return Natural is (Time_Stops);

   --  The milliseconds a solver is given for the query that checks that it
   --  answers at all (Check_Solvers), whatever the limit of the others: a
   --  host slow to start a process does not make the check fail.
   Check_Time_Limit : constant := 10_000;

   --  The first line the last solver run printed.
   Last_Output : Unbounded_String;

   --  How a solver is given a query: in a file, to a process of its own; to
   --  a process kept running for query after query (Solver_Processes), on
   --  its standard input; or, in a file, the query that checks that the
   --  solver answers at all.
   type Run_Kind is (Query_In_File, Query_Kept, Check_In_File);

   --  The options of a solver run of Kind, after Args (1 .. Count). A process
   --  kept running is given the same limits per query: Z3 is told to read
   --  its standard input (-in), and CVC5 is given its time limit per query,
   --  as --tlimit limits the whole process. With Constant_Arrays, the query
   --  has a constant array (the contents an aggregate with "others" gives),
   --  which CVC5 decides only with its arrays-exp option; no other query is
   --  given that option. The check is given no step limit. With a time
   --  limit alone, the options of a query in a file are those of releases
   --  before the step limit, argument for argument.
   procedure Add_Options
     (Is_CVC5         : Boolean;
      Limit           : Long_Long_Integer;
      Constant_Arrays : Boolean;
      Kind            : Run_Kind;
      Args            : in out GNAT.OS_Lib.Argument_List;
      Count           : in out Natural)
   is
      Kept  : constant Boolean := Kind = Query_Kept;
      Check : constant Boolean := Kind = Check_In_File;

      procedure Add (Argument : String) is
      begin
         Count := Count + 1;
         Args (Count) := new String'(Argument);
      end Add;
   begin
      if Is_CVC5 then
         Add ("--lang=smt2");
         Add ((if Kept then "--tlimit-per=" else "--tlimit=") & Image (Limit));
         if Solver_Steps > 0 and then not Check then
            Add ("--rlimit-per=" &
                 Image (In_Force (Solver_Steps) * CVC5_Rlimit_Per_Step));
         end if;
         if Constant_Arrays then
            Add ("--arrays-exp");
         end if;
      else
         if Kept then
            Add ("-in");
         end if;
         Add ("-smt2");
         Add ("-t:" & Image (Limit));
         if Solver_Steps > 0 and then not Check then
            Add ("rlimit=" &
                 Image (In_Force (Solver_Steps) * Z3_Rlimit_Per_Step));
         end if;
      end if;
   end Add_Options;

   procedure Free_Options (Args : in out GNAT.OS_Lib.Argument_List) is
   begin
      for Arg of Args loop
         GNAT.OS_Lib.Free (Arg);
      end loop;
   end Free_Options;

   --  The answer of a solver run that printed Line first. Exited: the run
   --  ended with an exit status of 0 (for a process kept running, the query
   --  ended). The statistics count the run, unless Check.
   procedure Conclude
     (Line    : String;
      Exited  : Boolean;
      Elapsed : Duration;
      Limit   : Long_Long_Integer;
      Check   : Boolean;
      Answer  : out Solver_Answer)
   is
   begin
      Last_Output := To_Unbounded_String (Line);
      if not Check then
         Runs := Runs + 1;
      end if;
      if Exited and then Line = "unsat" then
         Answer := Solver_Unsat;
      elsif Exited and then Line = "sat" then
         Answer := Solver_Sat;
      else
         --  No answer. Z3 says "unknown" whether its time or its resource
         --  limit stopped it, so the time is told by the clock: a run that
         --  took nine tenths of its time limit counts as stopped by it.
         if not Check
           and then Long_Long_Integer (Elapsed * 1_000) * 10 >= Limit * 9
         then
            Time_Stops := Time_Stops + 1;
         end if;
         Answer := Solver_Unknown;
      end if;
   end Conclude;

   --  Runs the solver at Path on the query in Input_File, in a process of
   --  its own. With Check, the run is the one that checks that the solver
   --  answers at all: it is given Check_Time_Limit and no step limit, and
   --  the statistics do not count it.
   procedure Run_Solver
     (Path            : String;
      Is_CVC5         : Boolean;
      Input_File      : String;
      Answer          : out Solver_Answer;
      Constant_Arrays : Boolean := False;
      Check           : Boolean := False)  --  adalang-analyzer: ignore Swappable_Parameters
   is
      Output_FD   : GNAT.OS_Lib.File_Descriptor;
      Output_Name : GNAT.OS_Lib.String_Access;
      Success     : Boolean := False;
      Return_Code : Integer := 0;
      Args        : GNAT.OS_Lib.Argument_List (1 .. 5);
      Count       : Natural := 0;
      Limit       : constant Long_Long_Integer :=
        (if Check then Check_Time_Limit else In_Force (Time_Limit));
      Started     : Ada.Calendar.Time;
      Elapsed     : Duration;
   begin
      Last_Output := Null_Unbounded_String;
      if Path = "" then
         Answer := Solver_Unavailable;
         return;
      end if;

      GNAT.OS_Lib.Create_Temp_Output_File (Output_FD, Output_Name);
      if Output_FD = GNAT.OS_Lib.Invalid_FD or else Output_Name = null then
         Answer := Solver_Unknown;
         return;
      end if;
      GNAT.OS_Lib.Close (Output_FD);

      Add_Options
        (Is_CVC5, Limit, Constant_Arrays,
         Kind  => (if Check then Check_In_File else Query_In_File),
         Args  => Args,
         Count => Count);
      Count := Count + 1;
      Args (Count) := new String'(Input_File);

      Started := Ada.Calendar.Clock;
      Solver_Spawn.Spawn
        (Path, Args (1 .. Count), Output_Name.all, Success, Return_Code);
      Elapsed := Ada.Calendar."-" (Ada.Calendar.Clock, Started);
      Free_Options (Args (1 .. Count));

      declare
         Line    : constant String := First_Line (Output_Name.all);
         Deleted : Boolean := False;
      begin
         GNAT.OS_Lib.Delete_File (Output_Name.all, Deleted);
         if not Deleted then
            Log_Verbose ("could not remove solver output file");
         end if;
         GNAT.OS_Lib.Free (Output_Name);
         Conclude
           (Line, Success and then Return_Code = 0, Elapsed, Limit, Check,
            Answer);
      end;
   exception
      when others =>
         if Output_Name /= null then
            declare
               Deleted : Boolean := False;
            begin
               GNAT.OS_Lib.Delete_File (Output_Name.all, Deleted);
               if not Deleted then
                  Log_Verbose ("could not remove solver output file");
               end if;
               GNAT.OS_Lib.Free (Output_Name);
            end;
         end if;
         Answer := Solver_Unknown;
         return;
   end Run_Solver;

   --  Runs the solver at Path on Text, a whole query, in a process of its
   --  own, from a temporary file.
   procedure Run_Solver_On_Text
     (Path            : String;
      Is_CVC5         : Boolean;
      Text            : String;
      Answer          : out Solver_Answer;
      Constant_Arrays : Boolean)
   is
      Input_FD   : GNAT.OS_Lib.File_Descriptor;
      Input_Name : GNAT.OS_Lib.String_Access;
      Written    : Integer;
      Deleted    : Boolean := False;
   begin
      GNAT.OS_Lib.Create_Temp_File (Input_FD, Input_Name);
      if Input_FD = GNAT.OS_Lib.Invalid_FD or else Input_Name = null then
         Answer := Solver_Unknown;
         return;
      end if;
      Written := GNAT.OS_Lib.Write (Input_FD, Text'Address, Text'Length);
      GNAT.OS_Lib.Close (Input_FD);
      if Written = Text'Length then
         Run_Solver (Path, Is_CVC5, Input_Name.all, Answer, Constant_Arrays);
      else
         Answer := Solver_Unknown;
      end if;
      GNAT.OS_Lib.Delete_File (Input_Name.all, Deleted);
      if not Deleted then
         Log_Verbose ("could not remove solver input file");
      end if;
      GNAT.OS_Lib.Free (Input_Name);
   exception
      when others =>
         if Input_Name /= null then
            GNAT.OS_Lib.Delete_File (Input_Name.all, Deleted);
            if not Deleted then
               Log_Verbose ("could not remove solver input file");
            end if;
            GNAT.OS_Lib.Free (Input_Name);
         end if;
         Answer := Solver_Unknown;
   end Run_Solver_On_Text;

   --  The milliseconds a process kept running is given to end a query whose
   --  time limit is Limit: well past it, as the solvers overrun their limit
   --  by little, so that only a process that stopped reading its queries,
   --  or never ends one, is stopped.
   function Patience (Limit : Long_Long_Integer) return Positive
   is (Positive
         (Long_Long_Integer'Min
            (Limit * 3 + 10_000, Long_Long_Integer (Positive'Last))));

   --  Asks the solver at Path about Text, a whole query: the process kept
   --  running for its options, or, where none can be kept, a process of its
   --  own.
   procedure Ask_Solver
     (Path            : String;
      Is_CVC5         : Boolean;
      Text            : String;
      Answer          : out Solver_Answer;
      Constant_Arrays : Boolean := False)
   is
      Args    : GNAT.OS_Lib.Argument_List (1 .. 5);
      Count   : Natural := 0;
      Limit   : constant Long_Long_Integer := In_Force (Time_Limit);
      Line    : Unbounded_String;
      Result  : Solver_Processes.Outcome;
      Started : Ada.Calendar.Time;
      Elapsed : Duration;
   begin
      Last_Output := Null_Unbounded_String;
      if Path = "" then
         Answer := Solver_Unavailable;
         return;
      end if;

      Add_Options
        (Is_CVC5, Limit, Constant_Arrays, Query_Kept, Args, Count);
      Started := Ada.Calendar.Clock;
      Solver_Processes.Ask
        (Path, Args (1 .. Count), Text, Patience (Limit), Line, Result);
      Elapsed := Ada.Calendar."-" (Ada.Calendar.Clock, Started);
      Free_Options (Args (1 .. Count));

      case Result is
         when Solver_Processes.Answered =>
            Conclude
              (Trimmed (To_String (Line)), True, Elapsed, Limit, False,
               Answer);
         when Solver_Processes.Not_Answered =>
            Conclude ("", False, Elapsed, Limit, False, Answer);
         when Solver_Processes.Not_Started =>
            Run_Solver_On_Text (Path, Is_CVC5, Text, Answer, Constant_Arrays);
      end case;
   end Ask_Solver;

   --  Whether the solvers answer, found out once in a run, at its first
   --  query. A solver that does not start (none is found, or the system's
   --  loader refuses it, as it refuses a Z3 built for a newer C library)
   --  answers every query with nothing, which is "unknown": --verify would
   --  prove nothing that needs the solvers, and say nothing of it. A
   --  warning says which solver and why, and every query of the run is then
   --  one with no solver (Solver_Unavailable), as the report states.
   type Solvers_State is (Unchecked, Answering, Not_Answering);
   Solvers : Solvers_State := Unchecked;

   type Solver_Kind is (CVC5_Solver, Z3_Solver);

   --  Why the solver of Kind does not answer "unsat" to (assert false), or
   --  "" when it does.
   function Solver_Problem (Kind : Solver_Kind) return String is
      Is_CVC5    : constant Boolean := Kind = CVC5_Solver;
      Name       : constant String := (if Is_CVC5 then "CVC5" else "Z3");
      Path       : constant String :=
        (if Is_CVC5 then Solver_Path ("cvc5", "ADALANG_CVC5")
         else Solver_Path ("z3", "ADALANG_Z3"));
      Input_FD   : GNAT.OS_Lib.File_Descriptor;
      Input_Name : GNAT.OS_Lib.String_Access;
      File       : Ada.Text_IO.File_Type;
      Answer     : Solver_Answer := Solver_Unknown;
      Deleted    : Boolean := False;
      Suffix     : GNAT.OS_Lib.String_Access :=
        GNAT.OS_Lib.Get_Executable_Suffix;
      Exists     : constant Boolean :=
        Path /= ""
        and then (GNAT.OS_Lib.Is_Regular_File (Path)
                  or else GNAT.OS_Lib.Is_Regular_File (Path & Suffix.all));
   begin
      GNAT.OS_Lib.Free (Suffix);
      if Path = "" then
         return Name & " is not found";
      elsif not Exists then
         return Name & " is not found at " & Path;
      end if;

      GNAT.OS_Lib.Create_Temp_File (Input_FD, Input_Name);
      if Input_FD = GNAT.OS_Lib.Invalid_FD or else Input_Name = null then
         return "";  --  Nothing is known of the solver.
      end if;
      GNAT.OS_Lib.Close (Input_FD);
      Ada.Text_IO.Open (File, Ada.Text_IO.Out_File, Input_Name.all);
      Ada.Text_IO.Put_Line (File, "(set-logic ALL)");
      Ada.Text_IO.Put_Line (File, "(assert false)");
      Ada.Text_IO.Put_Line (File, "(check-sat)");
      Ada.Text_IO.Close (File);
      Run_Solver (Path, Is_CVC5, Input_Name.all, Answer, Check => True);
      GNAT.OS_Lib.Delete_File (Input_Name.all, Deleted);
      if not Deleted then
         Log_Verbose ("could not remove solver input file");
      end if;
      GNAT.OS_Lib.Free (Input_Name);

      if Answer = Solver_Unsat then
         return "";
      elsif Length (Last_Output) = 0 then
         return Name & " (" & Path & ") does not answer";
      else
         return Name & " (" & Path & ") does not answer: " &
           To_String (Last_Output);
      end if;
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
         if Input_Name /= null then
            GNAT.OS_Lib.Delete_File (Input_Name.all, Deleted);
            if not Deleted then
               Log_Verbose ("could not remove solver input file");
            end if;
            GNAT.OS_Lib.Free (Input_Name);
         end if;
         return "";
   end Solver_Problem;

   procedure Check_Solvers is
      procedure Report (Problem : String) is
      begin
         if Problem /= "" then
            Solvers := Not_Answering;
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "adalang-analyzer: warning: the solver " & Problem &
               "; --verify proves nothing that needs the solvers (set " &
               "ADALANG_CVC5 and ADALANG_Z3 to solvers that run)");
         end if;
      end Report;
   begin
      Solvers := Answering;
      Report (Solver_Problem (CVC5_Solver));
      Report (Solver_Problem (Z3_Solver));
   end Check_Solvers;

   --  Asks both solvers. Only an UNSAT answer from both is ever acted on,
   --  so Z3 does not run once CVC5 has answered anything else.
   function Run_Query
     (Formula : String;
      Negate  : Boolean) return Solver_Answer
   is
      CVC5_Path : constant String := Solver_Path ("cvc5", "ADALANG_CVC5");
      Z3_Path   : constant String := Solver_Path ("z3", "ADALANG_Z3");
      CVC5, Z3  : Solver_Answer;
   begin
      if Solvers = Unchecked then
         Check_Solvers;
      end if;
      if Solvers = Not_Answering then
         return Solver_Unavailable;
      end if;

      declare
         Text : constant String :=
           "(set-logic ALL)" & ASCII.LF & Formula &
           "(assert " & (if Negate then "(not goal)" else "goal") & ")" &
           ASCII.LF & "(check-sat)" & ASCII.LF;
      begin
         Ask_Solver
           (CVC5_Path, True, Text, CVC5,
            Constant_Arrays =>
              Ada.Strings.Fixed.Index (Formula, "(as const ") /= 0);
         if CVC5 = Solver_Unsat then
            Ask_Solver (Z3_Path, False, Text, Z3);
         else
            Z3 := CVC5;
         end if;
      end;

      if CVC5 = Z3 then
         return CVC5;
      else
         return Solver_Unknown;
      end if;
   exception
      when others =>
         return Solver_Unknown;
   end Run_Query;

   --  The answers already obtained in this run, by query text (by its
   --  digest with --jobs, see Use_Query_Digests), with the solver runs that
   --  obtained each. The CFG fixed point evaluates a node several times,
   --  and most of its queries come back unchanged; each one saved is one or
   --  two solver runs.
   type Remembered_Answer is record
      Answer     : Solver_Answer := Solver_Unknown;
      Runs       : Natural := 0;
      Time_Stops : Natural := 0;
   end record;
   package Answer_Maps is new Ada.Containers.Hashed_Maps
     (Key_Type        => Unbounded_String,
      Element_Type    => Remembered_Answer,
      Hash            => Ada.Strings.Unbounded.Hash,
      Equivalent_Keys => "=");
   Max_Remembered_Answers : constant := 50_000;
   Answers : array (Boolean) of Answer_Maps.Map;
   Digest_Keys : Boolean := False;

   procedure Use_Query_Digests is
   begin
      Digest_Keys := True;
   end Use_Query_Digests;

   --  A worker of --jobs: the run obtains the answer from the record, in
   --  its place among the queries of the sources before.
   procedure Record_Query
     (Key     : Unbounded_String;
      Negated : Boolean;
      Item    : Remembered_Answer)
   is
      use Job_Records;
   begin
      Add
        (Solver_Query,
         Texts   => (Key, others => <>),
         Numbers =>
           (Boolean'Pos (Negated), Solver_Answer'Pos (Item.Answer),
            Long_Long_Integer (Item.Runs), Long_Long_Integer (Item.Time_Stops),
            others => 0));
   end Record_Query;

   procedure Remember
     (Key     : Unbounded_String;
      Negated : Boolean;
      Item    : Remembered_Answer) is
   begin
      --  A missing solver is not an answer about the formula.
      if Item.Answer /= Solver_Unavailable then
         if Answers (Negated).Length >= Max_Remembered_Answers then
            Answers (Negated).Clear;
         end if;
         Answers (Negated).Insert (Key, Item);
      end if;
   end Remember;

   procedure Query
     (Formula : String;
      Negate  : Boolean;
      Answer  : out Solver_Answer)
   is
      Text     : constant String := Renumbered (Formula);
      Key      : constant Unbounded_String :=
        To_Unbounded_String
          (if Digest_Keys then GNAT.MD5.Digest (Text) else Text);
      Position : constant Answer_Maps.Cursor := Answers (Negate).Find (Key);
      Runs_Before       : constant Natural := Runs;
      Time_Stops_Before : constant Natural := Time_Stops;
      Item     : Remembered_Answer;
   begin
      if Answer_Maps.Has_Element (Position) then
         Answer := Answer_Maps.Element (Position).Answer;
         if Job_Records.Recording then
            Record_Query (Key, Negate, Answer_Maps.Element (Position));
         end if;
         return;
      end if;

      if Job_Records.Recording then
         --  A worker of --jobs whose run has ended asks no more.
         Jobs.Leave_If_Orphaned;
      end if;
      Answer := Run_Query (Text, Negate);
      Item :=
        (Answer     => Answer,
         Runs       => Runs - Runs_Before,
         Time_Stops => Time_Stops - Time_Stops_Before);
      if Job_Records.Recording then
         Record_Query (Key, Negate, Item);
      end if;
      Remember (Key, Negate, Item);
   end Query;

   procedure Replay_Query (Item : Job_Records.Job_Entry) is
      Negated  : constant Boolean := Item.Numbers (1) = 1;
      Answer   : constant Remembered_Answer :=
        (Answer     => Solver_Answer'Val (Item.Numbers (2)),
         Runs       => Natural (Item.Numbers (3)),
         Time_Stops => Natural (Item.Numbers (4)));
   begin
      if Answers (Negated).Contains (Item.Texts (1)) then
         return;
      end if;
      --  What Run_Query does before it runs a solver.
      if Solvers = Unchecked then
         Check_Solvers;
      end if;
      if Solvers = Not_Answering then
         return;
      end if;
      Runs := Runs + Answer.Runs;
      Time_Stops := Time_Stops + Answer.Time_Stops;
      Remember (Item.Texts (1), Negated, Answer);
   end Replay_Query;

   --  Shared solver core for Decide/Decide_Bounds/Decide_Nonzero: each only
   --  differs in how Goal is built (a translated source condition, or a
   --  synthesized containment/nonzero formula), never in how it is decided.
   function Decide_Goal
     (Goal    : Unbounded_String;
      Context : Translation_Context) return VC_Outcome
   is
      Formula : Unbounded_String;
      Negated : Solver_Answer;
      Direct  : Solver_Answer;
   begin
      Formula := Constraints (Context);
      Append
        (Formula,
         "(define-fun goal () Bool " & To_String (Goal) & ")" & ASCII.LF);
      Formula :=
        To_Unbounded_String (Function_Declarations (To_String (Formula))) &
        Formula;
      Query (To_String (Formula), Negate => True, Answer => Negated);
      if Negated = Solver_Unavailable then
         return (Result => VC_Unavailable,
                 Provenance => No_Unsupported_Provenance);
      elsif Negated = Solver_Unsat then
         return (Result => VC_Proved,
                 Provenance => No_Unsupported_Provenance);
      end if;

      Query (To_String (Formula), Negate => False, Answer => Direct);
      if Direct = Solver_Unavailable then
         return (Result => VC_Unavailable,
                 Provenance => No_Unsupported_Provenance);
      elsif Direct = Solver_Unsat
        and then not Mentions_Assumed_Function (To_String (Formula))
      then
         return (Result => VC_Refuted,
                 Provenance => No_Unsupported_Provenance);
      else
         return Unknown_Outcome;
      end if;
   end Decide_Goal;

   function Decide
     (Condition : Libadalang.Analysis.Expr;
      State     : Domain.Flow_State) return VC_Outcome
   is
   begin
      return Decide (Condition, State, Empty_Symbolic_State);
   end Decide;

   function Decide
     (Condition : Libadalang.Analysis.Expr;
      State     : Domain.Flow_State;
      Symbols   : Symbolic_State) return VC_Outcome
   is
   begin
      return Decide (Condition, State, Symbols, Empty_Contract_Frame);
   end Decide;

   function Decide
     (Condition : Libadalang.Analysis.Expr;
      State     : Domain.Flow_State;
      Symbols   : Symbolic_State;
      Frame     : Contract_Frame) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Goal : Unbounded_String;

      --  True when an object a formal stands for is itself one of the
      --  formals: the caller is the callee. A formal would then be read as
      --  what another stands for, and that one in its turn (Resolved); no
      --  formal is read as an object of the caller in that case.
      function Recursive return Boolean is
      begin
         for Bound of Frame.Objects loop
            for Other of Frame.Objects loop
               if not Libadalang.Analysis.Is_Null (Bound.Actual)
                 and then Bound.Actual = Other.Formal
               then
                  return True;
               end if;
            end loop;
         end loop;
         return False;
      end Recursive;
   begin
      if not Recursive then
         for Item of Frame.Objects loop
            if not Libadalang.Analysis.Is_Null (Item.Actual) then
               Context.Object_Bindings.Append
                 ((Formal => Item.Formal, Actual => Item.Actual,
                   Path   => Item.Path));
            end if;
         end loop;
      end if;
      Goal := Boolean_Term (Condition, Context);
      if not Context.Supported or else Length (Goal) = 0 then
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Condition));
      end if;
      return Decide_Goal (Goal, Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide;

   --  True when Predicate, of the subtype Current, holds of Value, a string
   --  literal: Current is a subtype of String with no index constraint on
   --  the way to it, so the literal has no applicable index constraint and
   --  its bounds are Positive'First and Positive'First + its length - 1
   --  (RM 4.2(11)); the predicate is made of "and", "or", "not",
   --  comparisons, "+", "-", integer literals and the attributes First,
   --  Last and Length of the current instance. False when it does not
   --  hold or is not of that form.
   function String_Literal_Satisfies
     (Predicate : Libadalang.Analysis.Expr;
      Value     : Libadalang.Analysis.Expr'Class;
      Current   : Libadalang.Analysis.Ada_Node) return Boolean
   is
      Literal : Libadalang.Analysis.Expr := Value.As_Expr;
      Length  : Long_Long_Integer;

      type Known_Int is record
         Known : Boolean := False;
         Value : Long_Long_Integer := 0;
      end record;

      function Int_Of (E : Libadalang.Analysis.Expr) return Known_Int;
      function Bool_Of
        (E : Libadalang.Analysis.Expr) return Domain.Abstract_Bool;

      --  Prefix names the current instance of Current: the declaration
      --  itself, or the object Libadalang makes of it, with its extent.
      function Is_Current_Instance
        (Prefix : Libadalang.Analysis.Name) return Boolean
      is
         use type Langkit_Support.Slocs.Source_Location_Range;
         use type Libadalang.Analysis.Analysis_Unit;
         Decl : constant Libadalang.Analysis.Ada_Node :=
           Libadalang.Analysis.Ada_Node (Prefix.P_Referenced_Decl);
      begin
         return not Libadalang.Analysis.Is_Null (Decl)
           and then (Decl = Current
                     or else
                       (Decl.Kind = Libadalang.Common.Ada_Synthetic_Object_Decl
                        and then Decl.Unit = Current.Unit
                        and then Decl.Sloc_Range = Current.Sloc_Range));
      end Is_Current_Instance;

      function Int_Of (E : Libadalang.Analysis.Expr) return Known_Int is
         Unknown : constant Known_Int := (others => <>);
      begin
         case E.Kind is
            when Libadalang.Common.Ada_Paren_Expr =>
               return Int_Of (E.As_Paren_Expr.F_Expr);
            when Libadalang.Common.Ada_Int_Literal =>
               declare
                  Image : constant String :=
                    Adalang_Analyzer.Ada_Text.Node_Text (E);
               begin
                  if Image'Length > 15
                    or else (for some C of Image => C not in '0' .. '9')
                  then
                     return Unknown;
                  end if;
                  return (True, Long_Long_Integer'Value (Image));
               end;
            when Libadalang.Common.Ada_Attribute_Ref =>
               declare
                  Attribute : constant String :=
                    Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                      (Adalang_Analyzer.Ada_Text.Node_Text
                         (E.As_Attribute_Ref.F_Attribute));
                  Prefix    : constant Libadalang.Analysis.Name :=
                    E.As_Attribute_Ref.F_Prefix;
               begin
                  if (not E.As_Attribute_Ref.F_Args.Is_Null
                      and then E.As_Attribute_Ref.F_Args.Children_Count > 0)
                    or else Prefix.Kind not in
                      Libadalang.Common.Ada_Identifier
                        | Libadalang.Common.Ada_Dotted_Name
                    or else not Is_Current_Instance (Prefix)
                  then
                     return Unknown;
                  elsif Attribute = "first" then
                     return (True, 1);
                  elsif Attribute in "last" | "length" then
                     --  From 1: the last index is the length.
                     return (True, Length);
                  end if;
                  return Unknown;
               end;
            when Libadalang.Common.Ada_Un_Op =>
               declare
                  Item : constant Known_Int :=
                    Int_Of (E.As_Un_Op.F_Expr);
               begin
                  if Item.Known
                    and then E.As_Un_Op.F_Op = Libadalang.Common.Ada_Op_Minus
                  then
                     return (True, -Item.Value);
                  elsif Item.Known
                    and then E.As_Un_Op.F_Op = Libadalang.Common.Ada_Op_Plus
                  then
                     return Item;
                  end if;
                  return Unknown;
               end;
            when Libadalang.Common.Ada_Bin_Op =>
               declare
                  Left  : constant Known_Int := Int_Of (E.As_Bin_Op.F_Left);
                  Right : constant Known_Int := Int_Of (E.As_Bin_Op.F_Right);
               begin
                  if not Left.Known or else not Right.Known then
                     return Unknown;
                  end if;
                  case E.As_Bin_Op.F_Op.Kind is
                     when Libadalang.Common.Ada_Op_Plus =>
                        return (True, Left.Value + Right.Value);
                     when Libadalang.Common.Ada_Op_Minus =>
                        return (True, Left.Value - Right.Value);
                     when others =>
                        return Unknown;
                  end case;
               end;
            when others =>
               return Unknown;
         end case;
      end Int_Of;

      function Bool_Of
        (E : Libadalang.Analysis.Expr) return Domain.Abstract_Bool
      is
      begin
         case E.Kind is
            when Libadalang.Common.Ada_Paren_Expr =>
               return Bool_Of (E.As_Paren_Expr.F_Expr);
            when Libadalang.Common.Ada_Un_Op =>
               if E.As_Un_Op.F_Op = Libadalang.Common.Ada_Op_Not then
                  case Bool_Of (E.As_Un_Op.F_Expr) is
                     when Domain.Bool_True => return Domain.Bool_False;
                     when Domain.Bool_False => return Domain.Bool_True;
                     when Domain.Bool_Unknown => return Domain.Bool_Unknown;
                  end case;
               end if;
               return Domain.Bool_Unknown;
            when Libadalang.Common.Ada_Bin_Op
               | Libadalang.Common.Ada_Relation_Op =>
               declare
                  Op : constant Libadalang.Common.Ada_Node_Kind_Type :=
                    E.As_Bin_Op.F_Op.Kind;
               begin
                  case Op is
                     when Libadalang.Common.Ada_Op_And
                        | Libadalang.Common.Ada_Op_And_Then =>
                        declare
                           Left  : constant Domain.Abstract_Bool :=
                             Bool_Of (E.As_Bin_Op.F_Left);
                           Right : constant Domain.Abstract_Bool :=
                             Bool_Of (E.As_Bin_Op.F_Right);
                        begin
                           if Left = Domain.Bool_False
                             or else Right = Domain.Bool_False
                           then
                              return Domain.Bool_False;
                           elsif Left = Domain.Bool_True
                             and then Right = Domain.Bool_True
                           then
                              return Domain.Bool_True;
                           end if;
                           return Domain.Bool_Unknown;
                        end;
                     when Libadalang.Common.Ada_Op_Or
                        | Libadalang.Common.Ada_Op_Or_Else =>
                        declare
                           Left  : constant Domain.Abstract_Bool :=
                             Bool_Of (E.As_Bin_Op.F_Left);
                           Right : constant Domain.Abstract_Bool :=
                             Bool_Of (E.As_Bin_Op.F_Right);
                        begin
                           if Left = Domain.Bool_True
                             or else Right = Domain.Bool_True
                           then
                              return Domain.Bool_True;
                           elsif Left = Domain.Bool_False
                             and then Right = Domain.Bool_False
                           then
                              return Domain.Bool_False;
                           end if;
                           return Domain.Bool_Unknown;
                        end;
                     when Libadalang.Common.Ada_Op_Eq
                        | Libadalang.Common.Ada_Op_Neq
                        | Libadalang.Common.Ada_Op_Lt
                        | Libadalang.Common.Ada_Op_Lte
                        | Libadalang.Common.Ada_Op_Gt
                        | Libadalang.Common.Ada_Op_Gte =>
                        declare
                           Left  : constant Known_Int :=
                             Int_Of (E.As_Bin_Op.F_Left);
                           Right : constant Known_Int :=
                             Int_Of (E.As_Bin_Op.F_Right);
                           Holds : Boolean;
                        begin
                           if not Left.Known or else not Right.Known then
                              return Domain.Bool_Unknown;
                           end if;
                           Holds :=
                             (case Op is
                                when Libadalang.Common.Ada_Op_Eq =>
                                  Left.Value = Right.Value,
                                when Libadalang.Common.Ada_Op_Neq =>
                                  Left.Value /= Right.Value,
                                when Libadalang.Common.Ada_Op_Lt =>
                                  Left.Value < Right.Value,
                                when Libadalang.Common.Ada_Op_Lte =>
                                  Left.Value <= Right.Value,
                                when Libadalang.Common.Ada_Op_Gt =>
                                  Left.Value > Right.Value,
                                when others =>
                                  Left.Value >= Right.Value);
                           return (if Holds then Domain.Bool_True
                                   else Domain.Bool_False);
                        end;
                     when others =>
                        return Domain.Bool_Unknown;
                  end case;
               end;
            when others =>
               return Domain.Bool_Unknown;
         end case;
      end Bool_Of;

      Walk : Libadalang.Analysis.Ada_Node := Current;
   begin
      while Literal.Kind = Libadalang.Common.Ada_Paren_Expr loop
         Literal := Literal.As_Paren_Expr.F_Expr;
      end loop;
      if Literal.Kind /= Libadalang.Common.Ada_String_Literal then
         return False;
      end if;

      --  A subtype chain from Current to String with no constraint.
      loop
         if Walk.Kind /= Libadalang.Common.Ada_Subtype_Decl
           or else not Walk.As_Subtype_Decl.F_Subtype.F_Constraint.Is_Null
         then
            return False;
         end if;
         Walk := Libadalang.Analysis.Ada_Node
           (Walk.As_Subtype_Decl.F_Subtype.F_Name.P_Referenced_Decl);
         exit when not Libadalang.Analysis.Is_Null (Walk)
           and then Walk.Kind in Libadalang.Common.Ada_Type_Decl;
         if Libadalang.Analysis.Is_Null (Walk) then
            return False;
         end if;
      end loop;
      if Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
           (Langkit_Support.Text.To_UTF8
              (Walk.As_Basic_Decl.P_Fully_Qualified_Name)) /=
         "standard.string"
      then
         return False;
      end if;

      Length := Long_Long_Integer
        (Literal.As_String_Literal.P_Denoted_Value'Length);
      return Bool_Of (Predicate) = Domain.Bool_True;
   exception
      when others =>
         return False;
   end String_Literal_Satisfies;

   function Decide_Predicate
     (Predicate : Libadalang.Analysis.Expr;
      Value     : Libadalang.Analysis.Expr'Class;
      State     : Domain.Flow_State;
      Symbols   : Symbolic_State) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Current : Libadalang.Analysis.Ada_Node;
      Goal    : Unbounded_String;

      function Unsupported return VC_Outcome is
        ((Result     => VC_Unsupported,
          Provenance => Unsupported_Provenance_For (Context, Value)));

   begin
      if Libadalang.Analysis.Is_Null (Predicate)
        or else Libadalang.Analysis.Is_Null (Value)
        or else not Symbols.Supported
      then
         return Unknown_Outcome;
      end if;

      --  The name of the type or subtype whose declaration carries the
      --  predicate stands for the value, in each part of the declaration.
      Current := Predicate.Parent;
      while not Libadalang.Analysis.Is_Null (Current)
        and then Current.Kind not in Libadalang.Common.Ada_Base_Type_Decl
      loop
         Current := Current.Parent;
      end loop;
      if Libadalang.Analysis.Is_Null (Current) then
         return Unknown_Outcome;
      elsif String_Literal_Satisfies (Predicate, Value, Current) then
         return (Result => VC_Proved,
                 Provenance => No_Unsupported_Provenance);
      end if;

      declare
         Typ       : constant Libadalang.Analysis.Base_Type_Decl :=
           Current.As_Base_Type_Decl;
         Sort_Info : constant Sort_Resolution := Type_Sort (Typ);
      begin
         if Sort_Info.Supported then
            declare
               Term : constant Unbounded_String :=
                 (if Sort_Info.Sort = Boolean_Sort
                  then Boolean_Term (Value, Context)
                  else Integer_Term (Value, Context));
            begin
               if not Context.Supported or else Length (Term) = 0 then
                  return Unsupported;
               end if;
               for Part of Typ.P_All_Parts loop
                  declare
                     Name : constant Libadalang.Analysis.Ada_Node :=
                       Libadalang.Analysis.Ada_Node (Part.P_Defining_Name);
                  begin
                     Set_Binding
                       (Context.Symbols,
                        (Key => Plain_Key (Name), Sort => Sort_Info.Sort,
                         Term => Term));
                     Domain.Flow_Havoc (Context.State, Name);
                     Domain.Flow_Set_Initialized
                       (Context.State, Name, Domain.Bool_True);
                  end;
               end loop;
            end;
         else
            declare
               Place : constant Located_Object :=
                 (if Value.Kind = Libadalang.Common.Ada_Defining_Name
                  then (Object => Libadalang.Analysis.Ada_Node (Value),
                        Path   => Null_Unbounded_String)
                  else Location (Value, Context));
            begin
               if Libadalang.Analysis.Is_Null (Place.Object)
                 or else Domain.Classify (Place.Object) /= Domain.Tracked
               then
                  Mark_Unsupported
                    (Context, Value, Record_Actual_Not_Object);
                  return Unsupported;
               end if;
               Domain.Flow_Set_Initialized
                 (Context.State, Place.Object, Domain.Bool_True);
               for Part of Typ.P_All_Parts loop
                  Set_Object_Binding
                    (Context, Libadalang.Analysis.Ada_Node
                                (Part.P_Defining_Name),
                     Place);
               end loop;
               declare
                  Named : Node_Vectors.Vector;
               begin
                  Collect_Named_Components (Predicate, Named);
                  for Name of Named loop
                     declare
                        Sort  : Scalar_Sort;
                        Term  : constant Unbounded_String :=
                          Named_Component_Term (Name, Place, Context, Sort);
                        Field : constant Libadalang.Analysis.Ada_Node :=
                          Referenced_Key (Name);
                     begin
                        if Length (Term) > 0 then
                           Set_Binding
                             (Context.Symbols,
                              (Key => Plain_Key (Field), Sort => Sort,
                               Term => Term));
                           Domain.Flow_Havoc (Context.State, Field);
                           Domain.Flow_Set_Initialized
                             (Context.State, Field, Domain.Bool_True);
                        elsif Sort = Opaque_Sort then
                           Set_Object_Binding
                             (Context, Field,
                              Named_Component_Place (Name, Place));
                           Domain.Flow_Set_Initialized
                             (Context.State, Field, Domain.Bool_True);
                        end if;
                     end;
                  end loop;
               end;
            end;
         end if;
      end;

      Goal := Boolean_Term (Predicate, Context);
      if not Context.Supported or else Length (Goal) = 0 then
         return
           (Result     => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Predicate));
      end if;
      return Decide_Goal (Goal, Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Predicate;

   procedure Set_Old_State
     (Flow    : Domain.Flow_State;
      Symbols : Symbolic_State;
      Frame   : Contract_Frame := Empty_Contract_Frame) is
   begin
      Old_View :=
        (Present => Symbols.Supported, Flow => Flow, Symbols => Symbols,
         Scalars => Frame.Scalars);
   end Set_Old_State;

   function Prime_Old
     (State     : Symbolic_State;
      Condition : Libadalang.Analysis.Expr;
      Flow      : Domain.Flow_State;
      Frame     : Contract_Frame := Empty_Contract_Frame)
      return Symbolic_State
   is
      Result : Symbolic_State := State;

      --  The scalar expression the X'Old at Node is read in: X'Old itself,
      --  or what selects a part of it or gives it to a function.
      function Reading (Node : Libadalang.Analysis.Ada_Node)
         return Libadalang.Analysis.Ada_Node
      is
         Current : Libadalang.Analysis.Ada_Node := Node;
      begin
         for Step in 1 .. 8 loop
            exit when Current.Kind in Libadalang.Common.Ada_Expr
              and then Expression_Sort (Current).Supported;
            exit when Libadalang.Analysis.Is_Null (Current.Parent);
            Current := Current.Parent;
            if Current.Kind in Libadalang.Common.Ada_Param_Assoc
                             | Libadalang.Common.Ada_Assoc_List
            then
               Current := Current.Parent;
            end if;
         end loop;
         return Current;
      end Reading;

      procedure Visit (Node : Libadalang.Analysis.Ada_Node'Class) is
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return;
         elsif Node.Kind = Libadalang.Common.Ada_Attribute_Ref
           and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                      (Adalang_Analyzer.Ada_Text.Node_Text
                         (Node.As_Attribute_Ref.F_Attribute)) = "old"
         then
            declare
               Target  : constant Libadalang.Analysis.Ada_Node :=
                 Reading (Libadalang.Analysis.Ada_Node (Node));
               Context : Translation_Context :=
                 (State => Flow, Symbols => Result, Supported => True,
                  Object_Bindings => Object_Binding_Vectors.Empty_Vector,
                  Failure_Reason => No_Unsupported_Reason,
                  Failure_Node => Libadalang.Analysis.No_Ada_Node,
                  Inlining_Path => Null_Unbounded_String, Depth => 0,
                  Priming_Old => True, Expanded => 0);
               Sort_Info : constant Sort_Resolution :=
                 (if Target.Kind in Libadalang.Common.Ada_Expr
                  then Expression_Sort (Target)
                  else (Supported => False, Sort => Integer_Sort));
               Ignored : Unbounded_String;
            begin
               for Item of Frame.Objects loop
                  if not Libadalang.Analysis.Is_Null (Item.Actual) then
                     Context.Object_Bindings.Append
                       ((Formal => Item.Formal, Actual => Item.Actual,
                         Path   => Item.Path));
                  end if;
               end loop;
               for Item of Frame.Scalars loop
                  Set_Binding (Context.Symbols, Item);
                  Domain.Flow_Havoc (Context.State, Item.Key.Object);
                  Domain.Flow_Set_Initialized
                    (Context.State, Item.Key.Object, Domain.Bool_True);
               end loop;
               if Sort_Info.Supported then
                  Ignored :=
                    (if Sort_Info.Sort = Boolean_Sort
                     then Boolean_Term (Target, Context)
                     else Integer_Term (Target, Context));
                  --  Only the roots: the formals' terms were for this
                  --  reading alone. And the links of elements at known
                  --  indexes to the contents of the value they are in
                  --  (Link_Elements), facts of the state the reading is of.
                  Result.Roots := Context.Symbols.Roots;
                  for Fact of Context.Symbols.Assumptions loop
                     if Is_Element_Link (To_String (Fact))
                       and then not Result.Assumptions.Contains (Fact)
                     then
                        Result.Assumptions.Append (Fact);
                     end if;
                  end loop;
               end if;
            end;
            return;
         end if;
         for Index in 1 .. Node.Children_Count loop
            Visit (Node.Child (Index));
         end loop;
      end Visit;
   begin
      if not State.Supported or else Libadalang.Analysis.Is_Null (Condition)
      then
         return State;
      end if;
      Visit (Condition);
      return Result;
   exception
      when others =>
         return State;
   end Prime_Old;

   --  A fact that says nothing, which every transfer keeps, a join keeps
   --  where both sides have it, and Havoc and Array_Bound_Facts drop.
   Entry_Mark : constant String := "(=> true (not false))";

   function With_Entry_Mark (State : Symbolic_State) return Symbolic_State is
      Result : Symbolic_State := State;
   begin
      if State.Supported
        and then not State.Assumptions.Contains
                       (To_Unbounded_String (Entry_Mark))
      then
         Result.Assumptions.Append (To_Unbounded_String (Entry_Mark));
      end if;
      return Result;
   end With_Entry_Mark;

   function Has_Entry_Mark (State : Symbolic_State) return Boolean is
     (State.Supported
      and then State.Assumptions.Contains (To_Unbounded_String (Entry_Mark)));

   procedure Clear_Old_State is
   begin
      Old_View :=
        (Present => False, Flow => Domain.Empty_Flow_State,
         Symbols => Empty_Symbolic_State,
         Scalars => Symbolic_Binding_Vectors.Empty_Vector);
   end Clear_Old_State;

   --  The SMT goal string for "Term is within Bounds": shared between
   --  Decide_Bounds's one-shot range-check decision and Join_On_Range's
   --  case-alternative selector (the case-statement counterpart of a
   --  boolean condition's own Boolean_Term translation). Empty when
   --  neither bound is present.
   function Range_Goal
     (Term : Unbounded_String; Bounds : Domain.Abstract_Range)
      return Unbounded_String
   is
      Goal : Unbounded_String;
   begin
      if Bounds.Has_Low then
         Goal := To_Unbounded_String
           ("(<= " & SMT_Integer (Bounds.Low) & " " & To_String (Term) & ")");
      end if;
      if Bounds.Has_High then
         declare
            High_Term : constant String :=
              "(<= " & To_String (Term) & " " & SMT_Integer (Bounds.High) &
                ")";
         begin
            Goal :=
              (if Length (Goal) = 0 then To_Unbounded_String (High_Term)
               else To_Unbounded_String
                 ("(and " & To_String (Goal) & " " & High_Term & ")"));
         end;
      end if;
      return Goal;
   end Range_Goal;

   function Decide_Bounds
     (Value   : Libadalang.Analysis.Expr'Class;
      Bounds  : Domain.Abstract_Range;
      State   : Domain.Flow_State;
      Symbols : Symbolic_State) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Term : Unbounded_String;
   begin
      Term := Integer_Term (Value, Context);
      --  Both bounds are needed: a goal built from one known bound would
      --  prove only that half of the check (FP-088).
      if not Context.Supported or else Length (Term) = 0
        or else not Bounds.Has_Low or else not Bounds.Has_High
      then
         if Context.Supported then
            Mark_Unsupported (Context, Value, Missing_Static_Bounds);
         end if;
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Value));
      end if;

      declare
         Outcome : constant VC_Outcome :=
           Decide_Goal (Range_Goal (Term, Bounds), Context);
      begin
         --  What a state knows can make the query too hard for the solvers
         --  where the ranges alone decide it: a value bound to a long term
         --  with division in it, say. Fewer assumptions prove nothing that
         --  more would not.
         if Outcome.Result = VC_Unknown
           and then not Equal (Symbols, Empty_Symbolic_State)
         then
            return Decide_Bounds (Value, Bounds, State, Empty_Symbolic_State);
         end if;
         return Outcome;
      end;
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Bounds;

   function Decide_Initialized_Read
     (Name    : Libadalang.Analysis.Ada_Node'Class;
      State   : Domain.Flow_State;
      Symbols : Symbolic_State) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Term : Unbounded_String;
   begin
      if Context.Supported then
         Term := Elements_Initialized_Term (Name, Name, Context);
      end if;
      if not Context.Supported or else Length (Term) = 0 then
         if Context.Supported then
            Mark_Unsupported (Context, Name, Uninitialized_Object);
         end if;
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Name));
      end if;
      return Decide_Goal (Term, Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Initialized_Read;

   function Decide_Index_In_Object
     (Index     : Libadalang.Analysis.Expr'Class;
      Prefix    : Libadalang.Analysis.Name'Class;
      State     : Domain.Flow_State;
      Symbols   : Symbolic_State;
      Dimension : Positive := 1) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Term  : Unbounded_String;
      First : Unbounded_String;
      Last  : Unbounded_String;
   begin
      Term := Integer_Term (Index, Context);
      if Context.Supported and then Length (Term) > 0 then
         First :=
           Array_Attribute_Term
             (Prefix.As_Name, "first", Index, Context, Dimension);
      end if;
      if Context.Supported and then Length (First) > 0 then
         Last :=
           Array_Attribute_Term
             (Prefix.As_Name, "last", Index, Context, Dimension);
      end if;
      if not Context.Supported or else Length (Last) = 0 then
         if Context.Supported then
            Mark_Unsupported (Context, Index, Missing_Static_Bounds);
         end if;
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Index));
      end if;

      return Decide_Goal
        (To_Unbounded_String
           ("(and (<= " & To_String (First) & " " & To_String (Term) &
            ") (<= " & To_String (Term) & " " & To_String (Last) & "))"),
         Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Index_In_Object;

   function Decide_Slice_Bounds
     (Low, High : Libadalang.Analysis.Expr'Class;
      Prefix    : Libadalang.Analysis.Name'Class;
      Bounds    : Domain.Abstract_Range;
      Which     : Slice_Bound;
      State     : Domain.Flow_State;
      Symbols   : Symbolic_State) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Low_Term  : Unbounded_String;
      High_Term : Unbounded_String;
      First     : Unbounded_String;
      Last      : Unbounded_String;

      function Within (Term : Unbounded_String) return String is
        ("(and (<= " & To_String (First) & " " & To_String (Term) &
         ") (<= " & To_String (Term) & " " & To_String (Last) & "))");
   begin
      Low_Term := Integer_Term (Low, Context);
      if Context.Supported and then Length (Low_Term) > 0 then
         High_Term := Integer_Term (High, Context);
      end if;
      if Context.Supported and then Length (High_Term) > 0 then
         if Bounds.Has_Low and then Bounds.Has_High then
            First := To_Unbounded_String (SMT_Integer (Bounds.Low));
            Last := To_Unbounded_String (SMT_Integer (Bounds.High));
         else
            First :=
              Array_Attribute_Term (Prefix.As_Name, "first", Low, Context);
            if Context.Supported and then Length (First) > 0 then
               Last :=
                 Array_Attribute_Term (Prefix.As_Name, "last", High, Context);
            end if;
         end if;
      end if;
      if not Context.Supported or else Length (Last) = 0 then
         if Context.Supported then
            Mark_Unsupported (Context, Low, Missing_Static_Bounds);
         end if;
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Low));
      end if;

      return Decide_Goal
        (To_Unbounded_String
           ("(=> (<= " & To_String (Low_Term) & " " & To_String (High_Term) &
            ") " &
            (case Which is
               when Low_Bound   => Within (Low_Term),
               when High_Bound  => Within (High_Term),
               when Both_Bounds =>
                 "(and " & Within (Low_Term) & " " & Within (High_Term) &
                 ")") &
            ")"),
         Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Slice_Bounds;

   --  The term for the length of the Dimension-th dimension of the array
   --  Item denotes, or of the range Item is; empty, with Context marked,
   --  when it has none.
   function Array_Length_Term
     (Item      : Libadalang.Analysis.Expr'Class;
      Dimension : Positive;
      Context   : in out Translation_Context) return Unbounded_String
   is
      Interval : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.No_Ada_Node;
   begin
      if Libadalang.Analysis.Is_Null (Item) then
         Mark_Unsupported (Context, Item, Null_Expression);
         return Null_Unbounded_String;
      elsif Item.Kind = Libadalang.Common.Ada_Paren_Expr then
         return Array_Length_Term
           (Item.As_Paren_Expr.F_Expr, Dimension, Context);
      elsif Item.Kind in Libadalang.Common.Ada_Identifier
                       | Libadalang.Common.Ada_Dotted_Name
                       | Libadalang.Common.Ada_Explicit_Deref
      then
         return
           Array_Attribute_Term
             (Item.As_Name, "length", Item, Context, Dimension);
      elsif Item.Kind = Libadalang.Common.Ada_Call_Expr
        and then Item.As_Call_Expr.P_Kind = Libadalang.Common.Array_Slice
      then
         Interval := Item.As_Call_Expr.F_Suffix.As_Ada_Node;
      elsif Item.Kind = Libadalang.Common.Ada_Bin_Op then
         Interval := Libadalang.Analysis.Ada_Node (Item);
      end if;

      --  A slice over Y'Range is as long as Y, array or subtype; one over
      --  a subtype, as long as the subtype has values.
      if Dimension = 1
        and then not Libadalang.Analysis.Is_Null (Interval)
        and then Interval.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                   (Adalang_Analyzer.Ada_Text.Node_Text
                      (Interval.As_Attribute_Ref.F_Attribute)) = "range"
        and then
          (Libadalang.Analysis.Is_Null (Interval.As_Attribute_Ref.F_Args)
           or else Interval.As_Attribute_Ref.F_Args.Children_Count = 0)
      then
         return
           Array_Attribute_Term
             (Interval.As_Attribute_Ref.F_Prefix, "length", Item, Context);
      elsif Dimension = 1
        and then not Libadalang.Analysis.Is_Null (Interval)
        and then Interval.Kind in Libadalang.Common.Ada_Identifier
                                | Libadalang.Common.Ada_Dotted_Name
      then
         declare
            Decl   : constant Libadalang.Analysis.Basic_Decl :=
              Interval.As_Name.P_Referenced_Decl;
            Bounds : Domain.Abstract_Range := Domain.Unknown_Range;
         begin
            if not Libadalang.Analysis.Is_Null (Decl)
              and then Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
            then
               Bounds :=
                 Eval.Type_Range (Decl.As_Base_Type_Decl, Context.State);
            end if;
            if Bounds.Has_Low and then Bounds.Has_High then
               return To_Unbounded_String
                 (if Bounds.Low > Bounds.High then "0"
                  else SMT_Integer (Bounds.High - Bounds.Low + 1));
            end if;
         end;
      end if;

      if Dimension = 1
        and then not Libadalang.Analysis.Is_Null (Interval)
        and then Interval.Kind = Libadalang.Common.Ada_Bin_Op
        and then Interval.As_Bin_Op.F_Op.Kind =
          Libadalang.Common.Ada_Op_Double_Dot
      then
         declare
            Low  : constant Unbounded_String :=
              Integer_Term (Interval.As_Bin_Op.F_Left, Context);
            High : constant Unbounded_String :=
              (if Context.Supported and then Length (Low) > 0
               then Integer_Term (Interval.As_Bin_Op.F_Right, Context)
               else Null_Unbounded_String);
         begin
            if not Context.Supported or else Length (High) = 0 then
               return Null_Unbounded_String;
            end if;
            return
              To_Unbounded_String
                ("(ite (<= " & To_String (Low) & " " & To_String (High) &
                 ") (+ (- " & To_String (High) & " " & To_String (Low) &
                 ") 1) 0)");
         end;
      end if;

      Mark_Unsupported (Context, Item, Unsupported_Expression_Kind);
      return Null_Unbounded_String;
   end Array_Length_Term;

   function Decide_Same_Length
     (Target     : Libadalang.Analysis.Expr'Class;
      Value      : Libadalang.Analysis.Expr'Class;
      Dimensions : Positive;
      State      : Domain.Flow_State;
      Symbols    : Symbolic_State) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Goal    : Unbounded_String := To_Unbounded_String ("(and true");
   begin
      for Dimension in 1 .. Dimensions loop
         declare
            Of_Target : constant Unbounded_String :=
              Array_Length_Term (Target, Dimension, Context);
            Of_Value  : constant Unbounded_String :=
              (if Context.Supported and then Length (Of_Target) > 0
               then Array_Length_Term (Value, Dimension, Context)
               else Null_Unbounded_String);
         begin
            if not Context.Supported or else Length (Of_Value) = 0 then
               if Context.Supported then
                  Mark_Unsupported (Context, Value, Missing_Static_Bounds);
               end if;
               return
                 (Result => VC_Unsupported,
                  Provenance => Unsupported_Provenance_For (Context, Value));
            end if;
            Append
              (Goal,
               " (= " & To_String (Of_Target) & " " & To_String (Of_Value) &
               ")");
         end;
      end loop;

      return Decide_Goal (Goal & ")", Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Same_Length;

   function Decide_Length
     (Value   : Libadalang.Analysis.Expr'Class;
      Length  : Long_Long_Integer;
      State   : Domain.Flow_State;
      Symbols : Symbolic_State) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Term    : constant Unbounded_String :=
        Array_Length_Term (Value, 1, Context);
   begin
      if not Context.Supported
        or else Ada.Strings.Unbounded.Length (Term) = 0
      then
         if Context.Supported then
            Mark_Unsupported (Context, Value, Missing_Static_Bounds);
         end if;
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Value));
      end if;
      return Decide_Goal
        (To_Unbounded_String
           ("(= " & To_String (Term) & " " & SMT_Integer (Length) & ")"),
         Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Length;

   function Array_Bound_Facts
     (State    : Symbolic_State;
      Standing : access function
        (Object : Libadalang.Analysis.Ada_Node) return Boolean := null)
      return Symbolic_State
   is
      --  True for the name Array_Attribute_Term gives a bound or length
      --  symbol, "af", "al" or "an", or Constrained_Term the symbol for
      --  whether a parameter is constrained, "ac": then the object's
      --  file, line and column.
      function Is_Bound_Symbol (Token : String) return Boolean is
        (Token'Length > 4
         and then Token (Token'First) = 'a'
         and then Token (Token'First + 1) in 'f' | 'l' | 'n' | 'c'
         and then
           (for all Item of Token (Token'First + 2 .. Token'Last) =>
              Item in '0' .. '9' | '_' | File_Mark_Character));

      Result : Symbolic_State := Empty_Symbolic_State;
      --  The names of the roots of standing objects kept in Result.
      Kept   : String_Sets.Map;

      --  True for the key of a whole object Standing is True for: a scalar
      --  object, or the value of one that is not a scalar (Value_Key); or
      --  for that of X'Loop_Entry where Standing is True for the attribute
      --  reference.
      function Is_Standing_Key (Key : Symbol_Key) return Boolean is
        (Standing /= null
         and then not Libadalang.Analysis.Is_Null (Key.Object)
         and then
           (((Libadalang.Analysis.Is_Null (Key.Component)
              or else Key.Component = Key.Object)
             and then Length (Key.Path) = 0
             and then Key.Object.Kind = Libadalang.Common.Ada_Defining_Name)
            or else
              (Key.Component = Key.Object
               and then To_String (Key.Path) = Entry_Path
               and then Is_Loop_Entry (Key.Object)))
         and then Standing (Key.Object));

      function Is_Standing_Root (Item : Symbol_Root) return Boolean is
        (Is_Standing_Key (Item.Key));

      --  True when every name in the SMT term Text is a bound symbol, the
      --  root of a standing object kept in Result (Kept), an operator, a
      --  name a "let" of a division binds (Integer_Term), the variable of
      --  a quantifier in Text (Boolean_Term), the contents of a value
      --  (Contents_Term) or a literal.
      function Only_Bounds (Text : String) return Boolean is
         Start : Natural := 0;
         Bound : String_Sets.Map;

         --  The function that gives the contents of a component of the
         --  elements of an array of records (Component_Token): no value of
         --  its own.
         function Is_Component_Function (Token : String) return Boolean is
           (Token'Length > 10
            and then Token (Token'First .. Token'First + 2) = "|f!"
            and then Token (Token'Last - 6 .. Token'Last) = "!c1O>O|");

         --  The value a case expression has where no alternative covers its
         --  selector, "|cv<place> <selector>|": a value of the selector,
         --  which holds where the selector is acceptable.
         function Is_Case_Value (Token : String) return Boolean is
            Space : Natural;
         begin
            if Token'Length < 6
              or else Token (Token'First .. Token'First + 2) /= "|cv"
              or else Token (Token'Last) /= '|'
            then
               return False;
            end if;
            Space := Ada.Strings.Fixed.Index
              (Token (Token'First .. Token'Last - 1), " ");
            return Space /= 0
              and then Space < Token'Last - 1
              and then Only_Bounds (Token (Space + 1 .. Token'Last - 1));
         end Is_Case_Value;

         function Acceptable (Token : String) return Boolean is
           (Is_Bound_Symbol (Token)
            or else Token in "and" | "or" | "not" | "ite" | "=" | "<=" | ">="
                           | "<" | ">" | "+" | "-" | "*" | "true" | "false"
            or else (Standing /= null
                     and then
                       (Token in "div" | "mod" | "abs" | "let"
                                | "ada!l" | "ada!r" | "ada!a"
                                | "forall" | "exists" | "=>" | "Int"
                                | "select" | Integer_Contents
                                | Boolean_Contents | Init_Contents
                        or else Kept.Contains (Token)
                        or else Bound.Contains (Token)
                        or else Is_Component_Function (Token)
                        or else Is_Case_Value (Token)))
            or else (for all Item of Token => Item in '0' .. '9'));

         --  Notes the name each "(forall ((Name Int))" and "(exists ((Name
         --  Int))" of Text binds.
         procedure Note_Bound (Binder : String) is
            From : Natural := Text'First;
            At_Binder, Stop : Natural;
         begin
            loop
               At_Binder :=
                 Ada.Strings.Fixed.Index (Text (From .. Text'Last), Binder);
               exit when At_Binder = 0;
               From := At_Binder + Binder'Length;
               Stop := Ada.Strings.Fixed.Index (Text (From .. Text'Last), " ");
               exit when Stop = 0;
               Bound.Include (Text (From .. Stop - 1), True);
            end loop;
         end Note_Bound;
      begin
         if Standing /= null then
            Note_Bound ("(forall ((");
            Note_Bound ("(exists ((");
         end if;
         declare
            Index  : Natural := Text'First;
            Quoted : Boolean := False;
         begin
            while Index <= Text'Last loop
               --  A quoted name is one token, whatever it holds.
               if Text (Index) = '|' then
                  if Start = 0 then
                     Start := Index;
                  end if;
                  Quoted := not Quoted;
               elsif not Quoted and then Text (Index) in ' ' | '(' | ')' then
                  if Start /= 0
                    and then not Acceptable (Text (Start .. Index - 1))
                  then
                     return False;
                  end if;
                  Start := 0;
               elsif Start = 0 then
                  Start := Index;
               end if;
               Index := Index + 1;
            end loop;
         end;
         return Start = 0 or else Acceptable (Text (Start .. Text'Last));
      end Only_Bounds;
   begin
      if not State.Supported then
         return Havoc;
      end if;

      for Item of State.Roots loop
         if Is_Bound_Symbol (To_String (Item.Name)) then
            Result.Roots.Append (Item);
         elsif Is_Standing_Root (Item) then
            Result.Roots.Append (Item);
            Kept.Include (To_String (Item.Name), True);
         end if;
      end loop;
      --  The value of a case expression no alternative covers, of a
      --  selector kept, which a fact kept may name.
      if Standing /= null then
         for Item of State.Roots loop
            declare
               Root : constant String := To_String (Item.Name);
            begin
               if Root'Length > 4
                 and then Root (Root'First .. Root'First + 2) = "|cv"
                 and then Only_Bounds (Root)
               then
                  Result.Roots.Append (Item);
               end if;
            end;
         end loop;
      end if;
      --  A standing object can be bound to the root of another name of it:
      --  a formal of a body to that of its declaration, which the
      --  contract names.
      if Standing /= null then
         for Item of State.Bindings loop
            if Is_Standing_Key (Item.Key)
              and then Only_Bounds (To_String (Item.Term))
            then
               Result.Bindings.Append (Item);
            end if;
         end loop;
      end if;
      for Item of State.Assumptions loop
         if To_String (Item) /= Entry_Mark
           and then Only_Bounds (To_String (Item))
         then
            Result.Assumptions.Append (Item);
         end if;
      end loop;
      return Result;
   exception
      when others =>
         return Havoc;
   end Array_Bound_Facts;

   --  The X'Loop_Entry of each loop, by loop: those Entry_Loop gives the
   --  loop for, outside any subprogram or package body in it.
   package Node_Vector_Maps is new Ada.Containers.Hashed_Maps
     (Key_Type        => Libadalang.Analysis.Ada_Node,
      Element_Type    => Node_Vectors.Vector,
      Hash            => Libadalang.Analysis.Hash,
      Equivalent_Keys => Libadalang.Analysis."=",
      "="             => Node_Vectors."=");
   Loop_Entries_Of : Node_Vector_Maps.Map;

   function Loop_Entry_References
     (Loop_Node : Libadalang.Analysis.Ada_Node) return Node_Vectors.Vector
   is
      Position : constant Node_Vector_Maps.Cursor :=
        Loop_Entries_Of.Find (Loop_Node);
      Found    : Node_Vectors.Vector;

      procedure Visit (Node : Libadalang.Analysis.Ada_Node'Class) is
      begin
         if Libadalang.Analysis.Is_Null (Node)
           or else Node.Kind in Libadalang.Common.Ada_Subp_Body
                              | Libadalang.Common.Ada_Expr_Function
                              | Libadalang.Common.Ada_Package_Body
                              | Libadalang.Common.Ada_Task_Body
                              | Libadalang.Common.Ada_Protected_Body
                              | Libadalang.Common.Ada_Entry_Body
         then
            return;
         elsif Is_Loop_Entry (Node) and then Entry_Loop (Node) = Loop_Node
         then
            Found.Append (Libadalang.Analysis.Ada_Node (Node));
         end if;
         for Index in 1 .. Node.Children_Count loop
            Visit (Node.Child (Index));
         end loop;
      end Visit;
   begin
      if Node_Vector_Maps.Has_Element (Position) then
         return Node_Vector_Maps.Element (Position);
      end if;
      Visit (Loop_Node);
      Loop_Entries_Of.Include (Loop_Node, Found);
      return Found;
   end Loop_Entry_References;

   function Enter_Loop
     (State     : Symbolic_State;
      Loop_Node : Libadalang.Analysis.Ada_Node'Class;
      Flow      : Domain.Flow_State) return Symbolic_State
   is
      Result : Symbolic_State := State;

      --  True when Node names something declared in the loop, which has
      --  no value where the loop is entered.
      function Inside (Node : Libadalang.Analysis.Ada_Node'Class)
        return Boolean
      is
         Current : Libadalang.Analysis.Ada_Node;
      begin
         if Libadalang.Analysis.Is_Null (Node) then
            return False;
         elsif Node.Kind = Libadalang.Common.Ada_Identifier then
            Current := Libadalang.Analysis.Ada_Node
              (Node.As_Identifier.P_Referenced_Defining_Name);
            while not Libadalang.Analysis.Is_Null (Current) loop
               if Current = Libadalang.Analysis.Ada_Node (Loop_Node) then
                  return True;
               end if;
               Current := Current.Parent;
            end loop;
         end if;
         for Index in 1 .. Node.Children_Count loop
            if Inside (Node.Child (Index)) then
               return True;
            end if;
         end loop;
         return False;
      end Inside;

      --  The facts about X restated of X'Loop_Entry, at most.
      Max_Restated : constant := 16;

      function Is_Delimiter (Item : Character) return Boolean is
        (Item in ' ' | '(' | ')');

      --  True when Text is one name, not a term built of several.
      function Is_Symbol (Text : String) return Boolean is
        (Text'Length > 0
         and then (for all Item of Text => not Is_Delimiter (Item)));

      --  Text with each name Token in it replaced by By.
      function With_Token
        (Text, Token, By : String)  --  adalang-analyzer: ignore Swappable_Parameters
         return String
      is
         Result : Unbounded_String;
         Index  : Positive := Text'First;
      begin
         while Index <= Text'Last loop
            if Index + Token'Length - 1 <= Text'Last
              and then Text (Index .. Index + Token'Length - 1) = Token
              and then (Index = Text'First
                        or else Is_Delimiter (Text (Index - 1)))
              and then (Index + Token'Length > Text'Last
                        or else Is_Delimiter (Text (Index + Token'Length)))
            then
               Append (Result, By);
               Index := Index + Token'Length;
            else
               Append (Result, Text (Index));
               Index := Index + 1;
            end if;
         end loop;
         return To_String (Result);
      end With_Token;

      --  True when the SMT text Text has the name Token.
      function Has_Token (Text, Token : String) return Boolean is
        (With_Token (Text, Token, "") /= Text);

      --  True when State says anything of the symbol Name: a root alone,
      --  which a way out of the loop left, says nothing of it.
      function Mentions (Name : String) return Boolean is
      begin
         for Item of Result.Assumptions loop
            if Ada.Strings.Unbounded.Index (Item, Name) /= 0 then
               return True;
            end if;
         end loop;
         for Item of Result.Bindings loop
            if Ada.Strings.Unbounded.Index (Item.Term, Name) /= 0 then
               return True;
            end if;
         end loop;
         return False;
      end Mentions;

      --  The facts about the elements X has at known indexes here are
      --  restated of the contents of X'Loop_Entry, whose root is Name, X
      --  being Prefix, an array: each live symbol of such an element -- of
      --  a component of it, where the elements are records -- replaced by
      --  the element of those contents at its index. They are facts of the
      --  value X has here, which X'Loop_Entry is; said of that alone, they
      --  hold all through the loop.
      Max_Element_Facts : constant := 256;

      procedure Restate_Elements
        (Prefix    : Libadalang.Analysis.Name;
         Attribute : Libadalang.Analysis.Ada_Node;
         Name      : String)
      is
         Context : Translation_Context :=
           (State => Flow, Symbols => Result, Supported => True,
            Object_Bindings => Object_Binding_Vectors.Empty_Vector,
            Failure_Reason => No_Unsupported_Reason,
            Failure_Node => Libadalang.Analysis.No_Ada_Node,
            Inlining_Path => Null_Unbounded_String, Depth => 0,
            Priming_Old => False, Expanded => 0);
         Place  : constant Located_Object := Location (Prefix, Context);
         Typ    : constant Libadalang.Analysis.Base_Type_Decl :=
           Prefix.P_Expression_Type;
         First  : Unbounded_String;
         Formal : Libadalang.Analysis.Ada_Node;
         Marker : constant String := To_String (Place.Path) & "@";

         type Element_Symbol is record
            Symbol      : Unbounded_String;
            Replacement : Unbounded_String;
         end record;
         package Element_Symbol_Vectors is new Ada.Containers.Vectors
           (Index_Type => Positive, Element_Type => Element_Symbol);
         Elements : Element_Symbol_Vectors.Vector;

         procedure Note (Key : Symbol_Key; Sort : Scalar_Sort; Symbol : String)
         is
            Path : constant String := To_String (Key.Path);
         begin
            if (Key.Object /= Place.Object and then Key.Object /= Formal)
              or else Path'Length <= Marker'Length
              or else Path (Path'First .. Path'First + Marker'Length - 1) /=
                Marker
              or else not Is_Numeral
                (Path (Path'First + Marker'Length .. Path'Last))
              or else not Is_Symbol (Symbol)
            then
               return;
            end if;
            Elements.Append
              ((Symbol      => To_Unbounded_String (Symbol),
                Replacement => To_Unbounded_String
                  ("(select " &
                   Contents_Term
                     ((if Key.Component = Key.Object then Name
                       else Component_Token (Key.Component, Name)),
                      To_String (First), Sort) &
                   " " & Path (Path'First + Marker'Length .. Path'Last) &
                   ")")));
         end Note;
      begin
         if Libadalang.Analysis.Is_Null (Place.Object)
           or else Is_Old_Path (Place.Path) or else Is_Entry_Path (Place.Path)
           or else Libadalang.Analysis.Is_Null (Typ)
           or else not Typ.P_Is_Array_Type
         then
            return;
         end if;
         First := Array_Attribute_Term (Prefix, "first", Attribute, Context);
         if not Context.Supported or else Length (First) = 0 then
            return;
         end if;
         Result := Context.Symbols;
         Formal := Declaration_Formal (Place.Object);
         for Item of Result.Bindings loop
            if Item.Sort /= Opaque_Sort then
               Note (Item.Key, Item.Sort, To_String (Item.Term));
            end if;
         end loop;
         for Item of Result.Roots loop
            if Item.Sort /= Opaque_Sort
              and then Binding_Index (Result, Item.Key) = 0
              and then To_String (Item.Name) = Root_Name (Item.Key)
            then
               Note (Item.Key, Item.Sort, To_String (Item.Name));
            end if;
         end loop;
         if Elements.Is_Empty then
            return;
         end if;
         declare
            Known : constant Assumption_Vectors.Vector := Result.Assumptions;
            Count : Natural := 0;
         begin
            for Item of Known loop
               exit when Count = Max_Element_Facts;
               declare
                  Text      : Unbounded_String := Item;
                  Restated  : Boolean := False;
               begin
                  if not Is_Element_Link (To_String (Item)) then
                     for Element of Elements loop
                        if Has_Token (To_String (Text), To_String (Element.Symbol))
                        then
                           Text := To_Unbounded_String
                             (With_Token
                                (To_String (Text), To_String (Element.Symbol),
                                 To_String (Element.Replacement)));
                           Restated := True;
                        end if;
                     end loop;
                  end if;
                  if Restated and then not Result.Assumptions.Contains (Text)
                  then
                     Result.Assumptions.Append (Text);
                     Count := Count + 1;
                  end if;
               end;
            end loop;
         end;
      end Restate_Elements;

      procedure Define (Attribute : Libadalang.Analysis.Ada_Node) is
         --  What State is if the value of this X'Loop_Entry cannot be given:
         --  X'Loop_Entry is then not translated.
         Before    : constant Symbolic_State := Result;
         Prefix    : constant Libadalang.Analysis.Name :=
           Attribute.As_Attribute_Ref.F_Prefix;
         Key       : constant Symbol_Key :=
           Part_Key
             ((Object => Attribute,
               Path   => To_Unbounded_String (Entry_Path)));
         Name      : constant String := Root_Name (Key);
         Sort_Info : constant Sort_Resolution := Expression_Sort (Prefix);
         Sort      : Scalar_Sort;
         Term      : Unbounded_String;
      begin
         if Sort_Info.Supported then
            Sort := Sort_Info.Sort;
         elsif Is_Opaque_Type (Prefix.P_Expression_Type) then
            Sort := Opaque_Sort;
         else
            return;
         end if;
         if Inside (Prefix) then
            return;
         end if;
         --  The loop is entered again: what was said of the value it had
         --  on entry before is not said of this one. Only a way into the
         --  loop that did not pass its head nor an enclosing one's
         --  (Array_Bound_Facts), a goto, can speak of it still.
         if Mentions (Name) then
            Result := Array_Bound_Facts (Result);
         end if;
         declare
            Context : Translation_Context :=
              (State => Flow, Symbols => Result, Supported => True,
               Object_Bindings => Object_Binding_Vectors.Empty_Vector,
               Failure_Reason => No_Unsupported_Reason,
               Failure_Node => Libadalang.Analysis.No_Ada_Node,
               Inlining_Path => Null_Unbounded_String, Depth => 0,
               Priming_Old => False, Expanded => 0);
         begin
            Term :=
              (case Sort is
                  when Boolean_Sort => Boolean_Term (Prefix, Context),
                  when Opaque_Sort  => Opaque_Term (Prefix, Context),
                  when others       => Integer_Term (Prefix, Context));
            if not Context.Supported or else Length (Term) = 0 then
               return;
            end if;
            Result := Context.Symbols;
         end;
         Add_Root (Result, Name, Key, Sort, Flow);
         --  What is known of the value X has here is known of the value
         --  of X'Loop_Entry, where X's term is a symbol: said of that
         --  alone, it holds all through the loop where nothing else it
         --  speaks of changes (Array_Bound_Facts).
         if Is_Symbol (To_String (Term)) then
            declare
               Known : constant Assumption_Vectors.Vector :=
                 Result.Assumptions;
               Count : Natural := 0;
            begin
               for Item of Known loop
                  exit when Count = Max_Restated;
                  if Has_Token (To_String (Item), To_String (Term)) then
                     Result.Assumptions.Append
                       (To_Unbounded_String
                          (With_Token
                             (To_String (Item), To_String (Term), Name)));
                     Count := Count + 1;
                  end if;
               end loop;
            end;
         end if;
         if Sort = Opaque_Sort then
            Restate_Elements (Prefix, Attribute, Name);
         end if;
         Result.Assumptions.Append
           (To_Unbounded_String ("(= " & Name & " " & To_String (Term) & ")"));
      exception
         when others =>
            Result := Before;
      end Define;
   begin
      if not State.Supported
        or else Libadalang.Analysis.Is_Null (Loop_Node)
      then
         return State;
      end if;
      for Attribute of
        Loop_Entry_References (Libadalang.Analysis.Ada_Node (Loop_Node))
      loop
         Define (Attribute);
      end loop;
      return Result;
   exception
      when others =>
         return Havoc;
   end Enter_Loop;

   --  The terms of the first and the last value of a loop over Iteration:
   --  the loop's own "A'Range", "Low .. High", "T range Low .. High", or a
   --  discrete subtype whose declaration gives such bounds. Both empty
   --  where they cannot be told. With Fixed_Only, only bounds whose value
   --  cannot change during the loop are given.
   --  True when Name names a type or a subtype.
   function Names_Subtype
     (Name : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
   begin
      return Name.Kind in Libadalang.Common.Ada_Name
        and then not Libadalang.Analysis.Is_Null
          (Name.As_Name.P_Referenced_Decl)
        and then Name.As_Name.P_Referenced_Decl.Kind in
          Libadalang.Common.Ada_Base_Type_Decl;
   exception
      when others =>
         return False;
   end Names_Subtype;

   --  The sort of the parameter of a loop over Iteration: that of an
   --  enumeration where it is one, of an integer otherwise.
   function Parameter_Sort
     (Iteration : Libadalang.Analysis.Ada_Node'Class) return Scalar_Sort
   is
      Typ : Libadalang.Analysis.Base_Type_Decl;
   begin
      if Iteration.Kind in Libadalang.Common.Ada_Bin_Op_Range then
         Typ := Iteration.As_Bin_Op.F_Left.P_Expression_Type;
      elsif Iteration.Kind in Libadalang.Common.Ada_Subtype_Indication_Range
      then
         Typ := Iteration.As_Subtype_Indication.P_Designated_Type_Decl;
      elsif Iteration.Kind = Libadalang.Common.Ada_Attribute_Ref then
         Typ := Iteration.As_Attribute_Ref.F_Prefix.P_Expression_Type;
         if not Libadalang.Analysis.Is_Null (Typ) and then Typ.P_Is_Array_Type
         then
            Typ := Typ.P_Index_Type
              (Natural'Max (Attribute_Dimension (Iteration.As_Attribute_Ref), 1)
               - 1);
         else
            Typ := Libadalang.Analysis.No_Base_Type_Decl;
         end if;
      elsif Names_Subtype (Iteration) then
         Typ := Iteration.As_Name.P_Referenced_Decl.As_Base_Type_Decl;
      end if;
      if not Libadalang.Analysis.Is_Null (Typ)
        and then Type_Sort (Typ).Supported
        and then Type_Sort (Typ).Sort = Enum_Sort
      then
         return Enum_Sort;
      end if;
      return Integer_Sort;
   exception
      when others =>
         return Integer_Sort;
   end Parameter_Sort;

   --  The for loop statement whose range is Iteration; null for the
   --  range of a quantified expression or of a declaration.
   function For_Loop_Of_Range (Iteration : Libadalang.Analysis.Ada_Node'Class)
     return Libadalang.Analysis.Ada_Node
   is
      Current : Libadalang.Analysis.Ada_Node :=
        Libadalang.Analysis.Ada_Node (Iteration);
   begin
      while not Libadalang.Analysis.Is_Null (Current) loop
         if Current.Kind = Libadalang.Common.Ada_For_Loop_Stmt then
            return Current;
         elsif Current.Kind in Libadalang.Common.Ada_Quantified_Expr
                             | Libadalang.Common.Ada_Basic_Decl
         then
            return Libadalang.Analysis.No_Ada_Node;
         end if;
         Current := Current.Parent;
      end loop;
      return Libadalang.Analysis.No_Ada_Node;
   end For_Loop_Of_Range;

   procedure Loop_Bound_Terms
     (Iteration  : Libadalang.Analysis.Ada_Node'Class;
      Context    : in out Translation_Context;
      Fixed_Only : Boolean;
      Low        : out Unbounded_String;
      High       : out Unbounded_String)  --  adalang-analyzer: ignore Swappable_Parameters
   is
      --  True when Expr is built only from literals, names whose value
      --  cannot change or that the loop does not write (Loop_Fixed), and
      --  bounds of array objects: its value on any iteration is its value
      --  when the loop was entered.
      function Fixed (Expr : Libadalang.Analysis.Ada_Node'Class) return Boolean
      is
      begin
         if Libadalang.Analysis.Is_Null (Expr) then
            return False;
         end if;

         case Expr.Kind is
            when Libadalang.Common.Ada_Int_Literal =>
               return True;
            when Libadalang.Common.Ada_Paren_Expr =>
               return Fixed (Expr.As_Paren_Expr.F_Expr);
            when Libadalang.Common.Ada_Un_Op =>
               return Fixed (Expr.As_Un_Op.F_Expr);
            when Libadalang.Common.Ada_Bin_Op_Range =>
               return Expr.As_Bin_Op.F_Op in
                   Libadalang.Common.Ada_Op_Plus
                     | Libadalang.Common.Ada_Op_Minus
                     | Libadalang.Common.Ada_Op_Mult
                 and then Fixed (Expr.As_Bin_Op.F_Left)
                 and then Fixed (Expr.As_Bin_Op.F_Right);
            when Libadalang.Common.Ada_Attribute_Ref =>
               return Attribute_Dimension (Expr.As_Attribute_Ref) /= 0
                 and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
                   (Adalang_Analyzer.Ada_Text.Node_Text
                      (Expr.As_Attribute_Ref.F_Attribute)) in
                     "first" | "last" | "length"
                 and then
                   (not Libadalang.Analysis.Is_Null
                          (Array_Object_Key
                             (Context, Expr.As_Attribute_Ref.F_Prefix))
                    or else Eval.Is_Elaboration_Stable
                      (Expr.As_Attribute_Ref.F_Prefix)
                    --  The bounds of a subtype are fixed where it is
                    --  elaborated.
                    or else Names_Subtype (Expr.As_Attribute_Ref.F_Prefix));
            when others =>
               return Enum_Literal_Position (Expr).Known
                 or else Eval.Is_Elaboration_Stable (Expr)
                 or else (Loop_Fixed /= null
                          and then Expr.Kind in
                            Libadalang.Common.Ada_Identifier
                              | Libadalang.Common.Ada_Dotted_Name
                          and then Loop_Fixed
                            (Libadalang.Analysis.Ada_Node (Expr),
                             For_Loop_Of_Range (Iteration)));
         end case;
      end Fixed;

      --  Of an integer range, or of an enumeration one, by positions.
      procedure Between (Left, Right : Libadalang.Analysis.Expr'Class) is
         Typ : constant Libadalang.Analysis.Base_Type_Decl :=
           Left.P_Expression_Type;
      begin
         if not Libadalang.Analysis.Is_Null (Typ)
           and then
             (Typ.P_Is_Int_Type
              or else (Typ.P_Is_Enum_Type and then not Typ.P_Is_Char_Type
                       and then Type_Sort (Typ).Supported
                       and then Type_Sort (Typ).Sort = Enum_Sort))
           and then
             (not Fixed_Only or else (Fixed (Left) and then Fixed (Right)))
         then
            Low := Integer_Term (Left, Context);
            High := Integer_Term (Right, Context);
         end if;
      end Between;
   begin
      Low := Null_Unbounded_String;
      High := Null_Unbounded_String;
      if Libadalang.Analysis.Is_Null (Iteration) then
         return;
      end if;

      if Iteration.Kind = Libadalang.Common.Ada_Attribute_Ref
        and then Adalang_Analyzer.Text_Utils.Normalize_Rule_Name
          (Adalang_Analyzer.Ada_Text.Node_Text
             (Iteration.As_Attribute_Ref.F_Attribute)) = "range"
        and then Attribute_Dimension (Iteration.As_Attribute_Ref) /= 0
        and then not Libadalang.Analysis.Is_Null
          (Array_Object_Key (Context, Iteration.As_Attribute_Ref.F_Prefix))
      then
         Low :=
           Array_Attribute_Term
             (Iteration.As_Attribute_Ref.F_Prefix, "first", Iteration,
              Context, Attribute_Dimension (Iteration.As_Attribute_Ref));
         High :=
           Array_Attribute_Term
             (Iteration.As_Attribute_Ref.F_Prefix, "last", Iteration,
              Context, Attribute_Dimension (Iteration.As_Attribute_Ref));
      elsif Iteration.Kind in Libadalang.Common.Ada_Bin_Op_Range
        and then Iteration.As_Bin_Op.F_Op =
          Libadalang.Common.Ada_Op_Double_Dot
      then
         Between (Iteration.As_Bin_Op.F_Left, Iteration.As_Bin_Op.F_Right);
      elsif Iteration.Kind in Libadalang.Common.Ada_Subtype_Indication_Range
      then
         declare
            Constraint : constant Libadalang.Analysis.Constraint :=
              Iteration.As_Subtype_Indication.F_Constraint;
         begin
            if not Libadalang.Analysis.Is_Null (Constraint)
              and then Constraint.Kind = Libadalang.Common.Ada_Range_Constraint
            then
               Loop_Bound_Terms
                 (Constraint.As_Range_Constraint.F_Range.F_Range, Context,
                  Fixed_Only, Low, High);
            else
               Loop_Bound_Terms
                 (Iteration.As_Subtype_Indication.F_Name, Context, Fixed_Only,
                  Low, High);
            end if;
         end;
      elsif Iteration.Kind in Libadalang.Common.Ada_Name then
         declare
            Decl : constant Libadalang.Analysis.Basic_Decl :=
              Iteration.As_Name.P_Referenced_Decl;
         begin
            if not Libadalang.Analysis.Is_Null (Decl)
              and then Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
            then
               --  An enumeration subtype whose bounds are literals: their
               --  positions.
               declare
                  Positions : constant Domain.Abstract_Range :=
                    Enum_Definition_Positions (Iteration);
               begin
                  if Positions.Has_Low and then Positions.Has_High then
                     Low := To_Unbounded_String (SMT_Integer (Positions.Low));
                     High :=
                       To_Unbounded_String (SMT_Integer (Positions.High));
                     return;
                  end if;
               end;
               --  A modular type, mod N: 0 .. N - 1, which no range
               --  expression of its declaration says.
               if Decl.Kind in Libadalang.Common.Ada_Type_Decl
                 and then Decl.As_Type_Decl.F_Type_Def.Kind =
                   Libadalang.Common.Ada_Mod_Int_Type_Def
               then
                  declare
                     Modular : constant Domain.Abstract_Range :=
                       Eval.Type_Range (Decl.As_Base_Type_Decl, Context.State);
                  begin
                     if Modular.Has_Low and then Modular.Has_High then
                        Low := To_Unbounded_String (SMT_Integer (Modular.Low));
                        High :=
                          To_Unbounded_String (SMT_Integer (Modular.High));
                        return;
                     end if;
                  end;
               end if;
               declare
                  Bounds : constant Libadalang.Analysis.Discrete_Range :=
                    Decl.As_Base_Type_Decl.P_Discrete_Range;
               begin
                  Between
                    (Libadalang.Analysis.Low_Bound (Bounds),
                     Libadalang.Analysis.High_Bound (Bounds));
               end;
            end if;
         end;
      end if;
   exception
      when others =>
         Low := Null_Unbounded_String;
         High := Null_Unbounded_String;
   end Loop_Bound_Terms;

   function Assume_Loop_Range
     (State      : Symbolic_State;
      Parameter  : Libadalang.Analysis.Ada_Node;
      Iteration  : Libadalang.Analysis.Ada_Node'Class;
      Flow       : Domain.Flow_State;
      Fixed_Only : Boolean := True) return Symbolic_State
   is
      Context : Translation_Context :=
        (State => Flow, Symbols => State, Supported => State.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Variable : Unbounded_String;
      Low      : Unbounded_String;
      High     : Unbounded_String;
   begin
      if Libadalang.Analysis.Is_Null (Parameter) then
         return State;
      end if;

      Loop_Bound_Terms (Iteration, Context, Fixed_Only, Low, High);
      if Context.Supported and then Length (Low) > 0 and then Length (High) > 0
      then
         Variable :=
           To_Unbounded_String
             (Symbol_For
                (Context, Plain_Key (Parameter), Parameter_Sort (Iteration)));
      end if;
      if not Context.Supported or else Length (Variable) = 0 then
         return State;
      end if;

      Context.Symbols.Assumptions.Append
        (To_Unbounded_String
           ("(and (<= " & To_String (Low) & " " & To_String (Variable) &
            ") (<= " & To_String (Variable) & " " & To_String (High) & "))"));
      return Context.Symbols;
   exception
      when others =>
         return State;
   end Assume_Loop_Range;

   function Step_Loop_Parameter
     (State         : Symbolic_State;
      Parameter     : Libadalang.Analysis.Ada_Node;
      Iteration     : Libadalang.Analysis.Ada_Node'Class;
      Reverse_Order : Boolean;
      Step          : Loop_Step;
      Flow          : Domain.Flow_State) return Symbolic_State
   is
      Context : Translation_Context :=
        (State => Flow, Symbols => State, Supported => State.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Low      : Unbounded_String;
      High     : Unbounded_String;
      Variable : Unbounded_String;

      --  Where the step cannot be told: on the first iteration State; on
      --  the next, State with the parameter a value of its own that
      --  nothing relates to the one before -- never State as it is, where
      --  it still has that one (FP-139). Havoc where that name is taken.
      function Untold return Symbolic_State is
         Key    : constant Symbol_Key := Plain_Key (Parameter);
         Name   : constant String := Root_Name (Key, "n");
         Bound  : constant Natural := Binding_Index (State, Key);
         Result : Symbolic_State := State;
         Sort   : Scalar_Sort := Integer_Sort;
      begin
         if Step = First_Iteration or else not State.Supported then
            return State;
         elsif Root_Index (State, Name) /= 0 then
            return Havoc;
         end if;
         if Bound /= 0 then
            Sort := State.Bindings.Element (Bound).Sort;
         else
            for Item of State.Roots loop
               if Item.Key = Key then
                  Sort := Item.Sort;
               end if;
            end loop;
         end if;
         Add_Root (Result, Name, Key, Sort, Flow);
         Set_Binding
           (Result,
            (Key => Key, Sort => Sort, Term => To_Unbounded_String (Name)));
         return Result;
      exception
         when others =>
            return Havoc;
      end Untold;
   begin
      if Libadalang.Analysis.Is_Null (Parameter) then
         return (if Step = First_Iteration then State else Havoc);
      end if;

      Loop_Bound_Terms
        (Iteration, Context, Step = Next_Iteration, Low, High);
      if Context.Supported and then Length (Low) > 0 and then Length (High) > 0
      then
         Variable :=
           To_Unbounded_String
             (Symbol_For
                (Context, Plain_Key (Parameter), Parameter_Sort (Iteration)));
      end if;
      if not Context.Supported or else Length (Variable) = 0 then
         return Untold;
      end if;

      declare
         First : constant String :=
           To_String (if Reverse_Order then High else Low);
         Last  : constant String :=
           To_String (if Reverse_Order then Low else High);
      begin
         case Step is
            when First_Iteration =>
               --  The loop is entered: its range is not empty, and the
               --  parameter is the first value of it.
               Context.Symbols.Assumptions.Append
                 (To_Unbounded_String
                    ("(and (<= " & To_String (Low) & " " & To_String (High)
                     & ") (= " & To_String (Variable) & " " & First & "))"));
               return Context.Symbols;
            when Next_Iteration =>
               --  The value the parameter had was not the last, and it
               --  now has the next one: a value of its own, related to
               --  the one before, which facts already in State still name.
               declare
                  Key  : constant Symbol_Key := Plain_Key (Parameter);
                  Name : constant String := Root_Name (Key, "n");
               begin
                  if Root_Index (Context.Symbols, Name) /= 0 then
                     return Havoc;
                  end if;
                  Add_Root
                    (Context.Symbols, Name, Key, Parameter_Sort (Iteration),
                     Flow);
                  Set_Binding
                    (Context.Symbols,
                     (Key  => Key,
                      Sort => Parameter_Sort (Iteration),
                      Term => To_Unbounded_String (Name)));
                  Context.Symbols.Assumptions.Append
                    (To_Unbounded_String
                       ("(and (not (= " & To_String (Variable) & " " & Last
                        & ")) (= " & Name & " ("
                        & (if Reverse_Order then "-" else "+") & " "
                        & To_String (Variable) & " 1)))"));
                  return Context.Symbols;
               end;
         end case;
      end;
   exception
      when others =>
         return Untold;
   end Step_Loop_Parameter;

   procedure Assume_Last_Iteration
     (State         : in out Symbolic_State;
      Standing      : Symbolic_State;
      Parameter     : Libadalang.Analysis.Ada_Node;
      Iteration     : Libadalang.Analysis.Ada_Node'Class;
      Reverse_Order : Boolean;
      Flow          : Domain.Flow_State;
      Done          : out Boolean)
   is
      Before   : Translation_Context :=
        (State => Flow, Symbols => Standing, Supported => Standing.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      After    : Translation_Context :=
        (State => Flow, Symbols => State, Supported => State.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Low      : Unbounded_String;
      High     : Unbounded_String;
      Variable : Unbounded_String;
   begin
      Done := False;
      if Libadalang.Analysis.Is_Null (Parameter)
        or else not State.Supported
        or else not Standing.Supported
      then
         return;
      end if;

      --  The range is not empty wherever the loop is entered.
      Loop_Bound_Terms (Iteration, Before, True, Low, High);
      if not Before.Supported or else Length (Low) = 0 or else Length (High) = 0
        or else Decide_Goal
          (To_Unbounded_String
             ("(<= " & To_String (Low) & " " & To_String (High) & ")"),
           Before).Result /= VC_Proved
      then
         return;
      end if;

      Loop_Bound_Terms (Iteration, After, True, Low, High);
      if After.Supported and then Length (Low) > 0 and then Length (High) > 0
      then
         Variable :=
           To_Unbounded_String
             (Symbol_For
                (After, Plain_Key (Parameter), Parameter_Sort (Iteration)));
      end if;
      if not After.Supported or else Length (Variable) = 0 then
         return;
      end if;
      After.Symbols.Assumptions.Append
        (To_Unbounded_String
           ("(= " & To_String (Variable) & " " &
            To_String (if Reverse_Order then Low else High) & ")"));
      State := After.Symbols;
      Done := True;
   exception
      when others =>
         Done := False;
   end Assume_Last_Iteration;

   function Join_On_Range
     (True_Side, False_Side : Symbolic_State;
      Pre_Fork_Side          : Symbolic_State;
      Selector                : Libadalang.Analysis.Expr'Class;
      Bounds                  : Domain.Abstract_Range;
      Flow                    : Domain.Flow_State;
      Merge_Tag               : Positive) return Symbolic_State
   is
      Context : Translation_Context :=
        (State => Flow, Symbols => Pre_Fork_Side, others => <>);
      Term  : constant Unbounded_String := Integer_Term (Selector, Context);
      Goal_OK : constant Boolean :=
        Context.Supported and then Length (Term) > 0
        and then (Bounds.Has_Low or else Bounds.Has_High);
      Sel         : Unbounded_String;
      Extra_Roots : Symbolic_State := Empty_Symbolic_State;
   begin
      if not True_Side.Supported or else not False_Side.Supported
        or else not Pre_Fork_Side.Supported
      then
         return Havoc;
      end if;

      if Goal_OK then
         for Item of Context.Symbols.Roots loop
            Include_Root (Extra_Roots, Item);
         end loop;
         Sel := Range_Goal (Term, Bounds);
      else
         --  Selector doesn't translate, or Bounds is empty (an
         --  unresolved case choice): mint one anonymous, totally
         --  unconstrained boolean symbol, keyed to Selector's own source
         --  location, to stand in for "this alternative was taken" --
         --  the same sound-but-imprecise fallback Join_On_Condition uses
         --  for an untranslatable boolean condition.
         declare
            Key  : constant Symbol_Key :=
              Plain_Key (Libadalang.Analysis.Ada_Node (Selector));
            Name : constant String :=
              Root_Name (Key, "jr" & Natural_Image (Merge_Tag) & "_");
         begin
            Add_Root (Extra_Roots, Name, Key, Boolean_Sort, Flow);
            Sel := To_Unbounded_String (Name);
         end;
      end if;

      return Join_On_Selector
        (True_Side, False_Side, Extra_Roots, Sel, Flow, Merge_Tag);
   exception
      when others =>
         return Havoc;
   end Join_On_Range;

   function Decide_Nonzero
     (Value   : Libadalang.Analysis.Expr'Class;
      State   : Domain.Flow_State;
      Symbols : Symbolic_State) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Term : Unbounded_String;
   begin
      Term := Integer_Term (Value, Context);
      if not Context.Supported or else Length (Term) = 0 then
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Value));
      end if;
      return Decide_Goal
        (To_Unbounded_String ("(not (= " & To_String (Term) & " 0))"),
         Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Nonzero;

   function Decide_Not_Null
     (Value   : Libadalang.Analysis.Expr'Class;
      State   : Domain.Flow_State;
      Symbols : Symbolic_State) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Token : Unbounded_String;
   begin
      Token := Opaque_Term (Value, Context);
      if not Context.Supported or else Length (Token) = 0 then
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Value));
      end if;
      --  null is the token 0, as "X /= null" is translated.
      return Decide_Goal
        (To_Unbounded_String ("(distinct " & To_String (Token) & " 0)"),
         Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Not_Null;

   --  Where Base is: the place a name settles, or the object a defining
   --  name declares.
   function Base_Place
     (Base    : Libadalang.Analysis.Ada_Node'Class;
      Context : Translation_Context) return Located_Object is
   begin
      if Libadalang.Analysis.Is_Null (Base) then
         return Nowhere;
      elsif Base.Kind = Libadalang.Common.Ada_Defining_Name then
         return Resolved (Context, Libadalang.Analysis.Ada_Node (Base));
      end if;
      return Location (Base, Context);
   exception
      when others =>
         return Nowhere;
   end Base_Place;

   function Decide_Parts_Null
     (Base    : Libadalang.Analysis.Ada_Node'Class;
      Paths   : Part_Path_List;
      State   : Domain.Flow_State;
      Symbols : Symbolic_State) return VC_Outcome
   is
      Context : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Place : constant Located_Object := Base_Place (Base, Context);
      Goal  : Unbounded_String := To_Unbounded_String ("true");
   begin
      if Libadalang.Analysis.Is_Null (Place.Object) then
         Mark_Unsupported (Context, Base, Unsupported_Expression_Kind);
      end if;
      if Context.Supported then
         for Path of Paths loop
            declare
               Part  : constant Located_Object :=
                 (Object => Place.Object, Path => Place.Path & Path);
               --  The value the part holds, read whether or not the
               --  object is known to be initialized: an access part has
               --  a value, null by default.
               Token : constant String :=
                 Symbol_For (Context, Part_Key (Part), Opaque_Sort);
            begin
               exit when not Context.Supported or else Token'Length = 0;
               Goal :=
                 Binary
                   ("and", Goal, To_Unbounded_String ("(= " & Token & " 0)"));
            end;
         end loop;
      end if;
      if not Context.Supported then
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Base));
      end if;
      return Decide_Goal (Goal, Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Parts_Null;

   function Null_Parts
     (Symbols : Symbolic_State;
      Base    : Libadalang.Analysis.Ada_Node'Class;
      Paths   : Part_Path_List;
      Writer  : Libadalang.Analysis.Ada_Node'Class;
      Flow    : Domain.Flow_State) return Symbolic_State
   is
      Context : constant Translation_Context :=
        (State => Flow, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Place  : constant Located_Object := Base_Place (Base, Context);
      Result : Symbolic_State := Symbols;
      pragma Unreferenced (Writer);
   begin
      if not Symbols.Supported
        or else Libadalang.Analysis.Is_Null (Place.Object)
        or else Domain.Classify (Place.Object) /= Domain.Tracked
      then
         return Symbols;
      end if;
      for Path of Paths loop
         declare
            Part : constant Located_Object :=
              (Object => Place.Object, Path => Place.Path & Path);
         begin
            Access_Value_Keys.Include (Root_Name (Part_Key (Part)), True);
            Set_Binding
              (Result,
               (Key => Part_Key (Part), Sort => Opaque_Sort,
                Term => To_Unbounded_String ("0")));
         end;
      end loop;
      return Result;
   exception
      when others =>
         return Symbols;
   end Null_Parts;

   --  The condition under which Subject, the term of the discriminant a
   --  variant part depends on (Boolean when Is_Boolean), selects Variant:
   --  one of its choices, and for "others" none of the choices of the
   --  other variants of the part. Context.Supported is False where a
   --  choice has no term.
   function Variant_Condition
     (Variant    : Libadalang.Analysis.Variant;
      Subject    : Unbounded_String;
      Is_Boolean : Boolean;
      Context    : in out Translation_Context) return Unbounded_String
   is
      function One
        (Choice : Libadalang.Analysis.Ada_Node) return Unbounded_String is
      begin
         if Is_Boolean then
            declare
               Value : constant Unbounded_String :=
                 Boolean_Term (Choice, Context);
            begin
               if not Context.Supported or else Length (Value) = 0 then
                  Context.Supported := False;
                  return Null_Unbounded_String;
               end if;
               return Binary ("=", Subject, Value);
            end;
         end if;
         return Choice_Term (Choice, Subject, Context);
      end One;

      --  The condition that Subject is one of the choices of Item, others
      --  aside, which Has_Others tells of.
      function Any_Of
        (Item       : Libadalang.Analysis.Variant;
         Has_Others : out Boolean) return Unbounded_String
      is
         Result : Unbounded_String := To_Unbounded_String ("false");
      begin
         Has_Others := False;
         for Index in 1 .. Item.F_Choices.Children_Count loop
            declare
               Choice : constant Libadalang.Analysis.Ada_Node :=
                 Item.F_Choices.Child (Index);
            begin
               if Choice.Kind = Libadalang.Common.Ada_Others_Designator then
                  Has_Others := True;
               else
                  declare
                     Term : constant Unbounded_String := One (Choice);
                  begin
                     if not Context.Supported or else Length (Term) = 0 then
                        Context.Supported := False;
                        return Null_Unbounded_String;
                     end if;
                     Result := Binary ("or", Result, Term);
                  end;
               end if;
            end;
         end loop;
         return Result;
      end Any_Of;

      Own_Others : Boolean;
      Own        : constant Unbounded_String := Any_Of (Variant, Own_Others);
      None_Other : Unbounded_String := To_Unbounded_String ("true");
      Siblings   : constant Libadalang.Analysis.Ada_Node := Variant.Parent;
   begin
      if not Context.Supported then
         return Null_Unbounded_String;
      elsif not Own_Others then
         return Own;
      end if;
      for Index in 1 .. Siblings.Children_Count loop
         declare
            Sibling : constant Libadalang.Analysis.Ada_Node :=
              Siblings.Child (Index);
            Ignored : Boolean;
         begin
            if Sibling.Kind = Libadalang.Common.Ada_Variant
              and then Sibling /= Libadalang.Analysis.Ada_Node (Variant)
            then
               declare
                  Term : constant Unbounded_String :=
                    Any_Of (Sibling.As_Variant, Ignored);
               begin
                  if not Context.Supported then
                     return Null_Unbounded_String;
                  end if;
                  None_Other := Binary
                    ("and", None_Other,
                     To_Unbounded_String ("(not " & To_String (Term) & ")"));
               end;
            end if;
         end;
      end loop;
      return Binary ("or", Own, None_Other);
   end Variant_Condition;

   function Decide_Variant_Selection
     (Selected : Libadalang.Analysis.Dotted_Name'Class;
      State    : Domain.Flow_State;
      Symbols  : Symbolic_State) return VC_Outcome
   is
      Context   : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Component : constant Libadalang.Analysis.Basic_Decl :=
        Selected.F_Suffix.P_Referenced_Decl;
      Goal      : Unbounded_String := To_Unbounded_String ("true");
      Found     : Boolean := False;
      Step      : Libadalang.Analysis.Ada_Node;

      function Unsupported return VC_Outcome is
      begin
         if Context.Failure_Reason = No_Unsupported_Reason then
            Mark_Unsupported (Context, Selected, Unsupported_Expression_Kind);
         end if;
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Selected));
      end Unsupported;
   begin
      if Libadalang.Analysis.Is_Null (Component)
        or else Component.Kind /= Libadalang.Common.Ada_Component_Decl
        or else Libadalang.Analysis.Is_Null
          (Discriminated_Record (Selected.F_Prefix.P_Expression_Type))
      then
         return Unsupported;
      end if;

      --  Each variant the component is in, from the innermost out.
      Step := Component.Parent;
      while not Libadalang.Analysis.Is_Null (Step)
        and then Step.Kind not in Libadalang.Common.Ada_Base_Type_Decl
      loop
         if Step.Kind = Libadalang.Common.Ada_Variant then
            declare
               Part    : constant Libadalang.Analysis.Variant_Part :=
                 Step.Parent.Parent.As_Variant_Part;
               Discr   : constant Libadalang.Analysis.Ada_Node :=
                 Canonical_Discriminant (Referenced_Key (Part.F_Discr_Name));
               Spec    : Libadalang.Analysis.Discriminant_Spec;
               Sort    : Scalar_Sort;
               Subject : Unbounded_String;
               Holds   : Unbounded_String;
            begin
               if Libadalang.Analysis.Is_Null (Discr)
                 or else Discr.Kind /= Libadalang.Common.Ada_Defining_Name
                 or else Discr.As_Defining_Name.P_Basic_Decl.Kind /=
                   Libadalang.Common.Ada_Discriminant_Spec
               then
                  return Unsupported;
               end if;
               Spec :=
                 Discr.As_Defining_Name.P_Basic_Decl.As_Discriminant_Spec;
               Sort := Discriminant_Sort (Spec);
               Subject :=
                 Component_Of
                   (Selected.F_Prefix, Discr,
                    Spec.F_Type_Expr.P_Designated_Type_Decl, Selected,
                    Context, Sort);
               if not Context.Supported or else Length (Subject) = 0 then
                  return Unsupported;
               end if;
               Holds := Variant_Condition
                 (Step.As_Variant, Subject, Sort = Boolean_Sort, Context);
               if not Context.Supported or else Length (Holds) = 0 then
                  return Unsupported;
               end if;
               Goal := Binary ("and", Goal, Holds);
               Found := True;
            end;
         end if;
         Step := Step.Parent;
      end loop;
      if not Found then
         return Unsupported;
      end if;
      return Decide_Goal (Goal, Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Variant_Selection;

   function Decide_Discriminants_Kept
     (Target  : Libadalang.Analysis.Name'Class;
      Value   : Libadalang.Analysis.Expr'Class;
      State   : Domain.Flow_State;
      Symbols : Symbolic_State) return VC_Outcome
   is
      Context     : Translation_Context :=
        (State => State, Symbols => Symbols, Supported => Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Record_Type : constant Libadalang.Analysis.Base_Type_Decl :=
        Discriminated_Record (Target.P_Expression_Type);
      Constrained : Unbounded_String;
      Equal       : Unbounded_String := To_Unbounded_String ("true");
      Have_Equal  : Boolean := True;
      Goal        : Unbounded_String;
      Source      : Libadalang.Analysis.Expr :=
        Libadalang.Analysis.Expr (Value);

      --  The term of the discriminant Discr, at Position, of the value of
      --  Source; null where there is none.
      function Value_Discriminant
        (Discr    : Libadalang.Analysis.Ada_Node;
         Spec     : Libadalang.Analysis.Discriminant_Spec;
         Position : Positive;
         Sort     : Scalar_Sort;
         Trial    : in out Translation_Context) return Unbounded_String
      is
         Discr_Type : constant Libadalang.Analysis.Base_Type_Decl :=
           Spec.F_Type_Expr.P_Designated_Type_Decl;

         --  The discriminant of the record Name names.
         function Of_Name
           (Name : Libadalang.Analysis.Expr) return Unbounded_String is
         begin
            if Name.Kind in Libadalang.Common.Ada_Identifier
                          | Libadalang.Common.Ada_Dotted_Name
            then
               return Component_Of
                 (Name.As_Name, Discr, Discr_Type, Source, Trial, Sort);
            end if;
            return Null_Unbounded_String;
         end Of_Name;
      begin
         case Source.Kind is
            when Libadalang.Common.Ada_Aggregate =>
               declare
                  Item : constant Libadalang.Analysis.Expr :=
                    Aggregate_Discriminant
                      (Source.As_Aggregate, Discr, Position);
               begin
                  if Libadalang.Analysis.Is_Null (Item) then
                     return Null_Unbounded_String;
                  end if;
                  return
                    (if Sort = Boolean_Sort then Boolean_Term (Item, Trial)
                     else Integer_Term (Item, Trial));
               end;

            --  Neither names a discriminant (RM 4.3.4(14), SPARK RM
            --  15.4.1): the value has those of the record it starts from.
            when Libadalang.Common.Ada_Update_Attribute_Ref =>
               return Of_Name (Source.As_Update_Attribute_Ref.F_Prefix.As_Expr);
            when Libadalang.Common.Ada_Delta_Aggregate =>
               return Of_Name (Source.As_Delta_Aggregate.F_Ancestor_Expr);

            when Libadalang.Common.Ada_Identifier
               | Libadalang.Common.Ada_Dotted_Name =>
               return Of_Name (Source);

            when others =>
               return Null_Unbounded_String;
         end case;
      end Value_Discriminant;
   begin
      if Libadalang.Analysis.Is_Null (Record_Type) then
         Mark_Unsupported (Context, Target, Unsupported_Expression_Kind);
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Target));
      end if;
      loop
         if Source.Kind = Libadalang.Common.Ada_Paren_Expr then
            Source := Source.As_Paren_Expr.F_Expr;
         elsif Source.Kind = Libadalang.Common.Ada_Qual_Expr then
            Source := Source.As_Qual_Expr.F_Suffix;
         else
            exit;
         end if;
      end loop;

      --  Target'Constrained, where it is known.
      declare
         Trial : Translation_Context := Context;
         Term  : constant Unbounded_String :=
           Constrained_Term (Target, Target, Trial);
      begin
         if Trial.Supported and then Length (Term) > 0 then
            Context := Trial;
            Constrained := Term;
         end if;
      end;

      --  Each discriminant of Value that of Target, where both are known.
      declare
         Trial    : Translation_Context := Context;
         Position : Natural := 0;
      begin
         for Spec of Record_Type.As_Concrete_Type_Decl.F_Discriminants
                       .As_Known_Discriminant_Part.F_Discr_Specs
         loop
            for Id of Spec.As_Discriminant_Spec.F_Ids loop
               Position := Position + 1;
               if Have_Equal then
                  declare
                     Discr : constant Libadalang.Analysis.Ada_Node :=
                       Libadalang.Analysis.Ada_Node (Id);
                     Sort  : constant Scalar_Sort :=
                       Discriminant_Sort (Spec.As_Discriminant_Spec);
                     Left  : constant Unbounded_String :=
                       Component_Of
                         (Libadalang.Analysis.Name (Target), Discr,
                          Spec.As_Discriminant_Spec.F_Type_Expr
                            .P_Designated_Type_Decl,
                          Target, Trial, Sort);
                     Right : Unbounded_String;
                  begin
                     if Trial.Supported and then Length (Left) > 0 then
                        Right := Value_Discriminant
                          (Discr, Spec.As_Discriminant_Spec, Position, Sort,
                           Trial);
                     end if;
                     if not Trial.Supported or else Length (Left) = 0
                       or else Length (Right) = 0
                     then
                        Have_Equal := False;
                     else
                        Equal := Binary
                          ("and", Equal, Binary ("=", Left, Right));
                     end if;
                  end;
               end if;
            end loop;
         end loop;
         if Have_Equal then
            Context := Trial;
         end if;
      end;

      if Length (Constrained) = 0 and then not Have_Equal then
         Mark_Unsupported (Context, Target, Unsupported_Attribute);
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For (Context, Target));
      elsif Length (Constrained) = 0 then
         Goal := Equal;
      elsif not Have_Equal then
         Goal := To_Unbounded_String
           ("(not " & To_String (Constrained) & ")");
      else
         Goal := Binary
           ("or",
            To_Unbounded_String ("(not " & To_String (Constrained) & ")"),
            Equal);
      end if;
      declare
         Outcome : constant VC_Outcome := Decide_Goal (Goal, Context);
      begin
         --  A failure is certain only where both are known: refuting
         --  "not Constrained" alone shows that the target is constrained,
         --  not that the value has other discriminants.
         if (Length (Constrained) = 0 or else not Have_Equal)
           and then Outcome.Result = VC_Refuted
         then
            return Unknown_Outcome;
         end if;
         return Outcome;
      end;
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Discriminants_Kept;

   function Decide_Variant_Progress
     (Value          : Libadalang.Analysis.Expr'Class;
      Direction      : Loop_Variant_Direction;
      Bounds         : Domain.Abstract_Range;
      Before_State   : Domain.Flow_State;
      Before_Symbols : Symbolic_State;
      After_State    : Domain.Flow_State;
      After_Symbols  : Symbolic_State) return VC_Outcome
   is
      Before_Context : Translation_Context :=
        (State => Before_State, Symbols => Before_Symbols,
         Supported => Before_Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      After_Context : Translation_Context :=
        (State => After_State, Symbols => After_Symbols,
         Supported => After_Symbols.Supported,
         Object_Bindings => Object_Binding_Vectors.Empty_Vector,
         Failure_Reason => No_Unsupported_Reason,
         Failure_Node => Libadalang.Analysis.No_Ada_Node,
         Inlining_Path => Null_Unbounded_String, Depth => 0,
         Priming_Old => False, Expanded => 0);
      Before_Term : Unbounded_String;
      After_Term  : Unbounded_String;
      Goal        : Unbounded_String;

      procedure Add_Bound_Goals
        (Term : Unbounded_String;
         Into : in out Unbounded_String)
      is
         procedure Add (Clause : String) is
         begin
            Into :=
              (if Length (Into) = 0 then To_Unbounded_String (Clause)
               else To_Unbounded_String
                 ("(and " & To_String (Into) & " " & Clause & ")"));
         end Add;
      begin
         if Bounds.Has_Low then
            Add
              ("(<= " & SMT_Integer (Bounds.Low) & " " &
                 To_String (Term) & ")");
         end if;
         if Bounds.Has_High then
            Add
              ("(<= " & To_String (Term) & " " &
                 SMT_Integer (Bounds.High) & ")");
         end if;
      end Add_Bound_Goals;

      procedure Add_Goal (Clause : String) is
      begin
         Goal :=
           (if Length (Goal) = 0 then To_Unbounded_String (Clause)
            else To_Unbounded_String
              ("(and " & To_String (Goal) & " " & Clause & ")"));
      end Add_Goal;
   begin
      if not Bounds.Has_Low or else not Bounds.Has_High then
         Mark_Unsupported (Before_Context, Value, Missing_Static_Bounds);
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For
              (Before_Context, Value));
      end if;

      Before_Term := Integer_Term (Value, Before_Context);
      if not Before_Context.Supported or else Length (Before_Term) = 0 then
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For
              (Before_Context, Value));
      end if;

      After_Term := Integer_Term (Value, After_Context);
      if not After_Context.Supported or else Length (After_Term) = 0 then
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For
              (After_Context, Value));
      end if;

      --  An unsupported RHS translation upstream (e.g. VC.Assign's Havoc
      --  fallback) can leave Before_Term and After_Term as the literal
      --  same unconstrained placeholder symbol even though both sides
      --  independently reported success -- turning "cannot judge
      --  progress" into a tautological (> X X)/(< X X) goal that the
      --  solver correctly reports UNSAT, which reads as a *proven*
      --  variant violation instead of the translation gap it is (FP-061).
      if Before_Term = After_Term then
         Mark_Unsupported (After_Context, Value, Translation_Error);
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For
              (After_Context, Value));
      end if;

      --  After_Symbols is normally derived from Before_Symbols and already
      --  contains these roots and assumptions. Merge explicitly so this
      --  query remains correct if a future transfer creates either term's
      --  first root only while translating it here.
      for Root of Before_Context.Symbols.Roots loop
         Include_Root (After_Context.Symbols, Root);
      end loop;
      for Assumption of Before_Context.Symbols.Assumptions loop
         declare
            Present : Boolean := False;
         begin
            for Existing of After_Context.Symbols.Assumptions loop
               if Existing = Assumption then
                  Present := True;
                  exit;
               end if;
            end loop;
            if not Present then
               After_Context.Symbols.Assumptions.Append (Assumption);
            end if;
         end;
      end loop;
      if not After_Context.Symbols.Supported then
         Mark_Unsupported (After_Context, Value, Sort_Mismatch);
         return
           (Result => VC_Unsupported,
            Provenance => Unsupported_Provenance_For
              (After_Context, Value));
      end if;

      Add_Bound_Goals (Before_Term, Goal);
      Add_Bound_Goals (After_Term, Goal);
      case Direction is
         when Decreases =>
            Add_Goal ("(>= " & To_String (Before_Term) & " 0)");
            Add_Goal
              ("(< " & To_String (After_Term) & " " &
                 To_String (Before_Term) & ")");
         when Increases =>
            Add_Goal
              ("(> " & To_String (After_Term) & " " &
                 To_String (Before_Term) & ")");
      end case;

      return Decide_Goal (Goal, After_Context);
   exception
      when others =>
         return Unknown_Outcome;
   end Decide_Variant_Progress;

   function Evidence return String is
     ("SMT-LIB scalar VC; CVC5 and Z3 agreement required");

   function Reason_Code (Reason : Unsupported_Reason) return String is
   begin
      case Reason is
         when No_Unsupported_Reason =>
            return "";
         when Null_Expression =>
            return "null-expression";
         when Uninitialized_Object =>
            return "uninitialized-object";
         when Sort_Mismatch =>
            return "sort-mismatch";
         when Unsupported_Expression_Kind =>
            return "unsupported-expression-kind";
         when Unsupported_Operator =>
            return "unsupported-operator";
         when Unsupported_Call =>
            return "unsupported-call";
         when Unsupported_Conversion =>
            return "unsupported-conversion";
         when Unsupported_Attribute =>
            return "unsupported-attribute";
         when Unsupported_Quantifier =>
            return "unsupported-quantifier";
         when Missing_Static_Bounds =>
            return "missing-static-bounds";
         when Unsafe_Divisor_Semantics =>
            return "unsafe-divisor-semantics";
         when Inline_Depth_Exceeded =>
            return "inline-depth-exceeded";
         when Term_Too_Large =>
            return "term-too-large";
         when Callee_Not_Expression_Function =>
            return "callee-not-expression-function";
         when Writable_Formal =>
            return "writable-formal";
         when Record_Actual_Not_Object =>
            return "record-actual-not-object";
         when Branch_Budget_Exceeded =>
            return "branch-budget-exceeded";
         when Translation_Error =>
            return "translation-error";
      end case;
   end Reason_Code;

   function Unsupported_Reason_Code (Outcome : VC_Outcome) return String is
     (Reason_Code (Outcome.Provenance.Reason));

   function Unsupported_Description (Outcome : VC_Outcome) return String is
   begin
      case Outcome.Provenance.Reason is
         when No_Unsupported_Reason =>
            return "";
         when Null_Expression =>
            return "the expression could not be resolved";
         when Uninitialized_Object =>
            return "the blocking object is not known to be initialized";
         when Sort_Mismatch =>
            return "the expression conflicts with its symbolic scalar sort";
         when Unsupported_Expression_Kind =>
            return "this expression form is outside the scalar VC subset";
         when Unsupported_Operator =>
            return "this operator is outside the scalar VC subset";
         when Unsupported_Call =>
            return "this call form cannot be inlined safely";
         when Unsupported_Conversion =>
            return "this conversion is not modeled conservatively";
         when Unsupported_Attribute =>
            return "this attribute is outside the scalar VC subset";
         when Unsupported_Quantifier =>
            return "this quantified-expression form is not modeled";
         when Missing_Static_Bounds =>
            return "the required bounds are not statically known";
         when Unsafe_Divisor_Semantics =>
            return "Ada division semantics require a provably nonzero divisor";
         when Inline_Depth_Exceeded =>
            return "expression-function inlining exceeded its depth limit";
         when Term_Too_Large =>
            return "the expression is too large once its expression " &
              "functions are expanded";
         when Callee_Not_Expression_Function =>
            return "the callee is not a plain expression function";
         when Writable_Formal =>
            return "an out or in out formal prevents pure call inlining";
         when Record_Actual_Not_Object =>
            return "a record formal requires a plain object-reference actual";
         when Branch_Budget_Exceeded =>
            return "the loop path has more independent conditionals than " &
              "the branch budget folds";
         when Translation_Error =>
            return "semantic translation raised an internal property error";
      end case;
   end Unsupported_Description;

   function Blocking_Expression (Outcome : VC_Outcome) return String is
     (To_String (Outcome.Provenance.Blocking_Expression));

   function Inline_Path (Outcome : VC_Outcome) return String is
     (To_String (Outcome.Provenance.Inline_Path));

   procedure Forget_Declared_Facts is
   begin
      Declared_Ranges.Clear;
      Type_Sorts.Clear;
   end Forget_Declared_Facts;

end Adalang_Analyzer.VC_Prover;
