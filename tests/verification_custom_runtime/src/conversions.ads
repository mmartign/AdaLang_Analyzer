with System;

--  A To_Pointer that is not the language's: its effects are not known.
generic
   type Object (<>) is limited private;
package Conversions is
   type Object_Pointer is access all Object;

   function To_Pointer (Value : System.Address) return Object_Pointer;
   pragma Import (C, To_Pointer, "conversions_to_pointer");
end Conversions;
