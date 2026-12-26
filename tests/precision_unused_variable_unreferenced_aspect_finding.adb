--  At the shape of FP-224: the aspect is another object's. Must fire.
procedure Precision_Unused_Variable_Unreferenced_Aspect_Finding
  (Total : out Integer)
is
   Tag   : constant Integer := 7 with Unreferenced;
   Other : constant Integer := 8;
begin
   Total := 1;
end Precision_Unused_Variable_Unreferenced_Aspect_Finding;
