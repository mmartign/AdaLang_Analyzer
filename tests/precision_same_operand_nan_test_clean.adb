--  adi2 sweep finding (2026-12-19, FP-211): "F /= F" of a floating-point F
--  is the test for a NaN, the one value not equal to itself ("if F /= F
--  then 0", adi2's Adi.CSS_Styles.Num); "F = F" the test for its absence.
function Precision_Same_Operand_NaN_Test_Clean (F : Float) return Integer is
begin
   if F /= F then
      return 0;
   elsif F = F then
      return 1;
   end if;
   return 2;
end Precision_Same_Operand_NaN_Test_Clean;
