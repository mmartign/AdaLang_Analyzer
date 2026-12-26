--  At the shape of FP-224: the aspect is given as False, and Item is not
--  referenced. Must fire.
procedure Precision_Unused_Parameter_Unreferenced_Aspect_Finding
  (Item  : Integer with Unreferenced => False;
   Total : out Integer) is
begin
   Total := 1;
end Precision_Unused_Parameter_Unreferenced_Aspect_Finding;
