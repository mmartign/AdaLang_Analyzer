--  At the shape of FP-224: the pragma names another object. Must fire.
procedure Precision_Dead_Store_Unreferenced_Finding (Total : out Integer) is
   Status : Integer;
   Code   : Integer;
   pragma Unreferenced (Code);

   procedure Get (Item : out Integer) is
   begin
      Item := 7;
   end Get;
begin
   Get (Status);
   Total := 1;
end Precision_Dead_Store_Unreferenced_Finding;
