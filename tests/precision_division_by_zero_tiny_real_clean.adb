--  FP-215: a real literal close to zero is not zero, in decimal notation
--  and in based notation, whose "e" can be a digit.
procedure Precision_Division_By_Zero_Tiny_Real_Clean
  (X : Long_Float;
   Y : out Long_Float)
is
begin
   Y := X / 1.0e-20;
   Y := Y / 0.000_000_000_000_000_000_01;
   Y := Y / 16#0.000_000_000_000_000_0E#;
   Y := Y / 16#1.0#e-30;
end Precision_Division_By_Zero_Tiny_Real_Clean;
