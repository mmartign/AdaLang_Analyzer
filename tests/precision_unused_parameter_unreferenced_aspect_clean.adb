--  FP-224: the aspect Unreferenced says of a parameter what the pragma
--  does.
procedure Precision_Unused_Parameter_Unreferenced_Aspect_Clean
  (Item  : Integer with Unreferenced;
   Other : Integer with Unreferenced => True;
   Total : out Integer) is
begin
   Total := 1;
end Precision_Unused_Parameter_Unreferenced_Aspect_Clean;
