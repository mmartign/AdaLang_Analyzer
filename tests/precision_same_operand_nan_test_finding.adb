--  FP-211 boundary: at the same shape, "I /= I" of an integer I is always
--  False: must fire.
function Precision_Same_Operand_NaN_Test_Finding (I : Integer) return Integer
is
begin
   if I /= I then
      return 0;
   end if;
   return 2;
end Precision_Same_Operand_NaN_Test_Finding;
