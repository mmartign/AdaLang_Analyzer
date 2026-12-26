--  FP-224: a constant kept for its value in the object file.
procedure Precision_Unused_Variable_Unreferenced_Aspect_Clean
  (Total : out Integer)
is
   Tag : constant Integer := 7 with Unreferenced;
begin
   Total := 1;
end Precision_Unused_Variable_Unreferenced_Aspect_Clean;
