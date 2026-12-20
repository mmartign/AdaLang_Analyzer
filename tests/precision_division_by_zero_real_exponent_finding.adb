--  At the shape of the tiny-real regression (FP-215): all the digits are
--  zeros, so that the divisor is zero whatever the exponent. Must fire.
procedure Precision_Division_By_Zero_Real_Exponent_Finding
  (X : Long_Float;
   Y : out Long_Float)
is
begin
   Y := X / 0.00_0E+12;
end Precision_Division_By_Zero_Real_Exponent_Finding;
