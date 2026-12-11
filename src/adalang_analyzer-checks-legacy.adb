--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Langkit_Support.Slocs;
with Langkit_Support.Text;
with Libadalang.Common;

with Adalang_Analyzer.Ada_Text; use Adalang_Analyzer.Ada_Text;
with Adalang_Analyzer.Checks.Policy_Support;
use Adalang_Analyzer.Checks.Policy_Support;
with Adalang_Analyzer.Language_Versions;
with Adalang_Analyzer.Rules;    use Adalang_Analyzer.Rules;

package body Adalang_Analyzer.Checks.Legacy is

   use type Libadalang.Analysis.Analysis_Unit;
   use type Libadalang.Common.Ada_Node_Kind_Type;
   use type Langkit_Support.Slocs.Line_Number;
   use type Langkit_Support.Slocs.Column_Number;
   use type Language_Versions.Ada_Version;

   function Is_Null (Item : Libadalang.Analysis.Ada_Node'Class) return Boolean
     renames Libadalang.Analysis.Is_Null;

   --  The unit of Ada 95 that the Ada 83 library unit Name (lower case)
   --  is a renaming of (RM J.1), or "".
   function Ada_95_Unit (Name : String) return String is
     (if Name = "text_io" then "Ada.Text_IO"
      elsif Name = "sequential_io" then "Ada.Sequential_IO"
      elsif Name = "direct_io" then "Ada.Direct_IO"
      elsif Name = "io_exceptions" then "Ada.IO_Exceptions"
      elsif Name = "calendar" then "Ada.Calendar"
      elsif Name = "unchecked_conversion" then "Ada.Unchecked_Conversion"
      elsif Name = "unchecked_deallocation" then "Ada.Unchecked_Deallocation"
      elsif Name = "machine_code" then "System.Machine_Code"
      else "");

   --  The unit that No_Dependence names in place of the restriction
   --  identifier Name (lower case) of RM J.13, obsolescent since Ada 2005,
   --  or "".
   function Dependence_Unit (Name : String) return String is
     (if Name = "no_asynchronous_control" then "Ada.Asynchronous_Task_Control"
      elsif Name = "no_unchecked_conversion" then "Ada.Unchecked_Conversion"
      elsif Name = "no_unchecked_deallocation"
      then "Ada.Unchecked_Deallocation"
      else "");

   --  True when Name (lower case) is one of the functions of
   --  Ada.Characters.Handling that RM J.14 makes obsolescent since
   --  Ada 2005, for those of Ada.Characters.Conversions.
   function Is_Handling_Conversion (Name : String) return Boolean is
     (Name in "is_character" | "is_string" | "to_character" | "to_string"
            | "to_wide_character" | "to_wide_string");

   --  The subclause of RM J.15 that makes the pragma Name (lower case)
   --  obsolescent, for the aspect of the same name, or "": J.15.1 ..
   --  J.15.13 since Ada 2012, J.15.14 (elaboration control) and J.15.15
   --  (distribution) since Ada 2022.
   function Aspect_Pragma_Clause (Name : String) return String is
     (if Name = "inline" then "J.15.1"
      elsif Name = "no_return" then "J.15.2"
      elsif Name = "pack" then "J.15.3"
      elsif Name = "storage_size" then "J.15.4"
      elsif Name in "import" | "export" | "convention" then "J.15.5"
      elsif Name = "unchecked_union" then "J.15.6"
      elsif Name in "interrupt_handler" | "attach_handler" then "J.15.7"
      elsif Name in "atomic" | "volatile" | "independent"
                  | "atomic_components" | "volatile_components"
                  | "independent_components"
      then "J.15.8"
      elsif Name = "cpu" then "J.15.9"
      elsif Name = "dispatching_domain" then "J.15.10"
      elsif Name in "priority" | "interrupt_priority" then "J.15.11"
      elsif Name = "relative_deadline" then "J.15.12"
      elsif Name = "asynchronous" then "J.15.13"
      elsif Name in "preelaborate" | "preelaborable_initialization" | "pure"
                  | "elaborate_body"
      then "J.15.14"
      elsif Name in "shared_passive" | "remote_types"
                  | "remote_call_interface" | "all_calls_remote"
      then "J.15.15"
      else "");

   --  The edition whose Annex J has the subclause Clause of J.15.
   function Aspect_Pragma_Edition
     (Clause : String) return Language_Versions.Ada_Version is
     (if Clause in "J.15.14" | "J.15.15" then Language_Versions.Ada_2022
      else Language_Versions.Ada_2012);

   --  The edition of the source of Node.
   function Edition_Of
     (Node : Libadalang.Analysis.Ada_Node'Class)
      return Language_Versions.Ada_Version is
     (Language_Versions.Version_Of (Node.Unit.Get_Filename));

   --  True when Name denotes the declaration whose canonical fully
   --  qualified name is Full_Name; False when it cannot be resolved.
   function Denotes_Exactly
     (Name : Libadalang.Analysis.Ada_Node'Class; Full_Name : String)
      return Boolean
   is
      Decl : constant Libadalang.Analysis.Ada_Node := Referenced (Name);
   begin
      return not Is_Null (Decl)
        and then Decl.Kind in Libadalang.Common.Ada_Basic_Decl
        and then Langkit_Support.Text.To_UTF8
                   (Decl.As_Basic_Decl.P_Canonical_Fully_Qualified_Name)
                 = Full_Name;
   exception
      when others =>
         return False;
   end Denotes_Exactly;

   --  True when Left starts before Right in the same unit.
   function Before
     (Left, Right : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      L : constant Langkit_Support.Slocs.Source_Location_Range :=
        Left.Sloc_Range;
      R : constant Langkit_Support.Slocs.Source_Location_Range :=
        Right.Sloc_Range;
   begin
      return Left.Unit = Right.Unit
        and then (L.Start_Line < R.Start_Line
                  or else (L.Start_Line = R.Start_Line
                           and then L.Start_Column < R.Start_Column));
   end Before;

   --  The type declaration Name denotes, or a null node.
   function Denoted_Type
     (Name : Libadalang.Analysis.Ada_Node'Class)
      return Libadalang.Analysis.Base_Type_Decl
   is
      Decl : constant Libadalang.Analysis.Ada_Node := Referenced (Name);
   begin
      if not Is_Null (Decl)
        and then Decl.Kind in Libadalang.Common.Ada_Base_Type_Decl
      then
         return Decl.As_Base_Type_Decl;
      end if;
      return Libadalang.Analysis.No_Base_Type_Decl;
   exception
      when others =>
         return Libadalang.Analysis.No_Base_Type_Decl;
   end Denoted_Type;

   --  True when Name denotes a task type or a subtype of one.
   function Denotes_Task_Subtype
     (Name : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Decl : constant Libadalang.Analysis.Base_Type_Decl :=
        Denoted_Type (Name);
   begin
      return not Is_Null (Decl)
        and then Decl.P_Canonical_Type.Kind in
                   Libadalang.Common.Ada_Task_Type_Decl_Range;
   exception
      when others =>
         return False;
   end Denotes_Task_Subtype;

   --  True when Name, the prefix of an attribute Class, denotes the type
   --  of an incomplete declaration that is not tagged (type T;): the
   --  declaration itself, or the full one where its full view is not
   --  seen.
   function Denotes_Untagged_Incomplete
     (Name : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
      Decl : constant Libadalang.Analysis.Base_Type_Decl :=
        Denoted_Type (Name);
   begin
      if Is_Null (Decl) then
         return False;
      elsif Decl.Kind = Libadalang.Common.Ada_Incomplete_Type_Decl then
         return True;
      end if;
      declare
         Previous : constant Libadalang.Analysis.Base_Type_Decl :=
           Decl.P_Previous_Part (Go_To_Incomplete => True);
      begin
         --  The full view is seen after the full declaration in its unit,
         --  and in a unit that has neither declaration (one that depends on
         --  the specification that has both). It is not seen before the
         --  full declaration, nor in the unit of the incomplete one when the
         --  full one is in another (in the body, for one in a private part).
         return not Is_Null (Previous)
           and then Previous.Kind = Libadalang.Common.Ada_Incomplete_Type_Decl
           and then
             (if Name.Unit = Decl.Unit then Before (Name, Decl)
              else Name.Unit = Previous.Unit);
      end;
   exception
      when others =>
         return False;
   end Denotes_Untagged_Incomplete;

   --  True when Constraint, a digits constraint, constrains a floating
   --  point subtype (not a decimal fixed point one).
   function Constrains_Float
     (Constraint : Libadalang.Analysis.Ada_Node'Class) return Boolean
   is
   begin
      if Is_Null (Constraint.Parent)
        or else Constraint.Parent.Kind /=
                Libadalang.Common.Ada_Subtype_Indication
      then
         return False;
      end if;
      declare
         Mark : constant Libadalang.Analysis.Base_Type_Decl :=
           Constraint.Parent.As_Subtype_Indication.P_Designated_Type_Decl;
      begin
         return not Is_Null (Mark) and then Mark.P_Is_Float_Type;
      end;
   exception
      when others =>
         return False;
   end Constrains_Float;

   --  True when Name denotes the declaration of Standard whose fully
   --  qualified name is Full_Name, or cannot be resolved: a declaration of
   --  the same name in the program is not the obsolescent one.
   function Denotes_Standard
     (Name : Libadalang.Analysis.Ada_Node'Class; Full_Name : String)
      return Boolean
   is
      Decl : constant Libadalang.Analysis.Ada_Node := Referenced (Name);
   begin
      return Is_Null (Decl)
        or else Decl.Kind not in Libadalang.Common.Ada_Basic_Decl
        or else Langkit_Support.Text.To_UTF8
                  (Decl.As_Basic_Decl.P_Canonical_Fully_Qualified_Name)
                = Full_Name;
   exception
      when others =>
         return True;
   end Denotes_Standard;

   procedure Analyze_With_Clause
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class)
   is
      Names : constant Libadalang.Analysis.Name_List :=
        Node.As_With_Clause.F_Packages;
   begin
      for Index in 1 .. Names.Children_Count loop
         declare
            Item        : constant Libadalang.Analysis.Ada_Node :=
              Names.Child (Index);
            Replacement : constant String :=
              Ada_95_Unit (Canonical_Text (Item));
         begin
            if Replacement /= "" then
               Report_Finding
                 (Unit, Item, Obsolescent_Feature,
                  "Ada 83 name " & Node_Text (Item) & " of " & Replacement
                  & " (RM J.1)");
            end if;
         end;
      end loop;
   end Analyze_With_Clause;

   procedure Analyze_Identifier
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class)
   is
   begin
      if Canonical_Text (Node) = "numeric_error"
        and then Node.Parent.Kind /= Libadalang.Common.Ada_Defining_Name
        and then Denotes_Standard (Node, "standard.numeric_error")
      then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "Numeric_Error, a renaming of Constraint_Error since Ada 95"
            & " (RM J.6)");
      elsif Is_Handling_Conversion (Canonical_Text (Node))
        and then Node.Parent.Kind /= Libadalang.Common.Ada_Defining_Name
        and then Edition_Of (Node) >= Language_Versions.Ada_2005
        and then Denotes_Exactly
                   (Node, "ada.characters.handling." & Canonical_Text (Node))
      then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "Ada.Characters.Handling." & Node_Text (Node)
            & ", obsolescent since Ada 2005; use Ada.Characters.Conversions."
            & Node_Text (Node) & " (RM J.14)");
      end if;
   end Analyze_Identifier;

   procedure Analyze_Dotted_Name
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class)
   is
      Prefix : constant Libadalang.Analysis.Name :=
        Node.As_Dotted_Name.F_Prefix;
   begin
      if Canonical_Text (Prefix) in "ascii" | "standard.ascii"
        and then Denotes_Standard (Prefix, "standard.ascii")
      then
         Report_Finding
           (Unit, Prefix, Obsolescent_Feature,
            "package ASCII; use Ada.Characters.Latin_1 (RM J.5)");
      end if;
   end Analyze_Dotted_Name;

   procedure Analyze_Pragma
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class)
   is
      Item : constant Libadalang.Analysis.Pragma_Node := Node.As_Pragma_Node;
      Name : constant String := Canonical_Text (Item.F_Id);
   begin
      if Aspect_Pragma_Clause (Name) /= ""
        and then Edition_Of (Node) >=
                 Aspect_Pragma_Edition (Aspect_Pragma_Clause (Name))
      then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "pragma " & Node_Text (Item.F_Id) & ", obsolescent since Ada "
            & Language_Versions.Image
                (Aspect_Pragma_Edition (Aspect_Pragma_Clause (Name)))
            & "; use the " & Node_Text (Item.F_Id) & " aspect (RM "
            & Aspect_Pragma_Clause (Name) & ")");
      elsif Name = "restrictions"
        and then Edition_Of (Node) >= Language_Versions.Ada_2005
      then
         declare
            Args : constant Libadalang.Analysis.Base_Assoc_List :=
              Item.F_Args;
         begin
            for Index in 1 .. Args.Children_Count loop
               declare
                  Arg : constant Libadalang.Analysis.Ada_Node :=
                    Args.Child (Index);
               begin
                  if Arg.Kind = Libadalang.Common.Ada_Pragma_Argument_Assoc
                    and then Is_Null (Arg.As_Pragma_Argument_Assoc.F_Name)
                    and then Dependence_Unit
                               (Canonical_Text
                                  (Arg.As_Pragma_Argument_Assoc.F_Expr))
                             /= ""
                  then
                     Report_Finding
                       (Unit, Arg, Obsolescent_Feature,
                        "restriction "
                        & Node_Text (Arg.As_Pragma_Argument_Assoc.F_Expr)
                        & ", obsolescent since Ada 2005; use No_Dependence"
                        & " => "
                        & Dependence_Unit
                            (Canonical_Text
                               (Arg.As_Pragma_Argument_Assoc.F_Expr))
                        & " (RM J.13)");
                  end if;
               end;
            end loop;
         end;
      elsif Name = "interface"
        and then Edition_Of (Node) = Language_Versions.Ada_95
      then
         --  Ada 95 removed it; Ada 2005 took it back into Annex J.
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "Ada 83 pragma Interface, which Ada 95 removed; use pragma"
            & " Import");
      elsif Name = "interface" then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "pragma Interface, obsolescent since Ada 2005; use "
            & (if Edition_Of (Node) >= Language_Versions.Ada_2012
               then "the Import aspect" else "pragma Import")
            & " (RM J.12)");
      elsif Name = "shared" then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "Ada 83 pragma Shared; use pragma Atomic or the Atomic aspect");
      elsif Name in "memory_size" | "storage_unit" | "system_name" then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "Ada 83 pragma " & Node_Text (Item.F_Id)
            & ", which Ada 95 removed");
      elsif Name = "controlled"
        and then Language_Versions.Version_Of (Unit.Get_Filename) >=
                 Language_Versions.Ada_2012
      then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "pragma Controlled, which Ada 2012 removed");
      elsif Name in "suppress" | "unsuppress"
        --  Ada 95 defines Suppress with On (RM95 11.5); Ada 2005 moved
        --  that form to Annex J and added Unsuppress.
        and then Language_Versions.Version_Of (Unit.Get_Filename) >=
                 Language_Versions.Ada_2005
      then
         declare
            Args : constant Libadalang.Analysis.Base_Assoc_List :=
              Item.F_Args;
         begin
            for Index in 1 .. Args.Children_Count loop
               declare
                  Arg : constant Libadalang.Analysis.Ada_Node :=
                    Args.Child (Index);
               begin
                  if Arg.Kind = Libadalang.Common.Ada_Pragma_Argument_Assoc
                    and then not Is_Null
                                   (Arg.As_Pragma_Argument_Assoc.F_Name)
                    and then Canonical_Text
                               (Arg.As_Pragma_Argument_Assoc.F_Name) = "on"
                  then
                     Report_Finding
                       (Unit, Node, Obsolescent_Feature,
                        "pragma " & Node_Text (Item.F_Id)
                        & " for one entity (On =>), obsolescent since"
                        & " Ada 2005 (RM J.10)");
                     exit;
                  end if;
               end;
            end loop;
         end;
      end if;
   end Analyze_Pragma;

   procedure Analyze_Attribute
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class)
   is
      Item      : constant Libadalang.Analysis.Attribute_Ref :=
        Node.As_Attribute_Ref;
      Attribute : constant String := Canonical_Text (Item.F_Attribute);
      Prefix    : constant Libadalang.Analysis.Name := Item.F_Prefix;
      Edition   : constant Language_Versions.Ada_Version :=
        Edition_Of (Node);
   begin
      if Attribute = "constrained"
        and then not Is_Null (Denoted_Type (Prefix))
      then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            Node_Text (Prefix) & "'Constrained of a subtype, obsolescent"
            & " since Ada 95; only an object's Constrained is not (RM J.4)");
      elsif Attribute = "storage_size"
        and then Denotes_Task_Subtype (Prefix)
      then
         if not Is_Null (Node.Parent)
           and then Node.Parent.Kind =
                    Libadalang.Common.Ada_Attribute_Def_Clause
         then
            Report_Finding
              (Unit, Node, Obsolescent_Feature,
               "Storage_Size clause of the task type " & Node_Text (Prefix)
               & ", obsolescent since Ada 95; use "
               & (if Edition >= Language_Versions.Ada_2012
                  then "the Storage_Size aspect"
                  else "pragma Storage_Size")
               & " (RM J.9)");
         else
            Report_Finding
              (Unit, Node, Obsolescent_Feature,
               Node_Text (Prefix) & "'Storage_Size of a task subtype,"
               & " obsolescent since Ada 95; use the attribute of a task"
               & " object (RM J.9)");
         end if;
      elsif Attribute = "class"
        and then Edition >= Language_Versions.Ada_2005
        and then Denotes_Untagged_Incomplete (Prefix)
      then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            Node_Text (Prefix) & "'Class of an incomplete type that is not"
            & " tagged, obsolescent since Ada 2005; declare it 'type "
            & Node_Text (Prefix) & " is tagged;' (RM J.11)");
      end if;
   end Analyze_Attribute;

   procedure Analyze_Representation
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class)
   is
   begin
      if Node.Kind = Libadalang.Common.Ada_At_Clause then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "address clause 'use at'; use the Address attribute or aspect"
            & " (RM J.7)");
      elsif Node.Kind = Libadalang.Common.Ada_Record_Rep_Clause
        and then not Is_Null (Node.As_Record_Rep_Clause.F_At_Expr)
      then
         Report_Finding
           (Unit, Node.As_Record_Rep_Clause.F_At_Expr, Obsolescent_Feature,
            "alignment clause 'at mod'; use the Alignment attribute or"
            & " aspect (RM J.8)");
      elsif Node.Kind = Libadalang.Common.Ada_Delta_Constraint then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "delta constraint of a fixed point subtype (RM J.3)");
      elsif Node.Kind = Libadalang.Common.Ada_Digits_Constraint
        and then Constrains_Float (Node)
      then
         Report_Finding
           (Unit, Node, Obsolescent_Feature,
            "digits constraint of a floating point subtype, obsolescent"
            & " since Ada 95; declare a new floating point type (RM J.3)");
      end if;
   end Analyze_Representation;

   procedure Analyze_Node
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class)
   is
   begin
      if not On (Obsolescent_Feature) then
         return;
      end if;

      case Node.Kind is
         when Libadalang.Common.Ada_With_Clause =>
            Guarded (Unit, Node, True, Analyze_With_Clause'Access);
         when Libadalang.Common.Ada_Identifier =>
            Guarded (Unit, Node, True, Analyze_Identifier'Access);
         when Libadalang.Common.Ada_Dotted_Name =>
            Guarded (Unit, Node, True, Analyze_Dotted_Name'Access);
         when Libadalang.Common.Ada_Pragma_Node =>
            Guarded (Unit, Node, True, Analyze_Pragma'Access);
         when Libadalang.Common.Ada_At_Clause
            | Libadalang.Common.Ada_Record_Rep_Clause
            | Libadalang.Common.Ada_Delta_Constraint
            | Libadalang.Common.Ada_Digits_Constraint =>
            Guarded (Unit, Node, True, Analyze_Representation'Access);
         when Libadalang.Common.Ada_Attribute_Ref =>
            Guarded (Unit, Node, True, Analyze_Attribute'Access);
         when others =>
            null;  --  adalang-analyzer: ignore Null_Statement
      end case;
   end Analyze_Node;

end Adalang_Analyzer.Checks.Legacy;
