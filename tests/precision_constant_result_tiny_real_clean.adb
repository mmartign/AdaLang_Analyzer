--  FP-215: a product with a factor close to zero still depends on the other
--  one.
procedure Precision_Constant_Result_Tiny_Real_Clean
  (X : Long_Float;
   Y : out Long_Float)
is
begin
   Y := X * 1.0e-25;
end Precision_Constant_Result_Tiny_Real_Clean;
