with System;

procedure Precision_Wrong_Parameter_Mode_Address_Index_Finding is
   type Buffer is array (1 .. 8) of aliased Integer;

   procedure Clear (Pointer : System.Address);
   pragma Import (Intrinsic, Clear, "__atomic_clear");

   --  Slot is only an index: the address taken is that of a component of
   --  Data, not of Slot.
   procedure Release (Data : aliased in out Buffer; Slot : in out Positive)
   is
   begin
      Clear (Data (Slot)'Address);
   end Release;

   Data : Buffer := [others => 0];
   Slot : Positive := 1;
begin
   Release (Data, Slot);
end Precision_Wrong_Parameter_Mode_Address_Index_Finding;
