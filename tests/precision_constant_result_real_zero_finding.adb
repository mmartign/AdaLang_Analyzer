--  At the shape of the tiny-real regression (FP-215): the factor is exactly
--  zero. Must fire.
procedure Precision_Constant_Result_Real_Zero_Finding
  (X : Long_Float;
   Y : out Long_Float)
is
begin
   Y := X * 0.0E0;
end Precision_Constant_Result_Real_Zero_Finding;
