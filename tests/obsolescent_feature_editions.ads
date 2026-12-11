--  The obsolescent features of RM J.13, J.14 and J.15 in a source whose
--  edition comes from --ada-version: tests/run_legacy_editions.sh analyzes
--  it under each of the five editions. Ada 2005 made obsolescent the
--  restriction identifiers of J.13 (two here) and the conversion functions
--  of Ada.Characters.Handling of J.14 (two calls), Ada 2012 the pragmas of
--  J.15.1 .. J.15.13 for their aspects (four), Ada 2022 those of J.15.14
--  and J.15.15 (one): 0, 0, 4, 8 and 9 Obsolescent_Feature findings.
pragma Restrictions (No_Unchecked_Conversion, No_Asynchronous_Control);
with Ada.Characters.Conversions;
with Ada.Characters.Handling;
with Ada.Strings.Unbounded;
package Obsolescent_Feature_Editions is
   pragma Elaborate_Body;
   type Shape (Round : Boolean := False) is record
      case Round is
         when True =>
            Radius : Integer;
         when False =>
            Side : Float;
      end case;
   end record;
   pragma Unchecked_Union (Shape);
   type Bits is array (1 .. 8) of Boolean;
   pragma Pack (Bits);
   Count : Integer := 0;
   pragma Volatile (Count);
   procedure Step;
   pragma Inline (Step);
   Wide   : constant Wide_String :=
     Ada.Characters.Handling.To_Wide_String ("ab");
   Narrow : constant String := Ada.Characters.Handling.To_String (Wide);
   --  The function of Ada.Characters.Conversions is the one to use, and
   --  To_String of Ada.Strings.Unbounded is another function.
   Same   : constant String := Ada.Characters.Conversions.To_String (Wide);
   Text   : constant String :=
     Ada.Strings.Unbounded.To_String
       (Ada.Strings.Unbounded.To_Unbounded_String ("ab"));
end Obsolescent_Feature_Editions;
