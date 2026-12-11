pragma Ada_95;
--  The restriction identifiers of RM J.13, the conversion functions of
--  Ada.Characters.Handling of RM J.14 and Suppress with On, in a source of
--  Ada 95, which defines them: no Obsolescent_Feature finding (Ada 2005
--  made them obsolescent: tests/obsolescent_feature_ada2005_findings.adb).
pragma Restrictions (No_Unchecked_Conversion);
with Ada.Characters.Handling; use Ada.Characters.Handling;
procedure Obsolescent_Feature_Ada95_Clean is
   Wide   : constant Wide_String := To_Wide_String ("ab");
   Narrow : constant String := To_String (Wide);
   Length : Integer := 0;
   pragma Suppress (Range_Check, On => Length);
begin
   Length := Narrow'Length;
end Obsolescent_Feature_Ada95_Clean;
