--  The obsolescent features of RM J.3, J.4, J.9 and J.11 in a source whose
--  edition comes from --ada-version: tests/run_legacy_editions.sh analyzes
--  it under each of the five editions. Since Ada 95: a digits constraint
--  of a floating point subtype (J.3), 'Constrained of a subtype (J.4), and
--  'Storage_Size of a task subtype, read or specified (J.9, two); since
--  Ada 2005: 'Class of an incomplete type that is not tagged (J.11):
--  0, 4, 5, 5 and 5 Obsolescent_Feature findings. A digits constraint of
--  a decimal fixed point subtype, 'Constrained and 'Storage_Size of an
--  object, 'Class of a tagged incomplete type, and 'Class of an untagged
--  one after its full declaration are not obsolescent.
procedure Obsolescent_Feature_Attributes is
   subtype Coarse is Float digits 3;
   type Money is delta 0.01 digits 10;
   subtype Small_Money is Money digits 5;

   type Node;
   type Node_Ref is access all Node'Class;
   type Node is tagged record
      Next : Node_Ref;
   end record;
   type Later_Ref is access all Node'Class;

   type Item is tagged;
   type Item_Ref is access all Item'Class;
   type Item is tagged record
      Next : Item_Ref;
   end record;

   package Keys is
      type Key (Size : Natural) is private;
   private
      type Key (Size : Natural) is record
         Text : String (1 .. Size);
      end record;
   end Keys;

   task type Worker;
   for Worker'Storage_Size use 4096;

   One       : Worker;
   Fixed     : constant Boolean := Keys.Key'Constrained;
   Held      : Keys.Key (3);
   Is_Held   : constant Boolean := Held'Constrained;
   Reserved  : constant Integer := Worker'Storage_Size;
   Used      : constant Integer := One'Storage_Size;
   Sample    : Coarse := 0.0;
   Pay       : Small_Money := 0.0;
   Link      : Node_Ref := null;
   Other     : Item_Ref := null;

   task body Worker is
   begin
      null;
   end Worker;
begin
   null;
end Obsolescent_Feature_Attributes;
