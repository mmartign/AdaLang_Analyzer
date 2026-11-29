with System;

procedure Precision_Wrong_Parameter_Mode_Address_Write_Clean is
   package Locks is
      type Lock is record
         Is_Locked : aliased Boolean := False;
         Owner     : Natural := 0;
      end record;
      procedure Release (Item : aliased in out Lock);
      procedure Hand_Over (Item : aliased in out Lock);
   end Locks;

   package body Locks is
      procedure Clear (Pointer : System.Address);
      pragma Import (Intrinsic, Clear, "__atomic_clear");

      type Natural_Access is access all Natural;
      procedure Store (Target : Natural_Access) is
      begin
         Target.all := 0;
      end Store;

      --  Clear writes Is_Locked through its address.
      procedure Release (Item : aliased in out Lock) is
      begin
         Clear (Item.Is_Locked'Address);
      end Release;

      --  Store writes Owner through the access value.
      procedure Hand_Over (Item : aliased in out Lock) is
      begin
         Store (Item.Owner'Unchecked_Access);
      end Hand_Over;
   end Locks;
begin
   null;
end Precision_Wrong_Parameter_Mode_Address_Write_Clean;
