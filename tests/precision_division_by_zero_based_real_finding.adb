--  At the shape of the tiny-real regression (FP-215): zero in based
--  notation. Must fire.
procedure Precision_Division_By_Zero_Based_Real_Finding
  (X : Long_Float;
   Y : out Long_Float)
is
begin
   Y := X / 16#0.00#E3;
end Precision_Division_By_Zero_Based_Real_Finding;
