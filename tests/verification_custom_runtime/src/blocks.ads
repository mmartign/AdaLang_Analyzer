with System;

package Blocks is
   type Header is record
      Magic : Integer;
   end record;
   type Header_Access is access all Header;

   --  Count is set before a call of To_Pointer and read after it, in a
   --  subprogram that takes an address (Ironclad's drivers, FP-202).
   procedure Map
     (Buffer : Header_Access; Count : out Integer; Item : out Header_Access);

   --  The same with a To_Pointer that is not the language's (Conversions).
   procedure Map_Other
     (Buffer : Header_Access; Count : out Integer; Item : out Header_Access);

   --  The same with To_Address.
   procedure Locate
     (Item : Header_Access; Count : out Integer; Same : out Boolean);

   --  Local is written through the access value To_Pointer gives for its
   --  address.
   procedure Overwrite (Value : out Integer);
end Blocks;
