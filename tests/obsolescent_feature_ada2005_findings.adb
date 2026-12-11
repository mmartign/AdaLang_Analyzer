pragma Ada_2005;
--  The restriction identifiers of RM J.13, the conversion functions of
--  Ada.Characters.Handling of RM J.14 (here through a use clause) and
--  Suppress with On, in a source of Ada 2005, which made them obsolescent:
--  four Obsolescent_Feature findings (none in a source of Ada 95:
--  tests/obsolescent_feature_ada95_clean.adb).
pragma Restrictions (No_Unchecked_Conversion);
with Ada.Characters.Handling; use Ada.Characters.Handling;
procedure Obsolescent_Feature_Ada2005_Findings is
   Wide   : constant Wide_String := To_Wide_String ("ab");
   Narrow : constant String := To_String (Wide);
   Length : Integer := 0;
   pragma Suppress (Range_Check, On => Length);
begin
   Length := Narrow'Length;
end Obsolescent_Feature_Ada2005_Findings;
