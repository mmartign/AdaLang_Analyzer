--  FP-224: Status and Code only take what the calls give back, and say so,
--  by the pragma and by the aspect.
procedure Precision_Dead_Store_Unreferenced_Clean (Total : out Integer) is
   Count  : Integer;
   Status : Integer;
   pragma Unreferenced (Count, Status);
   Code   : Integer with Unreferenced;

   procedure Get (Item : out Integer) is
   begin
      Item := 7;
   end Get;
begin
   Get (Status);
   Get (Code);
   Count := 4;
   Total := 1;
end Precision_Dead_Store_Unreferenced_Clean;
