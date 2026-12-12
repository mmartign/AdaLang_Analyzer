--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Hash;
with Interfaces;

with Adalang_Analyzer.Ada_Text;
with Adalang_Analyzer.Config;
with Adalang_Analyzer.Text_Utils;

package body Adalang_Analyzer.Proof_Obligations is

   package Obligation_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Obligation);

   Obligations : Obligation_Vectors.Vector;

   --  Where each obligation is in Obligations, by its identifier: an
   --  obligation is looked up every time a verdict on it is recorded, and
   --  a unit of generated code has tens of thousands of them.
   package Index_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Positive,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");
   Index_Of : Index_Maps.Map;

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
      Configuration_Id   : String := "") return Obligation
   is
   begin
      if Stable_Id = "" then
         raise Constraint_Error with "proof obligation ID must not be empty";
      end if;

      return
        (Stable_Id          => To_Unbounded_String (Stable_Id),
         Kind               => Kind,
         Location           =>
           (Filename => To_Unbounded_String (Filename),
            Line     => Line,
            Column   => Column),
         Status             => Status,
         Method             => Method,
         Operation          => To_Unbounded_String (Operation),
         Assumptions        => To_Unbounded_String (Assumptions),
         Abstract_State     => To_Unbounded_String (Abstract_State),
         Explanation        => To_Unbounded_String (Explanation),
         Imprecision_Source => To_Unbounded_String (Imprecision_Source),
         Reason_Code        => To_Unbounded_String (Reason_Code),
         Blocking_Expression => To_Unbounded_String (Blocking_Expression),
         Inline_Path        => To_Unbounded_String (Inline_Path),
         Configuration_Id   => To_Unbounded_String (Configuration_Id),
         Subject            => No_Source_Position);
   end Create;

   function Kind_Name (Kind : Obligation_Kind) return String is
   begin
      case Kind is
         when Division_By_Zero_Check =>
            return "division-by-zero";
         when Integer_Overflow_Check =>
            return "integer-overflow";
         when Range_Check =>
            return "range-check";
         when Index_Check =>
            return "index-check";
         when Length_Check =>
            return "length-check";
         when Discriminant_Check =>
            return "discriminant-check";
         when Predicate_Check =>
            return "predicate-check";
         when Pointer_Dereference_Check =>
            return "pointer-dereference";
         when Resource_Leak_Check =>
            return "resource-leak";
         when Non_Aliasing_Check =>
            return "non-aliasing";
         when Initialization_Check =>
            return "initialization-check";
         when Assertion_Check =>
            return "assertion";
         when Precondition_Check =>
            return "precondition";
         when Postcondition_Check =>
            return "postcondition";
         when Loop_Invariant_Initialization =>
            return "loop-invariant-initialization";
         when Loop_Invariant_Preservation =>
            return "loop-invariant-preservation";
         when Loop_Variant_Check =>
            return "loop-variant";
         when Termination_Check =>
            return "termination";
         when Data_Dependencies_Check =>
            return "data-dependencies";
         when Flow_Dependencies_Check =>
            return "flow-dependencies";
      end case;
   end Kind_Name;

   function Status_Name (Status : Obligation_Status) return String is
   begin
      case Status is
         when Proved_Safe =>
            return "proved-safe";
         when Definite_Error =>
            return "definite-error";
         when Unproved =>
            return "unproved";
         when Unreachable =>
            return "unreachable";
         when Unsupported =>
            return "unsupported";
      end case;
   end Status_Name;

   function Method_Name (Method : Analysis_Method) return String is
   begin
      case Method is
         when No_Analysis =>
            return "none";
         when Static_Evaluation =>
            return "static-evaluation";
         when Flow_Analysis =>
            return "flow-analysis";
         when Abstract_Interpretation =>
            return "abstract-interpretation";
         when Contract_Transfer =>
            return "contract-transfer";
         when External_Prover =>
            return "external-prover";
      end case;
   end Method_Name;

   function Scope_Description return String is
   begin
      if Adalang_Analyzer.Config.Verification_Mode then
         return
           "bounded scalar verification; unsupported boundaries are explicit";
      else
         return "enumerated outcomes in current analysis scope; not exhaustive";
      end if;
   end Scope_Description;

   --  Filename as the reports show it: relative to the current directory
   --  when it is in it, with '/' separators. Libadalang gives an absolute
   --  name, which would make an identifier depend on where the sources are.
   function Normalized_Path (Filename : String) return String
     renames Text_Utils.Report_Path;

   function Hex_Digit (Value : Interfaces.Unsigned_64) return Character is
      Hex_Chars : constant String := "0123456789abcdef";
   begin
      return Hex_Chars (Natural (Value) + 1);
   end Hex_Digit;

   function Hash_64 (Value : String) return String is
      use type Interfaces.Unsigned_64;

      Hash   : Interfaces.Unsigned_64 := 16#CBF29CE484222325#;
      Prime  : constant Interfaces.Unsigned_64 := 16#100000001B3#;
      Result : String (1 .. 16);
      Work   : Interfaces.Unsigned_64;
   begin
      for C of Value loop
         Hash := (Hash xor Interfaces.Unsigned_64 (Character'Pos (C))) * Prime;
      end loop;

      Work := Hash;
      for Index in reverse Result'Range loop
         Result (Index) := Hex_Digit (Work and 16#F#);
         Work := Interfaces.Shift_Right (Work, 4);
      end loop;
      return Result;
   end Hash_64;

   --  The file Node is written in. That is not always the unit being
   --  verified: the contract of a subprogram is in its specification, and
   --  is evaluated while its body is.
   function Source_Of
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class) return String
   is (if Libadalang.Analysis.Is_Null (Node) then Unit.Get_Filename
       else Node.Unit.Get_Filename);

   function Stable_Id_For
     (Unit      : Libadalang.Analysis.Analysis_Unit;
      Node      : Libadalang.Analysis.Ada_Node'Class;
      Kind      : Obligation_Kind;
      Operation : String := "") return String
   is
      Separator : constant Character := Character'Val (0);
      Key       : constant String :=
        Normalized_Path (Source_Of (Unit, Node)) & Separator &
        Kind_Name (Kind) & Separator &
        Natural'Image (Natural (Node.Sloc_Range.Start_Line)) & ":" &
        Natural'Image (Natural (Node.Sloc_Range.Start_Column)) & ":" &
        Natural'Image (Natural (Node.Sloc_Range.End_Line)) & ":" &
        Natural'Image (Natural (Node.Sloc_Range.End_Column)) & Separator &
        (if Operation = ""
         then Adalang_Analyzer.Ada_Text.Node_Text (Node)
         else Operation);
   begin
      return "proof/v2/" & Hash_64 (Key);
   end Stable_Id_For;

   function Merge_Of
     (Existing_Kind   : Obligation_Kind;
      Existing_Status : Obligation_Status;
      Kind            : Obligation_Kind;
      Status          : Obligation_Status;
      Final           : Boolean) return Merge_Action
   is
      function Replaces
        (Old_Status, New_Status : Obligation_Status) return Boolean
      is
      begin
         case Old_Status is
            when Unproved =>
               return New_Status /= Unproved;
            when Unreachable =>
               return New_Status not in Unproved | Unreachable;
            when Unsupported =>
               return New_Status = Definite_Error;
            when Proved_Safe =>
               return New_Status in Unreachable | Unsupported;
            when Definite_Error =>
               return New_Status = Unreachable;
         end case;
      end Replaces;
   begin
      if Existing_Kind /= Kind then
         return Conflicting_Kind;
      elsif Final then
         return Replace;
      elsif Existing_Status = Status then
         return Keep;
      elsif (Existing_Status = Proved_Safe and then Status = Definite_Error)
        or else
          (Existing_Status = Definite_Error and then Status = Proved_Safe)
      then
         return Contradictory;
      elsif Replaces (Existing_Status, Status) then
         return Replace;
      else
         return Keep;
      end if;
   end Merge_Of;

   Saved_Obligations : Obligation_Vectors.Vector;
   Saved_Index_Of    : Index_Maps.Map;
   Capturing         : Boolean := False;

   --  Whether what Register_At, Set_Subject and Set_Position are given is
   --  recorded for --jobs, and not registered.
   function Recorded return Boolean is
     (Job_Records.Recording and then not Capturing);

   --  Register_At, Set_Subject and Set_Position given what they compute
   --  from their nodes: also how the obligations a worker of --jobs
   --  recorded are registered (Replay).
   procedure Register_Values (Item : Obligation; Final : Boolean);
   procedure Set_Subject_Values (Stable_Id : String; Subject : Source_Position);
   procedure Set_Position_Values
     (Stable_Id : String; Place : Langkit_Support.Slocs.Source_Location);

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
      Final              : Boolean := False)
   is
      Operation_Text : constant String :=
        (if Operation = ""
         then Adalang_Analyzer.Ada_Text.Node_Text (Node)
         else Operation);
      Id             : constant String :=
        Stable_Id_For (Unit, Node, Kind, Operation_Text);
      Filename       : constant String := Source_Of (Unit, Node);
      Line           : constant Natural := Natural (Node.Sloc_Range.Start_Line);
      Column         : constant Natural :=
        Natural (Node.Sloc_Range.Start_Column);
      Why            : constant String := Config.Without_Memo_Marks (Explanation);
      Imprecision    : constant String :=
        Config.Without_Memo_Marks (Imprecision_Source);
   begin
      if Recorded then
         declare
            use Job_Records;
         begin
            Add
              (Job_Records.Obligation,
               Texts   =>
                 (+Id, +Filename, +Operation_Text, +Assumptions,
                  +Abstract_State, +Why, +Imprecision,
                  +Reason_Code, +Blocking_Expression, +Inline_Path,
                  +Configuration_Id),
               Numbers =>
                 (Obligation_Kind'Pos (Kind), Obligation_Status'Pos (Status),
                  Analysis_Method'Pos (Method), Long_Long_Integer (Line),
                  Long_Long_Integer (Column), Boolean'Pos (Final)));
         end;
         return;
      end if;

      Register_Values
        (Create
           (Stable_Id           => Id,
            Kind                => Kind,
            Status              => Status,
            Method              => Method,
            Filename            => Filename,
            Line                => Line,
            Column              => Column,
            Operation           => Operation_Text,
            Assumptions         => Assumptions,
            Abstract_State      => Abstract_State,
            Explanation         => Why,
            Imprecision_Source  => Imprecision,
            Reason_Code         => Reason_Code,
            Blocking_Expression => Blocking_Expression,
            Inline_Path         => Inline_Path,
            Configuration_Id    => Configuration_Id),
         Final);
   end Register_At;

   procedure Register_Values (Item : Obligation; Final : Boolean) is
      Stable_Id : constant String := To_String (Item.Stable_Id);
      Existing  : constant Natural := Find (Stable_Id);
   begin
      if Existing /= 0 then
         declare
            Known  : constant Obligation := Element (Existing);
            Action : constant Merge_Action :=
              Merge_Of (Known.Kind, Known.Status, Item.Kind, Item.Status,
                        Final);
         begin
            if Action = Conflicting_Kind then
               raise Constraint_Error with
                 "conflicting kind for proof obligation ID: " & Stable_Id;
            elsif Action = Contradictory then
               raise Constraint_Error with
                 "contradictory proof results for obligation ID: " &
                 Stable_Id;
            elsif Action = Replace then
               Update_Result
                 (Stable_Id           => Stable_Id,
                  Status              => Item.Status,
                  Method              => Item.Method,
                  Abstract_State      => To_String (Item.Abstract_State),
                  Explanation         => To_String (Item.Explanation),
                  Imprecision_Source  => To_String (Item.Imprecision_Source),
                  Reason_Code         => To_String (Item.Reason_Code),
                  Blocking_Expression => To_String (Item.Blocking_Expression),
                  Inline_Path         => To_String (Item.Inline_Path));
            end if;
            return;
         end;
      end if;

      Register (Item);
   end Register_Values;

   procedure Reset is
   begin
      Obligations.Clear;
      Index_Of.Clear;
   end Reset;

   procedure Begin_Capture is
   begin
      if Capturing then
         raise Program_Error with "proof obligation captures do not nest";
      end if;
      Obligation_Vectors.Move (Target => Saved_Obligations, Source => Obligations);
      Index_Maps.Move (Target => Saved_Index_Of, Source => Index_Of);
      Capturing := True;
   end Begin_Capture;

   procedure End_Capture is
   begin
      if Capturing then
         Obligation_Vectors.Move (Target => Obligations, Source => Saved_Obligations);
         Index_Maps.Move (Target => Index_Of, Source => Saved_Index_Of);
         Capturing := False;
      end if;
   end End_Capture;

   function Find (Stable_Id : String) return Natural is
      Position : constant Index_Maps.Cursor := Index_Of.Find (Stable_Id);
   begin
      return (if Index_Maps.Has_Element (Position)
              then Index_Maps.Element (Position) else 0);
   end Find;

   procedure Register (Item : Obligation) is
      Id : constant String := To_String (Item.Stable_Id);
   begin
      if Id = "" then
         raise Constraint_Error with "proof obligation ID must not be empty";
      elsif Find (Id) /= 0 then
         raise Constraint_Error with
           "duplicate proof obligation ID: " & Id;
      end if;

      Obligations.Append (Item);
      Index_Of.Insert (Id, Obligations.Last_Index);
   end Register;

   function Count return Natural is
     (Natural (Obligations.Length));

   function Count (Status : Obligation_Status) return Natural is
      Result : Natural := 0;
   begin
      for Item of Obligations loop
         if Item.Status = Status then
            Result := Result + 1;
         end if;
      end loop;
      return Result;
   end Count;

   function Element (Index : Positive) return Obligation is
   begin
      return Obligations.Element (Index);
   end Element;

   procedure Update_Result
     (Stable_Id          : String;
      Status             : Obligation_Status;
      Method             : Analysis_Method;
      Abstract_State     : String := "";
      Explanation        : String := "";
      Imprecision_Source : String := "";
      Reason_Code        : String := "";
      Blocking_Expression : String := "";
      Inline_Path        : String := "")
   is
      Index : constant Natural := Find (Stable_Id);
      Item  : Obligation;
   begin
      if Index = 0 then
         raise Constraint_Error with
           "unknown proof obligation ID: " & Stable_Id;
      end if;

      Item := Obligations.Element (Index);
      Item.Status := Status;
      Item.Method := Method;
      Item.Abstract_State := To_Unbounded_String (Abstract_State);
      Item.Explanation := To_Unbounded_String (Explanation);
      Item.Imprecision_Source := To_Unbounded_String (Imprecision_Source);
      Item.Reason_Code := To_Unbounded_String (Reason_Code);
      Item.Blocking_Expression := To_Unbounded_String (Blocking_Expression);
      Item.Inline_Path := To_Unbounded_String (Inline_Path);
      Obligations.Replace_Element (Index, Item);
   end Update_Result;

   procedure Set_Subject
     (Unit    : Libadalang.Analysis.Analysis_Unit;
      Node    : Libadalang.Analysis.Ada_Node'Class;
      Kind    : Obligation_Kind;
      Subject : Libadalang.Analysis.Ada_Node'Class;
      Operation : String := "")
   is
   begin
      if Libadalang.Analysis.Is_Null (Subject) then
         return;
      end if;

      declare
         Id       : constant String :=
           Stable_Id_For (Unit, Node, Kind, Operation);
         Filename : constant String := Subject.Unit.Get_Filename;
         Line     : constant Natural :=
           Natural (Subject.Sloc_Range.Start_Line);
         Column   : constant Natural :=
           Natural (Subject.Sloc_Range.Start_Column);
      begin
         if Recorded then
            declare
               use Job_Records;
            begin
               Add
                 (Obligation_Subject,
                  Texts   => (+Id, +Filename, others => <>),
                  Numbers =>
                    (Long_Long_Integer (Line), Long_Long_Integer (Column),
                     others => 0));
            end;
         else
            Set_Subject_Values
              (Id,
               (Filename => To_Unbounded_String (Filename),
                Line     => Line,
                Column   => Column));
         end if;
      end;
   end Set_Subject;

   procedure Set_Subject_Values (Stable_Id : String; Subject : Source_Position)
   is
      Index : constant Natural := Find (Stable_Id);
      Item  : Obligation;
   begin
      if Index /= 0 then
         Item := Obligations.Element (Index);
         Item.Subject := Subject;
         Obligations.Replace_Element (Index, Item);
      end if;
   end Set_Subject_Values;

   procedure Set_Position
     (Unit   : Libadalang.Analysis.Analysis_Unit;
      Node   : Libadalang.Analysis.Ada_Node'Class;
      Kind   : Obligation_Kind;
      Place  : Langkit_Support.Slocs.Source_Location)
   is
      Id : constant String := Stable_Id_For (Unit, Node, Kind);
   begin
      if Recorded then
         declare
            use Job_Records;
         begin
            Add
              (Obligation_Position,
               Texts   => (+Id, others => <>),
               Numbers =>
                 (Long_Long_Integer (Place.Line),
                  Long_Long_Integer (Place.Column), others => 0));
         end;
      else
         Set_Position_Values (Id, Place);
      end if;
   end Set_Position;

   procedure Set_Position_Values
     (Stable_Id : String; Place : Langkit_Support.Slocs.Source_Location)
   is
      Index : constant Natural := Find (Stable_Id);
      Item  : Obligation;
   begin
      if Index /= 0 then
         Item := Obligations.Element (Index);
         Item.Location.Line := Natural (Place.Line);
         Item.Location.Column := Natural (Place.Column);
         Obligations.Replace_Element (Index, Item);
      end if;
   end Set_Position_Values;

   procedure Replay (Item : Job_Records.Job_Entry) is
      function Text (Index : Positive) return String is
        (Job_Records.Text (Item, Index));
   begin
      case Item.Kind is
         when Job_Records.Obligation =>
            Register_Values
              (Create
                 (Stable_Id           => Text (1),
                  Kind                => Obligation_Kind'Val (Item.Numbers (1)),
                  Status              =>
                    Obligation_Status'Val (Item.Numbers (2)),
                  Method              => Analysis_Method'Val (Item.Numbers (3)),
                  Filename            => Text (2),
                  Line                => Natural (Item.Numbers (4)),
                  Column              => Natural (Item.Numbers (5)),
                  Operation           => Text (3),
                  Assumptions         => Text (4),
                  Abstract_State      => Text (5),
                  Explanation         => Text (6),
                  Imprecision_Source  => Text (7),
                  Reason_Code         => Text (8),
                  Blocking_Expression => Text (9),
                  Inline_Path         => Text (10),
                  Configuration_Id    => Text (11)),
               Final => Item.Numbers (6) = 1);
         when Job_Records.Obligation_Subject =>
            Set_Subject_Values
              (Text (1),
               (Filename => Item.Texts (2),
                Line     => Natural (Item.Numbers (1)),
                Column   => Natural (Item.Numbers (2))));
         when Job_Records.Obligation_Position =>
            Set_Position_Values
              (Text (1),
               (Line   => Langkit_Support.Slocs.Line_Number (Item.Numbers (1)),
                Column =>
                  Langkit_Support.Slocs.Column_Number (Item.Numbers (2))));
         when others =>
            raise Program_Error with "not an entry of proof obligations";
      end case;
   end Replay;

end Adalang_Analyzer.Proof_Obligations;
