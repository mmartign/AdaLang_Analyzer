with System.Address_To_Access_Conversions;

package body Registry with SPARK_Mode is
   type Slot is record
      Count : Natural;
   end record;
   package Slot_Conv is new System.Address_To_Access_Conversions (Slot);

   Table : Natural := 0;

   function Count_Of (Addr : System.Address) return Natural is
   begin
      return Slot_Conv.To_Pointer (Addr).Count;
   end Count_Of;

   function Is_Empty (Addr : System.Address) return Boolean is
   begin
      return Table = 0 and then Count_Of (Addr) = 0;
   end Is_Empty;
end Registry;
