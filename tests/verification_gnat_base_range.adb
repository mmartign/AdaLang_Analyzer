package body Verification_GNAT_Base_Range with SPARK_Mode is

   function Past (R : Reading) return Boolean is
   begin
      return R + 1 > Reading'Last;
   end Past;

   function Raised (L : Level) return Level is
   begin
      return (L + 20) / 2;
   end Raised;

   function Months (M : I32) return I32 is
   begin
      return (M - 14) / 12;
   end Months;

   function Bits (M : Bytes) return Long_Long_Integer is
      Tail : constant N32 := M'Length mod 64;
   begin
      if Tail < 56 then
         return 0;
      end if;
      return Long_Long_Integer (M'Length * 8);
   end Bits;

end Verification_GNAT_Base_Range;
