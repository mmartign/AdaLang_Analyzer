--  The run-time library's System.Address_To_Access_Conversions as a
--  kernel's own run-time declares it (Ironclad's source/rts/s-atacco.ads):
--  no Global aspect on To_Pointer or To_Address (FP-202). See
--  run_verification.sh.
generic
   type Object (<>) is limited private;
package System.Address_To_Access_Conversions is
   pragma Preelaborate;

   type Object_Pointer is access all Object
     with Size => Standard'Address_Size;

   function To_Pointer (Value : Address) return Object_Pointer;
   function To_Address (Value : Object_Pointer) return Address;

   pragma Import (Intrinsic, To_Pointer);
   pragma Import (Intrinsic, To_Address);
end System.Address_To_Access_Conversions;
